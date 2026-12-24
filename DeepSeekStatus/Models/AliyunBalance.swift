import CryptoKit
import Foundation

/// 阿里云「费用与成本」账户余额。
///
/// 接口是 `QueryAccountBalance`（BssOpenApi 2017-12-14）：没有业务参数，只要一组
/// AccessKey 就能查到账号的可用额度。查询本身不计费，也不会产生任何账单。
///
/// 本月消费来自同一组接口的 `QueryBillOverview`：账单总览按产品列出这个账期的应付金额
/// （已扣优惠券），把优惠券抵扣加回去才是这个月的消费。它是余额之外另一次只读查询，
/// 失败不影响余额。
struct AliyunBalance: Equatable, Sendable {

    /// 可用额度：账号里现在能用的钱。
    var availableAmount: String
    /// 信控额度。
    var creditAmount: String
    /// 网商银行信用额度。
    var mybankCreditAmount: String
    /// 币种：`CNY` / `USD` / `JPY`。
    var currency: String

    /// 本月消费：优惠券抵扣也计入，不是应付金额。账单接口没查到时为 nil。
    var monthSpend: MonthSpend? = nil
    /// 账单接口失败的原因；余额本身不受影响。
    var monthSpendNote: String? = nil
    /// 当前可用的优惠券，按币种汇总。没有券时为空。
    var coupons: [AliyunCouponSummary] = []
    /// 优惠券接口失败的原因；余额本身不受影响。
    var couponNote: String? = nil

    /// 某一账期的本月消费。
    struct MonthSpend: Equatable, Sendable {
        /// 账期所在月份的月初（北京时间）。
        var periodStart: Date
        /// 本月消费（分，含优惠券抵扣）。
        var cents: Int
    }

    /// 展示用的货币符号。官方目前只会返回人民币、美元、日元，前两个用不同的符号，
    /// 日元和人民币共用「¥」。
    var symbol: String {
        switch currency.uppercased() {
        case "USD": return "$"
        default: return "¥"
        }
    }

    /// 给金额加上币种符号，例如 `¥110.00`。
    func amount(_ value: String) -> String { symbol + value }

    /// 把「分」加上币种符号，例如 `¥12.34`。消费由账单金额换算成整数分，走这条路格式化。
    func amount(cents: Int) -> String { symbol + UsageLedger.amountText(cents: cents) }

    /// 把账单接口里的小数金额换成「分」。账单金额是两位小数，四舍五入到分。
    static func cents(_ value: Decimal) -> Int {
        var scaled = value * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        return Int(NSDecimalNumber(decimal: rounded).int64Value)
    }

    /// 预览 / 离屏渲染用的示例数据。
    static let sample = AliyunBalance(
        availableAmount: "1234.56",
        creditAmount: "0.00",
        mybankCreditAmount: "0.00",
        currency: "CNY",
        monthSpend: MonthSpend(periodStart: Date(), cents: 6_540),
        coupons: [AliyunCouponSummary(currency: "CNY",
                                      count: 1,
                                      remainingCents: 2_500,
                                      nearestExpiry: Date().addingTimeInterval(9 * 24 * 60 * 60))])
}

/// 当前可用优惠券的汇总，按币种分开。
///
/// 优惠券能抵扣账单，但不是账户余额：它有适用商品、订单类型和有效期这些限制，
/// 所以只在余额旁边单独显示，不并进 `availableAmount`。
struct AliyunCouponSummary: Equatable, Sendable {
    /// 币种，例如 `CNY`。
    var currency: String
    /// 可用券的张数。
    var count: Int
    /// 这些券的剩余金额合计，单位是「分」。
    var remainingCents: Int
    /// 最早到期的时刻；接口没给可解析的时间时为 nil。
    var nearestExpiry: Date?
}

/// 查询阿里云余额失败的原因。
enum AliyunBalanceError: LocalizedError, Equatable {
    /// AccessKey 无效、或者签名对不上（HTTP 400 / 403）。
    case invalidCredentials
    /// AccessKey 有效，但没有 `bss:DescribeAcccount` 权限。
    case forbidden
    /// 阿里云返回的其它错误（带错误码）。
    case api(code: String, message: String)
    /// 拿不到错误码时的 HTTP 错误。
    case http(status: Int)
    /// 网络层失败（断网、超时…）。
    case network(String)
    /// 返回的数据不是预期结构。
    case decoding

    /// 是否属于「AccessKey 本身有问题」。界面据此把「更换 AccessKey」放在更显眼的位置。
    var suggestsReplacingCredentials: Bool {
        if case .invalidCredentials = self { return true }
        return false
    }

    var errorDescription: String? {
        switch self {
        case .invalidCredentials:
            return String(localized: "aliyun.error.invalidCredentials",
                          defaultValue: "The AccessKey is invalid or the signature didn’t match.")
        case .forbidden:
            return String(localized: "aliyun.error.forbidden",
                          defaultValue: "This AccessKey can’t read the account’s billing data. Give its RAM user the AliyunBSSReadOnlyAccess policy.")
        case .api(let code, let message):
            guard !message.isEmpty else {
                return String(format: String(localized: "aliyun.error.api",
                                            defaultValue: "Alibaba Cloud returned an error (%@)."), code)
            }
            return String(format: String(localized: "aliyun.error.apiDetail",
                                        defaultValue: "Alibaba Cloud returned an error: %1$@ (%2$@)."),
                          message, code)
        case .http(let status):
            return String(format: String(localized: "aliyun.error.http",
                                        defaultValue: "Alibaba Cloud returned an error (HTTP %lld)."), status)
        case .network(let message):
            return String(format: String(localized: "aliyun.error.network",
                                        defaultValue: "Couldn’t reach Alibaba Cloud: %@"), message)
        case .decoding:
            return String(localized: "aliyun.error.decoding",
                          defaultValue: "Alibaba Cloud returned an unexpected response.")
        }
    }
}

/// 阿里云 RPC 接口的签名。
///
/// 官方机制（<https://help.aliyun.com/zh/document_detail/145075.html>）分三步：
///
/// 1. 所有参数（不含 `Signature` 本身）按名字排序，逐个 RFC3986 编码，拼成
///    `名字=值&名字=值…` 这样的规范化请求串；
/// 2. 待签名字符串 = `方法&%2F&` + **再编码一次**的规范化请求串；
/// 3. `Signature` = Base64(HMAC-SHA1(`AccessKeySecret` + `&`, 待签名字符串))。
///
/// 第 1 步和第 2 步编码两次是官方算法的原样：签名里出现的 `%3A` 在第 2 步会变成 `%253A`。
/// 这一点最容易写错，写错了不会报错，只会一直返回 `SignatureDoesNotMatch`。
enum AliyunRPCSignature {

    /// RFC3986 编码：只有 `A-Za-z0-9-_.~` 不编码，其余一律 `%XY`（大写十六进制）。
    ///
    /// 和 `application/x-www-form-urlencoded` 不同：空格编码成 `%20` 而不是 `+`。
    static func percentEncode(_ value: String) -> String {
        var encoded = ""
        encoded.reserveCapacity(value.utf8.count)
        for byte in value.utf8 {
            switch byte {
            case 0x41...0x5A, 0x61...0x7A, 0x30...0x39, 0x2D, 0x5F, 0x2E, 0x7E:
                encoded.append(Character(UnicodeScalar(byte)))
            default:
                encoded += String(format: "%%%02X", byte)
            }
        }
        return encoded
    }

    /// 规范化请求串：参数按名字排序，每个都编码成 `名字=值`，用 `&` 连起来。
    static func canonicalizedQueryString(_ parameters: [String: String]) -> String {
        parameters.keys.sorted()
            .map { "\(percentEncode($0))=\(percentEncode(parameters[$0] ?? ""))" }
            .joined(separator: "&")
    }

    /// 待签名字符串：`方法&%2F&` + 编码后的规范化请求串。
    static func stringToSign(method: String, query: String) -> String {
        "\(method)&%2F&\(percentEncode(query))"
    }

    /// 用 AccessKey Secret 算出签名值。
    static func signature(accessKeySecret: String, stringToSign: String) -> String {
        // 官方规定 HMAC 的 key 是 `AccessKeySecret` 后面加一个 `&`。
        // SHA1 在 CryptoKit 里属于 `Insecure`（已经被证明可碰撞），但阿里云的签名机制
        // 写死了用 SHA1，只能照办——这里不自己发明别的算法。
        let key = SymmetricKey(data: Data((accessKeySecret + "&").utf8))
        let code = HMAC<Insecure.SHA1>.authenticationCode(for: Data(stringToSign.utf8), using: key)
        return Data(code).base64EncodedString()
    }
}

/// 调用 BssOpenApi 的极简客户端：账户余额，以及本月账单的应付金额。
///
/// 刻意不引官方 SDK：两个 GET 请求而已，SDK 会把签名、重试、错误码映射一并带进来。
/// 签名自己算（见 `AliyunRPCSignature`），反而更好排查——签名对不上时能直接看到差在哪。
struct AliyunBalanceClient {

    /// 费用与成本（BssOpenApi）的服务地址。
    static let endpoint = URL(string: "https://business.aliyuncs.com")!
    /// 余额接口。
    static let balanceAction = "QueryAccountBalance"
    /// 账单总览接口：某个账期按产品汇总的应付金额。
    static let billAction = "QueryBillOverview"
    /// 可用优惠券接口。它属于新版 BssOpenApi（`2023-09-30`），签名算法和余额一致。
    static let couponAction = "DescribeCoupon"
    /// 接口版本。
    static let version = "2017-12-14"
    /// 优惠券接口的版本。
    static let couponVersion = "2023-09-30"
    /// 每页取 50 张券。账号最多同时持有 50 张有效券，但接口分页仍会按 `TotalCount` 继续取完。
    static let couponPageSize = 50

    var session: URLSession = .shared
    var timeout: TimeInterval = 15
    /// 时间戳的来源，测试时可以把它固定住。
    var now: () -> Date = Date.init

    /// 查询余额。失败时抛出 `AliyunBalanceError`。
    func fetchBalance(accessKeyID: String, accessKeySecret: String) async throws -> AliyunBalance {
        let data = try await call(action: Self.balanceAction, fields: [:],
                                  accessKeyID: accessKeyID, accessKeySecret: accessKeySecret)
        guard let payload = try? JSONDecoder().decode(QueryResponse.self, from: data),
              let balance = payload.balance else {
            throw AliyunBalanceError.decoding
        }
        return balance
    }

    /// 查询某个账期的本月消费（分）。
    ///
    /// `billingCycle` 的格式是 `YYYY-MM`。账单总览按产品给出 `PretaxAmount`（应付金额，
    /// 已经扣过优惠券）和 `DeductedByCoupons`（优惠券抵扣）。消费要把后者加回去，否则
    /// 用优惠券支付的部分就不会出现在「本月消费」里。
    func fetchMonthSpend(accessKeyID: String,
                         accessKeySecret: String,
                         billingCycle: String) async throws -> Int {
        let data = try await call(action: Self.billAction,
                                  fields: ["BillingCycle": billingCycle],
                                  accessKeyID: accessKeyID, accessKeySecret: accessKeySecret)
        guard let cents = Self.parseMonthSpend(data) else {
            throw AliyunBalanceError.decoding
        }
        return cents
    }

    /// 从 `QueryBillOverview` 的响应算本月消费（分）。
    ///
    /// 每个产品一行：`PretaxAmount` 是扣过优惠券的应付金额，加上 `DeductedByCoupons`
    /// 才是优惠券抵扣前的消费。没有 `DeductedByCoupons` 的行（例如没用券的产品）按 0。
    static func parseMonthSpend(_ data: Data) -> Int? {
        guard let payload = try? JSONDecoder().decode(BillResponse.self, from: data) else {
            return nil
        }
        let total = (payload.data?.items?.item ?? []).reduce(Decimal.zero) { sum, item in
            sum + item.pretaxAmount + item.deductedByCoupons
        }
        return max(0, AliyunBalance.cents(total))
    }

    /// 查询当前可用的优惠券，并按币种汇总剩余金额。
    ///
    /// 只查 `Status=AVAILABLE` 的券，按 `TotalCount` 把所有页取完。每张券取 `RemainAmount`
    /// （不是面值 `Amount`）：有门槛的满减券也只有在满足条件时才按这个余额抵扣，拿剩余
    /// 金额来展示才不会高估。过期或状态不是可用的券在这里再过滤一次，防止接口筛选松动。
    func fetchCoupons(accessKeyID: String,
                      accessKeySecret: String) async throws -> [AliyunCouponSummary] {
        var items: [CouponItem] = []
        var page = 1

        while true {
            let data = try await call(action: Self.couponAction,
                                      fields: ["CurrentPage": String(page),
                                               "PageSize": String(Self.couponPageSize),
                                               "Status": "AVAILABLE"],
                                      version: Self.couponVersion,
                                      accessKeyID: accessKeyID,
                                      accessKeySecret: accessKeySecret)
            guard let payload = Self.parseCouponPage(data) else {
                throw AliyunBalanceError.decoding
            }
            items.append(contentsOf: payload.items)
            guard !payload.items.isEmpty, items.count < (payload.totalCount ?? items.count) else { break }
            page += 1
        }

        return Self.summarizeCoupons(items, now: now())
    }

    /// 发一次签名好的 GET 请求，返回状态码 200 的响应体；其它状态码翻译成 `AliyunBalanceError`。
    private func call(action: String,
                      fields: [String: String],
                      version: String = AliyunBalanceClient.version,
                      accessKeyID: String,
                      accessKeySecret: String) async throws -> Data {
        var parameters = commonParameters(action: action, accessKeyID: accessKeyID, version: version)
        parameters.merge(fields) { _, new in new }
        let query = AliyunRPCSignature.canonicalizedQueryString(parameters)
        let stringToSign = AliyunRPCSignature.stringToSign(method: "GET", query: query)
        let signature = AliyunRPCSignature.signature(accessKeySecret: accessKeySecret,
                                                      stringToSign: stringToSign)

        var components = URLComponents(url: Self.endpoint, resolvingAgainstBaseURL: false)!
        // 规范化请求串已经是 RFC3986 编码过的，直接当「已编码的 query」用；
        // 签名是 Base64，里面可能有 `+` `/` `=`，同样要按 RFC3986 编码后再拼上去。
        components.percentEncodedQuery = query + "&Signature=" + AliyunRPCSignature.percentEncode(signature)

        var request = URLRequest(url: components.url!)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw AliyunBalanceError.network(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else { throw AliyunBalanceError.decoding }
        guard http.statusCode == 200 else {
            throw Self.error(from: data, status: http.statusCode)
        }
        return data
    }

    /// 公共请求参数。`SignatureNonce` 每次都要不同（防重放），这里用 UUID。
    private func commonParameters(action: String,
                                  accessKeyID: String,
                                  version: String) -> [String: String] {
        [
            "AccessKeyId": accessKeyID,
            "Action": action,
            "Format": "JSON",
            "SignatureMethod": "HMAC-SHA1",
            "SignatureNonce": UUID().uuidString,
            "SignatureVersion": "1.0",
            "Timestamp": Self.timestampFormatter.string(from: now()),
            "Version": version,
        ]
    }

    /// 把阿里云返回的错误码翻译成能直接显示的原因。
    private static func error(from data: Data, status: Int) -> AliyunBalanceError {
        let payload = try? JSONDecoder().decode(QueryResponse.self, from: data)
        let code = payload?.code ?? ""
        let message = payload?.message ?? ""

        // AccessKey 不存在、签名算错、用了失效的 STS 令牌——都属于「Key 本身有问题」。
        if code.contains("AccessKeyId") || code.contains("Signature")
            || code.contains("AuthenticationToken") || code.contains("SecurityToken") {
            return .invalidCredentials
        }
        // Key 是好的，但这个调用方没有权限读费用数据：RAM 用户没给 `bss:Describe*` /
        // `bssapi:Query*`（托管策略 `AliyunBSSReadOnlyAccess` 两者都含），或者账号侧没开通
        // 这个接口。阿里云回的码是 `NotAuthorized` / `Forbidden.*`。
        if code.contains("NotAuthorized") || code.contains("Forbidden")
            || code.contains("NoPermission") || code.contains("AccessDenied") {
            return .forbidden
        }
        if !code.isEmpty {
            return .api(code: code, message: message)
        }
        return .http(status: status)
    }

    /// 一页 `DescribeCoupon` 里的优惠券。
    ///
    /// 只留汇总需要的四个字段：状态、剩余金额、币种和到期时间。`RemainAmount` 是字符串
    /// （例如 `"25.000000"`）；`EndTime` 是 ISO 8601 的 UTC 时间，可能是
    /// `"2021-03-06T15:12Z"` 这种不带秒的写法。
    struct CouponItem: Decodable, Equatable {
        var status: String?
        var remainAmount: String?
        var currency: String?
        var endTime: String?

        private enum CodingKeys: String, CodingKey {
            case status = "Status"
            case remainAmount = "RemainAmount"
            case currency = "Currency"
            case endTime = "EndTime"
        }
    }

    struct CouponPage {
        var items: [CouponItem]
        var totalCount: Int?
    }

    /// 解码一页优惠券响应；结构不对就返回 nil，由调用方翻译成 `decoding`。
    static func parseCouponPage(_ data: Data) -> CouponPage? {
        guard let payload = try? JSONDecoder().decode(CouponResponse.self, from: data) else {
            return nil
        }
        return CouponPage(items: payload.data ?? [], totalCount: payload.totalCount)
    }

    /// 把一页券按币种汇总：只算可用、未过期且剩余金额大于 0 的券。
    ///
    /// 只展示 `RemainAmount` 的总和：`Amount` 是面值，不代表现在还能抵多少。
    /// 接口的 `Status` 参数区分大小写，但返回的 `Status` 大小写可能和文档示例不一致，
    /// 所以这里不区分大小写比较。
    static func summarizeCoupons(_ items: [CouponItem], now: Date) -> [AliyunCouponSummary] {
        var buckets: [String: AliyunCouponSummary] = [:]

        for item in items {
            if let status = item.status?.trimmingCharacters(in: .whitespacesAndNewlines),
               !status.isEmpty,
               status.caseInsensitiveCompare("AVAILABLE") != .orderedSame {
                continue
            }
            let expiry = parseCouponDate(item.endTime)
            if let expiry, expiry <= now { continue }
            guard let amount = item.remainAmount,
                  let cents = UsageLedger.cents(amount), cents > 0 else { continue }

            let rawCurrency = item.currency?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let currency = rawCurrency.isEmpty ? "CNY" : rawCurrency.uppercased()
            var bucket = buckets[currency] ?? AliyunCouponSummary(currency: currency,
                                                                  count: 0,
                                                                  remainingCents: 0,
                                                                  nearestExpiry: nil)
            bucket.count += 1
            bucket.remainingCents += cents
            if let expiry {
                bucket.nearestExpiry = bucket.nearestExpiry.map { min($0, expiry) } ?? expiry
            }
            buckets[currency] = bucket
        }

        return buckets.keys.sorted().compactMap { buckets[$0] }
    }

    /// 解析 `DescribeCoupon` 的 `EndTime`。
    ///
    /// 文档示例省略了秒（`2021-03-06T15:12Z`），`ISO8601DateFormatter` 默认只认带秒的写法，
    /// 所以再补一个 `HH:mm` 的格式兜底。返回的时间只用于展示「最近到期」，不影响金额。
    static func parseCouponDate(_ text: String?) -> Date? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: text) { return date }
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: text) { return date }

        let fallback = DateFormatter()
        fallback.locale = Locale(identifier: "en_US_POSIX")
        fallback.timeZone = TimeZone(identifier: "UTC")
        fallback.dateFormat = "yyyy-MM-dd'T'HH:mmXXXXX"
        return fallback.date(from: text)
    }

    /// 时间戳：UTC 的 ISO8601（`2016-02-23T12:46:24Z`）。
    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        return formatter
    }()

    /// 接口的返回结构。
    ///
    /// `Code` 在文档里是字符串（`"200"`），但别的接口也会回数字，所以两种都认；
    /// `Data` 里的字段同理，缺一个就按 `0.00` 处理。
    private struct QueryResponse: Decodable {
        var code: String
        var message: String
        var balance: AliyunBalance?

        private enum CodingKeys: String, CodingKey {
            case code = "Code"
            case message = "Message"
            case balance = "Data"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let text = try? container.decode(String.self, forKey: .code) {
                code = text
            } else if let number = try? container.decode(Int.self, forKey: .code) {
                code = String(number)
            } else {
                code = ""
            }
            message = (try? container.decode(String.self, forKey: .message)) ?? ""
            let payload = try? container.decode(Payload.self, forKey: .balance)
            balance = payload.map {
                AliyunBalance(availableAmount: $0.availableAmount ?? "0.00",
                              creditAmount: $0.creditAmount ?? "0.00",
                              mybankCreditAmount: $0.mybankCreditAmount ?? "0.00",
                              currency: $0.currency ?? "CNY")
            }
        }

        private struct Payload: Decodable {
            var availableAmount: String?
            var creditAmount: String?
            var mybankCreditAmount: String?
            var currency: String?

            private enum CodingKeys: String, CodingKey {
                case availableAmount = "AvailableAmount"
                case creditAmount = "CreditAmount"
                case mybankCreditAmount = "MybankCreditAmount"
                case currency = "Currency"
            }
        }
    }

    /// `DescribeCoupon` 的返回结构：分页字段和券列表。
    private struct CouponResponse: Decodable {
        var data: [CouponItem]?
        var totalCount: Int?

        private enum CodingKeys: String, CodingKey {
            case data = "Data"
            case totalCount = "TotalCount"
        }
    }

    /// 账单总览（`QueryBillOverview`）的返回结构。
    ///
    /// 每行取 `PretaxAmount`（已扣优惠券的应付金额）和 `DeductedByCoupons`（优惠券抵扣），
    /// 两者相加才是本月消费。金额在文档里是数字，也兼容字符串，因为别的 BssOpenApi
    /// 接口对同类字段有时给字符串。
    private struct BillResponse: Decodable {
        var data: Payload?

        private enum CodingKeys: String, CodingKey {
            case data = "Data"
        }

        struct Payload: Decodable {
            var items: Items?

            private enum CodingKeys: String, CodingKey {
                case items = "Items"
            }
        }

        struct Items: Decodable {
            var item: [Item]?

            private enum CodingKeys: String, CodingKey {
                case item = "Item"
            }
        }

        struct Item: Decodable {
            var pretaxAmount: Decimal
            /// 优惠券抵扣。`PretaxAmount` 已经减去这笔钱，算消费时要加回来。
            var deductedByCoupons: Decimal

            private enum CodingKeys: String, CodingKey {
                case pretaxAmount = "PretaxAmount"
                case deductedByCoupons = "DeductedByCoupons"
            }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                guard let pretaxAmount = Self.decimal(in: container, forKey: .pretaxAmount) else {
                    throw DecodingError.dataCorruptedError(forKey: .pretaxAmount,
                                                           in: container,
                                                           debugDescription: "Missing PretaxAmount")
                }
                self.pretaxAmount = pretaxAmount
                deductedByCoupons = Self.decimal(in: container, forKey: .deductedByCoupons) ?? 0
            }

            /// 把 JSON 数字或字符串金额解成 Decimal；缺失或无法解析时返回 nil。
            private static func decimal(in container: KeyedDecodingContainer<CodingKeys>,
                                        forKey key: CodingKeys) -> Decimal? {
                if let value = try? container.decode(Decimal.self, forKey: key) {
                    return value
                }
                if let text = try? container.decode(String.self, forKey: key),
                   let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) {
                    return value
                }
                return nil
            }
        }
    }
}
