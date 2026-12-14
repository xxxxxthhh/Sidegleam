import SwiftUI

typealias RefreshAlertRange = (String, IntradayAlertCoverage.Issue) async -> Watchlist.RangeRefresh

struct IntradayGaps: View {
    var refresh: ((String, IntradayAlertCoverage.Issue) -> Void)? = nil
    var automate: ((String, IntradayAlertCoverage.Issue) -> Void)? = nil
    /// Stops one selected listing. Selected rows stay clickable even when all eight slots are used.
    var stop: ((String) -> Void)? = nil
    var selected: Set<String> = []
    /// Listings that may use automatic recovery. Nil allows every listing.
    var automatable: Set<String>? = nil
    let report: IntradayAlertCoverage
    let chinese: Bool

    private func canAutomate(_ symbol: String) -> Bool { automatable?.contains(symbol) ?? true }
    private var refreshable: [String] { report.rangeSkipped.filter { $0.value.canRefresh }.keys.sorted() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                group(chinese ? "盘中报价未通过检查" : "Trade unavailable", report.skipped)
                group(chinese ? "仅年内突破未检查" : "YTD check unavailable", report.rangeSkipped)
                if automate != nil && refreshable.contains(where: canAutomate) {
                    Text(chinese ? "自动补拉 · 本次个人会话跨页生效，最多选 8 个。仅有缺口时向 Twelve Data 请求日线，每个代码每交易日最多尝试一次，失败也计入。"
                        : "Auto refresh runs across tabs this Personal session for up to 8 listings. For missing history, it attempts one Twelve Data daily request per listing per trading day, including failures.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if refresh != nil && report.rangeSkipped.values.contains(where: \.canRefresh) {
                    Text(chinese ? "补拉日线会向 Twelve Data 请求一次所选代码的日线，更新行情缓存并重新检查盘中提醒。"
                         : "Refresh requests daily bars once from Twelve Data for the selected listing, updates Markets and rechecks intraday alerts.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }.frame(width: 490, height: min(440, 214 + 36 * CGFloat(report.skipped.count + report.rangeSkipped.count)))
    }

    @ViewBuilder private func group(_ title: String, _ issues: [String: IntradayAlertCoverage.Issue]) -> some View {
        if !issues.isEmpty {
            Text(title).font(.headline)
            ForEach(issues.keys.sorted(), id: \.self) { symbol in
                HStack(alignment: .firstTextBaseline) {
                    Text(symbol).monospaced().textSelection(.enabled)
                    Spacer()
                    Text(issues[symbol]?.label(chinese) ?? "").foregroundStyle(.secondary)
                    if let refresh, let issue = issues[symbol], issue.canRefresh {
                        Button(chinese ? "补拉日线" : "Refresh daily") { refresh(symbol, issue) }
                            .buttonStyle(.bordered).controlSize(.small).fixedSize()
                        if let automate, canAutomate(symbol) {
                            let active = selected.contains(symbol)
                            Button(active ? (chinese ? "停止自动补拉" : "Stop auto") : (chinese ? "自动补拉" : "Auto refresh")) {
                                if active { stop?(symbol) } else { automate(symbol, issue) }
                            }.controlSize(.small).disabled(active ? stop == nil : selected.count >= 8).fixedSize()
                        }
                    }
                }.font(.callout)
            }
        }
    }
}

/// Reads the selection inside the popover's own body so Auto refresh and Stop update while it stays open.
private struct LiveIntradayGaps: View {
    let store: PriceAlertStore
    let refresh: ((String, IntradayAlertCoverage.Issue) -> Void)?
    let automate: ((String, IntradayAlertCoverage.Issue) -> Void)?
    let automatable: Set<String>
    let report: IntradayAlertCoverage
    let chinese: Bool

    var body: some View {
        IntradayGaps(refresh: refresh, automate: automate, stop: { store.stopRange($0) }, selected: store.automaticRanges,
                     automatable: automatable, report: report, chinese: chinese)
    }
}

/// Personal workspace price alerts. Mounted only after the user switches to Personal.
struct AlertsView: View {
    let chinese: Bool
    let positions: [Position]
    let quotes: [String: QuoteHistory]
    var news: NewsStore?
    @State private var retry: NewsStore.FeedRetry?
    var newsEvents: [NewsRankedEvent] = []
    var recheckCachedAlerts: (() -> Void)?
    var recheckIntraday: (() -> Void)?
    var refreshRange: RefreshAlertRange?
    /// The shared whole-watchlist refresh (⌘R) from the workspace; nil hides it. Never a single-symbol or cache recheck.
    var watchlistRefresh: WatchlistRefresh?
    var openPrice: ((AlertEvent) -> Void)?
    var openVerdict: ((StanceChange) -> Void)?
    var openReport: ((EarningsAlert) -> Bool)?
    var openNews: ((NewsAlert, NewsAlert.Target) -> Void)?
    @State var historyCategory: HistoryCategory = .all
    @State private var allDates = false
    /// Shows unread entries only. Cleared only by the user or by Show all retained alerts; marking read never resets it.
    @State var unreadOnly = false
    @State private var confirmingClear = false
    @State private var unavailableReport: String?

    @Environment(PriceAlertStore.self) private var store
    @State var symbol = ""
    @State private var kind: AlertKind = .crossesAbove
    @State var draft: AlertThresholdDraft? = nil
    var previewTime: Date?

    private var thresholdField: AlertThresholdDraft.Field {
        .init(symbol: symbol, kind: kind, currency: quote(symbol)?.currency)
    }

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    private var scope: AlertEvaluator.Scope { .init(positions, includeWatchOnly: store.state.includeWatchOnly) }

    private var symbols: [String] {
        scope.listed.sorted()
    }

    private func quote(_ symbol: String) -> QuoteHistory? {
        quotes.first { $0.key.uppercased() == symbol && $0.value.symbol == symbol }?.value
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            optionsBar
            Divider()
            if let error = store.storageError { storageBanner(error) }
            HStack(alignment: .top, spacing: 16) {
                rulesPane.frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    // Previews pin the clock so synthetic history stays inside the default seven-day range.
                    logPane(at: previewTime ?? context.date)
                }.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(16)
        }
        .frame(minWidth: 1100, maxWidth: .infinity, minHeight: 585, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.locale, Locale(identifier: chinese ? "zh-Hans" : "en_US"))
        .confirmationDialog(tr("Retry this feed?", "重试此订阅源？"), isPresented: Binding(
            get: { retry != nil }, set: { if !$0 { retry = nil } }
        ), titleVisibility: .visible, presenting: retry) { reviewed in
            Button(tr("Retry once", "重试一次")) {
                guard store.state.feeds.log.contains(where: { $0.id == reviewed.warning.id }) else { return }
                news?.retryFeed(reviewed)
            }
            Button(tr("Cancel", "取消"), role: .cancel) {}
        } message: { reviewed in
            Text(verbatim: reviewed.source.url + "\n" + tr("Only this feed will be refreshed.", "仅刷新此订阅源。"))
        }
        .onAppear {
            store.chinese = chinese
            if symbol.isEmpty { symbol = symbols.first ?? "" }
        }
        // Reading is explicit: opening or leaving Alerts never marks history read.
        .onDisappear { rangeTask?.cancel(); refreshingSymbol = nil }
        .onChange(of: chinese) { _, value in store.chinese = value }
        .onChange(of: symbols) { _, available in
            guard !available.contains(symbol) else { return }
            draft = nil
            symbol = available.first ?? ""
        }
        .onChange(of: thresholdField) { _, field in
            if draft?.field != field { draft = nil }
        }
    }

    // MARK: Storage

    private func storageBanner(_ error: AlertStorageError) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(error.message(chinese)).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if error.locksArchive {
                Button(tr("Retry", "重试")) { store.retryLoad() }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(Color.orange.opacity(0.12))
        .accessibilityElement(children: .combine)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 14) {
                    Text(tr("Alerts", "预警")).font(.title2.weight(.semibold))
                    Text(scope.summary(chinese)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        .help(tr("Selected / listed symbols. Includes short positions. Feed failures are independent of this scope.",
                                 "已选标的数 / 自选总数。持仓包括空头，订阅故障提醒不受此范围限制。"))
                    if let watchlistRefresh {
                        // Off while this page's own popover or confirmation is up, so ⌘R never acts behind it.
                        WatchlistRefreshButton(chinese: chinese, refresh: watchlistRefresh)
                            .disabled(showIntradayGaps || retry != nil || confirmingClear)
                    }
                }
                Text(tr("Only price alerts can send macOS notifications.", "仅价格提醒可发送 macOS 通知。")
                     + (watchlistRefresh == nil ? "" : tr(" ⌘R refreshes the full watchlist. Price alerts use the selected scope.",
                                                          "⌘R 刷新全部自选，价格预警仍按所选范围判断。")))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            notificationControl
        }
        .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 6)
    }

    /// Alert-wide switches. Falls back to two rows when one row does not fit, so nothing is clipped.
    private var optionsBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                pauseToggle
                watchOnlyToggle
                detailsToggle
                Spacer(minLength: 8)
                quietControls
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 16) { pauseToggle; watchOnlyToggle; detailsToggle }
                quietControls
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 20).padding(.bottom, 10)
    }

    private var pauseToggle: some View {
        Toggle(tr("Pause all", "全部暂停"), isOn: Binding(get: { store.state.paused }, set: { paused in
            guard paused != store.state.paused else { return }
            store.setPaused(paused)
            if !paused { recheckCachedAlerts?() }
        }))
            .toggleStyle(.switch).fixedSize()
            .help(tr("Stops checking every rule without deleting it.", "停止检查所有规则，但不删除。"))
    }

    private var watchOnlyToggle: some View {
        Toggle(tr("Include 0-share symbols", "包含零股关注"),
               isOn: Binding(get: { store.state.includeWatchOnly }, set: { include in
                   guard include != store.state.includeWatchOnly else { return }
                   store.setIncludeWatchOnly(include)
                   recheckCachedAlerts?()
               }))
            .toggleStyle(.switch).fixedSize()
            .help(tr("Off limits checks to nonzero positions. Changing scope rechecks cached data and may trigger alerts.",
                     "关闭时仅检查非零持仓。切换范围会重新检查缓存数据，可能触发提醒。"))
    }

    private var detailsToggle: some View {
        Toggle(tr("Details in notifications", "通知显示详情"),
               isOn: Binding(get: { store.state.notificationDetails }, set: { store.setNotificationDetails($0) }))
            .toggleStyle(.switch).fixedSize()
            .disabled(!store.state.notificationsOn)
            .help(tr("When off, macOS notifications say only that a new alert arrived. The log always has details.",
                     "关闭时，macOS 通知只提示有新提醒，不显示代码和价格；提醒记录始终保留详情。"))
    }

    private var notificationControl: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Toggle(tr("macOS notifications", "macOS 通知"), isOn: Binding(
                get: { store.state.notificationsOn },
                set: { value in Task { await store.setNotifications(value) } }))
                .toggleStyle(.switch)
                .help(tr("Asks macOS for permission only when you switch this on.",
                         "仅在你打开此开关时请求 macOS 通知权限。"))
            if store.permissionDenied {
                Text(tr("Permission not granted. Allow it in System Settings › Notifications.",
                        "未获授权，请在“系统设置 › 通知”中允许。"))
                    .font(.caption).foregroundStyle(.orange)
            } else if store.submissionFailed {
                Text(tr("macOS did not accept the last notification. Check notification settings.",
                        "上次通知未能提交至 macOS，请检查系统通知设置。"))
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private var quietControls: some View {
        HStack(spacing: 8) {
            Toggle(tr("Quiet hours", "免打扰时段"), isOn: quietBinding(\.enabled)).toggleStyle(.switch).fixedSize()
            DatePicker("", selection: minuteBinding(\.startMinute), displayedComponents: .hourAndMinute)
                .labelsHidden().disabled(!store.state.quietHours.enabled)
            Text("–").foregroundStyle(.secondary)
            DatePicker("", selection: minuteBinding(\.endMinute), displayedComponents: .hourAndMinute)
                .labelsHidden().disabled(!store.state.quietHours.enabled)
        }
        .help(tr("Alerts are still logged during quiet hours, without a notification.",
                 "免打扰时段内提醒仍会记录，但不发送通知。"))
    }

    private func quietBinding(_ path: WritableKeyPath<QuietHours, Bool>) -> Binding<Bool> {
        Binding(get: { store.state.quietHours[keyPath: path] },
                set: { var q = store.state.quietHours; q[keyPath: path] = $0; store.setQuietHours(q) })
    }

    private func minuteBinding(_ path: WritableKeyPath<QuietHours, Int>) -> Binding<Date> {
        let calendar = Calendar.current
        return Binding(
            get: {
                let m = store.state.quietHours[keyPath: path]
                return calendar.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
            },
            set: { date in
                let parts = calendar.dateComponents([.hour, .minute], from: date)
                var q = store.state.quietHours
                q[keyPath: path] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                store.setQuietHours(q)
            })
    }

    // MARK: Rules

    @State private var showIntradayGaps = false
    @State private var refreshingSymbol: String?
    @State private var refreshMessage: String?
    @State private var rangeTask: Task<Void, Never>?

    private func requestRange(_ symbol: String, _ issue: IntradayAlertCoverage.Issue) {
        guard let refreshRange, refreshingSymbol == nil else { return }
        showIntradayGaps = false
        refreshMessage = nil
        refreshingSymbol = symbol
        rangeTask = Task {
            let result = await refreshRange(symbol, issue)
            guard !Task.isCancelled else { return }
            refreshingSymbol = nil
            refreshMessage = symbol + " · " + result.label(chinese)
        }
    }

    private var rangeAction: ((String, IntradayAlertCoverage.Issue) -> Void)? {
        guard refreshRange != nil else { return nil }
        return { symbol, issue in requestRange(symbol, issue) }
    }

    /// Eligibility is dated by the shown check (`report.checkedAt`), the same exchange-local rule `tickRanges` uses.
    private func automaticAction(_ report: IntradayAlertCoverage) -> ((String, IntradayAlertCoverage.Issue) -> Void)? {
        guard refreshRange != nil else { return nil }
        return { symbol, issue in
            guard PriceAlertStore.supportsAutomaticRange(quotes[symbol], at: report.checkedAt) else { return }
            store.enableRange(symbol, issue: issue)
        }
    }

    private func automaticRangeSymbols(_ report: IntradayAlertCoverage) -> Set<String> {
        Set(quotes.filter { PriceAlertStore.supportsAutomaticRange($0.value, at: report.checkedAt) }.keys)
    }

    @ViewBuilder private var intradayStatus: some View {
        if store.state.trackIntraday || store.state.trackExtremes {
            if store.state.paused {
                Text(tr("All paused", "全部暂停中")).font(.caption).foregroundStyle(.orange)
            } else if store.archiveLocked {
                Text(tr("Monitoring unavailable until storage recovers", "存储恢复前暂停监控")).font(.caption).foregroundStyle(.orange)
            } else if let report = store.intradayCoverage {
                HStack(spacing: 10) {
                    Text("\(tr("Checked", "上次检查")) \(report.checkedAt, style: .time)")
                    if store.state.trackIntraday { Text(tr("Moves ", "涨跌幅 ") + "\(report.moves)/\(report.total)") }
                    if store.state.trackExtremes { Text(tr("YTD ", "年内突破 ") + "\(report.extremes)/\(report.total)") }
                    Spacer(minLength: 0)
                    if !report.skipped.isEmpty || !report.rangeSkipped.isEmpty {
                        Button(tr("Skipped…", "未检查原因…")) { showIntradayGaps = true }
                            .buttonStyle(.link)
                            .disabled(refreshingSymbol != nil)
                            .popover(isPresented: $showIntradayGaps) {
                                LiveIntradayGaps(store: store, refresh: rangeAction, automate: automaticAction(report),
                                                 automatable: automaticRangeSymbols(report), report: report, chinese: chinese)
                            }
                    }
                }.font(.caption.monospacedDigit())
            } else {
                Text(tr("Waiting for the next check", "等待下一次检查")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var rulesPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Toggle(tr("Intraday moves", "盘中涨跌幅"), isOn: Binding(
                    get: { store.state.trackIntraday },
                    set: { store.setIntraday(enabled: $0, threshold: store.state.intradayThreshold, recheck: recheckIntraday) }))
                Spacer()
                Stepper("≥ \(store.state.intradayThreshold)%", value: Binding(
                    get: { store.state.intradayThreshold },
                    set: { store.setIntraday(enabled: store.state.trackIntraday, threshold: $0, recheck: recheckIntraday) }), in: 1...30)
                    .disabled(!store.state.trackIntraday).fixedSize()
                    .accessibilityLabel(tr("Intraday threshold", "盘中涨跌幅阈值"))
            }
            Toggle(tr("Intraday YTD highs and lows", "盘中年内新高与新低"), isOn: Binding(
                get: { store.state.trackExtremes }, set: { store.setIntradayExtremes($0, recheck: recheckIntraday) }))
                .help(tr("Requires the prior year-end close and all earlier sessions this year (at least 20) with highs and lows.",
                         "需要上年末收盘价与今年此前全部交易日的高低价，至少 20 日。"))
            Text(tr("Changes recheck cached regular-session quotes up to 10 minutes old. Once per direction per trading day.",
                    "修改后立即复查 10 分钟内的常规时段报价。每个交易日涨跌各提醒一次。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            intradayStatus
            if !store.automaticRanges.isEmpty {
                HStack {
                    Menu(tr("Auto refresh · last result", "本次自动补拉 · 上次结果") + " · \(store.automaticRanges.count)/8") {
                        ForEach(store.automaticRanges.sorted(), id: \.self) { name in
                            Menu(name + " · " + (store.rangeResults[name]?.label(chinese) ?? tr("Waiting for a gap", "等待符合条件的缺口"))) {
                                Button(tr("Stop auto refresh for ", "停止自动补拉 ") + name) { store.stopRange(name) }
                            }
                        }
                    }.fixedSize()
                    Button(tr("Stop all", "全部停止")) { store.stopRanges() }
                }.controlSize(.small)
            }
            if let refreshingSymbol {
                Text(refreshingSymbol + tr(" · Refreshing daily history…", " · 正在补拉日线…")).font(.caption)
            } else if let refreshMessage {
                HStack {
                    Text(refreshMessage).font(.caption)
                    Button { self.refreshMessage = nil } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.plain).accessibilityLabel(tr("Dismiss", "关闭"))
                }
            }
            Divider()
            Text(tr("Closing price rules", "收盘价规则")).font(.headline)
            if symbols.isEmpty {
                placeholder(tr("Add holdings to the Personal workspace to create alerts.",
                               "请先在个人工作区添加持仓，再创建提醒。"))
            } else {
                form
                if store.rules.isEmpty {
                    placeholder(tr("Add a price rule above to monitor daily closes.",
                                   "在上方添加价格规则，监控每日收盘价。"))
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) { ForEach(store.rules) { ruleRow($0) } }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(.background.secondary, in: .rect(cornerRadius: 14))
    }

    private var candidate: AlertRule? {
        guard scope.listed.contains(symbol), !symbol.contains("/"), !symbol.hasPrefix("^"), quote(symbol)?.isIndex != true else { return nil }
        let rule = AlertRule(symbol: symbol, kind: kind, threshold: draft?.value(for: thresholdField) ?? 0,
                             priceCurrency: quote(symbol)?.currency)
        return rule.isValid ? rule : nil
    }

    private var valid: Bool { candidate.map { !store.containsRule($0) } ?? false }

    private var form: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    rulePickers
                    thresholdControls
                    addButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    rulePickers
                    HStack(spacing: 10) {
                        thresholdControls
                        addButton
                    }
                }
            }
            TimelineView(.periodic(from: .now, by: 60)) { clock in
                Text(hint(at: previewTime ?? clock.date)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if scope.listed.contains(symbol), !scope.selected.contains(symbol) {
                Text(tr("You can save this rule. Include 0-share symbols to check it.", "可先保存规则。开启“包含零股关注”后才会检查此标的。"))
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private var rulePickers: some View {
        HStack(spacing: 10) {
            Picker(tr("Symbol", "代码"), selection: $symbol) {
                ForEach(symbols, id: \.self) { Text($0).tag($0) }
            }
            .frame(width: 170)
            Picker(tr("Rule", "条件"), selection: $kind) {
                ForEach(AlertKind.allCases, id: \.self) { Text($0.title(chinese)).tag($0) }
            }
            .frame(width: 210)
        }
    }

    private var thresholdControls: some View {
        HStack(spacing: 5) {
            if kind.isBreakout {
                Text(tr("No threshold", "无需阈值")).foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
            } else {
                let field = thresholdField
                let input = Binding<Double?>(get: { draft?.value(for: field) }, set: { value in
                    guard field == thresholdField else { return }
                    draft = value.map { AlertThresholdDraft(field: field, value: $0) }
                })
                TextField(kind.isPercent ? tr("Percent", "百分比") : tr("Price", "价格"), value: input, format: .number)
                    .id(field)
                    .textFieldStyle(.roundedBorder).frame(width: 90)
                Text(kind.isPercent ? "%" : (quote(symbol)?.currency ?? "")).foregroundStyle(.secondary)
            }
        }
    }

    private var addButton: some View {
        Button(tr("Add", "添加")) { add() }
            .help(tr("Adding checks this rule against cached closes unless all rules are paused. It may trigger an alert.", "添加后用缓存收盘价检查新规则，可能触发提醒。全部暂停时不检查。"))
            .buttonStyle(.borderedProminent)
            .disabled(!valid)
            .keyboardShortcut(.defaultAction)
            .fixedSize()
    }

    /// Today's KRX session, or the session whose close the form compares, with its regular hours and close
    /// confirmation read from `TradingSchedule` (exchange-local HH:mm). Nil outside the covered year.
    private func seoulHours(_ q: QuoteHistory, at now: Date) -> (day: String, open: String, close: String, confirm: String)? {
        guard let scope = SessionDaily(q, at: now),
              let day = scope.table.isSession(scope.today) ? scope.today : scope.expectedDay(q, at: now),
              let open = TradingSchedule.regularOpen(q, onMarketDay: day),
              let close = TradingSchedule.regularClose(q, onMarketDay: day),
              let confirm = TradingSchedule.closeConfirmation(q, onMarketDay: day),
              let zone = TimeZone(identifier: q.timezone) else { return nil }
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = zone
        clock.dateFormat = "HH:mm"
        return (day, clock.string(from: open), clock.string(from: close), clock.string(from: confirm))
    }

    private func hint(at now: Date) -> String {
        if let candidate, store.containsRule(candidate) {
            return tr("This rule already exists. Review it in the list below.", "已有相同规则，请在下方列表中查看。")
        }
        if symbol.hasPrefix("^") || quote(symbol)?.isIndex == true { return tr("Index points are watch-only. Price alerts are unavailable.", "指数点位仅作关注，暂不支持价格提醒。") }
        if symbol.contains("/") { return tr("Currency pairs lack a confirmed equity close. Price alerts are unavailable.", "货币对没有经确认的股票收盘价，暂不支持价格提醒。") }
        var text = kind.isBreakout
            ? tr("Fires when the latest close beats every earlier close this year. Needs the prior year-end close and 20 sessions.",
                 "最新收盘价超过今年此前全部收盘价时触发。需要上年末收盘价和至少 20 个交易日。")
            : kind.isPercent
            ? tr("Compares the latest daily close with the previous close.", "比较最新日收盘价与前一日收盘价。")
            : quote(symbol) == nil
            ? tr("The first verified close sets the threshold currency.", "首个通过校验的收盘价将确定阈值币种。")
            : tr("Fires when the daily close crosses the price.", "日收盘价穿越该价格时触发。")
        if let q = quote(symbol), AlertEvaluator.usesSessionCloses(q) {
            switch q.timezone {
            case "Asia/Tokyo":
                text += " " + tr("Tokyo 2026–2027: adjacent sessions follow the JPX holiday calendar. Holiday and weekend placeholder bars are ignored.",
                                 "东京 2026–2027：按日本交易所（JPX）休市日历核对相邻交易日，忽略休市和周末占位日线。")
            case "Asia/Hong_Kong":
                text += " " + tr("Hong Kong 2026–2027: adjacent sessions follow the HKEX holiday list; half days trade mornings only. A close counts from 16:11, or 12:11 on a half day, after the closing auction. Holiday and weekend placeholder bars are ignored.",
                                 "香港 2026–2027：按港交所（HKEX）假期表核对相邻交易日，半日市仅上午交易；收盘竞价结束后才确认收盘（16:11，半日市 12:11）。忽略休市和周末占位日线。")
            case "Asia/Taipei":
                text += " " + tr("Taipei 2026–2027: adjacent sessions follow the TWSE holiday schedule (09:00–13:30, no lunch break). A close counts from 13:31. Holiday and weekend placeholder bars are ignored.",
                                 "台北 2026–2027：按台湾证券交易所（TWSE）休市日历核对相邻交易日（09:00–13:30，午间不休市）；13:31 起确认收盘。忽略休市和周末占位日线。")
            case "Asia/Seoul":
                // KRX hours vary by day (delayed opening on 2026-01-02, exam day 2026-11-19), so the clock times come
                // from TradingSchedule for the session the form refers to rather than from fixed text.
                text += " " + tr("Seoul 2026: adjacent sessions follow the KRX holiday calendar (no lunch break).",
                                 "首尔 2026：按韩国交易所（KRX）休市日历核对相邻交易日（午间不休市）。")
                if let hours = seoulHours(q, at: now) {
                    text += tr(" \(hours.day) trades \(hours.open)–\(hours.close); its close counts from \(hours.confirm).",
                               "\(hours.day) 交易时段 \(hours.open)–\(hours.close)，\(hours.confirm) 起确认收盘。")
                }
                text += " " + tr("Holiday and weekend placeholder bars are ignored.", "忽略休市和周末占位日线。")
            case "Asia/Shanghai":
                text += " " + tr("Shanghai 2026: adjacent sessions follow the SSE closure list. Closure and weekend placeholder bars are ignored.",
                                 "上海 2026：按上交所休市表核对相邻交易日，忽略休市和周末占位日线。")
            default:
                // A future session table without its own note names no exchange rather than borrowing another one's.
                text += " " + tr("Adjacent sessions follow this exchange's holiday calendar. Holiday and weekend placeholder bars are ignored.",
                                 "按本交易所休市日历核对相邻交易日，忽略休市和周末占位日线。")
            }
        }
        // The label and the evaluation read the same bar, so a closure placeholder is never shown as the latest close.
        if let q = quote(symbol), !q.bars.isEmpty {
            let check = AlertEvaluator.closeCheck(q, now: now)
            let issue = check.issue
            if let last = check.shown, last.close.isFinite && last.close > 0 {
                let label = issue == nil ? tr("Latest close", "最新收盘") : tr("Cached daily bar", "缓存日线")
                text += " " + label + " " + PriceAlertStore.formatted(last.close) + " " + q.currency + " (" + last.day + ")"
            }
            if let issue {
                text += " · " + issue.title(chinese)
                if case let .missingPriorClose(day) = issue { text += " " + day }
            }
        }
        return text
    }

    private func add() {
        guard let candidate else { return }
        if store.addAndCheck(candidate, positions: positions, quotes: quotes, now: .now) {
            draft = nil
        }
    }

    private func ruleRow(_ rule: AlertRule) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { rule.enabled }, set: { enabled in
                store.setEnabled(rule.id, enabled) {
                    store.evaluate(positions: positions, quotes: quotes, now: .now, only: rule.id)
                }
            }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                .accessibilityLabel(rule.symbol + tr(" closing rule", " 收盘规则"))
                .help(tr("Enabling rechecks this rule against cached closes and may trigger an alert.", "启用后用缓存收盘价复查本条规则，可能触发提醒。"))
            Text(rule.symbol).font(.body.weight(.semibold).monospaced()).frame(width: 80, alignment: .leading)
            Text(PriceAlertStore.describe(kind: rule.kind, threshold: rule.threshold,
                                          currency: rule.priceCurrency ?? quote(rule.symbol)?.currency, chinese: chinese))
                .lineLimit(2).fixedSize(horizontal: false, vertical: true).help(PriceAlertStore.describe(
                    kind: rule.kind, threshold: rule.threshold, currency: rule.priceCurrency ?? quote(rule.symbol)?.currency, chinese: chinese))
            Spacer(minLength: 8)
            status(rule)
            Button { store.remove(rule.id) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help(tr("Delete rule", "删除规则"))
                .accessibilityLabel(tr("Delete rule", "删除规则"))
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: 9))
        .opacity(rule.enabled ? 1 : 0.55)
    }

    @ViewBuilder private func status(_ rule: AlertRule) -> some View {
        if store.state.paused {
            Text(tr("All paused", "全部暂停中")).font(.caption).foregroundStyle(.orange)
        } else if !rule.enabled {
            Text(tr("Paused", "已暂停")).font(.caption).foregroundStyle(.secondary)
        } else if !scope.listed.contains(rule.symbol) {
            Text(tr("Removed from watchlist", "已从自选移除")).font(.caption).foregroundStyle(.secondary)
        } else if !scope.selected.contains(rule.symbol) {
            Text(tr("Watch-only excluded", "未包含零股关注")).font(.caption).foregroundStyle(.secondary)
        } else if store.skipped[rule.id] == .notHeld {
            Text(tr("Awaiting next check", "等待下次检查")).font(.caption).foregroundStyle(.secondary)
        } else if let saved = rule.priceCurrency, let live = quote(rule.symbol)?.currency, rule.usesPrice, saved != live {
            VStack(alignment: .trailing, spacing: 1) {
                Text(saved + " → " + live)
                Text(tr("Not checked", "未判断"))
            }.font(.caption).foregroundStyle(.orange).fixedSize()
                .help(tr("Review the currency and recreate the rule if needed.", "请核对币种，必要时重新创建规则。"))
        } else if case let .missingPriorClose(day) = store.skipped[rule.id] {
            VStack(alignment: .trailing, spacing: 1) {
                Text(tr("Missing prior close", "缺前收，未判断"))
                Text(day).monospacedDigit()
            }.font(.caption).foregroundStyle(.orange).fixedSize()
                .accessibilityElement(children: .combine)
                .accessibilityLabel(AlertSkip.missingPriorClose(day: day).title(chinese) + " · " + day)
        } else if let skip = store.skipped[rule.id] {
            Label(skip.title(chinese), systemImage: skip == .stale ? "clock.badge.exclamationmark" : "minus.circle")
                .font(.caption).foregroundStyle(skip == .stale ? .orange : .secondary)
        } else if store.evaluatedRules.contains(rule.id) {
            Text(tr("Watching", "监控中")).font(.caption).foregroundStyle(.green)
        } else {
            Text(tr("Waiting for quotes", "等待行情")).font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Log

    enum HistoryCategory: CaseIterable {
        case all, price, news, earnings, research, feed

        func label(_ chinese: Bool) -> String {
            switch self {
            case .all: chinese ? "全部类别" : "All types"
            case .price: chinese ? "价格" : "Prices"
            case .news: chinese ? "重要新闻" : "News"
            case .earnings: chinese ? "财报" : "Earnings"
            case .research: chinese ? "研究立场" : "Research"
            case .feed: chinese ? "订阅故障" : "Feed failures"
            }
        }
    }

    enum Entry: Identifiable {
        var category: HistoryCategory {
            switch self {
            case .price: .price
            case .news: .news
            case .research: .research
            case .feed: .feed
            case .earnings: .earnings
            }
        }

        /// Filters type, date and unread state before the 100-row cap, so hidden older rows never crowd out matches.
        static func visible(_ records: [Entry], category: HistoryCategory, allDates: Bool, now: Date, unreadOnly: Bool = false) -> [Entry] {
            let cutoff = now.addingTimeInterval(-7 * 86400)
            let matches = records.filter {
                (category == .all || $0.category == category) && (allDates || ($0.time > cutoff && $0.time <= now)) && (!unreadOnly || $0.unread)
            }
                .sorted { $0.time == $1.time ? $0.id < $1.id : $0.time > $1.time }
            return allDates ? matches : Array(matches.prefix(100))
        }
        case price(AlertEvent), research(StanceChange), feed(FeedWarning), news(NewsAlert), earnings(EarningsAlert)
        var id: String {
            switch self { case .price(let e): "price:" + e.id; case .research(let e): "research:" + e.id; case .feed(let e): "feed:" + e.id; case .news(let e): "news:" + e.id; case .earnings(let e): "earnings:" + e.id }
        }
        var time: Date {
            switch self { case .price(let e): e.firedAt; case .research(let e): e.time; case .feed(let e): e.time; case .news(let e): e.time; case .earnings(let e): e.time }
        }
        /// Price events store read as nil; the other four types use false.
        var unread: Bool {
            switch self { case .price(let e): e.unread == true; case .research(let e): e.unread; case .feed(let e): e.unread; case .news(let e): e.unread; case .earnings(let e): e.unread }
        }
    }

    private var history: [Entry] {
        var records = store.log.map(Entry.price)
        records += store.state.research.log.map(Entry.research)
        records += store.state.feeds.log.map(Entry.feed)
        records += store.state.headlines.log.map(Entry.news)
        records += store.state.earnings.log.map(Entry.earnings)
        return records
    }

    private func logPane(at now: Date) -> some View {
        let records = history
        let visible = Entry.visible(records, category: historyCategory, allDates: allDates, now: now, unreadOnly: unreadOnly)
        let unreadTotal = records.count { $0.unread }
        // Snapshot of the rows on screen; Mark shown read never touches anything else.
        let shownUnread = Set(visible.filter(\.unread).map(\.id))
        let hiddenUnread = unreadTotal - shownUnread.count
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("Alert history", "提醒历史")).font(.headline)
                Spacer()
                Button(tr("Mark shown read", "标记当前显示为已读")) { store.markRead(only: shownUnread) }
                    .buttonStyle(.borderless).disabled(shownUnread.isEmpty)
                    .help(tr("Only unread alerts currently listed below.", "仅处理下方当前列出的未读提醒。"))
                Menu {
                    Button(tr("Mark all read · all dates and types", "全部标为已读 · 所有日期和类别")) { store.markRead() }
                        .disabled(unreadTotal == 0)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(tr("More history actions", "更多历史操作"))
                .accessibilityLabel(tr("More history actions", "更多历史操作"))
                Button(tr("Clear all…", "清空全部…")) { confirmingClear = true }
                    .buttonStyle(.borderless).disabled(records.isEmpty || store.archiveLocked)
                    .confirmationDialog(tr("Clear all alert history?", "清空全部提醒历史？"), isPresented: $confirmingClear, titleVisibility: .visible) {
                        Button(tr("Clear all history", "清空全部历史"), role: .destructive) { store.clearLog() }
                        Button(tr("Cancel", "取消"), role: .cancel) {}
                    } message: {
                        Text(tr("Includes all dates and categories, even hidden alerts. Rules stay in place.", "包括所有日期和类别中未显示的提醒。预警规则将保留。"))
                    }
            }
            Toggle(tr("Research stance changes · in app only", "研究立场变化 · 仅应用内"), isOn: Binding(
                get: { store.state.research.enabled }, set: { store.setResearchAlerts($0) }))
                .disabled(store.archiveLocked)
                .help(tr("First check establishes a baseline. Rechecked when Research closes.", "首次检查仅记录基线，关闭研究窗口后重新检查。"))
            Toggle(tr("3 consecutive feed failures · in app only", "订阅连续失败 3 次 · 仅应用内"), isOn: Binding(
                get: { store.state.feeds.enabled }, set: { store.setFeedWarnings($0) }))
                .disabled(store.archiveLocked)
            Toggle(tr("High-priority news · in app only", "重要新闻 · 仅应用内"), isOn: Binding(
                get: { store.state.headlines.enabled }, set: { store.setNewsAlerts($0) }))
                .disabled(store.archiveLocked)
                .help(tr("Matches explicit codes like $AAPL in recently ranked headlines. No new requests.",
                         "仅在近期已排序的原始标题中匹配 $AAPL 等明确代码，不发起新请求。"))
            Toggle(tr("Earnings schedule and results · in app only", "财报预告与新结果 · 仅应用内"), isOn: Binding(
                get: { store.state.earnings.enabled }, set: { store.setEarningsAlerts($0) }))
                .disabled(store.archiveLocked)
                .help(tr("Uses supplied release and call times or a session estimate for the next 24 hours.",
                         "未来 24 小时内按已填发布、会议时间或时段估算提醒。"))
            HStack(spacing: 8) {
                Picker(tr("Alert type", "提醒类别"), selection: $historyCategory) {
                    ForEach(HistoryCategory.allCases, id: \.self) { type in Text(type.label(chinese)).tag(type) }
                }.labelsHidden().frame(maxWidth: 139)
                Picker(tr("History range", "历史范围"), selection: $allDates) {
                    Text(tr("7 days · 100 max", "近 7 天 · 最多 100 条")).tag(false)
                    Text(tr("All dates", "全部日期")).tag(true)
                }.pickerStyle(.segmented).labelsHidden()
                Text("\(visible.count)/\(records.count)").font(.caption.monospacedDigit()).fixedSize()
                    .help(tr("Shown / all retained alerts", "当前显示 / 全部保留的提醒"))
            }.controlSize(.small)
            HStack(spacing: 8) {
                Toggle(tr("Unread only", "只看未读"), isOn: $unreadOnly).toggleStyle(.checkbox).fixedSize()
                Text(tr("\(unreadTotal) unread in total", "共 \(unreadTotal) 条未读")).monospacedDigit().foregroundStyle(.secondary)
                    .help(tr("Across all dates and types", "包括所有日期和类别"))
                Spacer(minLength: 0)
                if hiddenUnread > 0 {
                    Button(tr("\(hiddenUnread) hidden · show all unread", "\(hiddenUnread) 条未显示 · 查看全部未读")) {
                        unreadOnly = true; historyCategory = .all; allDates = true
                    }
                    .buttonStyle(.link)
                    .help(tr("Shows unread alerts from all dates and types.", "显示所有日期和类别的未读提醒。"))
                }
            }.font(.caption).controlSize(.small)
            if records.isEmpty {
                placeholder(tr("New alerts appear here when a rule or event matches.",
                               "规则或事件触发后，提醒会显示在这里。"))
            } else if visible.isEmpty {
                placeholder(unreadOnly ? tr("No unread alerts match this type and time range.", "当前类别和时间范围内没有未读提醒。")
                            : tr("No alerts match this type and time range.", "当前类别和时间范围内没有提醒。"))
                Button(tr("Show all retained alerts", "查看全部保留的提醒")) { unreadOnly = false; historyCategory = .all; allDates = true }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(visible) { entry in
                            switch entry {
                            case .price(let event): logRow(event)
                            case .earnings(let alert):
                                VStack(alignment: .leading, spacing: 3) {
                                    Text((alert.unread ? "● " : "") + alert.symbol + tr(" · Earnings", " · 财报") + (alert.result?.period.map { " · " + $0 } ?? "")).bold()
                                    if let result = alert.result {
                                        Text(result.comparison(chinese)).fixedSize(horizontal: false, vertical: true)
                                        Text(tr("At alert time · ", "提醒时 · ") + result.source.label(chinese: chinese))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    if let estimate = alert.estimate {
                                        switch alert.scheduleKind {
                                        case .release: Text(tr("Scheduled release · local time", "计划发布 · 本地时间"))
                                        case .call: Text(tr("Conference call · local time", "电话会议 · 本地时间"))
                                        default: Text(tr("Estimated release · local time", "预计发布 · 本地时间"))
                                        }
                                        Text(estimate, format: .dateTime.month().day().hour().minute())
                                    } else if let at = alert.publishedAt {
                                        Text(tr("Published · supplied time shown locally", "实际公布 · 按所填时间换算为本地时间"))
                                        Text(at, format: .dateTime.month().day().hour().minute())
                                    } else {
                                        Text(tr("Result saved for ", "已收录财报 · ") + alert.day)
                                        Text(alert.time, style: .time).font(.caption).foregroundStyle(.secondary)
                                    }
                                    if let openReport {
                                        Button(alert.actionLabel(chinese: chinese)) {
                                            unavailableReport = openReport(alert) ? nil : alert.id
                                        }.buttonStyle(.link).font(.caption)
                                        if unavailableReport == alert.id {
                                            Text(tr("No unique match. Check the current calendar.", "未找到唯一匹配的条目，请核对最新财报日历。"))
                                                .font(.caption).foregroundStyle(.orange)
                                        }
                                    }
                                }.padding(8)
                            case .news(let alert):
                                VStack(alignment: .leading, spacing: 3) {
                                    Text((alert.unread ? "● " : "") + alert.symbol + tr(" · Important news", " · 重要新闻")).bold()
                                    Text(verbatim: alert.headline).lineLimit(2).help(alert.headline)
                                    HStack {
                                        Text(alert.time, format: .dateTime.year().month().day().hour().minute()).foregroundStyle(.secondary)
                                        if let openNews, let target = news?.alertTarget(alert, ranked: newsEvents) ?? alert.target(ranked: newsEvents, saved: []) {
                                            Button(target == .saved(alert.id) ? tr("Open saved event", "查看收藏事件") : tr("Open news event", "查看新闻事件")) {
                                                openNews(alert, target)
                                            }.buttonStyle(.link)
                                        } else {
                                            Text(tr("Event unavailable", "事件已不可用")).foregroundStyle(.secondary)
                                        }
                                    }.font(.caption)
                                }.padding(8)
                            case .feed(let warning):
                                VStack(alignment: .leading, spacing: 3) {
                                    Text((warning.unread ? "● " : "") + warning.host).bold().lineLimit(1)
                                    Text(tr("\(warning.count) consecutive failures at alert time", "提醒时连续失败 \(warning.count) 次"))
                                    if let news, let target = news.retryTarget(warning) {
                                        Button(tr("Retry feed · \(target.count) failures…", "重试订阅 · 当前失败 \(target.count) 次…")) { retry = target }
                                            .buttonStyle(.link).disabled(news.isRefreshing)
                                    } else {
                                        Text(tr("Check current status in Data Health", "可在数据健康中核对当前状态")).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Text(warning.time, style: .date).font(.caption).foregroundStyle(.secondary)
                                }.padding(8)
                            case .research(let change):
                                VStack(alignment: .leading, spacing: 3) {
                                    Text((change.unread ? "● " : "") + change.symbol + tr(" · Research", " · 研究立场")).bold()
                                    Text(change.previous.label(chinese: chinese) + " → " + change.current.label(chinese: chinese))
                                    HStack {
                                        Text(change.day).foregroundStyle(.secondary)
                                        if let openVerdict {
                                            Button(tr("Open research verdict", "查看研究判断")) { openVerdict(change) }.buttonStyle(.link)
                                        }
                                    }.font(.caption)
                                }.padding(8)
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(.background.secondary, in: .rect(cornerRadius: 14))
    }

    private func logRow(_ event: AlertEvent) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                if event.unread == true {
                    Image(systemName: "circle.fill")
                        .font(.system(size: 6)).foregroundStyle(.tint)
                        .accessibilityLabel(tr("Unread", "未读"))
                }
                Text(event.symbol).font(.body.weight(.semibold).monospaced())
                if event.tradeTime != nil { Text(tr("Intraday", "盘中")).font(.caption).foregroundStyle(.tint) }
                Text(PriceAlertStore.condition(event, chinese: chinese))
                Spacer()
                if event.quiet {
                    Label(tr("Quiet", "免打扰"), systemImage: "moon").font(.caption).foregroundStyle(.secondary)
                } else if event.notified {
                    Label(tr("Submitted", "已提交"), systemImage: "bell").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 12) {
                Text(event.day)
                Text(PriceAlertStore.formatted(event.previousClose) + " → " + PriceAlertStore.formatted(event.close)
                     + " " + event.currency)
                Text((event.percent >= 0 ? "+" : "") + PriceAlertStore.formatted(event.percent) + "%")
                    .foregroundStyle(event.percent >= 0 ? .green : .red)
                Spacer(minLength: 4)
                Text(event.tradeTime ?? event.firedAt, format: .dateTime.month().day().hour().minute())
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            if let level = event.level, let sessions = event.sessions {
                Text((event.kind == .yearHigh ? tr("prior high", "此前高点") : tr("prior low", "此前低点"))
                     + " " + PriceAlertStore.formatted(level) + " · " + "\(sessions)" + tr("d", "日"))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            if let openPrice {
                Group {
                    switch event.target(positions: positions, quotes: quotes) {
                    case .available:
                        Button(tr("Open current market view", "查看当前行情")) { openPrice(event) }.buttonStyle(.link)
                    case .removed:
                        Text(tr("No longer on the watchlist", "已从自选移除")).foregroundStyle(.secondary)
                    case .mismatch:
                        Text(tr("Listing or currency changed. Check the watchlist.", "上市代码或币种已变化，请核对自选。")).foregroundStyle(.orange)
                    }
                }.font(.caption)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: 9))
    }

    private func placeholder(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 80)
            .multilineTextAlignment(.center)
    }
}
