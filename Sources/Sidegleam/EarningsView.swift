import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Personal-workspace earnings calendar. Mounted only after the user switches to Personal.
// Opening it reads the local calendar file; nothing is written, read from the key store
// or sent over the network until the user presses a button that says so.

struct EarningsPalette {
    let dark: Bool
    var accent: Color { dark ? Color(red: 0.43, green: 0.88, blue: 0.74) : Color(red: 0.02, green: 0.43, blue: 0.34) }
    var negative: Color { dark ? Color(red: 1, green: 0.55, blue: 0.51) : Color(red: 0.76, green: 0.22, blue: 0.18) }
    var warn: Color { dark ? Color(red: 0.98, green: 0.78, blue: 0.42) : Color(red: 0.62, green: 0.4, blue: 0.02) }
    var ink: Color { dark ? Color(white: 0.94) : Color(red: 0.08, green: 0.17, blue: 0.18) }
    var surface: Color { dark ? Color(red: 0.085, green: 0.125, blue: 0.14) : .white }
    var backdrop: Color { dark ? Color(red: 0.041, green: 0.078, blue: 0.09) : Color(red: 0.945, green: 0.955, blue: 0.95) }

    func color(_ outcome: EarningsOutcome) -> Color {
        switch outcome {
        case .beat: accent
        case .miss: negative
        case .callOnly: accent
        case .awaiting, .stale: warn
        case .inline, .noEstimate: ink.opacity(0.6)
        case .upcoming: ink.opacity(0.85)
        }
    }

    func color(_ verdict: EarningsVerdict?) -> Color {
        switch verdict {
        case .beat?: accent
        case .miss?: negative
        default: ink.opacity(0.6)
        }
    }
}

enum EarningsScope: Hashable { case upcoming, reported, all, week }

private struct EarningsNotice: Equatable {
    let en: String
    let zh: String
    var isError = false
    /// Let batch results wrap so the last unrequested symbols remain visible.
    var lines: Int? = 3
    /// Failed or unrequested watchlist symbols of the manual batch shown here, in batch order. Released with the
    /// notice when it is dismissed or replaced.
    var retry: [String] = []
}

struct EarningsView: View {
    let chinese: Bool
    let symbols: [String]
    private let names: EarningsNames
    private let client: WebClient?
    private let polling: EarningsPolling?
    private let historyRetry: EarningsHistoryRetry?
    private let closeRefresh: EarningsCloseRefresh?
    private let historyDaily: EarningsHistoryDaily?
    private let dailyRefresh: EarningsDailyPriceView.Refresh?
    private let currentQuotes: (() -> [String: QuoteHistory])?
    @State private var missingSessions = 0
    private var today: String { liveDay ?? EarningsDay.string(now) }
    @State private var liveDay: String?
    @State private var week = EarningsWeek()
    @State private var localDates = true
    @State private var weekCards = false
    @State private var cardScroll: String?
    @State private var showRecapPeers = false
    private let starPreferences: UserDefaults?
    @State private var persistentStars = EarningsBellwethers()
    @State private var temporaryStars: Set<String> = []
    private var bellwethers: Set<String> { persistentStars.saved.union(temporaryStars) }
    private let liveClock: Bool
    private let workspaceModal: Bool
    @State private var activity = EarningsWeekActivity()
    @State private var choosingFile = false
    private let now: Date
    /// On-device watchlist histories and latest quotes, keyed by canonical symbol. Read-only here.
    private let quotes: [String: QuoteHistory]
    /// Stored `^` index histories, offered only as a peer benchmark (never as calendar or group symbols).
    private let indexQuotes: [String: QuoteHistory]
    private let intraday: [String: IntradayQuote]
    /// Opens the research view for a symbol. The detail panel shows the button only when this is supplied.
    private let company: CompanyContext
    private let openCompany: ((String) -> Void)?
    private let openResearch: ((String, String?) -> Void)?
    /// Symbol, shown verdict ID and monitored item ID: opens that item's existing Research editor. Nil keeps rows read-only.
    private let editMonitor: ((String, String, String) -> Void)?
    /// Opens the exact watched listing on the Markets daily chart; false keeps Earnings open with a notice.
    private let openMarket: ((EarningsEvent) -> Bool)?
    /// Symbol the view was opened for; kept in the filter options even before it has entries.
    private let focusSymbol: String?
    @State private var pendingReport: EarningsAlert?
    /// Exact entry id a Research report date asked for; resolved once after the calendar loads.
    @State private var pendingEntry: String?
    @State private var missingReport = false
    /// Session memory written on every browsing change; nil in Demo, previews and tests.
    private let returning: EarningsReturnMemory?
    @State private var returnSession = 0

    @Environment(\.colorScheme) private var scheme
    @State private var store: EarningsStore
    @State private var peers: EarningsImpactStore
    @State private var scope = EarningsScope.upcoming
    @State private var symbolFilter = ""
    @State private var watchOnly = false
    @State private var selection: String?
    @State private var draft: EarningsDraft?
    @State private var callDraft: EarningsDraft?
    @State private var linkingCall: EarningsEvent?
    @State private var pendingDelete: EarningsEvent?
    @State private var askClear = false
    @State private var askClearHistory = false
    @State private var showHistoryBatch = false
    @State private var showCloses = false
    @State private var showCoverage = false
    @State private var showMonths = false
    @State private var selectedMonth: String?
    @State private var coverageDraft: String?
    @State private var askFetch = false
    @State private var askHourly = false
    /// Multi-symbol review sheet for an unfiltered manual fetch or hourly start; it replaces the alert there.
    @State private var picking: EarningsFetchPicker.Mode?
    /// Set when the hourly dialog opens: true re-enables the stopped list, false starts the shown targets.
    @State private var resumingHourly = false
    @State private var fetchTargets: [String] = []
    @State private var fetching = false
    @State private var fetchTask: Task<Void, Never>?
    @State private var notice: EarningsNotice?

    /// `client` defaults to the shared live client, resolved only when the user confirms a fetch.
    /// `focusSymbol` opens the calendar filtered to that symbol, all scopes. `openResearch` adds an
    /// "Open research" button to the detail panel.
    init(chinese: Bool, symbols: [String], localName: (String) -> String? = { _ in nil }, starPreferences: UserDefaults? = nil, client: WebClient? = nil, storeURL: URL? = nil, now: Date = Date(),
         quotes: [String: QuoteHistory] = [:], intraday: [String: IntradayQuote] = [:],
         company: CompanyContext = CompanyContext(), focusSymbol: String? = nil, reportAlert: EarningsAlert? = nil, reportEntry: String? = nil, openCompany: ((String) -> Void)? = nil, openResearch: ((String, String?) -> Void)? = nil, editMonitor: ((String, String, String) -> Void)? = nil, openMarket: ((EarningsEvent) -> Bool)? = nil, previewStore: EarningsStore? = nil, previewPeers: EarningsImpactStore? = nil, previewWeek: Bool = false, previewCards: Bool = false, previewHistory: Bool = false, previewFetch: EarningsFetchReport? = nil, workspaceModal: Bool = false, polling: EarningsPolling? = nil, historyRetry: EarningsHistoryRetry? = nil, historyDaily: EarningsHistoryDaily? = nil, closeRefresh: EarningsCloseRefresh? = nil, dailyRefresh: EarningsDailyPriceView.Refresh? = nil, currentQuotes: (() -> [String: QuoteHistory])? = nil,
         returning: EarningsReturnMemory? = nil, onCommit: (([EarningsEvent], Set<String>) -> Void)? = nil) {
        self.chinese = chinese
        self.symbols = symbols
        names = EarningsNames(symbols: symbols, lookup: localName)
        self.client = client
        self.polling = polling
        self.historyRetry = historyRetry
        self.historyDaily = historyDaily
        self.closeRefresh = closeRefresh
        self.dailyRefresh = dailyRefresh
        self.currentQuotes = currentQuotes
        self.now = now
        self.company = company
        self.openCompany = openCompany
        self.openResearch = openResearch
        self.editMonitor = editMonitor
        self.openMarket = openMarket
        let focus = focusSymbol.flatMap(EarningsCodec.cleanSymbol)
        self.focusSymbol = focus
        _pendingReport = State(initialValue: reportAlert)
        _pendingEntry = State(initialValue: reportEntry)
        self.returning = returning
        if let returning {
            _returnSession = State(initialValue: returning.session)
            if let saved = returning.point?.reopened(today: EarningsDay.string(now),
                                                     watched: symbols.contains { EarningsCodec.cleanSymbol($0) != nil }) {
                _week = State(initialValue: saved.week)
                _localDates = State(initialValue: saved.localDates)
                _weekCards = State(initialValue: saved.weekCards)
                // An explicit symbol, report or alert target opens on its own terms; old filters never hide it.
                if focus == nil && reportAlert == nil && reportEntry == nil {
                    _scope = State(initialValue: saved.scope)
                    _symbolFilter = State(initialValue: saved.symbolFilter)
                    _watchOnly = State(initialValue: saved.watchOnly)
                    _selection = State(initialValue: saved.selection)
                }
            }
        }
        if let focus {
            _symbolFilter = State(initialValue: focus)
            _scope = State(initialValue: .all)
        }
        self.quotes = EarningsImpact.keyed(quotes)
        // Keep mismatches for saved-benchmark diagnostics. Only the picker filters by confirmed type.
        indexQuotes = quotes.filter { $0.key.hasPrefix("^") }
        self.intraday = EarningsImpact.keyed(intraday)
        self.starPreferences = previewStore == nil && storeURL == nil ? starPreferences : nil
        liveClock = storeURL == nil && previewStore == nil
        self.workspaceModal = workspaceModal
        if previewCards {
            _weekCards = State(initialValue: true)
            _temporaryStars = State(initialValue: ["D.5"])
        }
        if previewWeek || previewHistory { _scope = State(initialValue: .week) }
        if let previewFetch { _notice = State(initialValue: Self.fetchNotice(previewFetch, watch: symbols)) }
        if previewHistory {
            var history = EarningsWeek()
            history.move(-1, today: EarningsDay.string(now), earliest: previewStore?.events.map(\.day).min())
            _week = State(initialValue: history)
        }
        let calendarURL = storeURL ?? EarningsStore.defaultFileURL()
        _store = State(initialValue: previewStore ?? closeRefresh?.calendar ?? historyDaily?.calendar ?? historyRetry?.calendar ?? polling?.calendar ?? EarningsStore(fileURL: calendarURL, onCommit: onCommit))
        _peers = State(initialValue: previewPeers ?? closeRefresh?.peerStore ?? EarningsImpactStore(fileURL: EarningsImpactStore.fileURL(beside: calendarURL)))
    }

    private var palette: EarningsPalette { EarningsPalette(dark: scheme == .dark) }
    private var returnPoint: EarningsReturnPoint {
        EarningsReturnPoint(scope: scope, symbolFilter: symbolFilter, watchOnly: watchOnly, week: week,
                            localDates: localDates, weekCards: weekCards, selection: selection)
    }
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    private var watch: [String] {
        var seen = Set<String>()
        return symbols.compactMap(EarningsCodec.cleanSymbol).filter { seen.insert($0).inserted }
    }

    private var pool: [EarningsEvent] {
        let watched = Set(watch)
        return store.events.filter { (symbolFilter.isEmpty || $0.symbol == symbolFilter) && (!watchOnly || watched.contains($0.symbol)) }
    }

    private func isUpcoming(_ e: EarningsEvent) -> Bool { e.outcome(today: today, now: now) == .upcoming }

    private func visible(_ agenda: EarningsWeek.Agenda?) -> [EarningsEvent] {
        switch scope {
        case .upcoming: pool.filter(isUpcoming)
        case .reported: Array(pool.filter { !isUpcoming($0) && ($0.hasReleaseDay || $0.isReported) }.reversed())
        case .all: Array(pool.reversed())
        case .week: agenda?.rows ?? []
        }
    }

    private var needsReportSelection: Bool {
        pendingReport != nil || pendingEntry != nil || (missingReport && selection == nil)
    }

    private func selected(_ rows: [EarningsEvent]) -> EarningsEvent? {
        if needsReportSelection { return nil }
        return rows.first { $0.id == selection } ?? rows.first
    }

    private var symbolOptions: [String] {
        var all = Set(store.events.map(\.symbol)).union(watch)
        if let focusSymbol { all.insert(focusSymbol) }
        if !symbolFilter.isEmpty { all.insert(symbolFilter) }
        return Array(all).sorted()
    }

    /// Show the first settled move, an after-hours fallback, or a reason for a reported entry.
    private func impactHeadline(_ e: EarningsEvent) -> (text: String, tint: Color)? {
        let display = EarningsPriceDisplay.resolve(e, history: quotes[e.symbol], quote: intraday[e.symbol],
                                                   archive: store.historyArchive, retry: historyRetry, now: now)
        let head = display.headline
        guard head.kind != .reason || e.isReported else { return nil }
        let tint = head.change.map { $0 < 0 ? palette.negative : ($0 > 0 ? palette.accent : palette.ink.opacity(0.6)) } ?? palette.ink.opacity(0.6)
        return (display.label(chinese: chinese), tint)
    }

    // MARK: Body

    private var calendarLayout: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 14) {
                header
                EarningsDateReviewBar(review: EarningsDateReview(events: store.events, months: store.months), chinese: chinese) { event in
                    if !watch.contains(event.symbol) { watchOnly = false }
                    symbolFilter = event.symbol
                    scope = .all
                    selection = event.id
                } month: { symbol in
                    selectedMonth = symbol
                    showMonths = true
                }
                if let polling { pollingStatus(polling) }
                if let notice { banner(notice) }
                if let closeRefresh { EarningsCloseStatus(session: closeRefresh, chinese: chinese) }
                if let historyDaily, historyDaily.active || historyDaily.reason != nil {
                    EarningsDailyStatus(daily: historyDaily, chinese: chinese)
                } else if missingSessions > 0 {
                    HStack {
                        Text(tr("Missing after-hours readings", "缺失的盘后快照") + " · \(missingSessions)")
                        Spacer()
                        Button(tr("Review…", "核对…")) { showHistoryBatch = true }.disabled(fetching || store.storageFailed)
                    }.font(.caption).controlSize(.small)
                }
                if let historyRetry, historyRetry.window != nil || historyRetry.reason != nil {
                    EarningsRetryStatus(retry: historyRetry, chinese: chinese)
                }
                if store.historyArchive.conflict {
                    HStack {
                        Text(tr("After-hours data changed on disk. Your last change was not saved.", "盘后快照已在其他位置更新，本次更改未保存。"))
                            .font(.caption).foregroundStyle(.orange)
                        Button(tr("Reload saved readings", "重新载入快照")) {
                            store.historyArchive.reload()
                            refreshHistoryCount()
                        }.controlSize(.small)
                    }
                } else if store.historyArchive.lockBusy {
                    Text(tr("Another writer is using the after-hours archive. Your change was not saved. Try again shortly.", "盘后快照正在写入，本次更改未保存，请稍后重试。"))
                        .font(.caption).foregroundStyle(.orange)
                } else if store.historyArchive.failed {
                    Text(store.historyArchive.blocked ? tr("Saved after-hours data is unreadable or newer. It has been left untouched.", "本机盘后快照无法读取或版本较新，已保留原文件。") : tr("Could not update saved after-hours data. Check storage and try again.", "未能更新本机盘后快照，请检查存储空间后重试。"))
                        .font(.caption).foregroundStyle(.orange)
                }
                if store.events.isEmpty {
                    emptyState
                } else {
                    let agenda = scope == .week ? week.agenda(pool, today: today, now: now, quotes: quotes, local: localDates ? .current : nil) : nil
                    let rows = visible(agenda)
                    let current = selected(rows)
                    statStrip(rows)
                    HStack(alignment: .top, spacing: 14) {
                        listPanel(rows, current: current?.id, agenda: agenda)
                        detailPanel(current).frame(width: min(440, max(360, geo.size.width * 0.34)))
                    }
                }
            }
            .padding(18)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .background(palette.backdrop)
        .foregroundStyle(palette.ink)
    }

    private var holdsActivity: Bool {
        let editing = linkingCall != nil || callDraft != nil || draft != nil || pendingDelete != nil
        let reviewing = showHistoryBatch || showCloses || showCoverage || showMonths
        let confirming = askClear || askClearHistory || askFetch || askHourly || picking != nil
        return workspaceModal || choosingFile || editing || reviewing || confirming
    }

    private var activeCalendar: some View {
        calendarLayout
        .modifier(EarningsActivityHold(active: holdsActivity))
        .environment(\.earningsActivity, activity)
        .onContinuousHover { _ in if scope == .week && week.page != 0 { activity.touch() } }
        .onChange(of: selection) { activity.touch() }
        .onChange(of: symbolFilter) { activity.touch() }
        .onChange(of: watchOnly) { activity.touch() }
        .onChange(of: week.pinned) { activity.touch() }
        .task(id: scope == .week ? week.page : 0) {
            guard liveClock, scope == .week, week.page != 0 else { return }
            activity.touch()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                guard !Task.isCancelled, scope == .week, week.page != 0 else { return }
                if activity.shouldReturn(week) {
                    week = EarningsWeek()
                    selection = nil
                    return
                }
            }
        }
        .onChange(of: selection) { if selection != nil { missingReport = false } }
        // An unresolved deep link must not replace the last browsable page.
        .onChange(of: needsReportSelection ? nil : returnPoint, initial: true) { _, point in
            if let point { returning?.remember(point, session: returnSession) }
        }
        .task {
            store.load()
            if focusSymbol == nil {
                // Reopened filters must still exist; an unlisted selection falls back to the first row as before.
                let checked = returnPoint.loaded(calendar: Set(store.events.map(\.symbol)), watched: Set(watch))
                if symbolFilter != checked.symbolFilter { symbolFilter = checked.symbolFilter }
                if watchOnly != checked.watchOnly { watchOnly = checked.watchOnly }
                if let id = selection {
                    let agenda = scope == .week ? week.agenda(pool, today: today, now: now, quotes: quotes, local: localDates ? .current : nil) : nil
                    if !visible(agenda).contains(where: { $0.id == id }) { selection = nil }
                }
            }
            if let alert = pendingReport {
                pendingReport = nil
                if let id = alert.calendarDestination(in: store.events, quote: quotes[alert.symbol]) {
                    selection = id
                    cardScroll = id
                } else {
                    missingReport = true
                    notice = EarningsNotice(en: "The alert no longer matches a unique calendar entry. Select an entry to review.",
                                            zh: "提醒已无法唯一匹配，请手动选择日历条目核对。", isError: true)
                }
            }
            if let entry = pendingEntry {
                pendingEntry = nil
                if let focusSymbol, let id = EarningsTarget.destination(entry, symbol: focusSymbol, in: store.events) {
                    selection = id
                    cardScroll = id
                } else {
                    missingReport = true
                    notice = EarningsNotice(en: "That report is no longer in the calendar. Select an entry to review.",
                                            zh: "该场财报已不在日历中，请手动选择日历条目核对。", isError: true)
                }
            }
            refreshHistoryCount()
            peers.load()
            persistentStars.load(starPreferences, enabled: WorkspaceAccess.shared.enabled)
            if store.storageFailed {
                let name = store.corruptBackupName ?? "earnings.corrupt.json"
                notice = store.recoveredCorruptFile
                    ? EarningsNotice(en: "The saved calendar could not be read. It was kept as \(name) and a new calendar was started.",
                                     zh: "已保存的日历无法读取，已另存为 \(name)，并开始了新的日历。", isError: true)
                    : EarningsNotice(en: "The saved calendar could not be read and could not be moved aside, so nothing will be written over it.",
                                     zh: "已保存的日历无法读取，也无法另存，因此不会覆盖该文件。", isError: true)
            }
        }
        .task {
            guard liveClock else { return }
            while !Task.isCancelled {
                let day = EarningsDay.string(Date())
                if today != day {
                    liveDay = day
                    if week.page == 0 { week = EarningsWeek() }
                }
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
        .task(id: Int(now.timeIntervalSince1970 / 300)) { refreshHistoryCount() }
        .onChange(of: store.historyArchive.count) { refreshHistoryCount() }
        .onChange(of: store.events) { refreshHistoryCount() }
        .onDisappear { fetchTask?.cancel() }
    }

    private var calendarSheets: some View {
        activeCalendar
        .sheet(isPresented: $showMonths, onDismiss: { selectedMonth = nil; reportStorage() }) {
            EarningsMonths(store: store, chinese: chinese, today: today, selected: selectedMonth)
        }
        .sheet(isPresented: $showCoverage, onDismiss: {
            if let symbol = coverageDraft {
                coverageDraft = nil
                draft = EarningsDraft(symbol: symbol, today: today)
            }
        }) {
            EarningsCoverageSheet(chinese: chinese, coverage: scheduleCoverage, open: { event in
                symbolFilter = event.symbol
                scope = .all
                selection = event.id
                showCoverage = false
            }, add: { symbol in
                coverageDraft = symbol
                showCoverage = false
            }, resolve: { forecast, day in
                store.resolveMonth(forecast.month, symbol: forecast.symbol, day: day, now: now)
            })
        }
        .sheet(isPresented: $showCloses) {
            if let closeRefresh {
                EarningsCloseSheet(chinese: chinese, store: store, session: closeRefresh, watch: Set(watch), quotes: quotes, now: now)
            }
        }
        .sheet(isPresented: $showHistoryBatch) {
            EarningsHistoryBatchView(chinese: chinese, store: store, quotes: quotes, client: client ?? .live, now: now, daily: historyDaily)
        }
        .sheet(item: $picking) { mode in
            EarningsFetchPicker(chinese: chinese, mode: mode, watch: watch, retry: mode == .retry ? notice?.retry ?? [] : [],
                                name: { [names] in names.local($0) }) { choice in
                confirmPicked(choice, hourly: mode == .hourly)
            }
        }
        .sheet(item: $linkingCall) { call in
            EarningsCallLinkSheet(chinese: chinese, store: store, call: call) { id in
                scope = .all
                selection = id
                linkingCall = nil
            }
        }
        .sheet(item: $callDraft) { item in
            EarningsCallEditor(chinese: chinese, store: store, draft: item) { event in
                scope = .all
                selection = event.id
                if !symbolFilter.isEmpty { symbolFilter = event.symbol }
                if !watch.contains(event.symbol) { watchOnly = false }
                reportStorage()
                callDraft = nil
            }
        }
        .sheet(item: $draft) { item in
            EarningsEditor(chinese: chinese, palette: palette, takenIDs: Set(store.events.map(\.id)), draft: item,
                           onSave: { event, oldID in
                               if store.save(edited: event, replacing: oldID) {
                                   selection = event.id
                                   scope = event.staleDate ? .all : isUpcoming(event) ? .upcoming : .reported
                                   if !symbolFilter.isEmpty, symbolFilter != event.symbol { symbolFilter = "" }
                               }
                               reportStorage()
                               draft = nil
                           },
                           onCancel: { draft = nil })
        }
    }

    var body: some View {
        let showDelete = Binding<Bool>(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
        return calendarSheets
        .alert(tr("Delete this entry?", "删除这条记录？"), isPresented: showDelete, presenting: pendingDelete) { event in
            Button(tr("Delete", "删除"), role: .destructive) {
                store.delete(id: event.id)
                reportStorage()
            }
            Button(tr("Cancel", "取消"), role: .cancel) {}
        } message: { event in
            Text(tr("\(event.symbol) on \(EarningsFormat.dayShort(event.day, chinese: false)) and its revision history will be removed from this Mac.",
                    "将从本机移除 \(event.symbol) 在 \(EarningsFormat.dayShort(event.day, chinese: true)) 的条目及其修订记录。"))
        }
        .alert(tr("Remove all saved after-hours readings?", "移除全部本机盘后快照？"), isPresented: $askClearHistory) {
            Button(tr("Remove", "移除"), role: .destructive) { historyDaily?.stop(); historyRetry?.stop(); store.historyArchive.clear() }
            Button(tr("Cancel", "取消"), role: .cancel) {}
        }
        .alert(tr("Clear the whole calendar?", "清空整个日历？"), isPresented: $askClear) {
            Button(tr("Clear", "清空"), role: .destructive) {
                polling?.stop()
                historyRetry?.stop()
                historyDaily?.stop()
                closeRefresh?.stop()
                store.removeAll()
                reportStorage()
            }
            Button(tr("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(tr("All \(store.events.count) entries, \(store.months.count) forecasts and saved readings will be removed. Exports exclude after-hours readings.",
                    "将从本机移除全部 \(store.events.count) 条记录、\(store.months.count) 条日期未定的预测及盘后快照。导出文件不包含快照。"))
        }
        .alert(tr("Refresh earnings hourly?", "每小时更新财报？"), isPresented: $askHourly) {
            Button(tr("Start hourly", "开始每小时更新")) {
                notice = nil
                if resumingHourly { polling?.resume(fetchTargets, now: Date()) }
                else { polling?.start(fetchTargets, calendar: store, now: Date()) }
            }
            Button(tr("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(tr("Now and hourly across Personal tabs, send each listed symbol and your saved key to api.twelvedata.com. Requests may use paid credits. Stop in Earnings or exit Personal.", "立即获取并在本次个人会话中每小时更新，切换页面后继续。每个代码与已保存的密钥将发送至 api.twelvedata.com，可能消耗付费额度。可在财报页停止或退出个人空间。") + "\n" + fetchTargets.joined(separator: ", "))
        }
        .alert(tr("Fetch earnings from Twelve Data?", "从 Twelve Data 获取财报数据？"), isPresented: $askFetch) {
            Button(tr("Fetch", "获取")) { runFetch(fetchTargets) }
            Button(tr("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(tr("Sidegleam will send \(fetchTargets.count) request(s) to api.twelvedata.com, one per symbol: \(fetchTargets.joined(separator: ", ")). Each request carries only the symbol and the Twelve Data key you saved in Markets. Nothing is sent unless you choose Fetch.",
                    "Sidegleam 将向 api.twelvedata.com 发送 \(fetchTargets.count) 个请求，每个代码一个：\(fetchTargets.joined(separator: "、"))。每个请求只包含代码和你在“行情”中保存的 Twelve Data 密钥。只有选择“获取”才会发送。"))
        }
    }

    @ViewBuilder private func pollingStatus(_ session: EarningsPolling) -> some View {
        if session.active {
            HStack {
                Label(tr("Hourly", "每小时"), systemImage: "clock.arrow.circlepath")
                Text(session.targets.joined(separator: ", ")).lineLimit(1).help(session.targets.joined(separator: ", "))
                Spacer()
                if session.busy { ProgressView().controlSize(.small) }
                else if let next = session.next { Text(tr("Next", "下次")); Text(next, style: .time) }
                Button(tr("Stop", "停止")) { session.stop() }
            }.font(.callout)
        } else if let reason = session.halt {
            let detail = switch reason {
            case .removed: tr("Watchlist target removed", "目标已移出自选")
            case .storage: tr("Check calendar storage", "请检查日历存储")
            case .provider(let error): error.message(chinese: chinese)
            }
            HStack {
                Text(tr("Hourly refresh stopped · ", "每小时更新已停止 · ") + detail).foregroundStyle(palette.warn)
                if !session.stopped.isEmpty {
                    let list = session.stopped.joined(separator: ", ")
                    Text(list).lineLimit(1).foregroundStyle(.secondary).help(list)
                }
                Spacer()
                if !session.stopped.isEmpty {
                    Button(tr("Re-enable…", "重新启用…")) {
                        fetchTargets = session.stopped
                        resumingHourly = true
                        askHourly = true
                    }
                    .disabled(fetching || !session.canResume)
                    .help(tr("Asks before sending. Needs every listed symbol on the watchlist and a writable calendar.", "发送前会先询问。需名单内代码仍全在自选且日历可写。"))
                }
                Button(tr("Dismiss", "关闭")) { session.stop() }
            }.font(.callout)
        }
    }

    private func refreshHistoryCount() {
        guard liveClock, store.loaded else { return }
        missingSessions = EarningsHistoryBatch.missing(store, quotes: quotes, now: now).count
    }

    private var scheduleCoverage: EarningsScheduleCoverage {
        EarningsScheduleCoverage(symbols: watch, events: store.events, quotes: quotes, today: today, now: now, months: store.months)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Earnings calendar", "财报日历")).font(.system(size: 20, weight: .semibold))
                if !watch.isEmpty, !store.storageFailed {
                    let coverage = scheduleCoverage
                    Button { showCoverage = true } label: {
                        Label(coverage.rows.isEmpty ? tr("Watchlist dates", "自选财报排期") : tr("No next date on file", "本机无下次排期") + " · \(coverage.missing)/\(coverage.rows.count)", systemImage: "calendar.badge.clock")
                    }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(palette.accent)
                        .help(tr("Review local watchlist dates", "核对自选财报排期"))
                } else {
                    Text(tr("Stored locally. Online refresh is opt-in.", "本机存储，联网更新需授权。"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Button { draft = EarningsDraft(symbol: symbolFilter.isEmpty ? (watch.first ?? "") : symbolFilter, today: today) } label: {
                Label(tr("Add", "添加"), systemImage: "plus")
            }
            Button(action: importFile) { Label(tr("Import JSON…", "导入 JSON…"), systemImage: "square.and.arrow.down") }
            Menu {
                Button(tr("Add standalone call…", "添加独立电话会议…")) {
                    callDraft = EarningsDraft(symbol: symbolFilter.isEmpty ? (watch.first ?? "") : symbolFilter, today: today)
                }
                Button(tr("Undated earnings", "日期未定的财报") + " · \(store.months.count)…") { showMonths = true }
                Button(tr("Export calendar…", "导出日历…")) { exportFile(sample: false) }.disabled(store.events.isEmpty && store.months.isEmpty)
                Button(tr("Save sample file…", "保存示例文件…")) { exportFile(sample: true) }
                Divider()
                Button(tr("Load synthetic sample", "载入合成示例")) { loadSample() }
                if store.events.contains(where: { $0.source == .sample }) {
                    Button(tr("Remove sample entries", "移除示例条目")) {
                        store.remove(source: .sample)
                        reportStorage()
                    }
                }
                Divider()
                if liveClock {
                    if let closeRefresh {
                        Button(tr("Check first closing prices…", "自动补取首日收盘价…")) { showCloses = true }
                            .disabled(closeRefresh.calendar != nil || store.storageFailed || watch.isEmpty || fetching)
                    }
                    Button(tr("Fill missing after-hours readings…", "补齐缺失的盘后快照…")) { showHistoryBatch = true }
                        .disabled(fetching || historyDaily?.active == true || store.historyArchive.blocked || store.storageFailed)
                }
                if starPreferences != nil {
                    Menu(tr("Saved bellwethers", "长期风向标")) {
                        if persistentStars.blocked {
                            Text(tr("Preferences unavailable. Reopen Earnings.", "偏好设置不可用，请重新打开财报。"))
                        } else if persistentStars.saved.isEmpty {
                            Text(tr("Right-click a weekly row to save", "右键点击七天列表中的记录即可保存"))
                        } else {
                            ForEach(persistentStars.saved.sorted(), id: \.self) { symbol in
                                Button(tr("Remove ", "移除 ") + symbol) { saveStar(symbol, false) }
                            }
                        }
                    }
                }
                if store.historyArchive.count > 0 {
                    Button(tr("Clear saved after-hours data…", "清空本机盘后快照…"), role: .destructive) { askClearHistory = true }
                }
                Button(tr("Clear calendar…", "清空日历…"), role: .destructive) { askClear = true }.disabled(store.events.isEmpty && store.months.isEmpty)
            } label: {
                Label(tr("Export & more", "导出与更多"), systemImage: "ellipsis.circle")
            }
            .fixedSize()
            if let polling, !polling.active {
                Button { prepareFetch(hourly: true) } label: {
                    Label(tr("Hourly…", "每小时…"), systemImage: "clock.arrow.circlepath")
                }.disabled(fetching || watch.isEmpty || (!symbolFilter.isEmpty && !watch.contains(symbolFilter)))
            }
            Button { prepareFetch() } label: {
                if fetching {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(tr("Fetching…", "获取中…"))
                    }
                } else {
                    Label(tr("Fetch from Twelve Data…", "从 Twelve Data 获取…"), systemImage: "arrow.down.circle")
                }
            }
            .disabled(fetching || polling?.active == true)
            .help(tr("Asks before sending anything. Uses the key saved in Markets.", "发送前会先询问。使用在“行情”中保存的密钥。"))
        }
        .frame(height: 38)
    }

    private func banner(_ item: EarningsNotice) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: item.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(item.isError ? palette.negative : palette.accent)
            Text(chinese ? item.zh : item.en).font(.system(size: 12)).lineLimit(item.lines).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if item.retry.contains(where: Set(watch).contains) {
                Button(tr("Retry…", "补取…")) { picking = .retry }
                    .disabled(fetching || polling?.active == true)
                    .help(tr("Review the failed or unrequested symbols of this batch before sending anything.", "发送前先复核本批次失败或未请求的代码。"))
            }
            Button { notice = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel(tr("Dismiss", "关闭"))
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(palette.surface, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke((item.isError ? palette.negative : palette.accent).opacity(0.35)))
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .background(palette.surface, in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(palette.ink.opacity(0.075)))
    }

    private func stat(_ title: String, _ value: String, _ detail: String, tint: Color? = nil, target: Bool = false) -> some View {
        card {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 4) {
                    Text(value).font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundStyle(tint ?? palette.ink).lineLimit(1).minimumScaleFactor(0.7)
                    // A quiet arrow on the short symbol line marks a card that opens its entry; title and date keep their width.
                    if target {
                        Spacer(minLength: 2)
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                }
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func recap(_ r: EarningsWeek.Recap) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(week.selection == nil ? tr("Week recap", "所选周回顾") : tr("Day recap", "当日回顾"), systemImage: "chart.bar")
                    .fontWeight(.semibold)
                Text(tr("Reported ", "已公布 ") + String(r.reported))
                let reports = r.peerReports(in: peers.book)
                if !reports.isEmpty {
                    Button(tr("Peers ", "同行观察 ") + String(reports.count)) {
                        showRecapPeers = true
                    }
                    .controlSize(.small)
                    .modifier(EarningsActivityHold(active: showRecapPeers))
                    .popover(isPresented: $showRecapPeers) {
                        EarningsPeerWindows(chinese: chinese, reports: reports, events: store.events, quotes: quotes.merging(indexQuotes) { own, _ in own },
                                            book: peers.book, now: now, names: names)
                    }
                }
                Spacer()
                if r.compared > 0 {
                    Text(tr("EPS · \(r.beats) beat · \(r.inline) in line · \(r.misses) miss", "每股收益 · 超 \(r.beats) · 符合 \(r.inline) · 不及 \(r.misses)") + " · n=\(r.compared)")
                } else if r.reported > 0 { Text(tr("No comparable EPS", "暂无可比每股收益")) }
            }
            if r.reported > 0 {
                HStack {
                    if let median = r.median {
                        Text(tr("First day up \(r.up)/\(r.moves) · Median ", "首日上涨 \(r.up)/\(r.moves) · 中位数 ") + EarningsImpact.percent(median))
                    } else { Text(tr("No comparable first-day returns", "暂无可比首日涨跌")) }
                    if r.moves < r.reported { Text(tr("Unavailable ", "首日不可比 ") + String(r.reported - r.moves)).foregroundStyle(.secondary) }
                    Spacer()
                    if r.paired > 0 {
                        Text(tr("EPS beat and fell ", "超预期但首日跌 ") + String(r.beatAndFell) + " · n=\(r.paired)")
                    }
                }
            }
        }.font(.system(size: 12)).monospacedDigit().padding(9)
            .background(.secondary.opacity(0.08), in: .rect(cornerRadius: 8))
            .padding(.horizontal, 12).padding(.bottom, 8)
    }

    /// Selects a summary card's exact entry. Keeps the scope, week page, pin and date when the row is already
    /// listed; otherwise opens All with the symbol and watchlist filters intact (the card comes from that pool).
    private func reveal(_ id: String, in rows: [EarningsEvent]) {
        if !rows.contains(where: { $0.id == id }) { scope = .all }
        selection = id
        cardScroll = id
        activity.touch()
    }

    private func revealing<Face: View>(_ id: String, in rows: [EarningsEvent], help: String, @ViewBuilder _ label: () -> Face) -> some View {
        Button { reveal(id, in: rows) } label: { label().contentShape(.rect(cornerRadius: 16)) }
            .buttonStyle(.plain)
            .help(help)
            .accessibilityHint(tr("Selects this entry and scrolls to its details", "选中此条目并滚动到详情"))
    }

    private func statStrip(_ rows: [EarningsEvent]) -> some View {
        let local: TimeZone? = scope == .week && !localDates ? nil : .current
        let s = EarningsMath.stats(pool.map { EarningsConsensus.attached($0, now: now) }, today: today, now: now, quotes: quotes, local: local)
        let open = tr("Select and show this entry", "选中并定位到此条目")
        return HStack(spacing: 14) {
            if let next = s.next {
                let position = EarningsPlacement.release(next, quote: quotes[next.symbol], local: local)
                let detail = position.day + " · " + position.caption(chinese: chinese)
                revealing(next.id, in: rows, help: next.symbol + " · " + detail + " · " + open) {
                    stat(tr("Next report", "下一场财报"), next.symbol, detail, target: true)
                }
            } else {
                stat(tr("Next report", "下一场财报"), "—", tr("Nothing scheduled", "暂无安排"))
            }
            if let call = s.nextCall {
                let certainty = (call.event.callStatus ?? .unknown).label(chinese)
                let exact = call.event.scheduledCall.map { $0.day + " " + $0.time + " · " + $0.zone + " · " + certainty } ?? certainty
                revealing(call.event.id, in: rows, help: exact + " · " + open) {
                    stat(tr("Next call", "下一场电话会") + " · " + certainty, call.event.symbol,
                         call.caption(now: now, chinese: chinese), tint: call.instant.timeIntervalSince(now) <= 3600 ? palette.warn : nil, target: true)
                }
                .accessibilityValue(exact)
            }
            stat(tr("Upcoming", "待发布"), "\(s.upcoming)", tr("\(s.upcomingSoon) within 14 days", "14 天内 \(s.upcomingSoon) 场"))
            stat(tr("EPS beat rate", "每股收益超预期比例") + " · n=\(s.compared)", s.beatRate.map { String(format: "%.0f%%", $0) } ?? "—",
                 tr("\(s.beats) beat · \(s.misses) miss · \(s.inline) in line", "超 \(s.beats) · 不及 \(s.misses) · 符合 \(s.inline)"))
            stat(tr("Avg EPS surprise", "平均每股收益意外") + " · n=\(s.surpriseCount)", EarningsFormat.percent(s.averageSurprisePercent),
                 s.awaiting > 0 ? tr(s.awaiting == 1 ? "1 past entry lacks a result" : "\(s.awaiting) past entries lack a result", "\(s.awaiting) 条已过期记录缺少结果") : tr("Actual vs estimate", "实际值对比预期"),
                 tint: s.averageSurprisePercent.map { $0 < 0 ? palette.negative : palette.accent })
                .help(tr("Only finite EPS surprises with a nonzero estimate enter the average.", "仅统计预期非零、偏差百分比可计算的每股收益。"))
        }
        .frame(height: 68)
    }

    // MARK: Empty state

    private var emptyState: some View {
        card {
            VStack(spacing: 14) {
                Image(systemName: "calendar.badge.clock").font(.system(size: 40)).foregroundStyle(palette.accent)
                Text(store.months.isEmpty ? tr("Your earnings calendar is empty", "财报日历还是空的") : tr("No exact dates yet", "已有预测，尚无具体日期")).font(.system(size: 18, weight: .semibold))
                Text(tr("Add report dates by hand, import a JSON file, or fetch per symbol from Twelve Data with the key you saved in Markets. Nothing leaves this Mac until you choose to fetch.",
                        "可以手动添加发布日期、导入 JSON 文件，或使用在“行情”中保存的密钥按代码从 Twelve Data 获取。在你选择获取之前，任何数据都不会离开本机。"))
                    .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 560)
                HStack(spacing: 10) {
                    Button(tr("Undated earnings", "日期未定") + " · \(store.months.count)") { showMonths = true }
                    Button(tr("Add entry", "添加条目")) { draft = EarningsDraft(symbol: watch.first ?? "", today: today) }
                    Button(tr("Import JSON…", "导入 JSON…"), action: importFile)
                    Button(tr("Load synthetic sample", "载入合成示例")) { loadSample() }
                    Button(tr("Save sample file…", "保存示例文件…")) { exportFile(sample: true) }
                }
                Text(tr("The sample uses invented companies (SMPL.A, SMPL.B, SMPL.C) and can be removed at any time.",
                        "示例使用虚构公司（SMPL.A、SMPL.B、SMPL.C），可随时移除。"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .padding(30)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: List

    private func scopeLabel(_ scope: EarningsScope) -> String {
        switch scope {
        case .upcoming: tr("Upcoming", "待发布") + " \(pool.filter(isUpcoming).count)"
        case .reported: tr("Past", "已过期") + " \(pool.filter { !isUpcoming($0) && ($0.hasReleaseDay || $0.isReported) }.count)"
        case .all: tr("All", "全部") + " \(pool.count)"
        case .week: tr("7 days", "七天")
        }
    }

    private func listPanel(_ rows: [EarningsEvent], current: String?, agenda: EarningsWeek.Agenda?) -> some View {
        return card {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Picker("", selection: $scope) {
                        Text(scopeLabel(.upcoming)).tag(EarningsScope.upcoming)
                        Text(scopeLabel(.reported)).tag(EarningsScope.reported)
                        Text(scopeLabel(.all)).tag(EarningsScope.all)
                        Text(scopeLabel(.week)).tag(EarningsScope.week)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 330)
                    if agenda != nil {
                        let label = weekCards ? tr("Compact week", "紧凑日期条") : tr("Show seven day cards", "展开七天卡片")
                        Button { weekCards.toggle(); activity.touch() } label: {
                            Image(systemName: weekCards ? "list.bullet" : "calendar")
                        }.controlSize(.small).help(label).accessibilityLabel(label)
                    }
                    Spacer(minLength: 4)
                    if !watch.isEmpty {
                        Toggle(tr("Watchlist only", "仅自选"), isOn: $watchOnly).toggleStyle(.checkbox).font(.system(size: 12))
                    }
                    Picker("", selection: $symbolFilter) {
                        Text(tr("All symbols", "全部代码")).tag("")
                        ForEach(symbolOptions, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().frame(width: 130)
                }
                .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 10)
                if let agenda {
                    EarningsWeekStrip(week: $week, localDates: $localDates, cards: $weekCards,
                                      watched: Set(watch), names: names, company: company, impact: impactHeadline, bellwethers: bellwethers, current: current,
                                      choose: { selection = $0; cardScroll = $0; activity.touch() }, agenda: agenda, today: today, chinese: chinese)
                        .onChange(of: localDates) {
                            if let day = week.selection { week.select(day, today: today) }
                            selection = nil
                            activity.touch()
                        }
                        .onChange(of: week.selection) {
                            if !rows.contains(where: { $0.id == selection }) { selection = nil }
                            activity.touch()
                        }
                        .onChange(of: week.page) { selection = nil }
                    if week.page < 0 {
                        recap(EarningsWeek.Recap(rows, quotes: quotes, now: now))
                    } else if week.page == 0 && week.selection == nil {
                        EarningsRecentBar(items: RecentEarnings.within48Hours(pool, now: now), names: names, company: company, impact: impactHeadline, chinese: chinese) { id in
                            scope = .all
                            selection = id
                        }
                    }
                }
                columns(date: tr("Date", "日期"), symbol: tr("Symbol", "代码"), period: tr("Period", "财报期"), estimate: tr("EPS est.", "预期"),
                        actual: tr("EPS act.", "实际"), surprise: tr("Surprise", "意外"), status: tr("Result", "结果"))
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 14).padding(.bottom, 6)
                Divider().opacity(0.6)
                if let agenda, rows.isEmpty, agenda.next != nil || agenda.recent != nil {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(tr("No scheduled reports in the next seven days.", "未来七天暂无已知财报日程。"))
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                        if let next = agenda.next { nearbyReport(next, upcoming: true) }
                        if let recent = agenda.recent { nearbyReport(recent, upcoming: false) }
                    }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else if rows.isEmpty {
                    Text(scope == .week ? tr("No reports for these dates and filters.", "所选日期和筛选条件下没有财报。") : scope == .upcoming ? tr("No upcoming reports match. Add one, import a file or fetch.", "没有符合条件的待发布财报。可以添加、导入或获取。")
                                            : tr("No entries match the current filters.", "没有符合当前筛选条件的条目。"))
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            let headers = localDates ? agenda?.slotHeaders : nil
                            LazyVStack(spacing: 2) {
                                ForEach(rows) { event in
                                    if let header = headers?[event.id] {
                                        slotHeading(header)
                                    }
                                    row(event, selected: event.id == current, placement: localDates || !event.hasReleaseDay ? agenda?.placements[event.id] : nil)
                                        .id(event.id)
                                }
                            }
                            .padding(6)
                        }.modifier(EarningsScrollActivity())
                            .onAppear {
                                if let selection { proxy.scrollTo(selection, anchor: .center) }
                                cardScroll = nil
                            }
                            .onChange(of: cardScroll) {
                                guard let id = cardScroll else { return }
                                proxy.scrollTo(id, anchor: .center)
                                cardScroll = nil
                            }
                            .onChange(of: scope) {
                                if scope == .all, let selection { proxy.scrollTo(selection, anchor: .center) }
                            }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func columns(date: String, symbol: String, period: String, estimate: String, actual: String, surprise: String, status: String) -> some View {
        HStack(spacing: 8) {
            Text(date).frame(width: 118, alignment: .leading)
            Text(symbol).frame(maxWidth: .infinity, alignment: .leading)
            Text(period).frame(width: 74, alignment: .leading)
            Text(estimate).frame(width: 62, alignment: .trailing)
            Text(actual).frame(width: 62, alignment: .trailing)
            Text(surprise).frame(width: 60, alignment: .trailing)
            Text(status).frame(width: 84, alignment: .trailing)
        }
        .lineLimit(1)
    }

    private func badge(_ outcome: EarningsOutcome) -> some View {
        let tint = palette.color(outcome)
        return Text(outcome.label(chinese: chinese))
            .font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .foregroundStyle(tint)
            .background(tint.opacity(0.14), in: .capsule)
    }

    private func slotHeading(_ header: EarningsWeek.SlotHeader) -> some View {
        let name = header.slot?.label(chinese) ?? tr("Time unknown · Exchange date", "时段未定 · 交易所日期")
        let date = EarningsFormat.dayShort(header.day, chinese: chinese)
        return HStack(spacing: 8) {
            Text(date + " · " + name)
            Text(String(header.count)).monospacedDigit().foregroundStyle(.secondary)
            Rectangle().fill(.secondary.opacity(0.22)).frame(height: 1)
        }
        .font(.system(size: 11, weight: .semibold))
        .padding(.horizontal, 8).padding(.top, 5)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }

    private func nearbyReport(_ item: EarningsPlacement.Item, upcoming: Bool) -> some View {
        Button {
            scope = .all
            selection = item.event.id
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(upcoming ? tr("Next on the calendar", "下一场日程") : tr("Latest reported entry", "最近已公布财报"))
                        .font(.caption).foregroundStyle(.secondary)
                    Text(item.event.symbol).font(.headline)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 5) {
                    Text(EarningsFormat.dayShort(item.position.day, chinese: chinese)).monospacedDigit()
                    Text(item.position.caption(chinese: chinese)).font(.caption).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }.padding(12).background(.secondary.opacity(0.08), in: .rect(cornerRadius: 8))
        }.buttonStyle(.plain).help(tr("Open this entry in All", "在全部财报中打开此条目"))
    }

    private func row(_ stored: EarningsEvent, selected: Bool, placement: EarningsPlacement?) -> some View {
        let e = EarningsConsensus.attached(stored, now: now)
        let dateNote = e.callDateNote(chinese: chinese)
        let filled = e.epsEstimate != stored.epsEstimate || e.revenueEstimate != stored.revenueEstimate
        let outcome = e.outcome(today: today, now: now)
        let impact = !e.hasReleaseDay && e.reportedTime == nil ? nil : impactHeadline(e)
        return Button { selection = e.id } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(EarningsFormat.dayShort(placement?.day ?? e.day, chinese: chinese)).font(.system(size: 13, weight: .medium)).monospacedDigit()
                    if let placement {
                        Text(placement.caption(chinese: chinese)).font(.system(size: 10)).foregroundStyle(.secondary)
                    } else {
                        Text(e.callOnly ? tr("Call date", "会议日期") : e.staleDate ? tr("Previous date", "原日期") : e.releaseTime?.local(in: .current).map { tr("Local ", "本地 ") + String($0.suffix(11)) } ?? EarningsFormat.relative(e.day, today: today, chinese: chinese)).font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 118, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        if !e.isReported && !e.callOnly {
                            Image(systemName: e.dateStatus == .confirmed ? "circle.fill" : "circle")
                                .font(.system(size: 8)).foregroundStyle(e.dateStatus == .confirmed ? palette.accent : palette.ink.opacity(0.65))
                                .help(tr("Release date · ", "发布日期 · ") + (e.dateStatus ?? .unknown).label(chinese))
                        }
                        if scope == .week && bellwethers.contains(e.symbol) {
                            Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow)
                        }
                        if let dateNote {
                            Image(systemName: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange).help(dateNote)
                        }
                        Text(e.symbol + (filled ? tr(" · snapshot", " · 快照补值") : "")).font(.system(size: 13, weight: .semibold))
                    }
                    if let name = names[e] {
                        Text(verbatim: name).font(.system(size: 11)).lineLimit(1).truncationMode(.middle).help(name)
                    }
                    if scope == .week, let stance = company.earningsStance(e, chinese: chinese) {
                        Text(stance).font(.system(size: 11)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(.primary).help(stance)
                    }
                    let timing = e.callOnly ? (e.callStatus ?? .unknown).label(chinese) : e.staleDate ? tr("Update needed", "待更新") : (e.reportedTime == nil ? "" : tr("Planned ", "原计划")) + e.session.label(chinese: chinese)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 4) {
                            Text(timing).foregroundStyle(.secondary)
                            if let impact { Text("· " + impact.text).foregroundStyle(impact.tint) }
                        }.fixedSize(horizontal: true, vertical: false)
                        if let impact { Text(impact.text).foregroundStyle(impact.tint).help(timing) }
                    }
                    .font(.system(size: 10))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(e.fiscalPeriod ?? "—").font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 74, alignment: .leading)
                Text(EarningsFormat.eps(e.epsEstimate, currency: e.epsCurrencyCode)).frame(width: 62, alignment: .trailing)
                Text(EarningsFormat.eps(e.epsActual, currency: e.epsCurrencyCode)).frame(width: 62, alignment: .trailing)
                Text(EarningsFormat.percent(e.epsSurprisePercent)).foregroundStyle(palette.color(outcome)).frame(width: 60, alignment: .trailing)
                badge(outcome).frame(width: 84, alignment: .trailing)
            }
            .font(.system(size: 12)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(selected ? palette.accent.opacity(0.13) : Color.clear, in: .rect(cornerRadius: 9))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel([e.symbol, names[e], scope == .week ? company.earningsStance(e, chinese: chinese) : nil, EarningsFormat.dayLong(placement?.day ?? e.day, chinese: chinese), placement?.caption(chinese: chinese), outcome.label(chinese: chinese), e.callOnly ? (e.callStatus ?? .unknown).label(chinese) : e.isReported ? nil : tr("Release date · ", "发布日期 · ") + (e.dateStatus ?? .unknown).label(chinese), dateNote, impact?.text].compactMap { $0 }.joined(separator: ", "))
        .contextMenu {
            companyAction(e)
            marketAction(e)
            if scope == .week {
                let saved = persistentStars.saved.contains(e.symbol)
                if !saved {
                    let marked = temporaryStars.contains(e.symbol)
                    Button(marked ? tr("Remove temporary star", "取消本次风向标") : tr("Mark as bellwether for this session", "设为本次风向标")) {
                        if marked { temporaryStars.remove(e.symbol) } else { temporaryStars.insert(e.symbol) }
                        weekCards = true
                        activity.touch()
                    }
                }
                if starPreferences != nil {
                    Button(saved ? tr("Remove saved bellwether", "移除长期风向标") : tr("Save bellwether on this Mac", "在本机保存长期风向标")) {
                        saveStar(e.symbol, !saved)
                    }.disabled(persistentStars.blocked)
                }
            }
            Button(tr("Edit…", "编辑…")) { draft = EarningsDraft(event: e) }
            Button(tr("Delete…", "删除…"), role: .destructive) { pendingDelete = e }
        }
    }

    private func saveStar(_ symbol: String, _ saved: Bool) {
        guard persistentStars.set(symbol, saved: saved, in: starPreferences, enabled: WorkspaceAccess.shared.enabled) else {
            notice = EarningsNotice(en: "Could not update saved bellwethers. Reopen Earnings and check preferences.",
                                    zh: "无法更新长期风向标，请重新打开财报并核对偏好设置。", isError: true)
            return
        }
        temporaryStars.remove(symbol)
        if saved { weekCards = true }
        activity.touch()
    }

    // MARK: Detail

    private func section(_ title: String) -> some View {
        Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
    }

    private func cell(_ title: String, _ value: String, tint: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(tint ?? palette.ink).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func comparison(_ title: String, estimate: String, actual: String, difference: String, percent: String, verdict: EarningsVerdict?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                section(title)
                Spacer()
                if let verdict {
                    let outcome: EarningsOutcome = verdict == .beat ? .beat : (verdict == .miss ? .miss : .inline)
                    badge(outcome)
                }
            }
            HStack(spacing: 8) {
                cell(tr("Estimate", "预期"), estimate)
                cell(tr("Actual", "实际"), actual)
                cell(tr("Difference", "差额"), difference, tint: verdict == nil ? nil : palette.color(verdict))
                cell(tr("Surprise", "意外"), percent, tint: verdict == nil ? nil : palette.color(verdict))
            }
        }
        .padding(10)
        .background(palette.ink.opacity(0.04), in: .rect(cornerRadius: 10))
    }

    private func change(_ now: Double?, _ before: Double?) -> (String, Color) {
        guard let now, let before, now != before else { return ("", palette.ink) }
        return (now > before ? "▲" : "▼", now > before ? palette.accent : palette.negative)
    }

    private func revisions(_ e: EarningsEvent) -> some View {
        let history = e.estimateHistory()
        return VStack(alignment: .leading, spacing: 6) {
            section(tr("Estimate revisions", "预期修订记录"))
            if history.count < 2 {
                Text(history.isEmpty ? tr("No estimate recorded.", "尚无预期数据。")
                                     : tr("No revisions yet. A changed estimate keeps the earlier value here.", "暂无修订。预期变动后，原值会保留在这里。"))
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(Array(history.enumerated()), id: \.offset) { index, item in
                    let previous = index > 0 ? history[index - 1] : nil
                    let eps = change(item.epsEstimate, previous?.epsEstimate)
                    let revenue = change(item.revenueEstimate, previous?.revenueEstimate)
                    HStack(spacing: 6) {
                        Text(index == history.count - 1 ? tr("Current", "当前") : EarningsFormat.dayShort(item.asOf, chinese: chinese))
                            .foregroundStyle(index == history.count - 1 ? palette.ink : palette.ink.opacity(0.65))
                            .frame(width: 96, alignment: .leading)
                        Text(EarningsFormat.eps(item.epsEstimate, currency: e.epsCurrencyCode)).frame(width: 58, alignment: .trailing)
                        Text(eps.0).foregroundStyle(eps.1).frame(width: 12)
                        Spacer(minLength: 2)
                        Text(EarningsFormat.amount(item.revenueEstimate, currency: e.revenueCurrencyCode, chinese: chinese))
                        Text(revenue.0).foregroundStyle(revenue.1).frame(width: 12)
                    }
                    .font(.system(size: 12)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                }
            }
        }
    }

    private func bar(_ value: Double?, peak: Double, tint: Color) -> some View {
        let height: CGFloat = value.map { peak > 0 ? max(2, 50 * abs($0) / peak) : 2 } ?? 0
        return RoundedRectangle(cornerRadius: 2).fill(tint.opacity((value ?? 0) < 0 ? 0.5 : 1)).frame(width: 9, height: height)
    }

    private func trackRecord(_ e: EarningsEvent) -> some View {
        let history = Array(store.events.filter { $0.symbol == e.symbol && $0.epsActual != nil }.suffix(8)).map { EarningsConsensus.attached($0, now: now) }
        let peak = history.flatMap { [abs($0.epsActual ?? 0), abs($0.epsEstimate ?? 0)] }.max() ?? 0
        return VStack(alignment: .leading, spacing: 6) {
            section(tr("\(e.symbol) EPS track record", "\(e.symbol) 每股收益历史"))
            if history.isEmpty {
                Text(tr("No reported results for this symbol yet.", "该代码暂无已发布的结果。")).font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(history) { item in
                        VStack(spacing: 3) {
                            HStack(alignment: .bottom, spacing: 2) {
                                bar(item.epsEstimate, peak: peak, tint: palette.ink.opacity(0.28))
                                bar(item.epsActual, peak: peak, tint: palette.color(item.outcome(today: today, now: now)))
                            }
                            .frame(height: 50, alignment: .bottom)
                            Text(EarningsFormat.percent(item.epsSurprisePercent)).font(.system(size: 9)).monospacedDigit()
                                .foregroundStyle(palette.color(item.outcome(today: today, now: now)))
                            Text(String(item.day.prefix(7))).font(.system(size: 9)).foregroundStyle(.secondary)
                        }
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                    }
                }
                Text(tr("Grey: estimate. Colour: actual. Heights use absolute EPS; losses are drawn lighter.", "灰色为预期，彩色为实际。柱高取每股收益绝对值，亏损以浅色显示。"))
                    .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func currencyLabel(_ e: EarningsEvent) -> String {
        guard e.epsCurrencyCode != e.revenueCurrencyCode else { return e.currency }
        return tr("EPS \(e.epsCurrencyCode) · revenue \(e.revenueCurrencyCode)", "每股收益 \(e.epsCurrencyCode) · 营收 \(e.revenueCurrencyCode)")
    }

    @ViewBuilder private func researchSelection(_ event: EarningsEvent) -> some View {
        let options = company.candidates(for: event)
        if event.source != .sample && (!options.isEmpty || event.researchID != nil) {
            let linked = company.verdict(for: event)
            let automatic = tr("Latest active verdict", "自动选择最新判断")
            let missing = tr("Link unavailable · choose again", "关联失效 · 请重新选择")
            VStack(alignment: .leading, spacing: 4) {
                Menu {
                    Button(automatic) { store.linkResearch(nil, to: event.id, today: today); reportStorage() }
                    Divider()
                    ForEach(options) { v in
                        Button(v.stanceDay + " · " + v.stance.label(chinese: chinese) + " · " + v.id) {
                            store.linkResearch(v, to: event.id, today: today)
                            reportStorage()
                        }
                    }
                } label: {
                    Text(event.researchID == nil ? automatic : linked.map { $0.stanceDay + " · " + $0.id } ?? missing)
                        .lineLimit(1).truncationMode(.middle)
                }
                if event.researchID != nil && linked == nil {
                    Text(tr("The linked verdict is unavailable. No substitute was selected.", "指定判断不可用，未自动改用其他判断。")).font(.caption).foregroundStyle(palette.warn)
                }
            }
        }
    }

    private func detail(_ stored: EarningsEvent) -> some View {
        // Display copy: a missing estimate of a reported metric may come from a pre-report snapshot (noted in the consensus block).
        let e = EarningsConsensus.attached(stored, now: now)
        let outcome = e.outcome(today: today, now: now)
        let epsVerdict = EarningsMath.verdict(actual: e.epsActual, estimate: e.epsEstimate, tolerance: EarningsMath.epsTolerance)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(e.symbol).font(.system(size: 22, weight: .semibold))
                if let period = e.fiscalPeriod { Text(period).font(.system(size: 13)).foregroundStyle(.secondary) }
                Spacer()
                badge(outcome)
            }
            if let name = names[e] { Text(verbatim: name).font(.headline).textSelection(.enabled) }
            VStack(alignment: .leading, spacing: 3) {
                Text((e.staleDate ? tr("Previous · ", "原日期 · ") : e.reportedTime == nil ? "" : tr("Planned · ", "原计划 · ")) + EarningsFormat.dayLong(e.day, chinese: chinese) + " · " + e.session.label(chinese: chinese)).font(.system(size: 13, weight: .medium))
                Text((!e.staleDate && e.releaseTime == nil ? EarningsFormat.relative(e.day, today: today, chinese: chinese) + " · " : "") + tr("Exchange-local date", "交易所当地日期") + " · " + currencyLabel(e))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                if !e.isReported || e.dateStatus != nil {
                    Label(tr("Release date · ", "发布日期 · ") + (e.dateStatus ?? .unknown).label(chinese),
                          systemImage: e.dateStatus == .confirmed ? "circle.fill" : "circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if stored.hasReleaseDay && stored.source != .sample {
                    if let checked = stored.checkedAt {
                        Text(tr("Date checked locally · ", "本机核对时间 · ") + EarningsTiming.localStamp(checked, chinese: chinese))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Button(tr("I checked the release date", "我已核对发布日期")) {
                            store.recordCheck(stored, at: Date())
                            reportStorage()
                        }
                        if stored.checkedAt != nil {
                            Button(tr("Clear check", "清除核对标记")) {
                                store.recordCheck(stored, at: nil)
                                reportStorage()
                            }
                        }
                    }.controlSize(.small).disabled(store.storageFailed)
                }
                if outcome == .awaiting {
                    Text(tr("The scheduled date or time has passed without a recorded result.", "已过计划日期或时刻，尚未记录结果。"))
                        .font(.system(size: 11)).foregroundStyle(palette.warn).fixedSize(horizontal: false, vertical: true)
                }
            }
            if (!stored.staleDate && stored.releaseTime != nil) || stored.callTime != nil || stored.reportedTime != nil {
                EarningsTiming(event: stored, now: now, chinese: chinese)
            }
            comparison(tr("Earnings per share", "每股收益"),
                       estimate: EarningsFormat.eps(e.epsEstimate, currency: e.epsCurrencyCode), actual: EarningsFormat.eps(e.epsActual, currency: e.epsCurrencyCode),
                       difference: EarningsFormat.signedEps(e.epsSurprise, currency: e.epsCurrencyCode), percent: EarningsFormat.percent(e.epsSurprisePercent), verdict: epsVerdict)
            comparison(tr("Revenue", "营收"),
                       estimate: EarningsFormat.amount(e.revenueEstimate, currency: e.revenueCurrencyCode, chinese: chinese),
                       actual: EarningsFormat.amount(e.revenueActual, currency: e.revenueCurrencyCode, chinese: chinese),
                       difference: EarningsFormat.amount(e.revenueSurprise, currency: e.revenueCurrencyCode, chinese: chinese, signed: true),
                       percent: EarningsFormat.percent(e.revenueSurprisePercent), verdict: e.revenueVerdict)
            researchSelection(stored)
            if let monitoring = company.monitoring(for: stored, today: today) {
                EarningsResearchSection(chinese: chinese, monitoring: monitoring,
                                        edit: editMonitor.map { open in { open(stored.symbol, monitoring.verdict, $0) } })
                    .id(stored.id)
            } else if company.unavailable && stored.source != .sample {
                Text(tr("Research archive unavailable", "研究存档不可用")).font(.caption).foregroundStyle(palette.warn)
            }
            if !stored.staleDate || stored.reportedTime != nil {
                EarningsImpactSection(chinese: chinese, palette: palette, event: stored, events: store.events, quotes: quotes, intraday: intraday,
                                  candidates: Array(Set(symbolOptions).union(quotes.keys)).sorted(), now: now, store: peers, names: names, historyClient: liveClock ? (client ?? .live) : nil, archive: store.historyArchive, retry: historyRetry, calendarStore: store, dailyRefresh: dailyRefresh, indexQuotes: indexQuotes, watched: Set(watch), currentQuotes: currentQuotes, closeRefresh: closeRefresh)
            }
            EarningsConsensusSection(chinese: chinese, palette: palette, event: stored, now: now, onRecord: { recordSnapshot(stored) })
            revisions(stored)
            trackRecord(stored)
            Text(tr("Source: \(e.source.label(chinese: false)) · updated \(EarningsFormat.dayShort(EarningsDay.string(e.updatedAt), chinese: false)). “—” means the value was not supplied. EPS basis (GAAP or adjusted) is as supplied.",
                    "来源：\(e.source.label(chinese: true)) · 更新于 \(EarningsFormat.dayShort(EarningsDay.string(e.updatedAt), chinese: true))。“—”表示未提供该数值。每股收益口径（GAAP 或调整后）以来源为准。"))
                .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func companyAction(_ event: EarningsEvent) -> some View {
        if let openCompany, let symbol = event.companyTarget {
            Button { openCompany(symbol) } label: {
                Label(tr("Company details", "公司详情") + " · " + symbol, systemImage: "building.2")
            }.help(tr("View local records without fetching quotes.", "查看本机记录，不触发行情请求。"))
        }
    }

    /// Beside Company details: the exact watched code (zero shares included) opens on the Markets daily chart. Other
    /// codes stay disabled with the reason; nothing is added to the watchlist or requested.
    @ViewBuilder private func marketAction(_ event: EarningsEvent) -> some View {
        if let openMarket, let symbol = event.companyTarget {
            if MarketSelection.canReveal(event, symbols: symbols) {
                Button {
                    if !openMarket(event) {
                        notice = EarningsNotice(en: "Could not open \(symbol) in Markets. Check that this exact listing is still in the watchlist.",
                                                zh: "无法在“行情”中打开 \(symbol)，请确认该完整代码仍在自选中。", isError: true)
                    }
                } label: {
                    Label(tr("Open in Markets", "查看行情"), systemImage: "chart.xyaxis.line")
                }.help(tr("Show \(symbol) on the Markets daily chart.", "在“行情”日线图中查看 \(symbol)。"))
            } else {
                let reason = tr("\(symbol) is not in the watchlist. Add this exact listing in Markets to open its chart.",
                                "\(symbol) 未加入自选。请先在“行情”中添加该完整代码再查看走势。")
                Button {} label: {
                    Label(tr("Open in Markets · Not in watchlist", "查看行情 · 未加入自选"), systemImage: "eye.slash")
                }.disabled(true).help(reason).accessibilityHint(reason)
            }
        }
    }

    /// Company details and Open in Markets share one row, stacking when the detail column is too narrow.
    @ViewBuilder private func detailLinks(_ event: EarningsEvent) -> some View {
        if event.companyTarget != nil, openCompany != nil || openMarket != nil {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { companyAction(event); marketAction(event) }
                VStack(alignment: .leading, spacing: 4) { companyAction(event); marketAction(event) }
            }
        }
    }

    private func detailPanel(_ selected: EarningsEvent?) -> some View {
        card {
            VStack(alignment: .leading, spacing: 0) {
                if let e = selected {
                    detailLinks(e).buttonStyle(.link).padding(.horizontal, 16).padding(.top, 10)
                    ScrollView {
                        if e.callOnly {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(e.symbol).font(.title2.bold())
                                if let name = names[e] { Text(verbatim: name).font(.headline).textSelection(.enabled) }
                                if let period = e.fiscalPeriod { Text(period) }
                                Text(tr("Standalone call · Report date not supplied", "独立会议 · 未提供财报发布日期")).foregroundStyle(.secondary)
                                EarningsTiming(event: e, now: now, chinese: chinese)
                                if e.source != .sample {
                                    Button(tr("Attach to report…", "关联到财报…")) { linkingCall = e }
                                        .disabled(store.storageFailed)
                                }
                            }.padding(16)
                        } else { detail(e).padding(16) }
                    }.modifier(EarningsScrollActivity())
                    Divider().opacity(0.6)
                    HStack {
                        Button {
                            if e.callOnly { callDraft = EarningsDraft(event: e) }
                            else { draft = EarningsDraft(event: e) }
                        } label: { Label(tr("Edit…", "编辑…"), systemImage: "pencil") }
                        if let openResearch {
                            Button { openResearch(e.symbol, e.researchID) } label: { Label(tr("Open research", "打开研究"), systemImage: "doc.text.magnifyingglass") }
                                .disabled(e.researchID != nil && company.verdict(for: e) == nil)
                                .help(tr("Show \(e.symbol) in Research.", "在“研究”中查看 \(e.symbol)。"))
                        }
                        Spacer()
                        Button(role: .destructive) { pendingDelete = e } label: { Label(tr("Delete…", "删除…"), systemImage: "trash") }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                } else {
                    Text(tr("Select an entry to see actual vs estimate and its revision history.", "选择一条记录，查看实际与预期对比及修订记录。"))
                        .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: Actions

    private func recordSnapshot(_ e: EarningsEvent) -> EarningsSnapshotOutcome {
        let outcome = store.recordSnapshot(id: e.id, now: Date())
        reportStorage()
        return outcome
    }

    private func reportStorage() {
        if let rejection = store.lastRejection {
            notice = EarningsNotice(en: rejection.storeMessage(chinese: false), zh: rejection.storeMessage(chinese: true), isError: true)
        } else if store.storageFailed {
            notice = EarningsNotice(en: "The calendar could not be saved to this Mac. Your change is kept only until the app closes.",
                                    zh: "日历无法保存到本机。本次修改仅保留到应用关闭。", isError: true)
        }
    }

    private func loadSample() {
        let summary = store.merge(EarningsSample.events(today: today))
        scope = .all
        notice = EarningsNotice(en: "Loaded the synthetic sample (\(summary.added) new entries). Remove it any time from Export & more.",
                                zh: "已载入合成示例（新增 \(summary.added) 条）。可随时在“导出与更多”中移除。")
        reportStorage()
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = tr("Choose a Sidegleam earnings JSON file", "选择 Sidegleam 财报 JSON 文件")
        panel.prompt = tr("Import", "导入")
        choosingFile = true
        defer { choosingFile = false; activity.touch() }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= EarningsCodec.maxBytes else { throw EarningsCodecError.tooLarge }
            let result = try EarningsCodec.decode(Data(contentsOf: url), markAs: .imported)
            let priorMonths = store.months.count
            let summary = store.merge(import: result)
            let addedMonths = store.months.count - priorMonths
            scope = .all
            let conflicts = summary.periodConflicts
            let accepted = result.events.count - conflicts.count
            let warning = conflicts.first.map { "Skipped \(conflicts.count) quarter conflict(s), first \($0). " } ?? ""
            let warningZH = conflicts.first.map { "财季冲突跳过 \(conflicts.count) 条，首条 \($0)。" } ?? ""
            notice = EarningsNotice(
                en: warning + "Imported \(accepted) entries: \(summary.added) new, \(summary.updated) updated, \(summary.revised) estimate revisions, \(result.skipped) skipped as invalid. New forecasts: \(addedMonths)/\(result.months.count).",
                zh: warningZH + "已导入 \(accepted) 条：新增 \(summary.added)，更新 \(summary.updated)，预期修订 \(summary.revised)，因无效跳过 \(result.skipped)。新增预测 \(addedMonths)/\(result.months.count)。",
                isError: !conflicts.isEmpty || (result.events.isEmpty && result.months.isEmpty && result.skipped > 0))
            reportStorage()
            if store.lastRejection != nil { return }
        } catch let error as EarningsCodecError {
            notice = EarningsNotice(en: error.message(chinese: false), zh: error.message(chinese: true), isError: true)
        } catch {
            notice = EarningsNotice(en: "The file could not be read.", zh: "无法读取该文件。", isError: true)
        }
    }

    private func exportFile(sample: Bool) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = sample ? "sidegleam-earnings-sample.json" : "sidegleam-earnings.json"
        panel.message = sample ? tr("Save a synthetic sample you can edit and import", "保存可编辑并导入的合成示例")
                               : tr("Export your earnings calendar", "导出你的财报日历")
        choosingFile = true
        defer { choosingFile = false; activity.touch() }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let events = sample ? EarningsSample.events(today: today) : store.events
            let months = sample ? [:] : store.months
            try EarningsCodec.encode(EarningsCodec.withoutLinks(events), now: Date(), months: months).write(to: url, options: .atomic)
            notice = EarningsNotice(en: "Saved \(events.count) entries and \(months.count) forecasts to \(url.lastPathComponent).", zh: "已将 \(events.count) 条记录及 \(months.count) 条月份预测保存到 \(url.lastPathComponent)。")
        } catch {
            notice = EarningsNotice(en: "The file could not be saved.", zh: "无法保存该文件。", isError: true)
        }
    }

    private func prepareFetch(hourly: Bool = false) {
        // Unfiltered with several watchlist symbols: choose 1 to 8 in the review sheet. One symbol keeps the alert.
        if symbolFilter.isEmpty && watch.count > 1 {
            picking = hourly ? .hourly : .fetch
            return
        }
        let targets = symbolFilter.isEmpty ? Array(watch.prefix(8)) : [symbolFilter]
        guard !targets.isEmpty else {
            notice = EarningsNotice(en: "There is no symbol to fetch. Add symbols to your watchlist or pick one in the symbol filter.",
                                    zh: "没有可获取的代码。请先添加自选，或在代码筛选中选择一个。", isError: true)
            return
        }
        fetchTargets = targets
        resumingHourly = false
        if hourly { askHourly = true } else { askFetch = true }
    }

    /// The sheet's final button. Rechecks access and the current watchlist, then reuses the existing paths with the
    /// exact codes in watchlist order. False keeps the sheet open; nothing was read or sent.
    private func confirmPicked(_ choice: EarningsFetchSelection, hourly: Bool) -> Bool {
        // The request order must be the reviewed one; a reorder the sheet has not shown yet is rejected, not swapped in.
        // A retry keeps its batch order. Manual and hourly fetches never overlap.
        guard !fetching, polling?.active != true, let targets = choice.confirmed(watch: symbols, authorized: WorkspaceAccess.shared.enabled),
              targets == choice.targets else { return false }
        if hourly {
            guard let polling, !polling.active else { return false }
            notice = nil
            polling.start(targets, calendar: store, now: Date())
            return polling.active
        }
        runFetch(targets)
        return true
    }

    /// Runs only after the user confirmed the dialog. The key is read here, at that moment, and never stored by this view.
    private func runFetch(_ targets: [String]) {
        // Personal access ended after the dialog: neither the key nor the network is touched.
        guard WorkspaceAccess.shared.enabled else {
            notice = Self.fetchNotice(EarningsFetchReport(targets: targets, stop: .access, unrequested: targets), watch: symbols)
            return
        }
        let key: String
        do {
            guard let saved = try Vault.read("twelveData"), !saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                notice = EarningsNotice(en: EarningsFetchError.missingKey.message(chinese: false), zh: EarningsFetchError.missingKey.message(chinese: true), isError: true)
                return
            }
            key = saved
        } catch {
            notice = EarningsNotice(en: "The saved Twelve Data key could not be read.", zh: "无法读取已保存的 Twelve Data 密钥。", isError: true)
            return
        }
        let provider = TwelveDataEarnings(client: client ?? .live)
        let day = today
        fetching = true
        fetchTask = Task {
            // The batch rechecks access and cancellation before each request and after each reply. Its summary already
            // names refused or unsaved writes, so reportStorage() is not called over it.
            let report = await EarningsFetchBatch.run(targets, store: store, today: day, allowed: { WorkspaceAccess.shared.enabled }) { symbol in
                try await provider.fetch(symbol: symbol, key: key)
            }
            fetching = false
            if Task.isCancelled { return }
            notice = Self.fetchNotice(report, watch: symbols)
            // Browsing only widens after at least one symbol was saved.
            if !report.saved.isEmpty && scope != .week { scope = .all }
        }
    }

    private static func fetchNotice(_ report: EarningsFetchReport, watch: [String]) -> EarningsNotice {
        EarningsNotice(en: report.summary(chinese: false), zh: report.summary(chinese: true), isError: report.isError, lines: nil,
                       retry: report.retryTargets(watch: watch))
    }
}
