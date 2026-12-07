import CryptoKit
import Foundation

/// 阿里云「费用与成本」账户余额。
///
/// 接口是 `QueryAccountBalance`（BssOpenApi 2017-12-14）：没有业务参数，只要一组
/// AccessKey 就能查到账号的可用额度。查询本身不计费，也不会产生任何账单。
struct AliyunBalance: Equatable, Sendable {

    /// 可用额度：账号里现在能用的钱。
    var availableAmount: String
    /// 信控额度。
    var creditAmount: String
    /// 网商银行信用额度。
    var mybankCreditAmount: String
    /// 币种：`CNY` / `USD` / `JPY`。
    var currency: String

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

    /// 预览 / 离屏渲染用的示例数据。
    static let sample = AliyunBalance(availableAmount: "1234.56",
                                      creditAmount: "0.00",
                                      mybankCreditAmount: "0.00",
                                      currency: "CNY")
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
                          defaultValue: "This AccessKey can’t read the account balance. Give its RAM user the AliyunBSSReadOnlyAccess policy (bss:DescribeAcccount).")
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

/// 调用 `QueryAccountBalance` 的极简客户端。
///
/// 刻意不引官方 SDK：一个 GET 请求而已，SDK 会把签名、重试、错误码映射一并带进来。
/// 签名自己算（见 `AliyunRPCSignature`），反而更好排查——签名对不上时能直接看到差在哪。
struct AliyunBalanceClient {

    /// 费用与成本（BssOpenApi）的服务地址。
    static let endpoint = URL(string: "https://business.aliyuncs.com")!
    /// 接口名。
    static let action = "QueryAccountBalance"
    /// 接口版本。
    static let version = "2017-12-14"

    var session: URLSession = .shared
    var timeout: TimeInterval = 15
    /// 时间戳的来源，测试时可以把它固定住。
    var now: () -> Date = Date.init

    /// 查询余额。失败时抛出 `AliyunBalanceError`。
    func fetchBalance(accessKeyID: String, accessKeySecret: String) async throws -> AliyunBalance {
        let parameters = commonParameters(accessKeyID: accessKeyID)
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
        let payload = try? JSONDecoder().decode(QueryResponse.self, from: data)
        guard http.statusCode == 200 else {
            throw Self.error(from: payload, status: http.statusCode)
        }
        guard let balance = payload?.balance else { throw AliyunBalanceError.decoding }
        return balance
    }

    /// 公共请求参数。`SignatureNonce` 每次都要不同（防重放），这里用 UUID。
    private func commonParameters(accessKeyID: String) -> [String: String] {
        [
            "AccessKeyId": accessKeyID,
            "Action": Self.action,
            "Format": "JSON",
            "SignatureMethod": "HMAC-SHA1",
            "SignatureNonce": UUID().uuidString,
            "SignatureVersion": "1.0",
            "Timestamp": Self.timestampFormatter.string(from: now()),
            "Version": Self.version,
        ]
    }

    /// 把阿里云返回的错误码翻译成能直接显示的原因。
    private static func error(from payload: QueryResponse?, status: Int) -> AliyunBalanceError {
        let code = payload?.code ?? ""
        let message = payload?.message ?? ""

        // AccessKey 不存在、签名算错、用了失效的 STS 令牌——都属于「Key 本身有问题」。
        if code.contains("AccessKeyId") || code.contains("Signature")
            || code.contains("AuthenticationToken") || code.contains("SecurityToken") {
            return .invalidCredentials
        }
        // Key 是好的，但这个调用方没有权限查余额：RAM 用户没给 `bss:DescribeAcccount`，
        // 或者账号侧没开通这个接口。阿里云回的码是 `NotAuthorized` / `Forbidden.*`。
        if code.contains("NotAuthorized") || code.contains("Forbidden")
            || code.contains("NoPermission") || code.contains("AccessDenied") {
            return .forbidden
        }
        if !code.isEmpty {
            return .api(code: code, message: message)
        }
        return .http(status: status)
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
}
