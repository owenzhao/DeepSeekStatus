import Foundation

/// DeepSeek 的「本月消费」账本：只用余额倒算。
///
/// 余额只说得出「还剩多少」，说不出「这个月花掉多少」。两者之间差着两样东西：
///
/// - **期初余额**：本月开始时还剩多少。取本月第一次读数；如果上个月最后一次读数就在
///   月初附近（`boundaryGrace` 以内），拿它当期初，跨月那几小时的消耗就不会漏掉。
/// - **期间的充值**：充值会让余额变多。不把它补回去，倒算出来的消费会被抵掉，甚至变成负数。
///
/// 所以：`消费 = 期初余额 + 已登记的充值 - 当前余额`，不小于 0。
/// 周期跟 DeepSeek 平台一致，是**北京时间自然月**。
///
/// 充值靠 `toppedUpBalance` 判断——消耗只会让它变小，只有真的充值才会让它变大。
/// 余额接口没法告诉我们充了多少、什么时候充的，所以检测到变大之后要请用户确认金额；
/// App 没开的时候充值也会被下一次读数发现（上一读数保存在磁盘上）。
///
/// 如果用户愿意去官网看一眼，还可以把官网的「本月消费」填进来校准（`calibration`）：
/// 官方数字包含到校准时刻为止的一切，之后继续用余额推算。
///
/// 金额一律存成「分」的整数：接口给的是 "110.00" 这样的字符串，换成整数做加减不会有
/// 浮点尾巴，写进 JSON 也不会因为 Double 往返而变形。
struct UsageLedger: Codable, Equatable {

    // MARK: - 数据类型

    /// 某个币种在某一时刻的余额读数。
    struct Reading: Codable, Equatable {
        var date: Date
        /// 总余额（分）。
        var total: Int
        /// 充值余额（分）。它变大才可能是充值——消耗只会让它变小。
        var toppedUp: Int
    }

    /// 一笔用户登记的充值。
    struct TopUp: Codable, Equatable, Identifiable {
        var id = UUID()
        var date: Date
        var currency: String
        /// 金额（分）。
        var amount: Int
    }

    /// 用官网的「本月消费」校准过的基线。
    ///
    /// 余额接口只给一个当前余额；官网的用量页却直接写着本月消费。用户把那个数填进来之后，
    /// 本月就从它开始算：官网数字包含到校准时刻为止的一切（消费、充值都在里面），
    /// 所以之后只再看余额和新增充值的变化。
    struct Calibration: Codable, Equatable {
        var date: Date
        /// 官网显示的本月消费（分）。
        var spent: Int
        /// 校准时刻的总余额（分）。
        var balance: Int
        /// 校准时刻已经登记的充值合计（分）。之后只把超出它的部分算进来。
        var credits: Int
    }

    /// 手输金额的问题。
    enum AmountError: Error, Equatable {
        case invalid
        case tooLarge
        /// 官网本月消费允许填 0。
        case invalidSpent

        var message: String {
            switch self {
            case .invalid:
                return String(localized: "usage.topUp.invalid",
                              defaultValue: "Enter an amount greater than zero.")
            case .tooLarge:
                return String(localized: "usage.topUp.tooLarge",
                              defaultValue: "That amount is too large.")
            case .invalidSpent:
                return String(localized: "usage.info.official.invalid",
                              defaultValue: "Enter the spend shown on the website (zero is allowed).")
            }
        }
    }

    // MARK: - 状态

    /// 上个月最后一次读数在月初前多久以内，才拿它当本月的期初余额。
    ///
    /// 余额五分钟才刷一次，跨月那一瞬间 App 可能没在跑。把月初前 24 小时内的最后一次读数
    /// 当作期初，跨月那几个小时的消耗就不会算丢。再早的读数已经不能代表「月初还剩多少」，
    /// 用它只会把这个月的消费算成一大坨。
    static let boundaryGrace: TimeInterval = 24 * 60 * 60

    /// 单笔充值的上限，防止手滑输入天文数字。
    private static let maxTopUp = Decimal(9_999_999)

    /// 统计中的北京时间自然月，取月初。
    private(set) var periodStart: Date
    /// 期初余额，按币种。
    private(set) var opening: [String: Reading]
    /// 最近一次余额读数，按币种；跨月之后它就是下个月的期初。
    private(set) var lastReading: [String: Reading]
    /// 本月登记的充值。
    private(set) var topUps: [TopUp]
    /// 检测到余额变多、用户还没表态的金额（分），按币种。
    private(set) var detected: [String: Int]
    /// 本月用官网数字校准过的基线，按币种。
    private(set) var calibration: [String: Calibration]

    /// 还没开始统计的状态。
    static let empty = UsageLedger(periodStart: .distantPast,
                                   opening: [:],
                                   lastReading: [:],
                                   topUps: [],
                                   detected: [:],
                                   calibration: [:])

    // MARK: - 记录读数

    /// 记下一次成功的余额查询。
    mutating func record(_ balance: DeepSeekBalance, at date: Date) {
        let monthStart = DeepSeekPricing.calendar.dateInterval(of: .month, for: date)?.start ?? date
        if monthStart != periodStart {
            startPeriod(at: monthStart, with: balance, readingAt: date)
        }

        for info in balance.balanceInfos {
            guard let total = Self.cents(info.totalBalance),
                  let toppedUp = Self.cents(info.toppedUpBalance) else { continue }

            // 充值余额变大 = 用户充值了。消耗只会让它变小，所以这个判断不会把花钱看成充值。
            if let previous = lastReading[info.currency], toppedUp > previous.toppedUp {
                detected[info.currency, default: 0] += toppedUp - previous.toppedUp
            }

            // 本月第一次见到这个币种（比如月中才加了 USD 余额）：从这一刻开始算。
            if opening[info.currency] == nil {
                opening[info.currency] = Reading(date: date, total: total, toppedUp: toppedUp)
            }

            lastReading[info.currency] = Reading(date: date, total: total, toppedUp: toppedUp)
        }
    }

    /// 跨月：把这个月的账清掉，用上个月的余额当新的期初。
    private mutating func startPeriod(at monthStart: Date,
                                      with balance: DeepSeekBalance,
                                      readingAt date: Date) {
        let earliest = monthStart.addingTimeInterval(-Self.boundaryGrace)
        var openings: [String: Reading] = [:]

        for info in balance.balanceInfos {
            guard let total = Self.cents(info.totalBalance),
                  let toppedUp = Self.cents(info.toppedUpBalance) else { continue }

            if let last = lastReading[info.currency], last.date >= earliest {
                openings[info.currency] = last
            } else {
                // 上个月的读数太旧（或者根本没有）：不知道月初还剩多少，只能从现在开始算。
                openings[info.currency] = Reading(date: date, total: total, toppedUp: toppedUp)
                // 旧读数不能用来判断充值，否则会把这一个月里所有余额增长都当成充值。
                lastReading[info.currency] = nil
            }
        }

        periodStart = monthStart
        opening = openings
        topUps.removeAll { $0.date < monthStart }
        // 上个月没表态的充值提示也一并作废：那笔充值已经反映在新月份的期初余额里，
        // 再记到新月份就重复加了。这个月的读数如果真的又变多，下面的循环会重新发现它。
        detected.removeAll()
        // 官网数字是「上个月消费」的，不能带到新月份。
        calibration.removeAll()
    }

    // MARK: - 查询

    /// 这个月的消费（分）。还没有任何读数时返回 nil。
    ///
    /// 校准过就优先用官网基数，否则用月初余额倒算。
    func spent(currency: String) -> Int? {
        guard let current = lastReading[currency] else { return nil }
        let credits = monthTopUps(currency).reduce(0) { $0 + $1.amount }

        if let calibration = calibration[currency] {
            // 官网数字已经包含校准之前的花费和充值，之后只看新增的充值、以及余额的后续变化。
            let sinceCalibration = max(0, credits - calibration.credits)
            return max(0, calibration.spent + sinceCalibration + calibration.balance - current.total)
        }

        guard let opening = opening[currency] else { return nil }
        return max(0, opening.total + credits - current.total)
    }

    /// 本月登记的充值（按币种）。
    func monthTopUps(_ currency: String) -> [TopUp] {
        topUps.filter { $0.currency == currency && $0.date >= periodStart }
    }

    /// 这个月登记的充值。
    func topUpList(currency: String) -> [TopUp] {
        monthTopUps(currency)
    }

    /// 期初余额是什么时候的读数。
    func openingDate(currency: String) -> Date? {
        opening[currency]?.date
    }

    /// 本月统计是不是从月中才开始：第一次装 App，或者上个月根本没打开过。
    /// 用官网数字校准过就不再提示——那个数字本来就覆盖整月。
    func startedLate(currency: String) -> Bool {
        guard calibration[currency] == nil, let date = opening[currency]?.date else { return false }
        return date > periodStart
    }

    /// 这个月是否用官网数字校准过，以及校准时刻。
    func calibrationDate(currency: String) -> Date? {
        calibration[currency]?.date
    }

    // MARK: - 修改

    /// 登记一笔充值。检测到的那笔就算结清了；只登记了一部分时，剩下的继续提示。
    mutating func addTopUp(currency: String, amount: Int, at date: Date) {
        topUps.append(TopUp(date: date, currency: currency, amount: amount))
        if let pending = detected[currency] {
            let remaining = pending - amount
            detected[currency] = remaining > 0 ? remaining : nil
        }
        // 用户可能在余额还没有刷新之前就登记了（充值完马上打开面板记一笔）。
        // 把充值余额的基线抬到「这笔已经算过」，下一次刷新就不会把同一个充值再提示一遍；
        // 刷新本身会用真实读数覆盖掉这个估算值，不会影响后面的检测。
        if var reading = lastReading[currency] {
            reading.toppedUp += amount
            lastReading[currency] = reading
        }
    }

    mutating func removeTopUp(id: UUID) {
        topUps.removeAll { $0.id == id }
    }

    /// 余额变多但不是充值（比如退款）：不再提示，这个月的消费也不把它算成充值。
    mutating func dismissDetected(currency: String) {
        detected[currency] = nil
    }

    /// 用官网的本月消费校准：官方数字比余额倒算准，之后继续按余额的变化往后推。
    mutating func calibrate(currency: String, spent: Int, at date: Date) {
        guard let current = lastReading[currency] else { return }
        let credits = monthTopUps(currency).reduce(0) { $0 + $1.amount }
        calibration[currency] = Calibration(date: date, spent: spent,
                                            balance: current.total, credits: credits)
        // 官网数字已经包含此刻之前的充值，检测到的增量不必再提示。
        detected[currency] = nil
    }

    // MARK: - 金额换算

    /// 预填补多少：检测到的充值余额增量只是实际充值额的下限，上一次读数之后用掉的量
    /// 会把它抵小（充 ¥100、两次查询之间用掉 ¥0.03，看到的就是 ¥99.97）。
    ///
    /// 日常充值都是整元，所以预填时把增量向上凑到整元；这只是给输入框的建议值，
    /// 用户点「添加」前还可以改成别的金额（官方也支持自定义金额）。
    static func suggestedTopUpAmount(forDetected detected: Int) -> Int {
        guard detected > 0 else { return 0 }
        return (detected + 99) / 100 * 100
    }

    /// 把接口里的金额字符串（"110.00"）换成「分」。
    static func cents(_ text: String) -> Int? {
        guard let value = Decimal(string: text, locale: Self.posixLocale) else { return nil }
        var scaled = value * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        return NSDecimalNumber(decimal: rounded).intValue
    }

    /// 把「分」写成两位小数，例如 1234 → "12.34"。
    static func amountText(cents: Int) -> String {
        let sign = cents < 0 ? "-" : ""
        let value = abs(cents)
        return String(format: "%@%lld.%02lld", sign, value / 100, value % 100)
    }

    /// 解析用户输入的充值金额，返回「分」。
    ///
    /// 允许带千分位和币种符号（"¥1,000.5"），但必须是正数，小数点后最多两位（多余的四舍五入）。
    static func parseAmount(_ text: String) throws -> Int {
        try parseCents(text, allowingZero: false)
    }

    /// 解析官网的「本月消费」。这个数可以是 0。
    static func parseSpentAmount(_ text: String) throws -> Int {
        try parseCents(text, allowingZero: true)
    }

    private static func parseCents(_ text: String, allowingZero: Bool) throws -> Int {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for junk in [",", "，", "¥", "￥", "$", " "] {
            cleaned = cleaned.replacingOccurrences(of: junk, with: "")
        }
        guard !cleaned.isEmpty,
              let value = Decimal(string: cleaned, locale: Self.posixLocale),
              allowingZero ? value >= 0 : value > 0 else {
            throw allowingZero ? AmountError.invalidSpent : .invalid
        }
        guard value <= maxTopUp else { throw AmountError.tooLarge }

        var scaled = value * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        let cents = NSDecimalNumber(decimal: rounded).intValue
        guard cents > 0 || (allowingZero && cents == 0) else {
            throw allowingZero ? AmountError.invalidSpent : .invalid
        }
        return cents
    }

    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    // MARK: - 持久化

    private static let defaultsKey = "deepSeekUsageLedger"

    static func load(from defaults: UserDefaults) -> UsageLedger? {
        guard let data = defaults.data(forKey: defaultsKey) else { return nil }
        return try? JSONDecoder().decode(UsageLedger.self, from: data)
    }

    func save(to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    // MARK: - 预览

    /// 预览 / 离屏渲染用：摆出一个已经统计了几天、消费 ¥12.34 的账本。
    static func preview(opening: Int = 12_234,
                        current: Int = 11_000,
                        detected: Int? = nil,
                        topUps: [TopUp] = [],
                        daysIntoMonth: Int = 0,
                        calibration: Calibration? = nil) -> UsageLedger {
        let now = Date()
        let calendar = DeepSeekPricing.calendar
        let monthStart = calendar.dateInterval(of: .month, for: now)?.start ?? now
        let openingDate = daysIntoMonth > 0
            ? calendar.date(byAdding: .day, value: daysIntoMonth, to: monthStart) ?? monthStart
            : monthStart
        // 充值与赠金的比例参考 `DeepSeekBalance.sample`：总额里 ¥10 是赠金。
        let granted = 1_000
        let currency = "CNY"
        return UsageLedger(
            periodStart: monthStart,
            opening: [currency: Reading(date: openingDate,
                                        total: opening,
                                        toppedUp: max(0, opening - granted))],
            lastReading: [currency: Reading(date: now,
                                            total: current,
                                            toppedUp: max(0, current - granted))],
            topUps: topUps,
            detected: detected.map { [currency: $0] } ?? [:],
            calibration: calibration.map { [currency: $0] } ?? [:]
        )
    }
}
