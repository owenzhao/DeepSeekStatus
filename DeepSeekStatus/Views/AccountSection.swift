import SwiftUI

/// 弹窗里的「账户」区：按服务商切成几张卡，每张卡里放这一家自己的**全部**信息。
///
/// 几家的规则本来就不一样——DeepSeek 用 API Key、按时段计费；LithosAI 要网页登录、
/// 一天一个价；阿里云要一组 AccessKey、只报一个余额——混在一张卡里就会互相干扰。
/// 所以这里一家一张卡：
///
/// - DeepSeek 卡：时段（Peak / Off-peak）、倍数、费率条、距下次切换的倒计时，接着是余额和
///   倒算的本月消费；
/// - LithosAI 卡：开关、余额、账单给的本月消费、三档报价；
/// - 阿里云卡：开关、AccessKey、账户余额和本月账单。
///
/// 余额和本月消费统一走 `BalanceMoneyBlock`：左右两列、同一套字号和边缘。三家卡片的
/// 标题行右端也统一摆这一家的操作（API Key / 登录 / AccessKey）和开关，金额那一行只放数字。
/// 最后一行是本月消费合计——人民币和美元分别相加，不做汇率换算。
///
/// 时段和倍数以前散在面板顶部，和余额隔着半屏，现在都归到 DeepSeek 卡里；动画（水族箱）
/// 仍在最上面，几家共用。
///
/// 卡片标题行只留「账户」和共享的刷新时间；三张卡一直都在，开关管的是「要不要去查」，
/// 关掉之后卡片安静下来，入口不会跟开关一起消失。
struct AccountSection: View {

    @ObservedObject var store: BalanceStore
    @ObservedObject var lithos: LithosBalanceStore
    @ObservedObject var aliyun: AliyunBalanceStore

    /// 当前时段的完整快照：时段、倍数、费率、切换倒计时都从这里取。
    let snapshot: PricingSnapshot
    /// 当前时段。
    let period: PricePeriod

    /// 离屏快照用：指定哪个 LithosAI 模型要冒悬停泡泡，界面上永远是 `nil`。
    var hoveredRate: String?

    /// 判断账期月份和本地月份是否错开时用的时区；离屏快照可以指定一个固定时区。
    var localTimeZone: TimeZone = .autoupdatingCurrent

    /// 刷新时间的格式化：跟随界面语言，用本地时区（这是用户自己的操作时刻）。
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = PricingFormatter.displayLocale
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        cards
            .overlay {
                if lithos.isShowingMonthInfo, let divergence = lithosMonthDivergence {
                    lithosMonthOverlay(divergence)
                } else if store.isShowingUsageInfo, let info = usageInfoBalanceInfo {
                    usageInfoOverlay(info)
                }
            }
            .onChange(of: lithosMonthDivergence) { _, newValue in
                // 过了错位时段（或在错位时段里卡片还没换成 UTC 当月账单）就不再留着弹层。
                if newValue == nil { lithos.closeMonthInfo() }
            }
    }

    /// 本月消费弹层对应的余额条目；余额还没拉到 / 已经失败时返回 nil（不画弹层）。
    private var usageInfoBalanceInfo: DeepSeekBalance.BalanceInfo? {
        guard let currency = store.usageInfoCurrency,
              case .loaded(let balance) = store.state else { return nil }
        return balance.balanceInfos.first { $0.currency == currency }
    }

    /// LithosAI 卡片此刻显示的账期月份与用户本地月份不同时返回差异信息。
    /// 卡片开着、余额已加载时才可能标：标记只跟着实际显示的账单出现。
    private var lithosMonthDivergence: LithosMonthDivergence? {
        // 只有真的显示了本月消费的数字才标；读不到（—）时不标，也不留说明弹层。
        guard lithos.enabled, case .loaded(let balance) = lithos.state,
              balance.monthSpendCents != nil else { return nil }
        return balance.monthDivergence(at: snapshot.now, timeZone: localTimeZone)
    }

    private var cards: some View {
        VStack(alignment: .leading, spacing: BalanceCardStyle.blockSpacing) {
            header

            ProviderCard(name: "DeepSeek") {
                keyAccessory
            } content: {
                deepSeekStatus
                Divider().overlay(Color.primary.opacity(0.07))
                deepSeekDetail
            } rates: {
                EmptyView()
            }

            ProviderCard(name: "LithosAI") {
                lithosTitleAccessory
            } content: {
                lithosDetail
            } rates: {
                if lithos.enabled && lithos.hasSession {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(String(localized: "rates.rateLabel", defaultValue: "Rate"))
                            .font(BalanceCardStyle.metaFont)
                            .foregroundStyle(WhaleTheme.labelTint)
                        Text(String(localized: "rates.limitedTime.badge", defaultValue: "Limited time"))
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(WhaleTheme.peakAccent)
                            .fixedSize()
                            .padding(.horizontal, 3)
                            .padding(.vertical, 0.5)
                            .background(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(WhaleTheme.peakAccent.opacity(0.14))
                            )
                        Spacer(minLength: 0)
                    }
                    ProviderRateRows(
                        period: period,
                        sheet: .lithos,
                        showsScaleNote: true,
                        notice: String(localized: "rates.limitedTime.note",
                                       defaultValue: "LithosAI’s prices are a limited-time offer and may change."),
                        previewHoveredModel: hoveredRate
                    )
                }
            }

            if showsAliyun {
                ProviderCard(name: "Aliyun Cloud") {
                    aliyunTitleAccessory
                } content: {
                    aliyunDetail
                } rates: {
                    EmptyView()
                }
            }

            if spendSummary.isWorthShowing {
                spendTotalRow
            }
        }
    }

    // MARK: - 标题行（账户 / 刷新时间 / 刷新）

    /// 标题行只放两件事：这块叫什么，以及这份数据是什么时候拉的。
    private var header: some View {
        HStack(spacing: 8) {
            Text(String(localized: "balance.title", defaultValue: "Account balance"))
                .font(BalanceCardStyle.titleFont)
                .foregroundStyle(WhaleTheme.labelTint)

            Spacer(minLength: 8)

            if store.isEditingKey {
                // 编辑中不摆刷新入口，避免和编辑器里的「保存 / 取消」混在一起。
                EmptyView()
            } else if store.hasKey || lithos.enabled || aliyunIsQuerying {
                if let lastRefreshed = commonRefreshTime {
                    Text(refreshedLabel(lastRefreshed))
                        .font(BalanceCardStyle.metaFont)
                        .foregroundStyle(WhaleTheme.labelTint)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                refreshButton
            }
        }
    }

    /// 阿里云现在会不会去查余额：开关开着、而且已经存了 AccessKey。
    private var aliyunIsQuerying: Bool { aliyun.enabled && aliyun.hasCredentials }

    private var refreshButton: some View {
        Button {
            store.refresh()
            if lithos.enabled { lithos.refresh() }
            if aliyunIsQuerying { aliyun.refresh() }
        } label: {
            HStack(spacing: 3) {
                if store.isRefreshing {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.55)
                        .frame(width: 9, height: 9)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 9.5, weight: .semibold))
                }
                Text(String(localized: "balance.refresh", defaultValue: "Refresh"))
            }
        }
        .buttonStyle(.link)
        .font(BalanceCardStyle.actionFont)
        .disabled(store.isRefreshing
                  || (lithos.enabled && lithos.isRefreshing)
                  || (aliyunIsQuerying && aliyun.isRefreshing))
    }

    /// 几家共用的刷新时间：谁最近刷新过，就显示谁的时间。
    ///
    /// 只要有一家开着的还没刷新成功，这一栏就空着——显示一个不完整的时间比不显示更糟。
    private var commonRefreshTime: Date? {
        var times: [Date] = []
        if store.hasKey {
            guard let deepSeekTime = store.lastRefreshed else { return nil }
            times.append(deepSeekTime)
        }
        if lithos.enabled {
            guard let lithosTime = lithos.lastRefreshed else { return nil }
            times.append(lithosTime)
        }
        // 阿里云没填 AccessKey：没有东西可刷，不参与计算。
        if aliyunIsQuerying {
            guard let aliyunTime = aliyun.lastRefreshed else { return nil }
            times.append(aliyunTime)
        }
        return times.min()
    }

    // MARK: - DeepSeek 卡

    /// DeepSeek 自己的计费状态：现在是什么时段、几倍价、多久之后切换。
    /// 这几行以前在面板顶部，和余额隔得很远；现在它们就是 DeepSeek 卡的第一段。
    private var deepSeekStatus: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(period.title)
                    .font(.system(size: 15, weight: .bold))
                Spacer(minLength: 6)
                Text(verbatim: "×\(String(format: "%.1f", period.priceMultiplier))")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(WhaleTheme.accent(for: period))
            }

            Text(statusDetail)
                .font(.system(size: 10.5))
                .foregroundStyle(WhaleTheme.labelTint)
                .fixedSize(horizontal: false, vertical: true)

            // 费率条：长度就是当前倍数，和上面那个「×0.5」是同一条尺。
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.16))
                    Capsule()
                        .fill(LinearGradient(colors: [WhaleTheme.accent(for: period).opacity(0.75),
                                                      WhaleTheme.accent(for: period)],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(6, geometry.size.width * period.priceMultiplier))
                }
            }
            .frame(height: 5)

            HStack(spacing: 5) {
                Image(systemName: "clock")
                    .font(.system(size: 9.5))
                    .foregroundStyle(WhaleTheme.labelTint)
                Text(String(format: String(localized: "popover.countdown.detail",
                                          defaultValue: "Switches to %2$@ %1$@"),
                            PricingFormatter.transitionDescription(snapshot.nextTransition, relativeTo: snapshot.now),
                            snapshot.nextPeriod.title))
                    .font(.system(size: 9.5))
                    .foregroundStyle(WhaleTheme.labelTint)
                    .lineLimit(2)
                Spacer(minLength: 4)
                Text(PricingFormatter.duration(snapshot.secondsUntilTransition))
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(WhaleTheme.contentTint)
            }
        }
    }

    /// 当天为什么是这个价：节假日 / 周末 / 普通工作日各有说法。
    private var statusDetail: String {
        switch snapshot.dayInfo.kind {
        case .publicHoliday, .alternateWorkdayWeekend:
            snapshot.dayInfo.localizedDetail
        case .weekend, .regularWeekday:
            period.summary
        }
    }

    /// 和 LithosAI 的开关处在同一条视觉边线上：名称行右端就是这个服务商的控件。
    /// 刷新失败时不再放这里，因为失败文案下面已经有明文的「更换 API Key」。
    @ViewBuilder
    private var keyAccessory: some View {
        if store.isEditingKey {
            EmptyView()
        } else if !store.hasKey {
            keyLink(String(localized: "balance.enterKey", defaultValue: "Enter API Key"))
        } else if case .failed = store.state {
            EmptyView()
        } else {
            keyLink(String(localized: "balance.key.manage", defaultValue: "API Key"))
        }
    }

    private func keyLink(_ title: String) -> some View {
        Button { store.beginEditingKey() } label: {
            HStack(spacing: 3) {
                Image(systemName: "key")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(title)
            }
        }
        .buttonStyle(.link)
        .font(BalanceCardStyle.actionFont)
        .help(String(localized: "balance.key.changeHelp",
                     defaultValue: "Change the saved API key"))
    }

    @ViewBuilder
    private var deepSeekDetail: some View {
        if store.isEditingKey {
            keyEditor
        } else {
            switch store.state {
            case .noKey:
                Text(String(localized: "balance.noKey.hint",
                            defaultValue: "Add an API key to see your balance here."))
                    .font(BalanceCardStyle.messageFont)
                    .foregroundStyle(WhaleTheme.labelTint)
                    .fixedSize(horizontal: false, vertical: true)

            case .loading:
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.55)
                        .frame(width: 10, height: 10)
                    Text(String(localized: "balance.loading", defaultValue: "Refreshing…"))
                        .font(BalanceCardStyle.messageFont)
                        .foregroundStyle(WhaleTheme.labelTint)
                }

            case .loaded(let balance):
                balanceRows(balance)

            case .failed(let error):
                failureRows(error)
            }
        }
    }

    // MARK: - LithosAI 卡片

    /// 卡片标题行右端：登录 / 退出登录，再往右是开关。
    ///
    /// 以前「退出登录」贴在余额那一行的右端，和 DeepSeek 的 API Key、阿里云的 Access Key
    /// 各站一行。三家的操作现在都收进标题行：金额那一行只留给数字。
    private var lithosTitleAccessory: some View {
        HStack(spacing: 10) {
            if lithos.enabled && showsLithosSessionLink {
                lithosSessionLink
            }
            lithosToggle
        }
    }

    /// 有没有登录 / 退出登录可以摆：退出登录时开关不动，所以只在状态稳定的时候显示。
    private var showsLithosSessionLink: Bool {
        if lithos.hasSession { return !lithos.isSigningOut }
        return !lithos.isRefreshing && !lithos.isSigningOut
    }

    private var lithosSessionLink: some View {
        Button(lithos.hasSession
               ? String(localized: "lithos.balance.signOut", defaultValue: "Sign out")
               : String(localized: "lithos.balance.signIn", defaultValue: "Sign in")) {
            if lithos.hasSession {
                lithos.signOut()
            } else {
                lithos.signIn()
            }
        }
        .buttonStyle(.link)
        .font(BalanceCardStyle.actionFont)
    }

    /// 开关：关掉只是不去查余额，登录状态（WebKit 的 Cookie）仍然留着。
    ///
    /// 卡片本身一直都在——以前「关掉就把整张卡收起来」，结果开关也跟着一起没了，
    /// 用户再想打开就只能重装 App。开关关着的时候，卡片只留一行说明。
    private var lithosToggle: some View {
        Toggle(isOn: Binding(get: { lithos.enabled }, set: { lithos.setEnabled($0) })) {
            // 名称已经在卡片标题里了，开关自己不带文案。
            Text(verbatim: "LithosAI")
        }
        .labelsHidden()
        .toggleStyle(.switch)
        .controlSize(.mini)
        .accessibilityLabel(Text(verbatim: "LithosAI"))
    }

    @ViewBuilder
    private var lithosDetail: some View {
        if !lithos.enabled {
            Text(String(localized: "lithos.balance.disabled",
                        defaultValue: "Turn the switch on to check your balance."))
                .font(BalanceCardStyle.messageFont)
                .foregroundStyle(WhaleTheme.labelTint)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            switch lithos.state {
            case .signedOut:
                Text(lithos.isSigningOut
                     ? String(localized: "lithos.balance.signingOut", defaultValue: "Signing out…")
                     : String(localized: "lithos.balance.signInHint", defaultValue: "Sign in to see your balance."))
                    .font(BalanceCardStyle.messageFont)
                    .foregroundStyle(WhaleTheme.labelTint)

            case .loading:
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.55)
                        .frame(width: 10, height: 10)
                    Text(String(localized: "lithos.balance.loading", defaultValue: "Checking balance…"))
                        .font(BalanceCardStyle.messageFont)
                        .foregroundStyle(WhaleTheme.labelTint)
                }

            case .loaded(let balance):
                BalanceMoneyBlock(amount: balance.amount,
                                  spend: balance.monthSpendText,
                                  spendLabel: spendLabel(month: balance.monthStart),
                                  spendHelp: String(localized: "lithos.balance.spendHelp",
                                                    defaultValue: "Billed spend this month, grouped by the UTC day each request was served. Recent calls appear once they are billed."),
                                  note: lithosSpendNote(balance)) {
                    if lithosMonthDivergence != nil {
                        lithosMonthBadge
                    }
                }

            case .failed(let message):
                Text(message)
                    .font(BalanceCardStyle.messageFont)
                    .foregroundStyle(WhaleTheme.labelTint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// 账单接口没读出来：余额照常显示，只把本月消费为什么是「—」写清楚。
    private func lithosSpendNote(_ balance: LithosBalance) -> String? {
        guard balance.monthSpendCents == nil, let note = balance.monthSpendNote else { return nil }
        return String(format: String(localized: "lithos.balance.spendUnavailable",
                                     defaultValue: "Couldn’t read this month’s spend: %@"),
                      note)
    }

    /// 账单月份和本地月份对不上时，「本月消费」旁边的 UTC 标记；点击展开说明。
    private var lithosMonthBadge: some View {
        Button { lithos.showMonthInfo() } label: {
            Text(String(localized: "lithos.balance.monthBadge", defaultValue: "UTC"))
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(WhaleTheme.brandBlue)
                .fixedSize()
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(WhaleTheme.brandBlue.opacity(0.14))
                )
                // 和 DeepSeek 的信息按钮一样给一个稳定的命中区：文字本身太小，不好点。
                .frame(minWidth: 26, minHeight: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(String(localized: "lithos.balance.monthBadge.help",
                     defaultValue: "Billed by UTC month. Click to see why it differs from your local month."))
        .accessibilityLabel(Text(String(localized: "lithos.balance.monthBadge.help",
                                        defaultValue: "Billed by UTC month. Click to see why it differs from your local month.")))
    }

    /// 说明弹层：为什么卡片的月份和本地月份不同、到什么时候对齐。
    private func lithosMonthOverlay(_ divergence: LithosMonthDivergence) -> some View {
        ZStack {
            Color.black.opacity(0.10)
                .contentShape(Rectangle())
                .onTapGesture { lithos.closeMonthInfo() }

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text(String(localized: "lithos.balance.monthInfo.title",
                                defaultValue: "Why is the month different?"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(WhaleTheme.contentTint)
                    Spacer(minLength: 0)
                    Button { lithos.closeMonthInfo() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(WhaleTheme.labelTint)
                            .frame(width: 14, height: 14)
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "usage.info.close", defaultValue: "Close"))
                    .accessibilityLabel(Text(String(localized: "usage.info.close", defaultValue: "Close")))
                }

                Text(lithosMonthExplanation(divergence))
                    .font(.system(size: 10))
                    .foregroundStyle(WhaleTheme.labelTint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.03))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.20))
            )
            .padding(.horizontal, 8)
        }
    }

    /// 说明正文：UTC 是几月、用户本地是几月、为什么这个数字算 UTC 月、几时对齐。
    private func lithosMonthExplanation(_ divergence: LithosMonthDivergence) -> String {
        let utc = TimeZone(secondsFromGMT: 0) ?? .gmt
        let utcMonth = PricingFormatter.month(divergence.utcMonthStart, in: utc)
        let localMonth = PricingFormatter.month(divergence.localMonthStart, in: divergence.timeZone)
        let zone = divergence.timeZone.abbreviation(for: snapshot.now)
            ?? divergence.timeZone.identifier
        let rejoin = PricingFormatter.monthDayTime(divergence.endsAt, in: divergence.timeZone)
        return String(format: String(localized: "lithos.balance.monthInfo.body",
                                     defaultValue: "LithosAI groups billed spend by the UTC day each request was served, so this card follows the UTC calendar month. Right now UTC is in %1$@ while your time zone (%2$@) is in %3$@, so this figure is the billed spend for %1$@. Local time when they line up again: %4$@. After that, this mark disappears."),
                      utcMonth, zone, localMonth, rejoin)
    }

    // MARK: - 阿里云卡片

    /// 阿里云这张卡一直都在，开关管的是「要不要去查」。
    ///
    /// 形状和另外两张卡一样：标题行放 AccessKey 和开关，金额那一行交给共用的
    /// `BalanceMoneyBlock`。以前把开关藏在「关掉就整张卡消失」的卡片里，等于没有入口；
    /// AccessKey 又贴在金额右边，于是三张卡的按钮各站一行。
    private var showsAliyun: Bool { true }

    /// 卡片标题行右端：AccessKey，再往右是开关。
    private var aliyunTitleAccessory: some View {
        HStack(spacing: 10) {
            if showsAliyunCredentialLink {
                aliyunCredentialLink(aliyun.hasCredentials
                                     ? String(localized: "aliyun.key.manage", defaultValue: "Access Key")
                                     : String(localized: "aliyun.key.enter", defaultValue: "Add Access Key"))
            }
            aliyunToggle
        }
    }

    /// 失败时这一格留给错误行里的「更换 Access Key」——同一张卡里摆两个同样的入口只是噪声。
    /// 正在编辑时也不摆，免得和编辑器里的「保存 / 取消」混在一起。
    private var showsAliyunCredentialLink: Bool {
        guard aliyun.enabled, !aliyun.isEditingCredentials else { return false }
        if case .failed = aliyun.state { return false }
        return true
    }

    private var aliyunToggle: some View {
        Toggle(isOn: Binding(get: { aliyun.enabled }, set: { aliyun.setEnabled($0) })) {
            // 名称已经在卡片标题里了，开关自己不带文案。
            Text(verbatim: "Aliyun Cloud")
        }
        .labelsHidden()
        .toggleStyle(.switch)
        .controlSize(.mini)
        .accessibilityLabel(Text(verbatim: "Aliyun Cloud"))
    }

    @ViewBuilder
    private var aliyunDetail: some View {
        if aliyun.isEditingCredentials {
            aliyunCredentialEditor
        } else if !aliyun.enabled {
            // 开关关着：不查余额，卡片只说明这一点（和 LithosAI 卡同一个形状）。
            Text(String(localized: "aliyun.balance.disabled",
                        defaultValue: "Turn the switch on to check your balance."))
                .font(BalanceCardStyle.messageFont)
                .foregroundStyle(WhaleTheme.labelTint)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            switch aliyun.state {
            case .noCredentials:
                // 添加入口在标题行，这里只解释缺什么。
                Text(String(localized: "aliyun.balance.hint",
                            defaultValue: "Add an AccessKey to see your balance here."))
                    .font(BalanceCardStyle.messageFont)
                    .foregroundStyle(WhaleTheme.labelTint)
                    .fixedSize(horizontal: false, vertical: true)

            case .loading:
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.55)
                        .frame(width: 10, height: 10)
                    Text(String(localized: "aliyun.balance.loading", defaultValue: "Checking balance…"))
                        .font(BalanceCardStyle.messageFont)
                        .foregroundStyle(WhaleTheme.labelTint)
                }

            case .loaded(let balance):
                aliyunMoneyBlock(balance)

            case .failed(let error):
                aliyunFailureRows(error)
            }
        }
    }

    /// 余额和本月消费：和 DeepSeek / LithosAI 用同一个网格，币种跟着余额走。
    private func aliyunMoneyBlock(_ balance: AliyunBalance) -> some View {
        let monthStart = balance.monthSpend?.periodStart ?? currentMonthStart
        let coupon = aliyunCouponSummary(balance)
        let notes = [aliyunSpendNote(balance), aliyunCouponNote(balance)]
            .compactMap { $0 }
            .joined(separator: "\n")
        return BalanceMoneyBlock(amount: balance.amount(balance.availableAmount),
                                 spend: balance.monthSpend.map { balance.amount(cents: $0.cents) },
                                 spendLabel: spendLabel(month: monthStart),
                                 spendHelp: String(localized: "aliyun.balance.spendHelp",
                                                   defaultValue: "This month’s spend from the Alibaba Cloud bill, including the part covered by coupons. Billing data can lag up to a day."),
                                 caption: aliyunCaption(balance),
                                 note: notes.isEmpty ? nil : notes,
                                 beside: coupon.map { summary in
                                     BalanceMoneyBlock<EmptyView>.Beside(
                                         label: String(localized: "aliyun.balance.couponLabel",
                                                       defaultValue: "Coupons"),
                                         amount: balance.amount(cents: summary.remainingCents),
                                         help: String(localized: "aliyun.balance.couponHelp",
                                                      defaultValue: "Remaining amount of available Alibaba Cloud coupons. Coupons are applied before the account balance."))
                                 }) {
            EmptyView()
        }
    }

    /// 和余额同币种的可用优惠券。优惠券按币种分开汇总，不能把别的币种加进这列。
    ///
    /// 优惠券扣光或过期后 `summarizeCoupons` 就不会再给出这个币种的汇总，这里返回 nil，
    /// 整列（连同说明）随之消失；没有券的时候不保留一个写着「—」的空列。
    private func aliyunCouponSummary(_ balance: AliyunBalance) -> AliyunCouponSummary? {
        balance.coupons.first { $0.currency == balance.currency && $0.count > 0 }
    }

    /// 账单接口没读出来：余额照常显示，只把本月消费为什么是「—」写清楚。
    private func aliyunSpendNote(_ balance: AliyunBalance) -> String? {
        guard balance.monthSpend == nil, let note = balance.monthSpendNote else { return nil }
        return String(format: String(localized: "aliyun.balance.spendUnavailable",
                                     defaultValue: "Couldn’t read this month’s bill: %@"),
                      note)
    }

    /// 优惠券接口失败时只记原因，余额和本月消费照常显示。
    private func aliyunCouponNote(_ balance: AliyunBalance) -> String? {
        guard let note = balance.couponNote else { return nil }
        return String(format: String(localized: "aliyun.balance.couponUnavailable",
                                     defaultValue: "Couldn’t read coupons: %@"),
                      note)
    }

    /// 信控 / 网商银行额度、可用券的张数和最近到期日，写在金额下面。
    ///
    /// 前两项不是 0 才写出来：大部分账号没有，写一行「¥0.00」只是噪声。
    private func aliyunCaption(_ balance: AliyunBalance) -> String? {
        var parts: [String] = []
        if let credit = Self.aliyunNonzero(balance.creditAmount) {
            parts.append(String(format: String(localized: "aliyun.balance.credit", defaultValue: "Credit %@"),
                                balance.amount(credit)))
        }
        if let mybank = Self.aliyunNonzero(balance.mybankCreditAmount) {
            parts.append(String(format: String(localized: "aliyun.balance.mybank", defaultValue: "Mybank credit %@"),
                                balance.amount(mybank)))
        }
        if let coupon = aliyunCouponSummary(balance), let caption = aliyunCouponCaption(coupon) {
            parts.append(caption)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// 「1 张券 · 12月31日到期」/“1 coupon · expires Dec 31”。
    private func aliyunCouponCaption(_ coupon: AliyunCouponSummary) -> String? {
        guard coupon.count > 0 else { return nil }
        if let expiry = coupon.nearestExpiry {
            let day = PricingFormatter.monthDay(expiry)
            if coupon.count == 1 {
                return String(format: String(localized: "aliyun.balance.coupon.one",
                                             defaultValue: "1 coupon · expires %@"), day)
            }
            return String(format: String(localized: "aliyun.balance.coupon.other",
                                         defaultValue: "%lld coupons · expires %@"),
                          coupon.count, day)
        }
        if coupon.count == 1 {
            return String(localized: "aliyun.balance.coupon.oneNoExpiry", defaultValue: "1 coupon")
        }
        return String(format: String(localized: "aliyun.balance.coupon.otherNoExpiry",
                                     defaultValue: "%lld coupons"), coupon.count)
    }

    /// 金额是不是「不是零」。读不出数字时按有值处理：宁可多写一行，也不漏掉额度。
    private static func aliyunNonzero(_ value: String) -> String? {
        guard let number = Decimal(string: value) else { return value.isEmpty ? nil : value }
        return number == 0 ? nil : value
    }

    @ViewBuilder
    private func aliyunFailureRows(_ error: AliyunBalanceError) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            warningRow(error.errorDescription ?? "")

            HStack(spacing: 10) {
                // AccessKey 本身有问题时，把「更换」放在前面：重试大概率还是同样的结果。
                if error.suggestsReplacingCredentials {
                    aliyunCredentialLink(String(localized: "aliyun.key.change", defaultValue: "Change Access Key"))
                    linkButton(String(localized: "balance.retry", defaultValue: "Retry")) {
                        aliyun.refresh()
                    }
                } else {
                    linkButton(String(localized: "balance.retry", defaultValue: "Retry")) {
                        aliyun.refresh()
                    }
                    aliyunCredentialLink(String(localized: "aliyun.key.change", defaultValue: "Change Access Key"))
                }
            }
        }
    }

    private func aliyunCredentialLink(_ title: String) -> some View {
        Button { aliyun.beginEditingCredentials() } label: {
            HStack(spacing: 3) {
                Image(systemName: "key")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(title)
            }
        }
        .buttonStyle(.link)
        .font(BalanceCardStyle.actionFont)
        .help(String(localized: "aliyun.key.changeHelp",
                     defaultValue: "Change the saved AccessKey"))
    }

    private var aliyunCredentialEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(String(localized: "aliyun.key.idPlaceholder", defaultValue: "AccessKey ID"),
                      text: $aliyun.accessKeyIDDraft)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
                .controlSize(.small)
                .onSubmit { aliyun.saveCredentials() }

            SecureField(String(localized: "aliyun.key.secretPlaceholder", defaultValue: "AccessKey Secret"),
                        text: $aliyun.accessKeySecretDraft)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
                .controlSize(.small)
                .onSubmit { aliyun.saveCredentials() }

            Text(String(localized: "aliyun.key.hint",
                        defaultValue: "Create an AccessKey in the Alibaba Cloud RAM console. It is stored in your Keychain."))
                .font(.system(size: 9.5))
                .foregroundStyle(WhaleTheme.labelTint)
                .fixedSize(horizontal: false, vertical: true)

            if let credentialError = aliyun.credentialError {
                Text(credentialError)
                    .font(.system(size: 9.5))
                    .foregroundStyle(WhaleTheme.peakAccent)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                if aliyun.hasCredentials {
                    linkButton(String(localized: "aliyun.key.remove", defaultValue: "Remove")) {
                        aliyun.removeCredentials()
                    }
                }
                Spacer(minLength: 0)
                linkButton(String(localized: "balance.key.cancel", defaultValue: "Cancel")) {
                    aliyun.cancelEditingCredentials()
                }
                Button(String(localized: "balance.key.save", defaultValue: "Save")) {
                    aliyun.saveCredentials()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .font(BalanceCardStyle.actionFont)
            }
        }
    }

    // MARK: - DeepSeek 余额

    /// DeepSeek 的余额和本月消费。本月消费是倒算的——`期初余额 + 已登记的充值 - 当前余额`；
    /// 算法、充值和「官网数字」都收进列标题右边那个信息按钮里解释（见 `usageInfoCard`）。
    @ViewBuilder
    private func balanceRows(_ balance: DeepSeekBalance) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if balance.balanceInfos.isEmpty {
                Text(String(localized: "balance.empty", defaultValue: "No balance information."))
                    .font(BalanceCardStyle.messageFont)
                    .foregroundStyle(WhaleTheme.labelTint)
            } else {
                ForEach(balance.balanceInfos) { info in
                    BalanceMoneyBlock(amount: info.amount(info.totalBalance),
                                      spend: store.usage.spent(currency: info.currency)
                                          .map(info.amount(cents:)),
                                      spendLabel: spendLabel(month: store.usage.periodStart),
                                      caption: breakdown(info),
                                      spendNote: deepSeekSpendNote(info)) {
                        usageInfoButton(info)
                    }
                }
            }

            if !balance.isAvailable {
                warningRow(String(localized: "balance.unavailable",
                                  defaultValue: "Not enough balance — API calls are paused."))
            }
        }
    }

    /// 只有账号里还有未过期的赠金时才写一句「赠送 ¥10.00」。
    ///
    /// 充值余额不在这里显示：没有赠金时它和总余额是同一个数，有赠金时「赠送」这一句也已经
    /// 说明了总余额里哪部分不是充值的；它和本月消费弹层里登记的「充值」也不是一回事。
    private func breakdown(_ info: DeepSeekBalance.BalanceInfo) -> String? {
        guard let granted = UsageLedger.cents(info.grantedBalance), granted > 0 else { return nil }
        return String(format: String(localized: "balance.granted", defaultValue: "Granted %@"),
                      info.amount(info.grantedBalance))
    }

    /// 本月消费从哪一天开始统计。用官网数字校准过就不再提示——那个数字本来就覆盖整月。
    private func deepSeekSpendNote(_ info: DeepSeekBalance.BalanceInfo) -> String? {
        guard store.usage.startedLate(currency: info.currency),
              let since = store.usage.openingDate(currency: info.currency) else { return nil }
        return String(format: String(localized: "usage.trackingSince",
                                     defaultValue: "Tracking since %@"),
                      PricingFormatter.monthDay(since))
    }

    /// 「本月消费」的列标题；月份跟随各家的账期（LithosAI 按 UTC，其他按北京时间）。
    private func spendLabel(month: Date) -> String {
        String(format: String(localized: "usage.spent", defaultValue: "Spent in %@"),
               PricingFormatter.month(month))
    }

    /// 阿里云的账单月份：账单没读到时也要写「本月」，所以用面板当前时刻兜底。
    private var currentMonthStart: Date {
        DeepSeekPricing.calendar.dateInterval(of: .month, for: snapshot.now)?.start ?? snapshot.now
    }

    // MARK: - 本月消费合计

    /// 三家的本月消费按币种分别相加，挂在最后一张卡片下面。
    ///
    /// 不做汇率换算：人民币只和人民币加，美元只和美元加，各写各的。合计只统计**已经配好**
    /// 的服务商（DeepSeek 有 Key、LithosAI 开着、阿里云开着且填了 AccessKey）；
    /// 配好但这次没拿到数字的（没登录、余额 / 账单接口失败）不猜，名字写在合计下面一行。
    /// 只有一家有数字时整行不出现——那个数就是它卡片上的数，再写一遍只是占地方。
    private var spendSummary: SpendSummary {
        var cents: [String: Int] = [:]
        var missing: [String] = []
        var contributors = 0

        // DeepSeek：余额拿到了，账本里每个币种的本月消费就都在。
        if store.hasKey {
            if case .loaded(let balance) = store.state {
                let found = balance.balanceInfos.compactMap { info -> (String, Int)? in
                    store.usage.spent(currency: info.currency).map { (info.currency, $0) }
                }
                for (currency, spent) in found {
                    cents[currency, default: 0] += spent
                }
                if found.isEmpty {
                    missing.append("DeepSeek")
                } else {
                    contributors += 1
                }
            } else if !store.isRefreshing {
                // 刷新中先不算缺：卡片上正转着圈，数字马上就会回来。
                missing.append("DeepSeek")
            }
        }

        // LithosAI：本月消费按 USD 计。开关是用户自己打开的，所以只要开着却没拿到数字
        // （没登录、登录过期、账单失败）就要在合计下面说明——不然这个数少了一截还看着像全的。
        if lithos.enabled {
            if case .loaded(let balance) = lithos.state, let spent = balance.monthSpendCents {
                cents["USD", default: 0] += spent
                contributors += 1
            } else if !lithos.isRefreshing && !lithos.isSigningOut {
                missing.append("LithosAI")
            }
        }

        // 阿里云：币种跟着账单走，通常是 CNY。
        if aliyun.enabled, aliyun.hasCredentials {
            if case .loaded(let balance) = aliyun.state, let spend = balance.monthSpend {
                cents[balance.currency, default: 0] += spend.cents
                contributors += 1
            } else if !aliyun.isRefreshing {
                missing.append("Aliyun Cloud")
            }
        }

        let totals = cents.map { SpendSummary.Total(currency: $0.key, cents: $0.value) }
            .sorted {
                let lhs = SpendSummary.rank($0.currency), rhs = SpendSummary.rank($1.currency)
                return lhs == rhs ? $0.currency < $1.currency : lhs < rhs
            }
        return SpendSummary(totals: totals, missing: missing, contributors: contributors)
    }

    /// 合计这一块：左边是名目，右边把各币种的数竖着排、贴同一条右边缘，和上面卡片的
    /// 「本月消费」对齐。
    ///
    /// 金额前写出币种名字（人民币 / 美元），既说明这几个数按币种各算各的，也免得贴成一列的
    /// 数字看着像一道竖式加法。
    private var spendTotalRow: some View {
        let summary = spendSummary
        return VStack(alignment: .leading, spacing: 3) {
            BalanceCardSeparator()

            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(String(localized: "spend.total.label", defaultValue: "Total this month"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(WhaleTheme.labelTint)

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 2) {
                    ForEach(summary.totals) { total in
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(verbatim: currencyName(total.currency))
                                .font(BalanceCardStyle.metaFont)
                                .foregroundStyle(WhaleTheme.labelTint)
                                .lineLimit(1)

                            Text(verbatim: total.text)
                                .font(BalanceCardStyle.spendFont)
                                .monospacedDigit()
                                .foregroundStyle(WhaleTheme.contentTint)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                }
            }
            .padding(.top, 2)

            if !summary.missing.isEmpty {
                Text(String(format: String(localized: "spend.total.missing", defaultValue: "Not counted: %@"),
                            summary.missing.joined(separator: " · ")))
                    .font(BalanceCardStyle.metaFont)
                    .foregroundStyle(WhaleTheme.labelTint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, BalanceCardStyle.padding)
        .help(String(localized: "spend.total.help",
                     defaultValue: "Added up per currency; no exchange rate is applied."))
    }

    /// 合计行金额前面的币种名；没为它准备译文的币种就写代码。
    private func currencyName(_ currency: String) -> String {
        switch currency.uppercased() {
        case "CNY":
            return String(localized: "spend.total.currency.cny", defaultValue: "CNY")
        case "USD":
            return String(localized: "spend.total.currency.usd", defaultValue: "USD")
        default:
            return currency.uppercased()
        }
    }

    /// 信息按钮：打开说明弹层。检测到充值余额变大时，角上点一个橙点提醒。
    private func usageInfoButton(_ info: DeepSeekBalance.BalanceInfo) -> some View {
        Button { store.showUsageInfo(currency: info.currency) } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "info.circle")
                    .font(.system(size: 12, weight: .medium))
                if store.usage.detected[info.currency] != nil {
                    Circle()
                        .fill(WhaleTheme.peakAccent)
                        .frame(width: 5.5, height: 5.5)
                        .offset(x: 2, y: -1.5)
                }
            }
            // 图标本身只有 12pt，点起来太窄；给一个稳定的命中区（不裁剪角上的橙点）。
            .frame(width: 18, height: 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.link)
        .help(String(localized: "usage.info.button", defaultValue: "About this month’s spend"))
        .accessibilityLabel(Text(String(localized: "usage.info.button",
                                        defaultValue: "About this month’s spend")))
    }

    // MARK: - 本月消费说明弹层

    /// 弹层：说明倒算方式，并给出两个「补充」入口——官网的本月消费、充了多少钱。
    ///
    /// 蒙一层浅黑把后面的卡片压下去，点蒙层或右上角的 × 关闭；内容直接挂在账户区上，
    /// 不改变面板高度（面板已经接近屏幕高度，内联展开会把整个面板推进滚动模式）。
    private func usageInfoOverlay(_ info: DeepSeekBalance.BalanceInfo) -> some View {
        ZStack {
            Color.black.opacity(0.10)
                .contentShape(Rectangle())
                .onTapGesture { store.closeUsageInfo() }

            usageInfoCard(info)
                .padding(.horizontal, 8)
        }
    }

    private func usageInfoCard(_ info: DeepSeekBalance.BalanceInfo) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(String(localized: "usage.info.title", defaultValue: "This month’s spend"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(WhaleTheme.contentTint)
                Spacer(minLength: 0)
                Button { store.closeUsageInfo() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(WhaleTheme.labelTint)
                        .frame(width: 14, height: 14)
                }
                .buttonStyle(.plain)
                .help(String(localized: "usage.info.close", defaultValue: "Close"))
                .accessibilityLabel(Text(String(localized: "usage.info.close", defaultValue: "Close")))
            }

            Text(String(localized: "usage.info.intro",
                        defaultValue: "The balance API only reports the current balance, so this number is worked out backwards: opening balance + recorded top-ups − balance now."))
                .font(.system(size: 10))
                .foregroundStyle(WhaleTheme.labelTint)
                .fixedSize(horizontal: false, vertical: true)

            BalanceCardSeparator()

            officialSpendSection(info)

            BalanceCardSeparator()

            topUpSection(info)

            BalanceCardSeparator()

            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "usage.info.why.title", defaultValue: "Why fill it in by hand"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(WhaleTheme.contentTint)
                Text(String(localized: "usage.info.why.body",
                            defaultValue: "The API returns one balance number: it cannot see individual calls or how much you topped up. Spend is inferred from the balance; a top-up is noticed when the topped-up balance rises, but you confirm the amount."))
                    .font(.system(size: 9.5))
                    .foregroundStyle(WhaleTheme.labelTint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.03))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.20))
        )
    }

    /// 官网数字这一块。只有这个月的统计没从月初开始（第一次用 App 在月中，或者跨月时
    /// App 没开着）才摆输入框；已经校准过的月份只留一句日期和「重新校准」的链接。
    /// 月初就在统计的月份不用校准，只给一个可选的入口——输入框不再一直摆在那里
    /// 让人以为非填不可。
    @ViewBuilder
    private func officialSpendSection(_ info: DeepSeekBalance.BalanceInfo) -> some View {
        let currency = info.currency

        if store.usage.startedLate(currency: currency) || store.isEnteringOfficialSpent {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "usage.info.official.title", defaultValue: "Official monthly spend"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(WhaleTheme.contentTint)

                usageInfoField(symbol: info.symbol,
                               placeholder: String(localized: "usage.info.official.placeholder",
                                                   defaultValue: "Website figure"),
                               text: $store.officialSpentDraft,
                               buttonTitle: String(localized: "usage.info.official.save",
                                                   defaultValue: "Use it"),
                               submit: store.saveOfficialSpent)

                Text(String(localized: "usage.info.official.hint",
                            defaultValue: "Open the usage page on platform.deepseek.com, check this month’s spend, and enter it here; the month continues from that number."))
                    .font(.system(size: 9.5))
                    .foregroundStyle(WhaleTheme.labelTint)
                    .fixedSize(horizontal: false, vertical: true)

                if let error = store.officialSpentError {
                    Text(error)
                        .font(.system(size: 9.5))
                        .foregroundStyle(WhaleTheme.peakAccent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else if let date = store.usage.calibrationDate(currency: currency) {
            statusRow(String(format: String(localized: "usage.info.official.calibrated",
                                             defaultValue: "Calibrated with the website figure from %@."),
                              PricingFormatter.monthDay(date))) {
                linkButton(String(localized: "usage.info.official.recalibrate",
                                  defaultValue: "Recalibrate")) {
                    store.beginEditingOfficialSpent()
                }
            }
        } else {
            statusRow(String(localized: "usage.info.official.auto",
                             defaultValue: "This month is tracked from the start, so no calibration is needed.")) {
                linkButton(String(localized: "usage.info.official.calibrate",
                                  defaultValue: "Calibrate…")) {
                    store.beginEditingOfficialSpent()
                }
            }
        }
    }

    /// 记录充值：检测到余额变多时展开输入框等用户确认（金额按整元预填）；没有待确认的
    /// 充值时，输入框收起来，只留一个手动记录的入口，供 App 没看到的那笔用。
    @ViewBuilder
    private func topUpSection(_ info: DeepSeekBalance.BalanceInfo) -> some View {
        let currency = info.currency
        let detected = store.usage.detected[currency]

        VStack(alignment: .leading, spacing: 4) {
            Text(String(localized: "usage.info.topUp.title", defaultValue: "Record a top-up"))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(WhaleTheme.contentTint)

            if let detected {
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(WhaleTheme.peakAccent)
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(format: String(localized: "usage.info.detected",
                                                   defaultValue: "The topped-up balance rose %1$@; rounded up to a whole amount, %2$@ is filled in below."),
                                    info.amount(cents: detected),
                                    info.amount(cents: UsageLedger.suggestedTopUpAmount(forDetected: detected))))
                            .font(.system(size: 9.5))
                            .foregroundStyle(WhaleTheme.labelTint)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(String(localized: "usage.info.detected.why",
                                    defaultValue: "Usage between two balance checks makes the rise a little smaller than the real top-up."))
                            .font(.system(size: 9.5))
                            .foregroundStyle(WhaleTheme.labelTint)
                            .fixedSize(horizontal: false, vertical: true)
                        linkButton(String(localized: "usage.info.detected.dismiss",
                                          defaultValue: "Dismiss")) {
                            store.dismissDetectedTopUp(currency: info.currency)
                        }
                    }
                }
            }

            if detected != nil || store.isEnteringTopUp {
                usageInfoField(symbol: info.symbol,
                               placeholder: String(localized: "usage.topUp.placeholder", defaultValue: "Amount"),
                               text: $store.topUpDraft,
                               buttonTitle: String(localized: "usage.topUp.add", defaultValue: "Add"),
                               submit: store.addTopUp)

                Text(String(localized: "usage.info.topUp.hint",
                            defaultValue: "A top-up raises the balance; if it is not recorded, it eats into the estimate."))
                    .font(.system(size: 9.5))
                    .foregroundStyle(WhaleTheme.labelTint)
                    .fixedSize(horizontal: false, vertical: true)

                if let error = store.topUpError {
                    Text(error)
                        .font(.system(size: 9.5))
                        .foregroundStyle(WhaleTheme.peakAccent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                linkButton(String(localized: "usage.info.topUp.manual",
                                  defaultValue: "Record a top-up by hand")) {
                    store.beginTopUp()
                }
            }

            let recorded = store.usage.topUpList(currency: info.currency)
            if !recorded.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "usage.topUp.recorded", defaultValue: "Recorded this month"))
                        .font(.system(size: 9.5))
                        .foregroundStyle(WhaleTheme.labelTint)
                    ForEach(recorded) { entry in
                        HStack(spacing: 8) {
                            Text(verbatim: "\(PricingFormatter.monthDay(entry.date)) · \(info.amount(cents: entry.amount))")
                                .font(.system(size: 10))
                                .foregroundStyle(WhaleTheme.contentTint)
                                .monospacedDigit()
                            Spacer(minLength: 0)
                            linkButton(String(localized: "usage.topUp.remove", defaultValue: "Remove")) {
                                store.removeTopUp(entry.id)
                            }
                        }
                    }
                }
            }
        }
    }

    /// 弹层里的一行状态 + 右端的可选操作。
    private func statusRow<Accessory: View>(_ text: String,
                                            @ViewBuilder accessory: () -> Accessory) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text)
                .font(.system(size: 9.5))
                .foregroundStyle(WhaleTheme.labelTint)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            accessory()
        }
    }

    /// 弹层里的一个金额输入：币种符号 + 输入框 + 提交按钮。
    private func usageInfoField(symbol: String,
                                placeholder: String,
                                text: Binding<String>,
                                buttonTitle: String,
                                submit: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: symbol)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(WhaleTheme.labelTint)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 10.5, design: .monospaced))
                .controlSize(.small)
                .onSubmit { submit() }
            Button(buttonTitle, action: submit)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .font(.system(size: 10.5, weight: .semibold))
        }
    }

    // MARK: - 失败

    @ViewBuilder
    private func failureRows(_ error: BalanceError) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            warningRow(error.errorDescription ?? "")

            HStack(spacing: 10) {
                // Key 本身有问题时，把「更换」放在前面：重试大概率还是同样的结果。
                if error.suggestsReplacingKey {
                    changeKeyLink
                    retryLink
                } else {
                    retryLink
                    changeKeyLink
                }
            }
        }
    }

    private var retryLink: some View {
        linkButton(String(localized: "balance.retry", defaultValue: "Retry")) {
            store.refresh()
        }
    }

    private var changeKeyLink: some View {
        linkButton(String(localized: "balance.key.change", defaultValue: "Change API Key")) {
            store.beginEditingKey()
        }
    }

    // MARK: - API Key 编辑器

    private var keyEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            SecureField(String(localized: "balance.key.placeholder", defaultValue: "sk-…"),
                        text: $store.keyDraft)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
                .controlSize(.small)
                .onSubmit { store.saveKey() }

            Text(String(localized: "balance.key.hint",
                        defaultValue: "Create a key at platform.deepseek.com. It is stored in your Keychain."))
                .font(.system(size: 9.5))
                .foregroundStyle(WhaleTheme.labelTint)
                .fixedSize(horizontal: false, vertical: true)

            if let keyError = store.keyError {
                Text(keyError)
                    .font(.system(size: 9.5))
                    .foregroundStyle(WhaleTheme.peakAccent)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                if store.hasKey {
                    linkButton(String(localized: "balance.key.remove", defaultValue: "Remove")) {
                        store.removeKey()
                    }
                }
                Spacer(minLength: 0)
                linkButton(String(localized: "balance.key.cancel", defaultValue: "Cancel")) {
                    store.cancelEditingKey()
                }
                Button(String(localized: "balance.key.save", defaultValue: "Save")) {
                    store.saveKey()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .font(BalanceCardStyle.actionFont)
            }
        }
    }

    // MARK: - 小工具

    private func warningRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 9.5))
                .foregroundStyle(WhaleTheme.peakAccent)
                .padding(.top, 1)
            Text(text)
                .font(BalanceCardStyle.captionFont)
                .foregroundStyle(WhaleTheme.labelTint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func linkButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.link)
            .font(BalanceCardStyle.actionFont)
    }

    /// 「更新于 14:32」。
    private func refreshedLabel(_ date: Date) -> String {
        String(format: String(localized: "balance.updated", defaultValue: "Updated %@"),
               Self.timeFormatter.string(from: date))
    }
}

/// 本月消费合计：按币种分开，只把拿得到的数字加起来。
///
/// 合计是界面上的最后一行，不是一笔新账单——它只做加法，不换汇，也不猜拿不到的数。
private struct SpendSummary {
    struct Total: Identifiable {
        var currency: String
        var cents: Int

        var id: String { currency }

        /// 例如 `¥27.26`。符号沿用各家的写法：USD 是 `$`，其余是 `¥`。
        var text: String { Self.symbol(currency) + UsageLedger.amountText(cents: cents) }

        static func symbol(_ currency: String) -> String {
            currency.uppercased() == "USD" ? "$" : "¥"
        }
    }

    var totals: [Total]
    /// 已经配好、但这次没拿到本月消费的服务商名字。
    var missing: [String]
    /// 有几个服务商算进了 `totals`。
    var contributors: Int

    /// 至少两家有数字才值得单独写一行合计：只有一家、也没有人漏掉时，它和那张卡片上的数是同一个。
    /// 只有一家但有人漏掉时仍然写出来——「未计入：…」得有地方落脚。
    var isWorthShowing: Bool {
        guard !totals.isEmpty else { return false }
        return contributors >= 2 || !missing.isEmpty
    }

    /// 排序：人民币在前，美元其次，其余按代码排。
    static func rank(_ currency: String) -> Int {
        switch currency.uppercased() {
        case "CNY": return 0
        case "USD": return 1
        default: return 2
        }
    }
}

#Preview("账户 · 已加载") {
    AccountSection(store: .preview(), lithos: .preview(), aliyun: .preview(),
                   snapshot: .init(now: Date()), period: .peak)
        .padding(15)
        .frame(width: PopoverView.width)
}

#Preview("账户 · 两家都开启") {
    AccountSection(store: .preview(),
                   lithos: .preview(enabled: true, state: .loaded(.sample)),
                   aliyun: .preview(),
                   snapshot: .init(now: Date()),
                   period: .offPeak)
        .padding(15)
        .frame(width: PopoverView.width)
}

#Preview("账户 · 未填 Key") {
    AccountSection(store: .preview(state: .noKey, hasKey: false, lastRefreshed: nil),
                   lithos: .preview(),
                   aliyun: .preview(),
                   snapshot: .init(now: Date()),
                   period: .peak)
        .padding(15)
        .frame(width: PopoverView.width)
}

#Preview("账户 · 阿里云") {
    AccountSection(store: .preview(),
                   lithos: .preview(),
                   aliyun: .preview(state: .loaded(.sample)),
                   snapshot: .init(now: Date()),
                   period: .peak)
        .padding(15)
        .frame(width: PopoverView.width)
}
