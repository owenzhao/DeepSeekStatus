import AppKit
import Foundation
import WebKit

/// LithosAI 控制台里的余额，以及账单接口给的本月消费。
///
/// 余额来自 `GET /api/billing` 的 `balanceNanos`；本月消费来自
/// `GET /api/billing/spend` 的每日 `nanos` 之和。两者都按 USD 计，金额存成「分」，
/// 和 DeepSeek 那边的格式化方式一致。
struct LithosBalance: Equatable, Sendable {
    /// 已格式化的余额，例如 `$24.94`。
    var amount: String
    /// 账单里本月已出账的消费（美元分）；查不到时为 nil。
    var monthSpendCents: Int?
    /// 账期所在月份的月初（UTC）。界面用它写「Spent in December」。
    var monthStart: Date
    /// 账单查询失败的原因；余额本身不受影响。
    var monthSpendNote: String?

    /// 显示用的消费金额，例如 `$12.34`。
    var monthSpendText: String? {
        monthSpendCents.map { "$" + UsageLedger.amountText(cents: $0) }
    }

    /// 预览 / 离屏渲染用的示例数据。
    static var sample: LithosBalance {
        LithosBalance(amount: "$24.94", monthSpendCents: 320, monthStart: Date(),
                      monthSpendNote: nil)
    }
}

/// 用户本地月份与 LithosAI 的 UTC 账期月份错开的窗口。
///
/// 只在两边的自然月不同时才存在：正偏移的时区在本地月初（例如 UTC+8 的 1 日 00:00–08:00），
/// 负偏移的时区在本地月末（例如 UTC−5 的上月最后一天 19:00–24:00）。偏移和夏令时都由日历
/// 算出来，不写死任何时区。
struct LithosMonthDivergence: Equatable {
    /// 用户时区里这个月的月初。
    let localMonthStart: Date
    /// UTC 这个月的月初，也是 LithosAI 账单按 UTC 归入的月份。
    let utcMonthStart: Date
    /// 两边重新进入同一个月（用户本地时间）的时刻。
    let endsAt: Date
    /// 用户所在的时区。
    let timeZone: TimeZone
}

extension LithosBalance {
    /// 这张卡的账单月份和用户此刻的本地月份对不上时返回差异信息，否则返回 nil。
    ///
    /// 只有两个条件都满足才标：用户时区与 UTC 此刻处在不同的自然月，而且卡片显示的账期
    /// 就是这个 UTC 月。后者排除「刚跨月、账单还没回来」的那几分钟——那时卡片显示的还是
    /// 本地看来也同属一个月的旧数据，不该解释成月份不同。
    func monthDivergence(at date: Date, timeZone: TimeZone) -> LithosMonthDivergence? {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = timeZone
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt

        let localNow = local.dateComponents([.year, .month], from: date)
        let utcNow = utc.dateComponents([.year, .month], from: date)
        guard localNow != utcNow else { return nil }
        guard utc.dateComponents([.year, .month], from: monthStart) == utcNow else { return nil }
        guard let localStart = local.date(from: localNow),
              let utcStart = utc.date(from: utcNow),
              let nextLocal = local.date(byAdding: .month, value: 1, to: localStart),
              let nextUTC = utc.date(byAdding: .month, value: 1, to: utcStart) else { return nil }
        return LithosMonthDivergence(localMonthStart: localStart,
                                     utcMonthStart: utcStart,
                                     endsAt: min(nextLocal, nextUTC),
                                     timeZone: timeZone)
    }
}

/// LithosAI 控制台余额。登录状态只保存在 WebKit 的默认网站数据存储中。
@MainActor
final class LithosBalanceStore: NSObject, ObservableObject, WKNavigationDelegate, NSWindowDelegate, URLSessionTaskDelegate {
    enum State {
        case signedOut
        case loading
        case loaded(LithosBalance)
        case failed(String)
    }

    private static let console = URL(string: "https://console.lithosai.cloud")!
    private static let enabledKey = "lithosBalanceEnabled"
    private static let refreshInterval: TimeInterval = 5 * 60

    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: enabledKey)
    @Published private(set) var state: State = .signedOut
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastRefreshed: Date?
    @Published private(set) var hasSession = false
    @Published private(set) var isSigningOut = false
    /// 是否展开「为什么账单月份和本地不同」的说明弹层。
    @Published var isShowingMonthInfo = false

    private var loginWindow: NSWindow?
    private var loginWebView: WKWebView?
    private var timer: Timer?
    private var requestID = 0
    private var shouldAutomaticallySignIn = true

    /// 离屏渲染 / SwiftUI 预览用。`hasSession` 传 `nil` 时按状态推断：有金额就算已登录。
    static func preview(enabled: Bool = false,
                        state: State = .signedOut,
                        hasSession: Bool? = nil,
                        lastRefreshed: Date? = Date()) -> LithosBalanceStore {
        let store = LithosBalanceStore()
        store.enabled = enabled
        store.state = state
        if let hasSession {
            store.hasSession = hasSession
        } else if case .loaded = state {
            store.hasSession = true
        }
        store.lastRefreshed = lastRefreshed
        return store
    }

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        if enabled { refresh() }
    }

    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        UserDefaults.standard.set(value, forKey: Self.enabledKey)
        if value {
            // 重新打开只是恢复显示。会话还留在 WebKit 里（关掉开关不清 Cookie），
            // 所以先按「已经登录」去读一次；万一真的过期了，`refresh()` 会把它标成
            // `signedOut`，那时候也不自动弹登录窗——要让用户看到了失败原因再自己点登录，
            // 而不是关一下开关回来就得重新登一次。
            shouldAutomaticallySignIn = false
            Task { await probeStoredSession() }
            refresh()
        } else {
            requestID += 1
            isRefreshing = false
            closeMonthInfo()
            // 关掉开关不清网站数据、也不清 `hasSession`：登录状态是用户自己的，关掉只是
            // 不再显示这一块，再次打开就能接着用，不必重新登录。
            if case .loaded = state {} else { state = .signedOut }
            loginWindow?.close()
        }
    }

    /// 展开 / 收起「为什么账单月份和本地不同」的说明弹层。
    func showMonthInfo() { isShowingMonthInfo = true }
    func closeMonthInfo() { isShowingMonthInfo = false }

    /// 只在内存里判断 WebKit 是否还留着 LithosAI 控制台的会话 Cookie，不联网。
    /// 关掉开关、再打开时用它接上原来的登录状态，避免短暂闪一下「Sign in」。
    private func probeStoredSession() async {
        let cookies = await withCheckedContinuation { continuation in
            WKWebsiteDataStore.default().httpCookieStore.getAllCookies { continuation.resume(returning: $0) }
        }
        guard enabled else { return }
        hasSession = cookies.contains {
            $0.domain == Self.console.host && $0.name == "__Host-console_session"
                && ($0.expiresDate.map { $0 > Date() } ?? true)
        }
    }

    func refreshIfNeeded() {
        guard enabled, !isRefreshing, !isSigningOut else { return }
        if let lastRefreshed, Date().timeIntervalSince(lastRefreshed) < Self.refreshInterval { return }
        refresh()
    }

    func refresh() {
        guard enabled, !isRefreshing, !isSigningOut else { return }
        isRefreshing = true
        if case .loaded = state {} else { state = .loading }
        requestID += 1
        let currentID = requestID
        Task {
            let result: Result<LithosBalance, Error>
            do { result = .success(try await fetchBalance()) }
            catch { result = .failure(error) }
            guard currentID == requestID, enabled else { return }
            isRefreshing = false
            switch result {
            case .success(let balance):
                state = .loaded(balance)
                hasSession = true
                lastRefreshed = Date()
                shouldAutomaticallySignIn = true
            case .failure(let error as LithosError) where error == .signedOut:
                state = .signedOut
                hasSession = false
                // 刚打开开关的那一次不自动弹窗：会话真过期了，让用户看到「Sign in」再自己点，
                // 免得关一下开关回来就被弹一个登录窗。
                if shouldAutomaticallySignIn {
                    signIn()
                } else {
                    shouldAutomaticallySignIn = true
                }
            case .failure(let error):
                state = .failed(error.localizedDescription)
            }
        }
    }

    func signIn() {
        guard enabled, !isSigningOut else { return }
        shouldAutomaticallySignIn = false
        if let loginWindow {
            loginWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let webView = WKWebView(frame: .zero)
        webView.navigationDelegate = self
        let window = NSWindow(contentRect: NSRect(x: 160, y: 120, width: 950, height: 740),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = String(localized: "lithos.balance.signInWindow", defaultValue: "Sign in to LithosAI")
        window.contentView = webView
        window.delegate = self
        loginWebView = webView
        loginWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        webView.load(URLRequest(url: Self.console))
    }

    func signOut() {
        guard enabled, !isSigningOut else { return }
        isSigningOut = true
        shouldAutomaticallySignIn = false
        requestID += 1
        isRefreshing = false
        lastRefreshed = nil
        hasSession = false
        state = .signedOut
        closeMonthInfo()
        loginWindow?.close()
        Task {
            let websiteData = WKWebsiteDataStore.default()
            await withCheckedContinuation { continuation in
                websiteData.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                       modifiedSince: .distantPast) { continuation.resume() }
            }
            isSigningOut = false
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === loginWebView, webView.url?.host == Self.console.host else { return }
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { [weak self] cookies in
            guard let self, self.enabled, self.loginWebView === webView,
                  cookies.contains(where: { $0.domain == Self.console.host && $0.name == "__Host-console_session" }) else { return }
            self.loginWindow?.close()
            self.refresh()
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        showLoginError(error, for: webView)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        showLoginError(error, for: webView)
    }

    private func showLoginError(_ error: Error, for webView: WKWebView) {
        guard webView === loginWebView, (error as NSError).code != NSURLErrorCancelled else { return }
        state = .failed(error.localizedDescription)
    }

    func windowWillClose(_ notification: Notification) {
        loginWebView?.navigationDelegate = nil
        // close() 尚在执行，等它返回后再释放窗口和 WebView。
        DispatchQueue.main.async { [weak self] in
            self?.loginWindow = nil
            self?.loginWebView = nil
        }
    }

    private func fetchBalance() async throws -> LithosBalance {
        let cookies = await withCheckedContinuation { continuation in
            WKWebsiteDataStore.default().httpCookieStore.getAllCookies { continuation.resume(returning: $0) }
        }
        let own = cookies.filter {
            $0.domain == Self.console.host && $0.isSecure && $0.expiresDate.map { $0 > Date() } != false
        }
        guard let session = own.first(where: { $0.name == "__Host-console_session" }),
              let csrf = own.first(where: { $0.name == "__Host-console_csrf" }) else {
            throw LithosError.signedOut
        }
        hasSession = true
        // Cookie 值仅在内存中发回其原始控制台域；从不输出或另行保存。
        let cookieHeader = "\(session.name)=\(session.value); \(csrf.name)=\(csrf.value)"
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        let client = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { client.finishTasksAndInvalidate() }

        func get(_ path: String,
                 organizationID: String? = nil,
                 query: [String: String] = [:]) async throws -> [String: Any] {
            var components = URLComponents(url: Self.console.appending(path: path),
                                           resolvingAgainstBaseURL: false)
            if !query.isEmpty {
                components?.queryItems = query.sorted { $0.key < $1.key }
                    .map { URLQueryItem(name: $0.key, value: $0.value) }
            }
            guard let url = components?.url else { throw LithosError.invalidResponse }
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 15
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
            request.setValue(csrf.value, forHTTPHeaderField: "X-Console-Csrf")
            if let organizationID { request.setValue(organizationID, forHTTPHeaderField: "X-Organization-Id") }
            let (data, response) = try await client.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw LithosError.invalidResponse }
            if http.statusCode == 401 || (300..<400).contains(http.statusCode) {
                throw LithosError.signedOut
            }
            guard http.statusCode == 200 else { throw LithosError.http(http.statusCode) }
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw LithosError.invalidResponse
            }
            return object
        }

        let me = try await get("api/me")
        let organization = (me["activeOrganization"] as? [String: Any])
            ?? (me["organization"] as? [String: Any])
        let organizationID = (me["activeOrganizationId"] as? String)
            ?? (me["organizationId"] as? String)
            ?? (organization?["id"] as? String)
        guard let organizationID,
              organizationID.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil else {
            throw LithosError.invalidResponse
        }

        let billing = try await get("api/billing", organizationID: organizationID)
        guard let raw = billing["balanceNanos"],
              let nanos = Decimal(string: String(describing: raw)) else { throw LithosError.invalidResponse }
        let dollars = NSDecimalNumber(decimal: nanos).dividing(by: 1_000_000_000)
        let amount: String
        if nanos > 0 && nanos < 10_000_000 {
            amount = String(localized: "lithos.balance.subcent", defaultValue: "Less than $0.01")
        } else {
            let formatter = NumberFormatter()
            formatter.numberStyle = .currency
            formatter.currencyCode = "USD"
            formatter.locale = Locale(identifier: "en_US")
            guard let text = formatter.string(from: dollars) else { throw LithosError.invalidResponse }
            amount = text
        }

        // 本月消费走控制台自己的账单接口。它和余额是两个请求：账单读不到时余额照样显示，
        // 只是多一行原因；只有会话失效（401）才算整次刷新失败。
        let month = Self.utcMonthRange(for: Date())
        var balance = LithosBalance(amount: amount, monthSpendCents: nil,
                                    monthStart: month.start, monthSpendNote: nil)
        // 组织还没开始计费（控制台显示「Nothing it uses is charged」）时不必问账单，本月就是 0。
        if (billing["billed"] as? Bool) ?? true {
            do {
                let spend = try await get("api/billing/spend", organizationID: organizationID,
                                          query: ["start": Self.spendDayFormatter.string(from: month.start),
                                                  "end": Self.spendDayFormatter.string(from: month.end)])
                balance.monthSpendCents = try Self.monthSpendCents(from: spend)
            } catch LithosError.signedOut {
                throw LithosError.signedOut
            } catch {
                balance.monthSpendNote = error.localizedDescription
            }
        } else {
            balance.monthSpendCents = 0
        }
        return balance
    }

    /// 账单里的每日消费按 UTC 日期分组，所以「本月」也按 UTC 自然月算：
    /// 从本月 1 日 00:00 UTC 到今天（含）的 UTC 日期。
    private static func utcMonthRange(for date: Date) -> (start: Date, end: Date) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let start = calendar.dateInterval(of: .month, for: date)?.start ?? date
        return (start, calendar.startOfDay(for: date))
    }

    /// `/api/billing/spend` 请求里的日期格式（UTC，`YYYY-MM-DD`）。
    private static let spendDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// 把 `/api/billing/spend` 返回的每日金额（`nanos`）加总成「分」。
    ///
    /// 接口按「天 + 模型 + Key」给出多行，一行一天里用到的一个模型；这里只关心总额，
    /// 把每一天、每个模型的 nanos 全部加起来。1 分 = 10,000,000 nanos。
    /// `days` 缺失时按「接口没按约定返回」处理，而不是悄悄给出 0。
    static func monthSpendCents(from payload: [String: Any]) throws -> Int {
        guard let rows = payload["days"] as? [[String: Any]] else {
            throw LithosError.invalidResponse
        }
        let total = rows.reduce(Int64(0)) { sum, row in
            sum + Self.nanos(row["nanos"])
        }
        guard total > 0 else { return 0 }
        return Int((total + 5_000_000) / 10_000_000)
    }

    private static func nanos(_ value: Any?) -> Int64 {
        if let number = value as? NSNumber { return number.int64Value }
        if let text = value as? String, let number = Int64(text) { return number }
        return 0
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
                                willPerformHTTPRedirection response: HTTPURLResponse,
                                newRequest request: URLRequest,
                                completionHandler: @escaping (URLRequest?) -> Void) {
        // 会话 Cookie 不跟随控制台响应跳往认证域或任何其它地址。
        completionHandler(nil)
    }
}

private enum LithosError: LocalizedError, Equatable {
    case signedOut
    case http(Int)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .signedOut:
            String(localized: "lithos.balance.signedOut", defaultValue: "Sign in to LithosAI.")
        case .http(let status):
            String(format: String(localized: "lithos.balance.httpError", defaultValue: "LithosAI returned HTTP %lld."), status)
        case .invalidResponse:
            String(localized: "lithos.balance.invalidResponse", defaultValue: "LithosAI returned unexpected account or balance data.")
        }
    }
}
