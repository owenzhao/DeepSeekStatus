import Foundation
import SwiftUI

/// 账户余额的状态与刷新策略。
///
/// - 启动时读一次钥匙串，有 Key 就立刻刷新一次；
/// - 之后每隔 `refreshInterval` 自动刷新；
/// - 系统唤醒、或数据已经过期时 App 回到前台，也会顺手刷新一次。
///
/// API Key 的读写只有这里经手，界面层拿到的永远只是「有没有 Key」和状态文本。
@MainActor
final class BalanceStore: ObservableObject {

    /// 界面要展示的状态。
    enum State: Equatable {
        /// 还没有保存 API Key。
        case noKey
        /// 正在刷新（还没有可展示的数据）。
        case loading
        /// 拿到了余额。
        case loaded(DeepSeekBalance)
        /// 刷新失败。
        case failed(BalanceError)
    }

    /// 自动刷新间隔。
    static let refreshInterval: TimeInterval = 5 * 60

    @Published private(set) var state: State = .noKey

    /// 是否已经保存过 API Key。决定右上角按钮是「刷新」还是「输入 API Key」。
    @Published private(set) var hasKey = false

    /// 最近一次刷新**成功**的时刻；刷新失败时保留上一次成功的时间。
    @Published private(set) var lastRefreshed: Date?

    /// 是否有请求在飞（用于禁用按钮、显示转圈）。
    @Published private(set) var isRefreshing = false

    /// 本月消费账本。余额只说明还剩多少，消费靠它按自然月倒算（见 `UsageLedger`）。
    @Published private(set) var usage: UsageLedger

    /// 是否展开「本月消费」说明弹层（说明 + 官网数字校准 + 充值登记）。
    @Published var isShowingUsageInfo = false

    /// 弹层在解释哪个币种、给哪个币种记充值。
    @Published private(set) var usageInfoCurrency: String?

    /// 充值金额输入。
    @Published var topUpDraft = ""

    /// 充值金额的错误提示。
    @Published private(set) var topUpError: String?

    /// 没有检测到余额变多时，是否展开手动记一笔充值的输入。
    @Published var isEnteringTopUp = false

    /// 官网「本月消费」输入。
    @Published var officialSpentDraft = ""

    /// 官网数字的错误提示。
    @Published private(set) var officialSpentError: String?

    /// 是否展开官网「本月消费」输入。只有统计没从月初开始、或用户点了「重新校准」
    /// 时才展开；平时只显示一行结果，不摆一个看起来像必填的输入框。
    @Published var isEnteringOfficialSpent = false

    /// 是否展开「输入 / 更换 API Key」编辑器。
    @Published var isEditingKey = false

    /// 编辑器里的输入内容。
    @Published var keyDraft = ""

    /// 保存 Key 失败时的提示。
    @Published private(set) var keyError: String?

    private let client: DeepSeekBalanceClient
    private let now: () -> Date
    private let defaults: UserDefaults
    /// 离屏渲染 / 预览时不要把账本写进用户的真实偏好。
    private var persistsUsage = true
    /// 当前生效的 Key。缓存在内存里，避免每次刷新都去读钥匙串。
    private var apiKey: String?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    /// 每次发起刷新都自增，用来判断回来的响应是不是「最新那次」。
    private var refreshToken = 0

    init(client: DeepSeekBalanceClient = DeepSeekBalanceClient(),
         now: @escaping () -> Date = Date.init,
         defaults: UserDefaults = .standard) {
        self.client = client
        self.now = now
        self.defaults = defaults
        self.usage = UsageLedger.load(from: defaults) ?? .empty
    }

    /// 预览 / 离屏渲染专用：不读钥匙串、不联网，直接摆出一个状态。
    static func preview(state: State = .loaded(.sample),
                        hasKey: Bool = true,
                        lastRefreshed: Date? = Date(),
                        usage: UsageLedger = .preview()) -> BalanceStore {
        let store = BalanceStore()
        store.state = state
        store.hasKey = hasKey
        store.lastRefreshed = lastRefreshed
        store.usage = usage
        store.persistsUsage = false
        return store
    }

    deinit {
        timer?.invalidate()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
    }

    // MARK: - 生命周期

    /// 读取钥匙串、立刻刷新一次，并开始定时刷新。重复调用是安全的。
    func start() {
        guard timer == nil else { return }
        reloadKey()

        let timer = Timer(timeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        // `.common` 模式保证菜单/弹窗跟踪期间计时器照常触发。
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        installObservers()
    }

    /// 重新从钥匙串读 Key，并立刻刷新一次。
    private func reloadKey() {
        apiKey = APIKeyStore.load()
        hasKey = apiKey != nil
        state = hasKey ? .loading : .noKey
        if hasKey { refresh() }
    }

    // MARK: - 刷新

    /// 手动 / 定时刷新。没有 Key、或者已经有一次请求在飞时直接跳过。
    func refresh() {
        startRefresh(force: false)
    }

    /// 数据已经过期时才刷新（面板打开、App 回到前台、从睡眠唤醒时调用）。
    func refreshIfNeeded() {
        guard hasKey, !isRefreshing else { return }
        guard let lastRefreshed else {
            refresh()
            return
        }
        if now().timeIntervalSince(lastRefreshed) >= Self.refreshInterval {
            refresh()
        }
    }

    /// `force` 为 true 时会作废正在飞的那次请求（换了 Key 必须立刻用新 Key 验证）。
    private func startRefresh(force: Bool) {
        guard hasKey, apiKey != nil else {
            state = .noKey
            return
        }
        guard force || !isRefreshing else { return }

        isRefreshing = true
        // 已经有余额时保留旧数据，避免刷新期间数字闪一下。
        if case .loaded = state {} else { state = .loading }

        refreshToken += 1
        let token = refreshToken
        Task { await performRefresh(token: token) }
    }

    private func performRefresh(token: Int) async {
        guard let apiKey else {
            if token == refreshToken {
                isRefreshing = false
                state = .noKey
            }
            return
        }

        let result: Result<DeepSeekBalance, BalanceError>
        do {
            result = .success(try await client.fetchBalance(apiKey: apiKey))
        } catch let error as BalanceError {
            result = .failure(error)
        } catch {
            result = .failure(.network(error.localizedDescription))
        }

        // 请求期间换过 Key（或又发起了新的刷新）：这次结果已经过时，直接丢掉，
        // 否则旧 Key 的失败/成功会把刚保存的新 Key 的状态覆盖掉。
        guard token == refreshToken else { return }

        isRefreshing = false
        switch result {
        case .success(let balance):
            state = .loaded(balance)
            let timestamp = now()
            lastRefreshed = timestamp
            recordUsage(balance, at: timestamp)
        case .failure(let error):
            state = .failed(error)
            // 余额都没了，说明弹层里的数字也无从核对，收起来避免留下一个过时的面板。
            closeUsageInfo()
        }
    }

    /// 每次成功刷新都记一笔，跨月时账本自己翻页。
    private func recordUsage(_ balance: DeepSeekBalance, at date: Date) {
        var updated = usage
        updated.record(balance, at: date)
        guard updated != usage else { return }
        usage = updated
        persistUsage()
    }

    private func persistUsage() {
        guard persistsUsage else { return }
        usage.save(to: defaults)
    }

    /// 换了 API Key 就等于换了账户，旧的消费账本对不上，直接清掉重新开始。
    private func resetUsage() {
        usage = .empty
        closeUsageInfo()
        persistUsage()
    }

    private func installObservers() {
        guard observers.isEmpty else { return }

        let token = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIfNeeded() }
        }
        observers.append(token)

        // 从睡眠中唤醒后，余额很可能已经变了。
        let wakeToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIfNeeded() }
        }
        observers.append(wakeToken)
    }

    // MARK: - API Key

    /// 展开编辑器，并预填当前 Key（方便在原 Key 上改）。
    func beginEditingKey() {
        closeUsageInfo()
        keyDraft = apiKey ?? ""
        keyError = nil
        isEditingKey = true
    }

    /// 放弃这次编辑。
    func cancelEditingKey() {
        isEditingKey = false
        keyDraft = ""
        keyError = nil
    }

    /// 保存编辑器里的 Key，并立刻用它验证一次。
    ///
    /// 只有先写进钥匙串成功、才把内存里的 Key 换掉，避免出现「界面显示已换、实际没换」。
    func saveKey() {
        let trimmed = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        switch APIKeyStore.save(trimmed) {
        case .failure(let error):
            keyError = error.errorDescription
        case .success:
            // 换的是另一把 Key 时，余额账本属于另一个账户，必须从头统计。
            let changesAccount = trimmed != apiKey
            apiKey = trimmed
            hasKey = true
            isEditingKey = false
            keyDraft = ""
            keyError = nil
            if changesAccount { resetUsage() }
            // 换了 Key 必须立刻用新 Key 验证，并作废可能还在飞的那次旧请求。
            startRefresh(force: true)
        }
    }

    /// 删除已保存的 Key（彻底换一个 Key 时使用）。
    func removeKey() {
        APIKeyStore.delete()
        apiKey = nil
        hasKey = false
        isEditingKey = false
        keyDraft = ""
        keyError = nil
        state = .noKey
        lastRefreshed = nil
        resetUsage()
        // 作废还在飞的请求，别让它把结果写到「已经没有 Key」的状态上。
        refreshToken += 1
        isRefreshing = false
    }

    // MARK: - 本月消费与充值

    /// 展开「本月消费」说明弹层。检测到余额变多时，把那一笔按整元预填进充值输入框。
    func showUsageInfo(currency: String) {
        usageInfoCurrency = currency
        topUpDraft = usage.detected[currency].map {
            UsageLedger.amountText(cents: UsageLedger.suggestedTopUpAmount(forDetected: $0))
        } ?? ""
        officialSpentDraft = ""
        officialSpentError = nil
        topUpError = nil
        isEnteringTopUp = false
        isEnteringOfficialSpent = false
        isShowingUsageInfo = true
    }

    /// 收起弹层，并清掉没提交的输入。
    func closeUsageInfo() {
        isShowingUsageInfo = false
        usageInfoCurrency = nil
        topUpDraft = ""
        officialSpentDraft = ""
        topUpError = nil
        officialSpentError = nil
        isEnteringTopUp = false
        isEnteringOfficialSpent = false
    }

    /// 已校准过的月份想重新对一次官网数字：展开空白输入。
    func beginEditingOfficialSpent() {
        officialSpentDraft = ""
        officialSpentError = nil
        isEnteringOfficialSpent = true
    }

    /// 没检测到余额变多（App 没看到那笔充值）：展开空白的手动充值输入。
    func beginTopUp() {
        topUpDraft = ""
        topUpError = nil
        isEnteringTopUp = true
    }

    /// 登记一笔充值，然后立刻刷新余额——充值后余额已经变多，倒算才马上对得上。
    func addTopUp() {
        guard let currency = usageInfoCurrency else { return }
        do {
            let amount = try UsageLedger.parseAmount(topUpDraft)
            usage.addTopUp(currency: currency, amount: amount, at: now())
            persistUsage()
            closeUsageInfo()
            refresh()
        } catch let error as UsageLedger.AmountError {
            topUpError = error.message
        } catch {
            topUpError = UsageLedger.AmountError.invalid.message
        }
    }

    /// 用官网的「本月消费」校准这个月，之后继续按余额推算。
    func saveOfficialSpent() {
        guard let currency = usageInfoCurrency else { return }
        do {
            let spent = try UsageLedger.parseSpentAmount(officialSpentDraft)
            usage.calibrate(currency: currency, spent: spent, at: now())
            persistUsage()
            closeUsageInfo()
            refresh()
        } catch let error as UsageLedger.AmountError {
            officialSpentError = error.message
        } catch {
            officialSpentError = UsageLedger.AmountError.invalidSpent.message
        }
    }

    /// 删掉记错的一笔。
    func removeTopUp(_ id: UUID) {
        usage.removeTopUp(id: id)
        persistUsage()
    }

    /// 余额变多但不是充值（比如退款）：不再提示。
    func dismissDetectedTopUp(currency: String) {
        usage.dismissDetected(currency: currency)
        persistUsage()
    }
}
