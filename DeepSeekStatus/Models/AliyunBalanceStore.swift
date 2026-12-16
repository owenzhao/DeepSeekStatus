import AppKit
import Foundation
import Security

/// 阿里云账户余额的状态与刷新策略。
///
/// 和 DeepSeek 那套一样：启动读一次钥匙串，有 AccessKey 就立刻查一次，之后定时刷新。
/// 差别是这里要两样东西（AccessKey ID + Secret），所以编辑器有两个输入框；
/// Secret 只存在钥匙串里，界面上的输入框是密码框。
///
/// 卡片一直都在，开关管的是「要不要去查」——和 LithosAI 那张卡一个意思：
/// 关掉只是不再发请求，AccessKey 还在钥匙串里，随时能再打开。
@MainActor
final class AliyunBalanceStore: ObservableObject {

    /// 界面要展示的状态。
    enum State: Equatable {
        /// 还没有保存 AccessKey。
        case noCredentials
        /// 正在查询（还没有可展示的数据）。
        case loading
        /// 查到了余额。
        case loaded(AliyunBalance)
        /// 查询失败。
        case failed(AliyunBalanceError)
    }

    /// 自动刷新间隔。
    static let refreshInterval: TimeInterval = 5 * 60

    /// 账期的写法（`YYYY-MM`）。账期和 DeepSeek 的用量页一样按北京时间自然月。
    private static let billingCycleFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = DeepSeekPricing.calendar
        formatter.timeZone = DeepSeekPricing.timeZone
        formatter.dateFormat = "yyyy-MM"
        return formatter
    }()

    private static let enabledKey = "aliyunBalanceEnabled"

    /// 要不要去查阿里云的余额。默认开：没有 AccessKey 时本来一个请求都不会发，
    /// 开着不花钱；关掉就只停查询，钥匙串里的 AccessKey 原样留着。
    @Published private(set) var enabled: Bool

    @Published private(set) var state: State = .noCredentials
    /// 是否已经保存过 AccessKey。决定卡片上摆的是「添加」还是「Access Key」。
    @Published private(set) var hasCredentials = false
    /// 最近一次刷新**成功**的时刻；刷新失败时保留上一次成功的时间。
    @Published private(set) var lastRefreshed: Date?
    /// 是否有请求在飞（用于禁用按钮、显示转圈）。
    @Published private(set) var isRefreshing = false

    /// 是否展开「AccessKey」编辑器。
    @Published var isEditingCredentials = false
    /// 编辑器里的 AccessKey ID。
    @Published var accessKeyIDDraft = ""
    /// 编辑器里的 AccessKey Secret。
    @Published var accessKeySecretDraft = ""
    /// 保存 AccessKey 失败时的提示。
    @Published private(set) var credentialError: String?

    private let client: AliyunBalanceClient
    /// 当前生效的 AccessKey。缓存在内存里，避免每次刷新都去读钥匙串。
    private var credentials: (id: String, secret: String)?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    /// 每次发起刷新都自增，用来判断回来的响应是不是「最新那次」。
    private var refreshToken = 0

    init(client: AliyunBalanceClient = AliyunBalanceClient()) {
        self.client = client
        // 这个键以前是「卡片显示与否」，那时默认关；现在只是「要不要查」，
        // 没存过就按开处理（用户填了 AccessKey 却不查，是更糟的默认）。
        self.enabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    /// 预览 / 离屏渲染专用：不读钥匙串、不联网，直接摆出一个状态。
    static func preview(enabled: Bool = true,
                        state: State = .noCredentials,
                        hasCredentials: Bool? = nil,
                        lastRefreshed: Date? = Date()) -> AliyunBalanceStore {
        let store = AliyunBalanceStore()
        store.enabled = enabled
        store.state = state
        if let hasCredentials {
            store.hasCredentials = hasCredentials
        } else if case .loaded = state {
            store.hasCredentials = true
        }
        store.lastRefreshed = lastRefreshed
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
        reloadCredentials()

        let timer = Timer(timeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        // `.common` 模式保证菜单/弹窗跟踪期间计时器照常触发。
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        installObservers()
    }

    /// 重新从钥匙串读 AccessKey，并立刻用它们查一次。
    private func reloadCredentials() {
        credentials = AliyunCredentialStore.load()
        hasCredentials = credentials != nil
        state = hasCredentials ? .loading : .noCredentials
        if hasCredentials { refresh() }
    }

    // MARK: - 开关

    /// 打开 / 关闭查询。关掉只是不再发请求，AccessKey 仍留在钥匙串里。
    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        UserDefaults.standard.set(value, forKey: Self.enabledKey)
        if value {
            // 打开就查一次，省得还要再点「刷新」。
            refresh()
        } else {
            // 作废还在飞的请求，别让它把结果写回来。
            refreshToken += 1
            isRefreshing = false
        }
    }

    // MARK: - 刷新

    /// 手动 / 定时刷新。开关关着、没 AccessKey、或者已经有一次请求在飞时直接跳过。
    func refresh() {
        startRefresh(force: false)
    }

    /// 数据已经过期时才刷新（面板打开、App 回到前台、从睡眠唤醒时调用）。
    func refreshIfNeeded() {
        guard enabled, hasCredentials, !isRefreshing else { return }
        guard let lastRefreshed else {
            refresh()
            return
        }
        if Date().timeIntervalSince(lastRefreshed) >= Self.refreshInterval {
            refresh()
        }
    }

    /// `force` 为 true 时会作废正在飞的那次请求（换了 AccessKey 必须立刻用新 Key 验证）。
    private func startRefresh(force: Bool) {
        guard enabled else { return }
        guard let credentials else {
            state = .noCredentials
            return
        }
        guard force || !isRefreshing else { return }

        isRefreshing = true
        // 已经有余额时保留旧数据，避免刷新期间数字闪一下。
        if case .loaded = state {} else { state = .loading }

        refreshToken += 1
        let token = refreshToken
        Task { await performRefresh(token: token, credentials: credentials) }
    }

    private func performRefresh(token: Int, credentials: (id: String, secret: String)) async {
        // 余额和本月账单一起查：账单慢一点（或没权限）不该把余额也一起拖住。
        let now = Date()
        let periodStart = DeepSeekPricing.calendar.dateInterval(of: .month, for: now)?.start ?? now
        let billingCycle = Self.billingCycleFormatter.string(from: periodStart)
        async let spendOutcome = monthSpendResult(credentials: credentials, billingCycle: billingCycle)
        async let couponOutcome = couponResult(credentials: credentials)

        let result: Result<AliyunBalance, AliyunBalanceError>
        do {
            result = .success(try await client.fetchBalance(accessKeyID: credentials.id,
                                                            accessKeySecret: credentials.secret))
        } catch let error as AliyunBalanceError {
            result = .failure(error)
        } catch {
            result = .failure(.network(error.localizedDescription))
        }

        let spend = await spendOutcome
        let coupons = await couponOutcome

        // 请求期间换过 AccessKey（或又发起了新的刷新）：这次结果已经过时，直接丢掉。
        guard token == refreshToken else { return }

        isRefreshing = false
        switch result {
        case .success(var balance):
            switch coupons {
            case .success(let summary):
                balance.coupons = summary
            case .failure(let error):
                // 优惠券只是余额旁边的一项；券接口失败不能把余额也一起判成失败。
                balance.couponNote = error.errorDescription
            }
            switch spend {
            case .success(let cents):
                balance.monthSpend = .init(periodStart: periodStart, cents: cents)
            case .failure(let error):
                // 余额已经拿到了，账单读不到只是少一行说明，不把整张卡判成失败。
                balance.monthSpendNote = error.errorDescription
            }
            state = .loaded(balance)
            lastRefreshed = Date()
        case .failure(let error):
            state = .failed(error)
        }
    }

    /// 账单查询失败不能拖累余额，所以先把错误收进 `Result`。
    private func monthSpendResult(credentials: (id: String, secret: String),
                                  billingCycle: String) async -> Result<Int, AliyunBalanceError> {
        do {
            return .success(try await client.fetchMonthSpend(accessKeyID: credentials.id,
                                                             accessKeySecret: credentials.secret,
                                                             billingCycle: billingCycle))
        } catch let error as AliyunBalanceError {
            return .failure(error)
        } catch {
            return .failure(.network(error.localizedDescription))
        }
    }

    /// 优惠券接口失败同样只记原因，余额照常显示。
    private func couponResult(credentials: (id: String, secret: String))
        async -> Result<[AliyunCouponSummary], AliyunBalanceError> {
        do {
            return .success(try await client.fetchCoupons(accessKeyID: credentials.id,
                                                          accessKeySecret: credentials.secret))
        } catch let error as AliyunBalanceError {
            return .failure(error)
        } catch {
            return .failure(.network(error.localizedDescription))
        }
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

    // MARK: - AccessKey

    /// 展开编辑器，并预填当前的 AccessKey（方便在原值上改）。
    func beginEditingCredentials() {
        accessKeyIDDraft = credentials?.id ?? ""
        accessKeySecretDraft = credentials?.secret ?? ""
        credentialError = nil
        isEditingCredentials = true
    }

    /// 放弃这次编辑。
    func cancelEditingCredentials() {
        isEditingCredentials = false
        accessKeyIDDraft = ""
        accessKeySecretDraft = ""
        credentialError = nil
    }

    /// 保存编辑器里的 AccessKey，并立刻用它验证一次。
    ///
    /// 只有先写进钥匙串成功、才把内存里的 AccessKey 换掉，避免出现「界面显示已换、实际没换」。
    func saveCredentials() {
        switch AliyunCredentialStore.save(id: accessKeyIDDraft, secret: accessKeySecretDraft) {
        case .failure(let error):
            credentialError = error.errorDescription
        case .success(let saved):
            credentials = saved
            hasCredentials = true
            isEditingCredentials = false
            accessKeyIDDraft = ""
            accessKeySecretDraft = ""
            credentialError = nil
            // 换了 AccessKey 必须立刻用新 Key 验证，并作废可能还在飞的那次旧请求。
            startRefresh(force: true)
        }
    }

    /// 删除已保存的 AccessKey。
    func removeCredentials() {
        AliyunCredentialStore.delete()
        credentials = nil
        hasCredentials = false
        isEditingCredentials = false
        accessKeyIDDraft = ""
        accessKeySecretDraft = ""
        credentialError = nil
        state = .noCredentials
        lastRefreshed = nil
        // 作废还在飞的请求，别让它把结果写到「已经没有 Key」的状态上。
        refreshToken += 1
        isRefreshing = false
    }
}

/// 阿里云 AccessKey 在钥匙串里的位置。
///
/// ID 和 Secret 分两条存：Secret 是密钥，ID 只是标识，但两条一起存、一起删，
/// 免得只删一半、留下一条没用的 ID。
private enum AliyunCredentialStore {

    private static let service = "com.parussoft.DeepSeekStatus.aliyun"
    private static let idAccount = "access-key-id"
    private static let secretAccount = "access-key-secret"

    /// 读取已保存的 AccessKey；缺任何一半就当作没保存。
    static func load() -> (id: String, secret: String)? {
        guard let id = KeychainStore.load(service: service, account: idAccount),
              let secret = KeychainStore.load(service: service, account: secretAccount) else {
            return nil
        }
        return (id: id, secret: secret)
    }

    /// 保存 AccessKey（已经存在则覆盖）。返回存进去的那一份（已去掉首尾空白）。
    static func save(id: String, secret: String) -> Result<(id: String, secret: String), AliyunCredentialError> {
        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSecret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty, !trimmedSecret.isEmpty else { return .failure(.empty) }

        let idStatus = KeychainStore.save(trimmedID, service: service, account: idAccount)
        guard idStatus == errSecSuccess else { return .failure(.keychain(idStatus)) }

        let secretStatus = KeychainStore.save(trimmedSecret, service: service, account: secretAccount)
        guard secretStatus == errSecSuccess else {
            // 只存下了一半就当没存：下一次保存会把两条都写回去。
            KeychainStore.delete(service: service, account: idAccount)
            return .failure(.keychain(secretStatus))
        }
        return .success((id: trimmedID, secret: trimmedSecret))
    }

    /// 删除已保存的 AccessKey。
    static func delete() {
        KeychainStore.delete(service: service, account: idAccount)
        KeychainStore.delete(service: service, account: secretAccount)
    }
}

/// 保存阿里云 AccessKey 失败的原因。
private enum AliyunCredentialError: LocalizedError {
    /// 输入为空。
    case empty
    /// 钥匙串操作失败。
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .empty:
            return String(localized: "aliyun.key.empty",
                          defaultValue: "Please enter both an AccessKey ID and secret.")
        case .keychain(let status):
            let reason = SecCopyErrorMessageString(status, nil).map { $0 as String } ?? "OSStatus \(status)"
            return String(format: String(localized: "aliyun.key.saveFailed",
                                        defaultValue: "Couldn’t save the AccessKey: %@"),
                          reason)
        }
    }
}
