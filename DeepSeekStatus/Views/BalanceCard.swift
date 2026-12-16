import SwiftUI

/// 余额卡片共用的排版。
///
/// 三张卡（DeepSeek / LithosAI / 阿里云）各写各的字号和间距，右对齐的边缘、名称到金额的距离
/// 很快就会走样，整张卡片看着就是散的；所以这里固定一套：
///
/// - 卡片标题行（`ProviderCard`）：服务商名称，右侧贴边放这一家的控件（API Key、登录 /
///   AccessKey）和开关；
/// - 金额（`BalanceMoneyBlock`）：左右两列——余额在左、本月消费在右；列标题、金额、补充说明
///   各有一档固定的字号，几家的数字因此落在同两条边线上；
/// - 金额下面是说明：赠送、统计起点、账单读不出来的原因。
///
/// 字色沿用全局的 `WhaleTheme.contentTint` / `WhaleTheme.labelTint`：名称和金额是黑色，
/// 标题、赠送、刷新时间、状态文案统一一档灰，操作是链接蓝。层级只靠字号和字重拉开。
enum BalanceCardStyle {
    /// 卡片标题「Account balance」。
    static let titleFont = Font.system(size: 11, weight: .semibold)
    /// 服务商名称（DeepSeek / LithosAI）。
    static let nameFont = Font.system(size: 11, weight: .semibold)
    /// 余额金额。
    static let amountFont = Font.system(size: 17, weight: .bold, design: .rounded)
    /// 本月消费的金额。比余额小一号：两个数字要能一眼分主次，但共用同一把尺。
    static let spendFont = Font.system(size: 15, weight: .bold, design: .rounded)
    /// 余额 / 本月消费的列标题。
    static let metricLabelFont = Font.system(size: 10.5)
    /// 金额下面的说明（赠送）。
    static let captionFont = Font.system(size: 10)
    /// 登录中、出错之类的状态文案。
    static let messageFont = Font.system(size: 10.5)
    /// 右边缘的操作（刷新、登录 / 退出、更换 Key）。
    static let actionFont = Font.system(size: 10.5, weight: .semibold)
    /// 刷新时间这类补充信息。
    static let metaFont = Font.system(size: 9.5)

    /// 卡片底色的圆角容器，两个区块和标题共用。
    static let cornerRadius: CGFloat = 8
    static let padding: CGFloat = 10
    /// 区块之间的距离。
    static let blockSpacing: CGFloat = 8
}

/// 一个服务商的余额区块：名称行（右侧放控件）+ 金额 / 状态。
struct BalanceProviderBlock<Accessory: View, Content: View>: View {
    /// 服务商名称，不翻译。
    var name: String
    /// 贴右边缘的控件。
    @ViewBuilder var accessory: () -> Accessory
    /// 名称行下面的内容。
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(verbatim: name)
                    .font(BalanceCardStyle.nameFont)
                    .foregroundStyle(WhaleTheme.contentTint)
                Spacer(minLength: 6)
                accessory()
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 一家服务商的「钱」：余额和本月消费并排，三张卡共用这一套排版。
///
/// 以前每张卡各写各的：余额一行、赠金一行、本月消费又单独一行，DeepSeek 的信息按钮还挂在
/// 最右边——三个数字各站一个位置，卡片之间、卡片内部的左右边缘都对不上。这里把它们收进
/// 同一副网格：
///
/// - 第一行是两个列标题「余额」「本月消费」，本月消费右边紧挨着信息按钮（只有 DeepSeek 有）；
/// - 第二行是金额：余额在左、大一号；本月消费在右、小一号。两边都贴住卡片内容边缘，
///   跨卡片看就是一左一右两条对齐的数字列；
/// - 金额下面才是赠金、统计起点、账单读不出来的原因这些补充说明。
///
/// 阿里云还有一项「优惠券」：它和余额、本月消费并列成三列，插在中间。它和余额同属账户里的
/// 钱，列标题和金额都左对齐，跟余额那一列一样；但它不并入余额，所以不能只当金额下面的
/// caption，也不能占掉本月消费那一列——三张卡最右的数字仍要贴同一条边。
///
/// 本月消费读不到时写「—」而不是整列消失：卡片高度、数字的位置都不会因为某一家账单失败
/// 跳一下，原因由 `notes` 写在下面。
struct BalanceMoneyBlock<Accessory: View>: View {
    /// 已格式化好的余额，例如 `¥83.22`。
    var amount: String
    /// 已格式化好的本月消费；`nil` 时写「—」。
    var spend: String?
    /// 本月消费的列标题，例如「本月消费」/“Spent in December”。
    var spendLabel: String
    /// 本月消费从哪来的（账单接口 / 倒算），鼠标停在这两个文本上时显示。`nil` 不加泡泡。
    var spendHelp: String? = nil
    /// 余额下面说明（赠送、信控额度）。
    var caption: String? = nil
    /// 本月消费下面的一行短说明（例如「自 … 起统计」）。贴右边缘，跟它说的是哪一列对上。
    var spendNote: String? = nil
    /// 再往下的说明：账单读不出来的原因这类会长成好几行的文字，整行左对齐。
    var note: String? = nil
    /// 插在余额与本月消费之间的额外一列（阿里云：可用优惠券）；`nil` 时保持原来的两列。
    var beside: Beside? = nil
    /// 列标题右端的按钮位（DeepSeek 的「本月消费」说明）。其余卡传 `EmptyView()`。
    @ViewBuilder var accessory: () -> Accessory

    /// 余额旁边的一列：列标题和金额。
    struct Beside {
        /// 列标题，例如「优惠券」。
        var label: String
        /// 已格式化好的金额；`nil` 时写「—」。
        var amount: String?
        /// 这一列的鼠标说明。
        var help: String? = nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let beside {
                // 三列时把列间距收紧：全宽的「Spent in December」也放得下，不会只剩省略号。
                HStack(alignment: .top, spacing: 4) {
                    VStack(alignment: .leading, spacing: 2) {
                        balanceLabel
                        balanceAmount
                    }

                    Spacer(minLength: 4)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: beside.label)
                            .font(BalanceCardStyle.metricLabelFont)
                            .foregroundStyle(WhaleTheme.labelTint)
                            .lineLimit(1)
                            .modifier(OptionalHelp(text: beside.help))

                        Text(verbatim: beside.amount ?? "—")
                            .font(BalanceCardStyle.spendFont)
                            .foregroundStyle(beside.amount == nil ? WhaleTheme.labelTint : WhaleTheme.contentTint)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .modifier(OptionalHelp(text: beside.help))
                    }

                    Spacer(minLength: 4)

                    VStack(alignment: .trailing, spacing: 2) {
                        spendTitle
                        spendAmount
                    }
                }
            } else {
                HStack(spacing: 4) {
                    balanceLabel
                    Spacer(minLength: 8)
                    spendTitle
                }

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    balanceAmount
                    Spacer(minLength: 8)
                    spendAmount
                }
            }

            if let caption {
                Text(verbatim: caption)
                    .font(BalanceCardStyle.captionFont)
                    .foregroundStyle(WhaleTheme.labelTint)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let spendNote {
                Text(verbatim: spendNote)
                    .font(BalanceCardStyle.metaFont)
                    .foregroundStyle(WhaleTheme.labelTint)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let note {
                Text(verbatim: note)
                    .font(BalanceCardStyle.metaFont)
                    .foregroundStyle(WhaleTheme.labelTint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var balanceLabel: some View {
        Text(String(localized: "balance.amount.label", defaultValue: "Balance"))
            .font(BalanceCardStyle.metricLabelFont)
            .foregroundStyle(WhaleTheme.labelTint)
    }

    private var balanceAmount: some View {
        Text(verbatim: amount)
            .font(BalanceCardStyle.amountFont)
            .foregroundStyle(WhaleTheme.contentTint)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }

    /// 本月消费的列标题和右边紧挨着的按钮位。
    private var spendTitle: some View {
        HStack(spacing: 4) {
            Text(verbatim: spendLabel)
                .font(BalanceCardStyle.metricLabelFont)
                .foregroundStyle(WhaleTheme.labelTint)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .modifier(OptionalHelp(text: spendHelp))

            accessory()
        }
    }

    private var spendAmount: some View {
        Text(verbatim: spend ?? "—")
            .font(BalanceCardStyle.spendFont)
            .foregroundStyle(spend == nil ? WhaleTheme.labelTint : WhaleTheme.contentTint)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .modifier(OptionalHelp(text: spendHelp))
    }
}

/// 区块之间的细线。卡片底色本身很浅，用 `Divider()` 会偏重，这里自己画一条更淡的。
struct BalanceCardSeparator: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.07))
            .frame(height: 1)
    }
}

/// 有说明才挂 `.help`，没有就原样返回。
///
/// `.help("")` 会留下一个空泡泡，比没有更糟；SwiftUI 的 `.help` 又没有 optional 的写法，
/// 所以在这里分一次支。
private struct OptionalHelp: ViewModifier {
    var text: String?

    func body(content: Content) -> some View {
        if let text {
            content.help(text)
        } else {
            content
        }
    }
}
