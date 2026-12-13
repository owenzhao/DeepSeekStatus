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
/// 时段和倍数以前散在面板顶部，和余额隔着半屏，现在都归到 DeepSeek 卡里；动画（水族箱）
/// 仍在最上面，几家共用。
///
/// 卡片标题行只留「账户」和共享的刷新时间；DeepSeek 的卡片总有（没 Key 时提示去填），
/// LithosAI 和阿里云的卡片会整个消失，只要开关是关着的——关掉之后连卡片都不该出现在界面上。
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
                if store.isShowingUsageInfo, let info = usageInfoBalanceInfo {
                    usageInfoOverlay(info)
                }
            }
    }

    /// 本月消费弹层对应的余额条目；余额还没拉到 / 已经失败时返回 nil（不画弹层）。
    private var usageInfoBalanceInfo: DeepSeekBalance.BalanceInfo? {
        guard let currency = store.usageInfoCurrency,
              case .loaded(let balance) = store.state else { return nil }
        return balance.balanceInfos.first { $0.currency == currency }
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
                lithosToggle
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
                    aliyunToggle
                } content: {
                    aliyunDetail
                } rates: {
                    EmptyView()
                }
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
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    lithosStateText
                    Spacer(minLength: 0)
                    lithosSessionButton
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if case .loaded(let balance) = lithos.state {
                    if let spent = balance.monthSpendText {
                        apiSpendRow(monthStart: balance.monthStart, amount: spent,
                                    help: String(localized: "lithos.balance.spendHelp",
                                                 defaultValue: "Billed spend this month, grouped by the UTC day each request was served. Recent calls appear once they are billed."))
                            .padding(.top, 2)
                    } else if let note = balance.monthSpendNote {
                        spendUnavailableRow(String(format: String(localized: "lithos.balance.spendUnavailable",
                                                                  defaultValue: "Couldn’t read this month’s spend: %@"),
                                                   note))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var lithosStateText: some View {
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
            Text(verbatim: balance.amount)
                .font(BalanceCardStyle.amountFont)
                .foregroundStyle(WhaleTheme.contentTint)
                .monospacedDigit()
        case .failed(let message):
            Text(message)
                .font(BalanceCardStyle.messageFont)
                .foregroundStyle(WhaleTheme.labelTint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var lithosSessionButton: some View {
        if lithos.hasSession {
            Button(String(localized: "lithos.balance.signOut", defaultValue: "Sign out")) {
                lithos.signOut()
            }
            .buttonStyle(.link)
            .font(BalanceCardStyle.actionFont)
        } else if !lithos.isRefreshing && !lithos.isSigningOut {
            Button(String(localized: "lithos.balance.signIn", defaultValue: "Sign in")) {
                lithos.signIn()
            }
            .buttonStyle(.link)
            .font(BalanceCardStyle.actionFont)
        }
    }

    // MARK: - 阿里云卡片

    /// 阿里云这张卡一直都在，开关管的是「要不要去查」。
    ///
    /// 形状照着 LithosAI 那张卡来：标题行放开关，金额行左边是余额、右边是操作入口。
    /// 以前把开关藏在「关掉就整张卡消失」的卡片里，等于没有入口（用户根本找不到开关）。
    private var showsAliyun: Bool { true }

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
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(String(localized: "aliyun.balance.disabled",
                            defaultValue: "Turn the switch on to check your balance."))
                    .font(BalanceCardStyle.messageFont)
                    .foregroundStyle(WhaleTheme.labelTint)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                switch aliyun.state {
                case .noCredentials:
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(String(localized: "aliyun.balance.hint",
                                    defaultValue: "Add an AccessKey to see your balance here."))
                            .font(BalanceCardStyle.messageFont)
                            .foregroundStyle(WhaleTheme.labelTint)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        aliyunCredentialLink(String(localized: "aliyun.key.enter", defaultValue: "Add Access Key"))
                    }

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
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: balance.amount(balance.availableAmount))
                            .font(BalanceCardStyle.amountFont)
                            .foregroundStyle(WhaleTheme.contentTint)
                            .monospacedDigit()
                        Spacer(minLength: 0)
                        aliyunCredentialLink(String(localized: "aliyun.key.manage", defaultValue: "Access Key"))
                    }
                    if let caption = aliyunCaption(balance) {
                        Text(verbatim: caption)
                            .font(BalanceCardStyle.captionFont)
                            .foregroundStyle(WhaleTheme.labelTint)
                            .monospacedDigit()
                    }
                    if let spend = balance.monthSpend {
                        apiSpendRow(monthStart: spend.periodStart,
                                    amount: balance.amount(cents: spend.cents),
                                    help: String(localized: "aliyun.balance.spendHelp",
                                                 defaultValue: "This month’s payable amount from the Alibaba Cloud bill. Billing data can lag up to a day."))
                            .padding(.top, 2)
                    } else if let note = balance.monthSpendNote {
                        spendUnavailableRow(String(format: String(localized: "aliyun.balance.spendUnavailable",
                                                                  defaultValue: "Couldn’t read this month’s bill: %@"),
                                                   note))
                    }

                case .failed(let error):
                    aliyunFailureRows(error)
                }
            }
        }
    }

    /// 信控 / 网商银行额度不是 0 才写出来：大部分账号没有，写一行「¥0.00」只是噪声。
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
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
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

    @ViewBuilder
    private func balanceRows(_ balance: DeepSeekBalance) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if balance.balanceInfos.isEmpty {
                Text(String(localized: "balance.empty", defaultValue: "No balance information."))
                    .font(BalanceCardStyle.messageFont)
                    .foregroundStyle(WhaleTheme.labelTint)
            } else {
                ForEach(balance.balanceInfos) { info in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: info.amount(info.totalBalance))
                            .font(BalanceCardStyle.amountFont)
                            .foregroundStyle(WhaleTheme.contentTint)
                            .monospacedDigit()
                        Text(verbatim: breakdown(info))
                            .font(BalanceCardStyle.captionFont)
                            .foregroundStyle(WhaleTheme.labelTint)
                            .monospacedDigit()
                        usageRows(info)
                    }
                }
            }

            if !balance.isAvailable {
                warningRow(String(localized: "balance.unavailable",
                                  defaultValue: "Not enough balance — API calls are paused."))
            }
        }
    }

    /// 「赠送 ¥10.00 · 充值 ¥100.00」。
    private func breakdown(_ info: DeepSeekBalance.BalanceInfo) -> String {
        let granted = String(format: String(localized: "balance.granted", defaultValue: "Granted %@"),
                             info.amount(info.grantedBalance))
        let toppedUp = String(format: String(localized: "balance.toppedUp", defaultValue: "Topped up %@"),
                              info.amount(info.toppedUpBalance))
        return "\(granted) · \(toppedUp)"
    }

    // MARK: - 本月消费（服务商 API）

    /// 服务商自己的接口给的本月消费。和 DeepSeek 倒算的那一行同一个样子：
    /// 小字说明月份、大一号的金额，来源和延迟写在 tooltip 里。
    private func apiSpendRow(monthStart: Date, amount: String, help: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(String(format: String(localized: "usage.spent", defaultValue: "Spent in %@"),
                        PricingFormatter.month(monthStart)))
                .font(.system(size: 11))
                .foregroundStyle(WhaleTheme.labelTint)
            Text(verbatim: amount)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(WhaleTheme.contentTint)
            Spacer(minLength: 4)
        }
        .help(help)
    }

    /// 账单查不到时的一行原因：余额照常显示，只把这一项为什么缺掉写清楚。
    private func spendUnavailableRow(_ text: String) -> some View {
        Text(text)
            .font(BalanceCardStyle.captionFont)
            .foregroundStyle(WhaleTheme.labelTint)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - 本月消费

    /// 余额下面的一行：这个自然月花了多少。
    ///
    /// 金额是倒算的——`期初余额 + 已登记的充值 - 当前余额`。它仅次于余额，所以字号放大一档；
    /// 充值和「官网数字」都不常用，收进右边的信息按钮里解释（见 `usageInfoCard`）。
    @ViewBuilder
    private func usageRows(_ info: DeepSeekBalance.BalanceInfo) -> some View {
        if let spent = store.usage.spent(currency: info.currency) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(format: String(localized: "usage.spent", defaultValue: "Spent in %@"),
                                PricingFormatter.month(store.usage.periodStart)))
                        .font(.system(size: 11))
                        .foregroundStyle(WhaleTheme.labelTint)
                    Text(verbatim: info.amount(cents: spent))
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(WhaleTheme.contentTint)
                    Spacer(minLength: 4)
                    usageInfoButton(info)
                }

                if store.usage.startedLate(currency: info.currency),
                   let since = store.usage.openingDate(currency: info.currency) {
                    Text(String(format: String(localized: "usage.trackingSince",
                                              defaultValue: "Tracking since %@"),
                                PricingFormatter.monthDay(since)))
                        .font(BalanceCardStyle.metaFont)
                        .foregroundStyle(WhaleTheme.labelTint)
                }
            }
            .padding(.top, 2)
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

                if let date = store.usage.calibrationDate(currency: info.currency) {
                    Text(String(format: String(localized: "usage.info.official.calibrated",
                                              defaultValue: "Calibrated with the website figure from %@."),
                                PricingFormatter.monthDay(date)))
                        .font(.system(size: 9.5))
                        .foregroundStyle(WhaleTheme.labelTint)
                }
            }

            BalanceCardSeparator()

            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "usage.info.topUp.title", defaultValue: "Record a top-up"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(WhaleTheme.contentTint)

                if let detected = store.usage.detected[info.currency] {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(WhaleTheme.peakAccent)
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(format: String(localized: "usage.info.detected",
                                                       defaultValue: "The balance rose %@; it is filled into the amount below."),
                                        info.amount(cents: detected)))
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

            BalanceCardSeparator()

            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "usage.info.why.title", defaultValue: "Why fill it in by hand"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(WhaleTheme.contentTint)
                Text(String(localized: "usage.info.why.body",
                            defaultValue: "The API returns one balance number — it cannot see individual calls or how much you topped up. Those two have to come from you."))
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
