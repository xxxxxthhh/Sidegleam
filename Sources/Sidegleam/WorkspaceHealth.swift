import SwiftUI

enum WorkspaceTool: String, Identifiable, CaseIterable {
    case briefing, research, health
    var id: String { rawValue }
    func name(_ chinese: Bool) -> String {
        switch self {
        case .briefing: chinese ? "交易简报" : "Session briefings"
        case .research: chinese ? "研究与宏观" : "Research & macro"
        case .health: chinese ? "数据健康" : "Data health"
        }
    }
    var icon: String {
        switch self {
        case .briefing: "text.book.closed"
        case .research: "doc.text.magnifyingglass"
        case .health: "waveform.path.ecg"
        }
    }
}

/// Read-only count of the explicit faults Data health already explains, shared by the tools menu and the page header.
/// Watchlist symbols with a daily failure, a plan restriction or a current-session intraday failure count once each;
/// subscribed News sources with an unresolved failure run count per source; each damaged local store counts once.
/// This session's automatic Research check paused after a failed fetch or a conflicting export counts once, and the
/// hourly Earnings calendar refresh stopped by its provider or calendar storage counts once. Neither means saved research
/// or earnings data is damaged; a removed target, a manual stop, an idle, busy or waiting check adds nothing, and an
/// Earnings storage stop is never also counted as a local store.
/// Each of this session's three Earnings tasks counts at most once: the after-hours retry or tracking stopped by a failure
/// or a basis mismatch, the daily history run stopped by a failure or holding close mismatches (still running or ended),
/// and the first-close or peer close refresh stopped by a failure. Empty results, expiry, limits, changes, partial saves
/// and a user stop add nothing; Dismiss on the Earnings page or a restart clears them.
/// No positions, closed markets, missing history or limited calendars add nothing. Nothing here loads or fetches.
struct WorkspaceHealthIssues: Equatable {
    enum Archive: CaseIterable { case markets, news, alerts, briefings
        func name(_ chinese: Bool) -> String {
            switch self {
            case .markets: chinese ? "行情" : "Markets"
            case .news: chinese ? "新闻" : "News"
            case .alerts: chinese ? "预警" : "Alerts"
            case .briefings: chinese ? "简报" : "Briefings"
            }
        }
    }
    /// One faulted Earnings task of this session, counted once however many sessions or listings it holds.
    enum EarningsTask: Equatable {
        /// After-hours retry or tracking stopped after a failure, or on regular and daily closes differing by over 25%.
        case retry(basisMismatch: Bool)
        /// Daily history run: stopped by a failure, holding close mismatches, and whether it is still running.
        case daily(failed: Bool, conflicts: Bool, running: Bool)
        /// First-close refresh stopped after a failed request; `peers` for a peer-window refresh.
        case close(peers: Bool)
        /// A daily run still going with close mismatches; never shown as stopped.
        var running: Bool {
            guard case let .daily(failed, _, running) = self else { return false }
            return running && !failed
        }
    }
    var symbols = 0
    var feeds = 0
    var archives: [Archive] = []
    /// Why this session's automatic Research check is paused; nil when it is not paused.
    var researchPause: ResearchPolling.Pause?
    /// Why this session's hourly Earnings calendar refresh stopped; only provider and storage stops are kept.
    var earningsHalt: EarningsPolling.Halt?
    /// Faulted Earnings tasks in retry, daily, close order; at most one each.
    var earningsTasks: [EarningsTask] = []
    var research: Int { researchPause == nil ? 0 : 1 }
    var earnings: Int { earningsHalt == nil ? 0 : 1 }
    var tasks: Int { earningsTasks.count }
    var total: Int { symbols + feeds + archives.count + research + earnings + tasks }

    @MainActor init(list: Watchlist? = nil, news: NewsStore? = nil, alerts: PriceAlertStore? = nil,
                    briefing: BriefingStore? = nil, research: ResearchPolling? = nil, earnings: EarningsPolling? = nil,
                    historyRetry: EarningsHistoryRetry? = nil, historyDaily: EarningsHistoryDaily? = nil,
                    closeRefresh: EarningsCloseRefresh? = nil,
                    at now: Date) {
        if let list {
            let watched = Set(list.positions.map(\.symbol))
            var flagged = list.failures.union(list.restricted).intersection(watched)
            // Only symbols holding a tick failure are checked; one from an earlier or closed session no longer counts.
            for symbol in list.tickFailures.keys where watched.contains(symbol) && list.currentTickFailure(symbol, at: now) != nil {
                flagged.insert(symbol)
            }
            symbols = flagged.count
            if list.damaged { archives.append(.markets) }
        }
        if let news {
            feeds = news.healthSources(failuresOnly: true).count
            if news.storageError != nil { archives.append(.news) }
        }
        if alerts?.storageError != nil { archives.append(.alerts) }
        if briefing?.storageError != nil { archives.append(.briefings) }
        researchPause = research?.paused
        // A running set has no halt; a removed target or a manual stop is not a fault.
        if let earnings, !earnings.active {
            switch earnings.halt {
            case .provider, .storage: earningsHalt = earnings.halt
            case .removed, nil: break
            }
        }
        // Only end states the task keeps until Dismiss or a restart; nothing here starts, stops or clears a task.
        switch historyRetry?.reason {
        case .failed: earningsTasks.append(.retry(basisMismatch: false))
        case .basisMismatch: earningsTasks.append(.retry(basisMismatch: true))
        default: break
        }
        if let historyDaily, historyDaily.reason == .failed || historyDaily.mismatches > 0 {
            earningsTasks.append(.daily(failed: historyDaily.reason == .failed, conflicts: historyDaily.mismatches > 0,
                                        running: historyDaily.active))
        }
        if let closeRefresh, closeRefresh.end == .failed {
            earningsTasks.append(.close(peers: closeRefresh.peerPlan != nil))
        }
    }

    /// "3 issues" alone, for the tools menu item; nil when nothing is flagged.
    func headline(_ chinese: Bool) -> String? {
        guard total > 0 else { return nil }
        return chinese ? "\(total) 项异常" : (total == 1 ? "1 issue" : "\(total) issues")
    }

    /// "3 issues · Symbols 1 · Feeds 1 · Local stores 1", zero parts omitted; nil when nothing is flagged.
    func summary(_ chinese: Bool) -> String? {
        guard let headline = headline(chinese) else { return nil }
        var parts = [headline]
        if symbols > 0 { parts.append((chinese ? "自选标的 " : "Symbols ") + String(symbols)) }
        if feeds > 0 { parts.append((chinese ? "新闻订阅 " : "Feeds ") + String(feeds)) }
        if !archives.isEmpty { parts.append((chinese ? "本地存档 " : "Local stores ") + String(archives.count)) }
        if research > 0 { parts.append((chinese ? "研究 " : "Research ") + String(research)) }
        if earnings > 0 { parts.append((chinese ? "财报日历 " : "Earnings calendar ") + String(earnings)) }
        if tasks > 0 { parts.append((chinese ? "财报盘后任务 " : "Post-earnings tasks ") + String(tasks)) }
        return parts.joined(separator: " · ")
    }

    /// Direct entries Data health offers for this session's stopped checks and faulted tasks, at most one each, in page
    /// order: Research & macro for a paused Research check, and one Earnings entry shared by the calendar refresh and all
    /// post-earnings tasks. Empty when none of them is flagged.
    var destinations: [HealthDestination] {
        (research > 0 ? [.research] : []) + (earnings + tasks > 0 ? [.earnings] : [])
    }
}

/// Where a Data health entry leads. Opening one only navigates: nothing is restarted, stopped, retried, dismissed or
/// cleared, no access or authorization changes, and nothing is loaded or fetched by the entry itself.
enum HealthDestination: Equatable, CaseIterable {
    /// Research & macro, opened fresh: no symbol, verdict, tracking item, stance alert or company card from earlier.
    case research
    /// The workspace Earnings page, whose top task area already holds the hourly calendar refresh and the after-hours
    /// retry, daily history and close refresh statuses with their own actions.
    case earnings
}

/// Text for this session's stopped automatic checks and faulted Earnings tasks: what stopped and why. No address, key or
/// raw error text is shown. `pointer` appends where to handle it, for a page without a direct entry; with an entry the
/// reason stands alone so it is not followed by a second direction.
enum HealthCheckLines {
    private static func t(_ chinese: Bool, _ en: String, _ zh: String) -> String { chinese ? zh : en }

    static func research(_ pause: ResearchPolling.Pause, chinese: Bool, pointer: Bool) -> String {
        switch pause {
        case .failed: t(chinese, "Research · automatic check paused this session after a failed fetch", "研究 · 本次自动检查因获取失败已暂停")
            + (pointer ? t(chinese, " · see Research & macro", " · 请到研究与宏观查看") : "")
        case .inconsistent: t(chinese, "Research · automatic check paused this session on a conflicting export", "研究 · 本次自动检查因导出版本冲突已暂停")
            + (pointer ? t(chinese, " · review in Research & macro", " · 请到研究与宏观核对") : "")
        }
    }

    static func earnings(_ halt: EarningsPolling.Halt, chinese: Bool, pointer: Bool) -> String {
        let why = switch halt {
        case .provider(.missingKey): t(chinese, "no provider key saved", "未保存服务商密钥")
        case .provider(.unauthorized), .provider(.planUnavailable): t(chinese, "key or plan not accepted", "密钥或套餐未获接受")
        case .provider(.rateLimited): t(chinese, "rate limited", "已限流")
        case .provider: t(chinese, "provider request did not succeed", "服务商请求未成功")
        case .storage, .removed: t(chinese, "calendar storage needs a check", "日历存储需要检查")
        }
        return t(chinese, "Earnings calendar · hourly refresh stopped this session (", "财报日历 · 本次每小时更新已停止（") + why
            + t(chinese, ")", "）") + (pointer ? t(chinese, " · see Earnings", "· 请到财报页处理") : "")
    }

    /// One line per faulted Earnings task, never per session or listing. A daily run that is still going is never called stopped.
    static func task(_ task: WorkspaceHealthIssues.EarningsTask, chinese: Bool, pointer: Bool) -> String {
        let mismatch = t(chinese, "regular and daily closes differ by over 25%", "五分钟线与日线收盘价相差超过 25%")
        switch task {
        case .retry(let basis):
            return t(chinese, "After-hours retry · stopped this session (", "盘后补齐 · 本次已停止（")
                + (basis ? mismatch : t(chinese, "check storage, key or coverage", "请检查存储、密钥或行情覆盖")) + t(chinese, ")", "）")
                + (pointer ? t(chinese, " · see Earnings", "· 请到财报页处理") : "")
        case let .daily(failed, conflicts, running):
            let skipped = t(chinese, "sessions skipped where ", "已跳过") + mismatch + t(chinese, "", "的场次")
            let state = failed ? t(chinese, "stopped this session (check access, storage or provider)", "本次已停止（请检查权限、存储或服务商）")
                : (running ? t(chinese, "still running", "仍在进行") : t(chinese, "ended", "已结束"))
            return t(chinese, "Daily history · ", "每日补拉 · ") + state + (conflicts ? t(chinese, "; ", "；") + skipped : "")
                + (pointer ? t(chinese, " · review in Earnings", " · 请到财报页核对") : "")
        case .close(let peers):
            return (peers ? t(chinese, "Peer closes", "同窗收盘") : t(chinese, "First close", "首日收盘"))
                + t(chinese, " · stopped this session after a failed request", " · 本次请求失败已停止")
                + (pointer ? t(chinese, " · check Markets", " · 请检查行情状态") : "")
        }
    }
}

/// Display-only times for one Data health market row, shared by the page, its previews and tests. Nothing here fetches,
/// schedules, stores or counts an issue.
enum HealthQuoteTimes {
    /// How a cached intraday quote relates to its listing's current session. Only `current` is ever shown as current.
    enum Tick: Equatable {
        /// `IntradayQuote.valid(for:at:)`: this segment's quote, inside the window and freshness limit.
        case current
        /// The morning session kept through the scheduled lunch break (`canReviewMorning`).
        case lunch
        /// The recorded regular session after its close, until the next open (`canReviewClose`).
        case closed
        /// An earlier segment or day, another phase, or a quote without a matching daily series. Kept as cache only;
        /// never shown as current and never counted as an issue.
        case cached
    }

    static func tick(_ tick: IntradayQuote, history: QuoteHistory?, at now: Date) -> Tick {
        guard let history, history.symbol == tick.symbol else { return .cached }
        if tick.valid(for: history, at: now) { return .current }
        if tick.canReviewMorning(for: history, at: now) { return .lunch }
        if tick.canReviewClose(for: history, at: now) { return .closed }
        return .cached
    }

    /// Short tag for a quote that is not current; nil for `current`.
    static func label(_ state: Tick, chinese: Bool) -> String? {
        switch state {
        case .current: nil
        case .lunch: chinese ? "午休前" : "Morning session"
        case .closed: chinese ? "已收盘" : "Session closed"
        case .cached: chinese ? "旧缓存" : "Old cache"
        }
    }

    /// Provider of the quote, read from the quote itself: Twelve Data one-minute bars (regular or extended hours) or the
    /// Alpaca overnight latest trade, delayed 15 minutes unless it came from BOATS.
    static func source(_ tick: IntradayQuote, chinese: Bool) -> String {
        switch tick.phase {
        case .overnight:
            tick.declaredDelay > 0 ? (chinese ? "Alpaca 夜盘 · 延迟 15 分钟" : "Alpaca overnight · delayed 15m")
                : (chinese ? "Alpaca 夜盘 · BOATS" : "Alpaca overnight · BOATS")
        case .preMarket, .afterHours: "Twelve Data · " + tick.phase.label(chinese: chinese) + " 1m"
        default: "Twelve Data · 1m"
        }
    }

    /// `2026-01-05 15:31:00 GMT+9` in the exchange zone. An unknown zone uses `local` and says so, so a local clock is
    /// never mistaken for exchange time.
    static func stamp(_ date: Date, zone: String, chinese: Bool, local: TimeZone = .current) -> String {
        let exchange = TimeZone(identifier: zone)
        let text = format(date, in: exchange ?? local)
        return exchange == nil ? text + localMark(chinese) : text
    }

    /// `2026-12-14 10:32:45 GMT+8 · local time`: this Mac's scheduling clock, used for automatic refresh times and provider
    /// rate-limit ends, always marked local so it is never read as an exchange quote time.
    static func localStamp(_ date: Date, chinese: Bool, local: TimeZone = .current) -> String {
        format(date, in: local) + localMark(chinese)
    }

    private static func localMark(_ chinese: Bool) -> String { chinese ? " · 本机时间" : " · local time" }

    private static func format(_ date: Date, in timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date) + " " + (timeZone.abbreviation(for: date) ?? timeZone.identifier)
    }

    /// Short state for the narrow schedule column: Manual, Due, an earlier overnight chance, or Scheduled. The time
    /// itself is on `scheduleLine`, so the column never has to fit a date.
    static func scheduleTag(_ plan: Watchlist.AutomaticRefresh?, at now: Date, chinese: Bool) -> String {
        guard let plan else { return chinese ? "手动" : "Manual" }
        if plan.at <= now {
            if plan.overnight { return chinese ? "夜盘待刷新" : "Overnight due" }
            return chinese ? "待刷新" : "Due"
        }
        return plan.overnight ? (chinese ? "夜盘可提前" : "Overnight sooner") : (chinese ? "已排期" : "Scheduled")
    }

    /// Full-width next automatic time with date, zone and the local mark; nil in manual mode or when due.
    static func scheduleLine(_ plan: Watchlist.AutomaticRefresh?, at now: Date, chinese: Bool, local: TimeZone = .current) -> String? {
        guard let plan, plan.at > now else { return nil }
        let head = plan.overnight
            ? (chinese ? "较早夜盘机会（Alpaca，沿用缓存日线，届时仍需符合条件）" : "Earlier overnight chance (Alpaca on cached daily, if still eligible)")
            : (chinese ? "下次自动刷新" : "Next automatic refresh")
        return head + " · " + localStamp(plan.at, chinese: chinese, local: local)
    }

    /// One provider cooldown line for the request header: who is limited, what waits, and until when on this Mac's clock.
    static func cooldownLine(alpaca: Bool, until: Date, chinese: Bool, local: TimeZone = .current) -> String {
        let what = alpaca ? (chinese ? "Alpaca 夜盘限流至 " : "Alpaca overnight rate limit until ")
            : (chinese ? "Twelve Data 日线与分时限流至 " : "Twelve Data daily and minute rate limit until ")
        return what + localStamp(until, chinese: chinese, local: local)
    }

    /// When a per-symbol Retry opens, on this Mac's clock: the time alone on the same local day, the full `localStamp`
    /// (date, zone, local mark) when it opens on a later local day. The full stamp is always the tooltip.
    static func retryWait(_ until: Date, now: Date, chinese: Bool, local: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = local
        guard calendar.isDate(until, inSameDayAs: now) else {
            return chinese ? localStamp(until, chinese: true, local: local) + " 后可重试"
                : "Retry after " + localStamp(until, chinese: false, local: local)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = local
        formatter.dateFormat = "HH:mm:ss"
        let time = formatter.string(from: until)
        return chinese ? "本机 " + time + " 后可重试" : "Retry after " + time + " local"
    }
}

/// One retryable Data health fault of a watchlist symbol: its daily series, or an intraday failure in the listing's
/// current session (an earlier or closed session never qualifies). Daily and intraday are independent rows with their own
/// cooldowns; the symbol still counts once in `WorkspaceHealthIssues`. Read only: Retry runs the same single-symbol
/// `Watchlist.retryFailedDaily` / `retryFailedTick` calls and access as Markets, with no new schedule.
struct HealthRetry: Equatable {
    enum Kind: Hashable { case daily, intraday }
    let kind: Kind
    let failure: MarketFailure
    /// Symbol backoff or provider cooldown end; nil once Retry may start.
    let until: Date?
    /// False during the cooldown, while any market fetch or Health retry runs, or when the market archive is damaged.
    let enabled: Bool

    /// Daily first, then intraday; empty for a healthy or removed symbol. `busy` is a Health retry already in flight.
    @MainActor static func rows(_ symbol: String, list: Watchlist, busy: Bool, at now: Date) -> [HealthRetry] {
        guard list.positions.contains(where: { $0.symbol == symbol }) else { return [] }
        let idle = !busy && !list.isRefreshing && !list.damaged
        var rows: [HealthRetry] = []
        if let failure = list.dailyFailures[symbol] {
            let until = list.dailyRetryAfter(symbol, at: now)
            rows.append(HealthRetry(kind: .daily, failure: failure, until: until, enabled: idle && until == nil))
        }
        if let failure = list.currentTickFailure(symbol, at: now) {
            let until = list.tickRetryAfter(symbol, at: now)
            rows.append(HealthRetry(kind: .intraday, failure: failure, until: until, enabled: idle && until == nil))
        }
        return rows
    }
}

struct WorkspaceHealth: View {
    let chinese: Bool
    let list: Watchlist
    let news: NewsStore
    let alerts: PriceAlertStore
    let briefing: BriefingStore
    let automatic: Bool
    let visible: Set<String>
    /// This session's automatic Research check and hourly Earnings calendar refresh, read only for their stop reason.
    var research: ResearchPolling? = nil
    var earnings: EarningsPolling? = nil
    /// This session's Earnings after-hours retry, daily history run and close refresh, read only for their end state.
    var historyRetry: EarningsHistoryRetry? = nil
    var historyDaily: EarningsHistoryDaily? = nil
    var closeRefresh: EarningsCloseRefresh? = nil
    /// Fixed page clock for offline previews. Live pages follow the timeline.
    var previewNow: Date? = nil
    /// This Mac's zone for automatic refresh times and provider cooldown ends; previews pin it.
    var localZone: TimeZone = .current
    /// Per-symbol Retry daily / Retry intraday, wired by the workspace to the same calls and access as Markets. Nil shows
    /// the fault rows without buttons.
    var retry: ((HealthRetry.Kind, String) async -> Void)? = nil
    /// Direct entries for this session's stopped checks and faulted tasks, wired by the workspace: Research & macro, and
    /// the Earnings page task area. They only navigate. Nil keeps the text hint on each reason and shows no button.
    var openResearch: (() -> Void)? = nil
    var openEarnings: (() -> Void)? = nil
    /// Page-local "Failures only" filter for News sources; starts off and is never saved.
    @State private var failuresOnly = false
    private struct Retrying: Equatable { let kind: HealthRetry.Kind; let symbol: String }
    /// The one Health retry in flight; every other Retry on the page waits for it.
    @State private var retrying: Retrying?

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private func time(_ date: Date, dateStyle: Date.FormatStyle.DateStyle = .abbreviated) -> String {
        date.formatted(Date.FormatStyle(date: dateStyle, time: .standard, locale: Locale(identifier: chinese ? "zh_CN" : "en_US")))
    }
    /// Exchange-local time with date, seconds and zone, e.g. `2026-01-05 15:31:00 GMT+9`; an unknown zone is marked local.
    private func exchangeTime(_ date: Date, zone: String) -> String {
        HealthQuoteTimes.stamp(date, zone: zone, chinese: chinese)
    }

    /// Intraday provider and quote time. Only a quote valid for the current segment is shown as current; a lunch-break
    /// morning, a closed session or an older cache is tagged and dimmed, and none of them counts as an issue.
    private func tickColumn(_ tick: IntradayQuote, history: QuoteHistory?, at now: Date) -> some View {
        let state = HealthQuoteTimes.tick(tick, history: history, at: now)
        let tag = HealthQuoteTimes.label(state, chinese: chinese)
        return VStack(alignment: .trailing) {
            Text(HealthQuoteTimes.source(tick, chinese: chinese) + (tag.map { " · " + $0 } ?? ""))
            Text(t("Quote ", "报价 ") + exchangeTime(tick.timestamp, zone: history?.timezone ?? "")).foregroundStyle(.secondary)
        }
        .foregroundStyle(state == .current ? .primary : .secondary)
        .lineLimit(1).minimumScaleFactor(0.8)
        .help(state == .current
              ? t("The provider’s quote is valid for the current session.", "该报价在当前交易段内有效。")
              : t("Retained for reference only. This quote does not count as a data issue.",
                  "这条报价仅供回看，不作为当前价，也不计入异常。"))
    }
    /// One compact fault line: the specific reason, what stays cached (its date and time are on the line above or in the
    /// quote column), when Retry opens on this Mac's clock, and a borderless single-symbol Retry. Its own one-second clock
    /// opens the button when the cooldown ends, as on Markets, without refreshing the whole page.
    private func retryRow(_ symbol: String, _ row: HealthRetry, at now: Date) -> some View {
        let daily = row.kind == .daily
        let kept = daily
            ? (list.quotes[symbol] == nil ? t("no cached daily bars", "暂无缓存日线") : t("cached daily bars kept", "保留原日线"))
            : (list.ticks[symbol] == nil ? t("no cached quote", "暂无缓存报价") : t("last quote kept", "保留上次报价"))
        let reason = daily ? row.failure.dailyLabel(chinese) : row.failure.intradayLabel(chinese)
        let running = retrying == Retrying(kind: row.kind, symbol: symbol)
        let name = daily ? t("Retry daily", "重试日线") : t("Retry intraday", "重试分时")
        return HStack(spacing: 8) {
            Label(reason + " · " + kept, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            Spacer(minLength: 8)
            if running {
                ProgressView().controlSize(.small).accessibilityLabel(t("Retrying ", "正在重试 ") + symbol)
            } else if let until = row.until {
                Text(HealthQuoteTimes.retryWait(until, now: now, chinese: chinese, local: localZone))
                    .foregroundStyle(.secondary)
                    .help(HealthQuoteTimes.localStamp(until, chinese: chinese, local: localZone))
            }
            if retry != nil {
                Button(name) {
                    if retrying == nil { retrying = Retrying(kind: row.kind, symbol: symbol) }
                }
                .buttonStyle(.borderless).controlSize(.small).fixedSize()
                .disabled(!row.enabled || retrying != nil)
                .help(daily ? t("Request only this symbol’s daily bars from Twelve Data.", "仅向 Twelve Data 请求该标的的日线。")
                            : t("Retry only this symbol’s current-session minutes with the enabled intraday provider.", "仅向已启用的分时数据源重试该标的本交易段分时。"))
                .accessibilityLabel(name + " " + symbol)
            }
        }
    }

    /// One destination row: its reasons wrap on the left and its single borderless entry sits beside the first line, so
    /// faults of the same kind share one button. Without an injected entry each reason keeps its own hint and no button shows.
    private func checkRow<Reasons: View>(_ destination: HealthDestination, @ViewBuilder reasons: () -> Reasons) -> some View {
        let open = destination == .research ? openResearch : openEarnings
        let (title, label, help) = switch destination {
        case .research: (t("Open Research & macro", "前往研究与宏观"),
                         t("Open Research & macro for the paused Research check", "前往研究与宏观，处理已暂停的研究自动检查"),
                         t("Closes Data health and opens Research & macro. The check is not restarted and the pause is not cleared.",
                           "关闭数据健康并打开研究与宏观；不会重启检查，也不会清除暂停状态。"))
        case .earnings: (t("Open Earnings tasks", "前往财报任务区"),
                         t("Open the task area at the top of Earnings for the calendar refresh and post-earnings tasks", "前往财报页顶部任务区，处理财报日历更新与盘后任务"),
                         t("Closes Data health and opens the task area at the top of Earnings. Nothing is restarted, stopped, retried or dismissed.",
                           "关闭数据健康并打开财报页顶部任务区；不会重启、停止、重试或关闭任何任务。"))
        }
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            reasons()
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let open {
                Button(title, action: open)
                    .buttonStyle(.borderless).controlSize(.small).fixedSize()
                    .help(help)
                    .accessibilityLabel(label)
                    .accessibilityHint(help)
            }
        }
    }

    /// Per-symbol daily check for session-calendar equities (Shanghai SSE, Tokyo JPX, Hong Kong HKEX, Taipei TWSE, Seoul KRX): the shared
    /// `MarketData.dailyIssue` first, then the exact prior close the day change needs. Display only; nothing here
    /// triggers a request.
    @ViewBuilder private func sessionDiagnosis(_ q: QuoteHistory, at now: Date) -> some View {
        if let issue = MarketData.dailyIssue(q, at: now) {
            Label(issue.label(chinese), systemImage: "clock.badge.exclamationmark").foregroundStyle(.orange)
        } else if let day = MarketMark(q, tick: nil, now: now)?.missingPriorDay {
            Label(t("Missing prior close ", "缺少前收 ") + day, systemImage: "exclamationmark.circle").foregroundStyle(.orange)
        } else {
            Label(checkedLabel(q.timezone), systemImage: "checkmark.circle").foregroundStyle(.secondary)
        }
    }

    /// The passing label names the symbol's own exchange calendar, so a Hong Kong, Tokyo, Taipei or Seoul listing is never shown
    /// as SSE; an exchange without its own wording gets a neutral label, never the SSE one.
    private func checkedLabel(_ zone: String) -> String {
        switch zone {
        case "Asia/Tokyo": t("Daily bar checked · JPX calendar", "日线已核对 · JPX 日历")
        case "Asia/Hong_Kong": t("Daily bar checked · HKEX calendar", "日线已核对 · 港交所日历")
        case "Asia/Taipei": t("Daily bar checked · TWSE calendar", "日线已核对 · 台湾证交所日历")
        case "Asia/Seoul": t("Daily bar checked · KRX calendar", "日线已核对 · 韩交所日历")
        case "Asia/Shanghai": t("Daily bar checked · SSE calendar", "日线已核对 · 上交所日历")
        default: t("Daily bar checked · exchange calendar", "日线已核对 · 交易所日历")
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let now = previewNow ?? context.date
            let count = list.requestLog.count { now.timeIntervalSince($0) < 3600 }
            let issues = WorkspaceHealthIssues(list: list, news: news, alerts: alerts, briefing: briefing,
                                               research: research, earnings: earnings, historyRetry: historyRetry,
                                               historyDaily: historyDaily, closeRefresh: closeRefresh, at: now)
            List {
                if let summary = issues.summary(chinese) {
                    Label(summary, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).monospacedDigit()
                        .help(t("Counts only faults explained below: symbols with a failed or restricted daily fetch or a failed intraday fetch this session, feeds whose failure has not recovered, local stores that need attention, automatic Research or Earnings calendar checks stopped this session, and post-earnings tasks (after-hours retry, daily history, first or peer closes) that failed or found close mismatches, once per task.",
                                "仅统计下方已说明的异常：日线失败、受限或本交易段分时失败的自选标的，失败尚未恢复的新闻订阅，需要处理的本地存档，本次会话已暂停或停止的研究、财报日历自动检查，以及失败或发现收盘价偏差的财报盘后任务（盘后补齐、每日补拉、首日或同窗收盘），每个任务计一项。"))
                }
                if !issues.destinations.isEmpty {
                    Section(t("Automatic checks and tasks · this session", "本次会话 · 自动检查与任务")) {
                        if let pause = issues.researchPause {
                            checkRow(.research) {
                                Label(HealthCheckLines.research(pause, chinese: chinese, pointer: openResearch == nil), systemImage: "pause.circle")
                            }
                        }
                        if issues.destinations.contains(.earnings) {
                            checkRow(.earnings) {
                                VStack(alignment: .leading, spacing: 4) {
                                    if let halt = issues.earningsHalt {
                                        Label(HealthCheckLines.earnings(halt, chinese: chinese, pointer: openEarnings == nil), systemImage: "stop.circle")
                                    }
                                    ForEach(Array(issues.earningsTasks.enumerated()), id: \.offset) { _, task in
                                        Label(HealthCheckLines.task(task, chinese: chinese, pointer: openEarnings == nil),
                                              systemImage: task.running ? "exclamationmark.triangle" : "stop.circle")
                                    }
                                }
                            }
                        }
                    }
                    .help(t("Only this session's automatic checks and post-earnings tasks are shown. Saved research notes and the earnings calendar are not changed here. Dismiss a task on the Earnings page, or restart, to clear it.",
                            "仅显示本次会话的自动检查与财报盘后任务，此处不会修改已保存的研究或财报日历。在财报页关闭任务或重新启动后清除。"))
                }
                Section(t("Market requests · last hour in this session", "本次会话 · 近一小时行情请求") + " · \(count)") {
                    if let retry = list.retryAfter, retry > now {
                        Label(HealthQuoteTimes.cooldownLine(alpaca: false, until: retry, chinese: chinese, local: localZone), systemImage: "hourglass")
                            .foregroundStyle(.orange).lineLimit(1).minimumScaleFactor(0.8)
                            .help(t("Daily prices and Twelve Data minutes wait until then. Symbols with a fresh cached daily series may still get Alpaca overnight quotes.",
                                    "此前日线与 Twelve Data 分时暂停；日线缓存仍新鲜的标的仍可能获取 Alpaca 夜盘报价。"))
                    }
                    if let retry = list.overnightRetry, retry > now {
                        Label(HealthQuoteTimes.cooldownLine(alpaca: true, until: retry, chinese: chinese, local: localZone), systemImage: "hourglass")
                            .foregroundStyle(.orange).lineLimit(1).minimumScaleFactor(0.8)
                            .help(t("Alpaca overnight quotes wait until then. Daily prices are not affected.", "此前 Alpaca 夜盘报价暂停，不影响日线。"))
                    }
                    if list.damaged { Text(t("Market archive needs repair", "行情存档需要修复")).foregroundStyle(.red) }
                    if list.positions.isEmpty { Text(t("No watchlist entries", "暂无自选标的")).foregroundStyle(.secondary) }
                    // Closure calendars ending within a year, one line per group of watchlist markets, judged in each
                    // exchange's own time zone. A note, never a fault: nothing is counted, fetched or rescheduled.
                    let coverage = CalendarCoverageNotice.notices(list.positions.compactMap { list.quotes[$0.symbol] }, at: now)
                    ForEach(Array(coverage.enumerated()), id: \.offset) { _, notice in
                        Label(notice.line(chinese: chinese), systemImage: "calendar.badge.clock")
                            .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                            .help(t("Exchange holiday table coverage, judged in each exchange's time zone. Outside it, sessions are estimated from weekdays. Not counted as an issue.",
                                    "交易所假日表覆盖范围，按各交易所时区判断；超出后交易日按工作日估算。不计入异常。"))
                    }
                    ForEach(list.positions) { position in
                        let symbol = position.symbol
                        // Every quote moves its latest visible daily date and exchange-local retrieval time (date and
                        // zone; an unknown zone is marked local) to a full-width second row so narrow pages never wrap them.
                        // Session-calendar equities add their diagnosis there; indices retain their raw date.
                        let quote = list.quotes[symbol]
                        let checked = quote.map { !$0.isIndex && !$0.isPair && MarketData.coversSessionDaily($0, at: now) } ?? false
                        let plan = automatic ? list.automaticRefresh(for: symbol, visible: visible.contains(symbol), at: now) : nil
                        let schedule = HealthQuoteTimes.scheduleLine(plan, at: now, chinese: chinese, local: localZone)
                        let faulted = !HealthRetry.rows(symbol, list: list, busy: retrying != nil, at: now).isEmpty
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 15) {
                                Text(symbol).bold().frame(width: 110, alignment: .leading)
                                if let q = quote {
                                    VStack(alignment: .leading) {
                                        Text(TradingSchedule.current(q, at: now).phase.label(chinese: chinese))
                                        Text(q.timezone).foregroundStyle(.secondary)
                                    }.frame(width: 165, alignment: .leading)
                                    if q.isIndex { Text(t("Index · daily", "指数 · 日线")).foregroundStyle(.secondary) }
                                    else if q.isPair { Text(q.pairLabel(chinese: chinese)).foregroundStyle(.secondary) }
                                    else if checked { EmptyView() }
                                    else if MarketCalendar(q) == nil { Text(t("Calendar limited", "日历覆盖有限")).foregroundStyle(.secondary) }
                                    else if MarketData.isStale(q, at: now) { Image(systemName: "clock.badge.exclamationmark").foregroundStyle(.orange).help(t("Possibly stale", "可能过期")) }
                                } else { Text(t("No history", "暂无日线")) }
                                Spacer()
                                // A failed fetch keeps the cached quote column; the reason and Retry sit on their own rows below.
                                if let tick = list.ticks[symbol] { tickColumn(tick, history: quote, at: now) }
                                Text(HealthQuoteTimes.scheduleTag(plan, at: now, chinese: chinese))
                                    .frame(width: 155, alignment: .trailing)
                                    .accessibilityLabel(schedule ?? HealthQuoteTimes.scheduleTag(plan, at: now, chinese: chinese))
                            }
                            // The next automatic time sits on its own full-width row in this Mac's clock, never in the
                            // exchange zone used for daily and quote times.
                            if quote != nil || schedule != nil || faulted {
                                VStack(alignment: .leading, spacing: 2) {
                                    if let q = quote {
                                        Text(t("Daily bar ", "日线 ") + (MarketData.latestDisplayBar(q, at: now)?.day ?? "—") + "  ·  "
                                             + t("Fetched ", "获取 ") + exchangeTime(q.fetchedAt, zone: q.timezone))
                                            .foregroundStyle(.secondary)
                                        if checked { sessionDiagnosis(q, at: now) }
                                    }
                                    if let schedule {
                                        Label(schedule, systemImage: plan?.overnight == true ? "moon.stars" : "clock")
                                            .foregroundStyle(.secondary)
                                    }
                                    if faulted {
                                        TimelineView(.periodic(from: .now, by: 1)) { clock in
                                            let tick = previewNow ?? clock.date
                                            ForEach(HealthRetry.rows(symbol, list: list, busy: retrying != nil, at: tick), id: \.kind) { row in
                                                retryRow(symbol, row, at: tick)
                                            }
                                        }
                                    }
                                }
                                .lineLimit(1).minimumScaleFactor(0.8)
                                .padding(.leading, 125)
                            }
                        }.monospacedDigit().padding(.vertical, 4)
                    }
                }
                // Totals in the header and footer always cover every source; the filter only hides rows.
                let failing = news.healthSources(failuresOnly: true)
                Section {
                    if news.sources.isEmpty { Text(t("No feeds added", "暂无订阅")).foregroundStyle(.secondary) }
                    else if failuresOnly && failing.isEmpty {
                        Text(t("No failed feeds", "当前没有抓取失败的订阅源")).foregroundStyle(.secondary)
                    }
                    let pending = news.pendingBySource(at: now)
                    let usage = news.displacedUsage(at: now)
                    ForEach(failuresOnly ? failing : news.sources) { source in
                        newsSourceRow(source)
                        HStack {
                            Text(t("Awaiting ranking", "待排序") + " · " + String(pending[source.id, default: 0]))
                            if let drops = news.state.capacityDrops[source.id], drops > 0 {
                                Label(t("Capacity evictions", "因容量限制累计移出") + " · " + String(drops), systemImage: "tray.and.arrow.up")
                                    .foregroundStyle(.orange)
                                    .help(t("Each eviction counts once, even if a story later returns. Removing the feed clears its count.", "每次移出均计数，报道重新出现后不会扣减。移除订阅源后清零。"))
                            }
                        }.font(.caption).foregroundStyle(.secondary)
                        if let since = news.state.cache[source.id]?.truncatedSince {
                            NewsRecoveryNote(chinese: chinese, since: since)
                        }
                    }
                    if !news.sources.isEmpty {
                        HStack {
                            Text(t("Total awaiting ranking, all sources", "待排序合计（全部订阅）") + " · " + String(pending.values.reduce(0, +)))
                            Spacer()
                            Text(t("Displaced stories, all sources", "额外缓存占用（全部订阅）") + " · " + String(usage.stored) + " / " + String(NewsStore.displacedLimit))
                        }.monospacedDigit()
                        if usage.expired > 0 {
                            HStack {
                                Text(t("Still retained", "保留期内") + " · " + String(usage.retained))
                                Text(t("Expired, awaiting cleanup", "满 7 天待清理") + " · " + String(usage.expired)).foregroundStyle(.orange)
                            }
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            .help(t("Expired stories are no longer ranked or counted as awaiting. They still occupy storage until the next refresh or reopening. Older stories without a discovery time count as retained.",
                                    "满 7 天的报道已不参与排序，也不计入待排序；在下次刷新或重新打开前仍占用缓存。无发现时间的旧档计入保留期内。"))
                        }
                    }
                } header: {
                    HStack {
                        Text(t("News sources", "新闻订阅") + " · "
                             + (chinese ? "共 \(news.sources.count) 个，\(failing.count) 个失败" : "\(news.sources.count) total, \(failing.count) failed"))
                            .monospacedDigit()
                        Spacer()
                        Toggle(t("Failures only", "只看失败"), isOn: $failuresOnly)
                            .toggleStyle(.checkbox).controlSize(.small).fixedSize()
                            .disabled(news.sources.isEmpty)
                            .help(t("Shows sources with an unresolved fetch failure. Totals still cover all sources.", "仅显示抓取失败尚未恢复的订阅源，合计仍按全部订阅计算。"))
                    }
                }
                Section(t("Local state", "本地数据")) {
                    Text(t("Alert rules ", "预警规则 ") + String(alerts.rules.count) + t("  ·  Archived briefings ", "  ·  已归档简报 ") + String(briefing.entries.count))
                    if !issues.archives.isEmpty {
                        Text(t("Needs attention: ", "需要处理：") + issues.archives.map { $0.name(chinese) }.joined(separator: t(", ", "、"))
                             + t(". Open its section for details.", "。请进入对应页面查看。")).foregroundStyle(.orange)
                    }
                }
            }.listStyle(.inset)
        }
        // Same pattern as Markets: closing the page cancels the one retry in flight.
        .task(id: retrying) {
            guard let request = retrying, let retry else { return }
            await retry(request.kind, request.symbol)
            retrying = nil
        }
        .onAppear { news.loadIfNeeded(); alerts.loadIfNeeded(); briefing.loadIfNeeded() }
    }

    /// One News sources row: the title with only its host beside it, the cache time and story count or the failure
    /// count, time and cache, and a borderless one-source Retry or Refresh. A fetch in progress shows a spinner and keeps
    /// its row; every row button waits while any refresh runs. The current-session error, when held, is the tooltip.
    private func newsSourceRow(_ source: NewsSource) -> some View {
        let health = news.health(of: source.id)
        let host = URL(string: source.url)?.host
        let name = source.title ?? host ?? "—"
        let failed = news.state.failures[source.id] != nil
        let stories = news.state.cache[source.id].map { "  ·  " + t("Stories ", "条数 ") + String($0.items.count) } ?? ""
        let status = health.statusLine(chinese: chinese) { time($0) }
        let cached = health.cachedAt.map { t("Cached ", "缓存于 ") + time($0) + stories }
        let lines: [String] = switch health.phase {
        case .failed: [status, (health.cacheLine(chinese: chinese) { time($0) } ?? "") + stories]
        case .fetching: [status] + (cached.map { [$0] } ?? [])
        case .updated, .cached, .notFetched: [status + stories]
        }
        let detail = health.failureDetail(chinese: chinese)
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(name).lineLimit(1)
                if source.title != nil, let host {
                    Text(host).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 12)
            if health.phase == .fetching { ProgressView().controlSize(.small).accessibilityHidden(true) }
            VStack(alignment: .trailing, spacing: 2) {
                Text(lines[0]).foregroundStyle(health.phase == .failed ? .orange : .primary)
                if lines.count > 1 { Text(lines[1]).font(.caption).foregroundStyle(.secondary) }
            }
            .monospacedDigit()
            .help(detail ?? "")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel((lines + (detail.map { [$0] } ?? [])).joined(separator: t(". ", "。")))
            Button(failed ? t("Retry", "重试") : t("Refresh", "刷新")) { news.refresh(only: source.id) }
                .buttonStyle(.borderless).controlSize(.small).fixedSize()
                .disabled(news.isRefreshing)
                .accessibilityLabel((failed ? t("Retry ", "重试 ") : t("Refresh ", "刷新 ")) + name)
                .accessibilityHint(t("Refreshes this source only", "仅刷新此订阅源"))
        }
    }
}
