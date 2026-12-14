import AppKit
import SwiftUI

struct NewsRecoveryNote: View {
    let chinese: Bool
    let since: Date

    var body: some View {
        let date = since.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened,
                                                    locale: Locale(identifier: chinese ? "zh_CN" : "en_US")))
        Label(chinese ? "上次回补限 24 小时 · 从 \(date) 起" : "Last recovery capped at 24h · from \(date)",
              systemImage: "clock.badge.exclamationmark")
            .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            .help(chinese ? "按来源筛选时，更早发布的普通新稿可能未入选。关闭时间筛选可查看仍在缓存中的候选。" :
                  "Earlier newly discovered stories may fall outside the per-feed window. Turn off the filter to include retained candidates.")
    }
}

/// Personal-mode news reader for user-added HTTPS RSS/Atom feeds.
/// Mounted only after the user switches to Personal. Nothing is fetched until the user clicks Refresh.
struct NewsView: View {
    let chinese: Bool
    @State private var store: NewsStore
    private var positions: [Position] = []
    private var localNames: [String: String] = [:]
    private var market: () -> NewsMarket = { NewsMarket() }
    @State private var onlyHeld = false
    @State private var expandedDays: Set<Date> = []
    @State private var headingDate = Date()
    private var filter: NewsSelection { NewsSelection(positions: positions, onlyHeld: onlyHeld, query: storyQuery, localNames: localNames) }
    private var openCompany: ((String) -> Void)?
    /// Opens an exact watched code on the Markets chart; false when the latest watchlist no longer has it. Nil in Demo.
    private var openMarket: ((String) -> Bool)?
    @State private var chartUnavailable: String?
    private var chart: NewsChartLinks? {
        guard let openMarket else { return nil }
        return NewsChartLinks(positions: positions) { symbol in
            if !openMarket(symbol) { chartUnavailable = symbol }
        }
    }
    @State private var selection: NewsSidebarSelection = .all
    @State private var selectedItemID: String?
    @State private var steppedID: String?
    @State private var removing: SavedNewsItem?
    @State private var removingEvent: NewsSavedEvents.Entry?
    @State private var rankingConsent: NewsRankingConsent.Draft?
    @State private var rankingUnavailable = false

    private func bookmark(_ member: NewsRankedMember) {
        if let saved = store.savedItem(member) { removing = saved }
        else { store.saveStory(member) }
    }
    @State private var newSourceURL = ""
    @State private var addError: String?
    @State private var showingSymbolFeed = false
    /// Session-only template for symbol feeds; empty until the user enters one, never saved.
    @State private var symbolTemplate = ""
    @State private var showingAISettings = false
    @State private var showingSchedule = false
    @State private var showingOverviewHistory = false
    @State private var showingBriefHistory = false
    @State private var showingDaily = false
    @State private var summary = NewsSummaryController()
    @State private var overview: NewsSummaryController
    @State private var storyQuery = ""
    @State private var sourceQuery = ""
    @FocusState private var storySearchFocused: Bool
    /// Session-only return point owned by the personal workspace; nil in previews, which keep their fixed initial state.
    private var returning: NewsReturnMemory?
    private var target: NewsAlert.Target?
    @State private var returnSession = 0
    @State private var pendingReturn: NewsReturnPoint?
    @State private var returnScroll: String?
    /// Back to the ranked or saved event a Read in feed jump came from; this reading only, never remembered.
    @State private var eventReturn: NewsEventReturn?

    init(chinese: Bool) {
        self.chinese = chinese
        let store = NewsStore.live()
        _store = State(initialValue: store)
        _overview = State(initialValue: store.overviewController())
    }

    init(chinese: Bool, store: NewsStore, positions: [Position] = [], localNames: [String: String] = [:], market: @escaping () -> NewsMarket = { NewsMarket() }, initialItem: String? = nil, initialSection: NewsSidebarSelection = .all, initialQuery: String = "", initialOnlyHeld: Bool = false, initialEventReturn: NewsEventReturn? = nil, returning: NewsReturnMemory? = nil, target: NewsAlert.Target? = nil, openCompany: ((String) -> Void)? = nil, openMarket: ((String) -> Bool)? = nil) {
        self.positions = positions
        self.localNames = localNames
        self.market = market
        self.openCompany = openCompany
        self.openMarket = openMarket
        _selection = State(initialValue: initialSection)
        _storyQuery = State(initialValue: initialQuery)
        _onlyHeld = State(initialValue: initialOnlyHeld)
        _selectedItemID = State(initialValue: initialItem)
        _eventReturn = State(initialValue: initialEventReturn)
        self.returning = returning
        self.target = target
        if let returning {
            // Reads only the plain memory here; sources, ranking and visible rows are checked on appear.
            var point = returning.point ?? NewsReturnPoint()
            if let target { point = point.revealing(target) }
            _selection = State(initialValue: point.section)
            _storyQuery = State(initialValue: point.query)
            _onlyHeld = State(initialValue: point.onlyHeld)
            _expandedDays = State(initialValue: point.expandedDays)
            _selectedItemID = State(initialValue: point.selectedID)
            _returnSession = State(initialValue: returning.session)
            _pendingReturn = State(initialValue: returning.point != nil || target != nil ? point : nil)
        }
        self.chinese = chinese
        _store = State(initialValue: store)
        _overview = State(initialValue: store.overviewController())
    }

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    /// The rows the list shows for the current section and filters. Only one section's rows are non-empty, so `order`
    /// is the list's on-screen order.
    private func listing(_ filter: NewsSelection) -> (items: [NewsItem], saved: [SavedNewsItem], days: [NewsSelection.Day],
                                                     bookmarks: [NewsSelection.SavedDay], sourceCount: Int, order: [String]) {
        let unfiltered = sectionItems
        let items = filter.stories(unfiltered)
        let saved = selection == .saved ? filter.saved(store.saved) : []
        let days = selection == .ranked ? filter.days(store.rankedEvents, expanded: expandedDays) : []
        let bookmarks = selection == .savedEvents ? filter.savedDays(store.savedEvents.entries) : []
        let order = items.map(\.id) + saved.map(\.id) + days.flatMap(\.visible).map(\.id) + bookmarks.flatMap { $0.entries.map(\.id) }
        return (items, saved, days, bookmarks, unfiltered.count, order)
    }

    private var returnPoint: NewsReturnPoint {
        NewsReturnPoint(section: selection, query: storyQuery, onlyHeld: onlyHeld, expandedDays: expandedDays, selectedID: selectedItemID)
    }

    /// Reopens the remembered list once per mount. Removed sources and holdings fall back, an alert target reveals its row,
    /// and a selection the list no longer shows is cleared rather than opened.
    private func restoreReturnPoint() {
        guard var point = pendingReturn else { return }
        pendingReturn = nil
        point = point.restored(sources: Set(store.sources.map(\.id)),
                               rankedAvailable: store.aiSettings.enabled || !store.rankedEvents.isEmpty,
                               holdings: !filter.holdings.isEmpty)
        if let target, case .ranked(let id) = target, let event = store.event(id: id), event.importance == .low {
            point = point.revealing(target, lowDay: Calendar.current.startOfDay(for: event.rankedAt))
        }
        selection = point.section
        storyQuery = point.query
        onlyHeld = point.onlyHeld
        expandedDays = point.expandedDays
        selectedItemID = point.keepingSelection(in: listing(filter).order).selectedID
        returnScroll = selectedItemID
    }

    var body: some View {
        let filter = self.filter
        let rows = listing(filter)
        let order = rows.order
        let visibleIDs = Set(order)
        HSplitView {
            sidebar
                .frame(minWidth: 220, idealWidth: 250, maxWidth: 320)
            ScrollViewReader { proxy in
                storyList(rows.items, rows.saved, rows.days, filter, rows.bookmarks, rows.sourceCount, first: order.first)
                    // Only reader stepping follows; list and overview clicks keep their scroll position.
                    // A nil anchor scrolls minimally, so a row already on screen does not move.
                    .onChange(of: steppedID) { _, id in
                        guard let id else { return }
                        proxy.scrollTo(id)
                        steppedID = nil
                    }
            }
            .frame(minWidth: 320, idealWidth: 380, maxWidth: 520)
            VStack(spacing: 0) {
                if let navigation = NewsReaderNavigation(ids: order, selected: selectedItemID) {
                    readerNavigation(navigation)
                    Divider()
                }
                // A new identity per selection restarts the reader scroll at the top.
                reader.id(selectedItemID)
            }
            .frame(minWidth: 460, maxWidth: .infinity)
        }
        .frame(minWidth: 1100, minHeight: 585)
        .onAppear {
            store.loadIfNeeded()
            if let language = store.previewLanguage, language != chinese { store.setRefreshPreview(false, chinese: chinese) }
            restoreReturnPoint()
        }
        .task(id: returnScroll) {
            guard let id = returnScroll else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            returnScroll = nil
            if selectedItemID == id { steppedID = id }
        }
        // Written to plain session memory on every change, never on disappear, so a late teardown cannot write back.
        .onChange(of: returnPoint, initial: true) { _, point in returning?.remember(point, session: returnSession) }
        .onChange(of: chinese) {
            store.cancelRanking()
            store.setRefreshPreview(false, chinese: chinese)
            summary.reset()
        }
        .sheet(item: $rankingConsent) { draft in
            NewsRankingConsent(draft: draft, store: store) { scope in
                rankingUnavailable = !store.startRankingSession(scope)
            }
        }
        .confirmationDialog(t("Remove saved event?", "移除整组收藏？"), isPresented: Binding(
            get: { removingEvent != nil }, set: { if !$0 { removingEvent = nil } }), titleVisibility: .visible,
            presenting: removingEvent) { entry in
                Button(t("Remove event", "移除事件"), role: .destructive) {
                    if store.savedEvents.remove(entry), selection == .savedEvents, selectedItemID == entry.id { selectedItemID = nil }
                }
                Button(t("Cancel", "取消"), role: .cancel) {}
            } message: { entry in
                Text(entry.event.title + t(" · Saved stories and briefs stay.", " · 单篇收藏和简报将保留。"))
            }
        .confirmUnsave($removing, store: store, chinese: chinese) { id in
            if selection == .saved && selectedItemID == id { selectedItemID = nil }
        }
        .alert(t("Could not open in Markets", "无法在“行情”中打开"), isPresented: Binding(
            get: { chartUnavailable != nil }, set: { if !$0 { chartUnavailable = nil } }), presenting: chartUnavailable) { _ in
                Button(t("OK", "好")) {}
            } message: { symbol in
                Text(t("\(symbol) is no longer in the watchlist. Nothing was added or requested.", "\(symbol) 已不在自选中。未添加代码，也未请求行情。"))
            }
        .onDisappear {
            // Feed refreshes and the session auto-refresh keep running while another tab is shown;
            // NewsStore.stopSession() ends them when the Personal session ends.
            if store.rankingSession == nil { store.cancelRanking() }
            overview.reset()
            summary.cancel()
        }
        .onChange(of: filter.holdings.isEmpty) { _, empty in if empty { onlyHeld = false } }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in headingDate = .now }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            headingDate = .now
            expandedDays = []
        }
        .onChange(of: visibleIDs) {
            if let id = selectedItemID, !visibleIDs.contains(id) { selectedItemID = nil }
        }
        .onChange(of: selection) {
            overview.reset()
            dropEventReturn()
        }
        // Shared settings may change from another window or sheet; the story preview and result are cleared with the overview.
        .onChange(of: store.aiSettings) {
            overview.reset()
            summary.reset()
        }
        .onChange(of: selectedItemID) { _, _ in
            summary.reset()
            dropEventReturn()
        }
        .sheet(isPresented: $showingDaily) { DailyOverviewSheet(store: store, chinese: chinese) }
        .sheet(isPresented: $showingBriefHistory) {
            NewsOverviewHistory(archive: store.briefArchive, chinese: chinese)
        }
        .sheet(isPresented: $showingOverviewHistory) {
            NewsOverviewHistory(archive: store.overviewArchive, chinese: chinese)
        }
        .sheet(isPresented: $showingAISettings) {
            NewsAISettingsSheet(chinese: chinese, store: store, onSave: store.updateAISettings)
        }
        .sheet(isPresented: $showingSymbolFeed) {
            NewsSymbolFeedSheet(chinese: chinese, choices: NewsSymbolFeed.choices(positions), subscribed: Set(store.sources.map(\.url)),
                                autoRefresh: store.autoRefresh, template: $symbolTemplate) { urls in
                let added = try store.addSources(urls.map(\.absoluteString))
                addError = nil
                if added.count == 1 { selection = .source(added[0].id) } else if !added.isEmpty { selection = .all }
            }
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Text(t("News", "新闻")).font(.title2.weight(.semibold))
                Spacer()
                Button {
                    store.refresh()
                } label: {
                    if store.isRefreshing { ProgressView().controlSize(.small) }
                    else { Label(t("Refresh", "刷新"), systemImage: "arrow.clockwise") }
                }
                .disabled(store.isRefreshing || store.sources.isEmpty)
                .keyboardShortcut("r", modifiers: .command)
                .help(t("Fetch all subscribed sources now (⌘R)", "立即获取所有订阅（⌘R）"))
            }
            .padding(.horizontal, 12).padding(.top, 12)

            autoRefreshControls
                .padding(.horizontal, 12).padding(.bottom, 8)
            Button { showingDaily = true } label: {
                Label(t("Daily overview", "每日总览") + " · " + (store.dailyPlan == nil ? store.dailyStatus.label(chinese) : t("On", "开启")), systemImage: "clock")
            }.buttonStyle(.link).padding(.bottom, 5)
            Button { showingBriefHistory = true } label: {
                Label(t("Saved event briefs", "已保存的事件简报"), systemImage: "doc.text")
            }.buttonStyle(.link).padding(.bottom, 5)
            Button { showingOverviewHistory = true } label: {
                Label(t("Saved AI overviews", "已保存的 AI 总览"), systemImage: "archivebox")
            }.buttonStyle(.link).padding(.bottom, 8)

            List(selection: Binding(get: { selection }, set: { selection = $0 ?? .all })) {
                Section(t("Library", "资料库")) {
                    Label(t("All stories", "全部新闻"), systemImage: "newspaper").tag(NewsSidebarSelection.all)
                    Label(t("Saved", "已收藏") + " (\(store.saved.count))", systemImage: "star").tag(NewsSidebarSelection.saved)
                    Label(t("Saved events", "收藏事件") + " (\(store.savedEvents.entries.count))", systemImage: "star.square")
                    .tag(NewsSidebarSelection.savedEvents)
                if store.aiSettings.enabled || !store.rankedEvents.isEmpty {
                        Label(store.hasAutomaticPreview ? t("AI ranked · Review ready", "AI 排序 · 待确认") : t("AI ranked", "AI 排序") + " (\(store.rankedEvents.count))", systemImage: "list.number")
                            .tag(NewsSidebarSelection.ranked)
                    }
                }
                Section(t("Sources", "订阅源")) {
                    if store.sources.isEmpty {
                        Text(t("No sources yet. Add an HTTPS RSS or Atom address below.", "还没有订阅源。请在下方添加 HTTPS RSS 或 Atom 地址。"))
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        TextField(t("Filter sources", "筛选订阅源"), text: $sourceQuery)
                            .textFieldStyle(.roundedBorder)
                    }
                    ForEach(store.sources(matching: sourceQuery)) { source in
                        sourceRow(source).tag(NewsSidebarSelection.source(source.id))
                            .contextMenu {
                                Button(t("Refresh this source", "刷新此订阅")) { store.refresh(only: source.id) }
                                    .disabled(store.isRefreshing)
                                Button(t("Auto-rank new stories…", "选择自动排序来源…")) {
                                    rankingConsent = .init(sources: store.sources.filter { store.state.cache[$0.id] != nil },
                                                           initialID: source.id, settings: store.aiSettings, chinese: chinese)
                                }.disabled(!store.autoRefresh || !store.aiSettings.enabled || store.isRefreshing || store.rankingSession != nil || store.previewLanguage != nil || store.state.cache[source.id] == nil)
                                Toggle(t("Track snippet updates", "追踪摘要更新"), isOn: Binding(
                                    get: { source.trackUpdates == true },
                                    set: { store.setTrackUpdates($0, sourceID: source.id) }
                                )).disabled(store.isRefreshing)
                                Button(t("Copy address", "复制地址")) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(source.url, forType: .string)
                                }
                                Divider()
                                Button(t("Remove source", "移除订阅"), role: .destructive) {
                                    if selection == .source(source.id) { selection = .all }
                                    store.removeSource(source.id)
                                }
                            }
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    TextField("https://example.com/feed.xml", text: $newSourceURL)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addSource)
                    Button(t("Add", "添加"), action: addSource)
                        .disabled(newSourceURL.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text(t("Only add public feeds you are permitted to use. Addresses, including any query parameters, are stored locally in plain text. Never include tokens, keys or account details.",
                       "仅添加你获准使用的公开订阅。地址（含查询参数）在本地明文保存。请勿包含令牌、密钥或账号信息。"))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(t("Add symbol news feed…", "添加个股新闻订阅…")) { showingSymbolFeed = true }
                    .buttonStyle(.link).font(.caption).disabled(store.invalidArchive)
                if let addError {
                    Text(addError).font(.caption).foregroundStyle(.red)
                }
                if let failure = store.savedEvents.failure {
                    Text(failure.label(chinese))
                        .font(.caption).foregroundStyle(.orange)
                    Button(t("Reload saved events", "重新加载收藏事件")) { store.savedEvents.reload() }
                }
                if let storageError = store.storageError {
                    Text(t("Storage error: ", "存储错误：") + storageError).font(.caption).foregroundStyle(.red)
                    if store.pendingWrite {
                        Text(t("Refresh waits until the current changes are saved.", "当前更改保存成功后才能刷新。"))
                            .font(.caption).fixedSize(horizontal: false, vertical: true)
                    }
                    if store.invalidArchive || store.pendingWrite {
                        Button(store.invalidArchive ? t("Reload repaired archive", "重新读取已修复的归档") : t("Retry local save", "重试本地保存")) {
                            store.retryPersistence()
                        }
                    }
                }
                if store.bookmarkRolledBack {
                    Text(t("Bookmark change was undone. Repeat that action separately.", "收藏变更已撤销，请单独重做该操作。"))
                        .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    showingAISettings = true
                } label: {
                    Label(store.aiSettings.enabled ? t("News AI: on", "新闻 AI：已开启") : t("News AI: off", "新闻 AI：已关闭"),
                          systemImage: "sparkles")
                }
                .buttonStyle(.link)
            }
            .padding(12)
        }
    }

    private func sourceRow(_ source: NewsSource) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(source.title ?? URL(string: source.url)?.host ?? source.url).lineLimit(1)
            if let since = store.state.cache[source.id]?.truncatedSince {
                NewsRecoveryNote(chinese: chinese, since: since)
            }
            if source.trackUpdates == true {
                Label(t("Tracking snippet updates", "正在追踪摘要更新"), systemImage: "clock.arrow.circlepath")
                    .font(.caption).foregroundStyle(.secondary)
            }
            // Dates may wrap to a second line in a narrow sidebar instead of truncating.
            sourceHealth(source.id, health: store.health(of: source.id))
                .font(.caption).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Fetching takes precedence. A failure, current or reopened from the archive, keeps a one-source retry, its count
    /// and time, and the last good cache; the exact error stays in the tooltip and VoiceOver while this session has it.
    @ViewBuilder private func sourceHealth(_ id: String, health: NewsSourceHealth) -> some View {
        let status = health.statusLine(chinese: chinese) { storyDate($0) }
        if let cache = health.cacheLine(chinese: chinese, date: { storyDate($0) }), let detail = health.failureDetail(chinese: chinese) {
            HStack(spacing: 10) {
                Text(status).foregroundStyle(.red)
                    .help(detail)
                    .accessibilityLabel(status + t(". ", "。") + detail)
                Button(t("Retry", "重试")) { store.refresh(only: id) }
                    .buttonStyle(.link).disabled(store.isRefreshing)
                    .fixedSize().tint(.accentColor)
                    .accessibilityHint(t("Refreshes this source only", "仅刷新此订阅源"))
            }
            Text(cache).help(detail)
        } else {
            Text(status)
        }
    }

    private func addSource() {
        do {
            let source = try store.addSource(newSourceURL)
            newSourceURL = ""
            addError = nil
            selection = .source(source.id)
        } catch let error as NewsFeedError {
            addError = error.message(chinese: chinese)
        } catch {
            addError = error.localizedDescription
        }
    }

    // MARK: Story list

    private var sectionItems: [NewsItem] {
        switch selection {
        case .all: return store.items(for: nil)
        case .source(let id): return store.items(for: id)
        case .saved, .savedEvents, .ranked: return []
        }
    }

    private var autoRefreshControls: some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(t("Auto-refresh this session", "本次会话自动刷新"), isOn: Binding(
                get: { store.autoRefresh },
                set: { $0 ? store.startAutoRefresh() : store.stopAutoRefresh() }))
                .toggleStyle(.switch).controlSize(.small)
                .disabled(store.sources.isEmpty)
            if let last = store.state.lastFullAttempt {
                Text(t("Last full attempt: ", "上次全量尝试：") + storyDate(last))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .help(t("When the latest refresh of all feeds started, manual or scheduled. Includes failed attempts. Single-feed retries and cancelled runs leave this time unchanged.",
                            "最近一次刷新全部订阅源（手动或定时）的开始时间。即使全部失败也计入。单源重试和取消刷新不更新此时间。"))
            }
            Text(autoRefreshDetail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button { showingSchedule = true } label: {
                Label(t("Edit intervals…", "编辑刷新间隔…"), systemImage: "slider.horizontal.3")
            }
            .buttonStyle(.link).font(.caption)
            .disabled(store.invalidArchive)
            .help(t("Change the open, closed and night-open intervals. Applying saves them without fetching.",
                    "修改开市、闭市、夜间开市间隔。应用只保存，不会获取。"))
            .accessibilityHint(t("Currently \(store.state.schedule.openMinutes) minutes open, \(store.state.schedule.closedMinutes) closed, \(store.state.schedule.nightOpenMinutes) open at night.",
                                 "当前开市 \(store.state.schedule.openMinutes) 分钟，闭市 \(store.state.schedule.closedMinutes) 分钟，夜间开市 \(store.state.schedule.nightOpenMinutes) 分钟。"))
            .sheet(isPresented: $showingSchedule) {
                NewsScheduleEditor(chinese: chinese, settings: store.state.schedule, autoRefresh: store.autoRefresh) { settings in
                    store.updateSchedule(settings)
                }
            }
            if let plan = store.rankingSession {
                let label = t("Stop · \(plan.remaining) requests left", "停止自动排序 · 剩余 \(plan.remaining) 次")
                Button(label) { store.stopRankingSession() }
                    .buttonStyle(.link).help(plan.scope.sources.map(\.url).joined(separator: "\n"))
                let end = plan.deadline.formatted(date: .omitted, time: .shortened)
                let name = t("\(plan.scope.sources.count) feeds", "\(plan.scope.sources.count) 个订阅源")
                Text(t("Until \(end) · \(name)", "截止 \(end) · \(name)"))
                    .lineLimit(1).font(.caption)
            } else if rankingUnavailable {
                Text(t("Could not start. Finish any ranking review and retry.", "未能开启，请先结束已有排序复核再试。"))
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .help(t("Every \(store.state.schedule.openMinutes) min while New York, Hong Kong or Shanghai is open (\(store.state.schedule.nightOpenMinutes) min from 01:00 to 07:00), every \(store.state.schedule.closedMinutes) min otherwise. Lunch counts as open. Hong Kong half days end at noon. Holiday calendars cover Hong Kong in 2026–2027 and Shanghai in 2026. Other years use weekday estimates for these markets. No refresh from 01:00 to 07:00 when all are closed. AI ranking requires separate authorization.",
                "纽约、香港或上海开盘时每 \(store.state.schedule.openMinutes) 分钟（01:00–07:00 为 \(store.state.schedule.nightOpenMinutes) 分钟），其余时间每 \(store.state.schedule.closedMinutes) 分钟。沪港午休算开盘，港股半日市于中午 12 点收市。休市日历覆盖香港 2026–2027 年、上海 2026 年，其他年份按工作日估算。01:00–07:00 且全部休市时不刷新。AI 排序需单独授权。"))
    }

    private var autoRefreshDetail: String {
        guard store.autoRefresh, let next = store.nextScheduledRefresh else {
            return t("Off. Paced by market hours when on.", "已关闭。开启后按市场时段调整频率。")
        }
        if store.scheduledQuiet {
            return t("Quiet now. Resumes when New York, Hong Kong or Shanghai opens, or at 07:00.",
                     "静默中，纽约、香港或上海开市或 07:00 起恢复。")
        }
        return t("Next: ", "下次：") + storyDate(next)
    }

    private func storyList(_ listedItems: [NewsItem], _ listedSaved: [SavedNewsItem],
                           _ days: [NewsSelection.Day], _ filter: NewsSelection, _ bookmarks: [NewsSelection.SavedDay], _ sourceCount: Int, first: String?) -> some View {
        let total = switch selection {
        case .saved: store.state.saved.count
        case .savedEvents: store.savedEvents.entries.count
        case .ranked: store.state.ranking.events.count
        case .all, .source: sourceCount
        }
        let listCount = bookmarks.reduce(0) { $0 + $1.entries.count } + listedItems.count + listedSaved.count + days.reduce(0) { $0 + $1.total }
        return VStack(spacing: 0) {
            HStack {
                Text(listTitle).font(.headline).lineLimit(1)
                Spacer()
                if !filter.holdings.isEmpty {
                    Toggle(isOn: $onlyHeld) {
                        Label(t("Holdings only", "只看持仓"), systemImage: "briefcase.fill")
                    }.toggleStyle(.button).controlSize(.small).help(t("Only original titles tagged with a held listing", "仅显示原始标题标注持仓代码的新闻"))
                }
                Text(filter.activeFilters == .none ? String(listCount) : "\(listCount)/\(total)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
            }
            .padding(.horizontal, 12).frame(height: 44)
            HStack(spacing: 6) {
                // Local to the News list: ⌘F focuses this field, not the sidebar source filter.
                Button { storySearchFocused = true } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.borderless)
                    .keyboardShortcut("f", modifiers: .command)
                    .help(t("Search stories (⌘F). Press Return to open the first result.", "搜索新闻（⌘F），按回车打开首条结果"))
                    .accessibilityLabel(t("Search stories", "搜索新闻"))
                TextField(t("Title, source, symbol or local name", "标题、来源、代码或本机名称"), text: $storyQuery)
                    .focused($storySearchFocused)
                    .onSubmit {
                        // Return jumps to the first visible match; blank text or no match stays put.
                        guard !filter.query.isEmpty, let first else { return }
                        step(to: first)
                        storySearchFocused = false
                    }
                    .onExitCommand { storyQuery = "" }
                    .help(t("Search by exact symbol for untagged headlines using unique local names. Holdings and alerts still require explicit tags. ⌘F to focus, Return to open the first result.",
                            "输入完整代码可按唯一的本机名称查找未标注代码的原文。持仓筛选和预警仍需明确代码。⌘F 聚焦，回车打开首条结果。"))
                    .textFieldStyle(.roundedBorder)
            }
            .padding(.horizontal, 12).padding(.bottom, 8)
            if filter.activeFilters != .none {
                HStack {
                    switch filter.activeFilters {
                    case .both: Text(t("Search + holdings", "搜索和持仓筛选"))
                    case .holdings: Text(t("Holdings filter", "持仓筛选"))
                    case .search: Text(t("Search active", "正在搜索"))
                    case .none: EmptyView()
                    }
                    Spacer()
                    Button(t("Clear filters", "清除筛选")) {
                        storyQuery = ""
                        onlyHeld = false
                    }.controlSize(.small)
                }.font(.caption).padding(.horizontal, 12).padding(.bottom, 8)
            }
            Divider()
            if selection == .ranked {
                TimelineView(.periodic(from: .now, by: 60)) { _ in
                    NewsRankingPanel(chinese: chinese, store: store, selectedID: $selectedItemID, openCompany: openCompany,
                                     bookmark: bookmark, removeEvent: { removingEvent = $0 }, overview: overview, days: days, market: market(), headingDate: headingDate, now: Date(),
                                     expandedDays: $expandedDays, filter: filter, chart: chart)
                }
            } else if filter.hidesAll(total: total, matching: listCount) {
                emptyState(selection == .savedEvents ? t("No matching saved events", "没有匹配的收藏事件") : t("No matching stories", "暂无匹配新闻"),
                           t(total == 1 ? "Clear filters to see the only item in this section." : "Clear filters to see all \(total) items in this section.", "清除筛选即可查看本栏全部 \(total) 条记录。"), "line.3.horizontal.decrease.circle")
            } else if selection == .savedEvents {
                if bookmarks.isEmpty {
                    emptyState(t("No saved events", "暂无收藏事件"), t("Choose Save event in a ranked story.", "在排序事件详情中选择“收藏事件”。"), "star.square")
                } else {
                    TimelineView(.periodic(from: .now, by: 60)) { _ in
                        let current = market()
                        let now = Date()
                        List(selection: $selectedItemID) {
                            ForEach(bookmarks) { day in
                                Section {
                                    ForEach(day.entries) { row in
                                        savedEventRow(row, filter: filter, market: current, now: now)
                                    }
                                } header: {
                                    let label = NewsSelection.Day.label(day.id, chinese: chinese, now: headingDate)
                                    Text(t("Ranked · ", "入流 · ") + label + " · " + String(day.entries.count))
                                }
                            }
                        }
                    }
                }
            } else if selection == .saved {
                if listedSaved.isEmpty {
                    emptyState(t("Nothing saved", "暂无收藏"), t("Save a story with the star button to keep it here.", "点击星标即可收藏新闻。"), "star")
                } else {
                    List(listedSaved, selection: $selectedItemID) { saved in
                        // The row's own snapshot drives the star and arrow, never the current feed entry with that ID.
                        NewsStoryActionRow(chinese: chinese, selected: selectedItemID == saved.id, state: NewsStoryQuickAction.saved(saved),
                                           toggle: { removing = saved }) {
                            headline(saved.title)
                        } meta: {
                            Text(metaLine(source: saved.sourceTitle, date: saved.published))
                                .font(.caption).foregroundStyle(.secondary)
                        } footer: {
                            if let link = saved.link {
                                Text(verbatim: link).font(.caption2).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle).help(link)
                            }
                        }
                        .padding(.vertical, 3).tag(saved.id)
                        .contextMenu {
                            NewsCompanyLinks(chinese: chinese, symbols: NewsCompany.symbols(saved.title), open: openCompany, names: localNames, menu: true, chart: chart)
                            NewsActions(chinese: chinese, title: saved.title, url: saved.link.flatMap { URL(string: $0) }.flatMap(Self.webURL), saved: true) { removing = saved }
                        }
                    }
                }
            } else if listedItems.isEmpty {
                emptyState(t("No stories", "暂无新闻"),
                           store.sources.isEmpty ? t("Add a source, then click Refresh.", "添加订阅源后点击刷新。")
                               : t("Click Refresh to fetch stories.", "点击刷新以获取新闻。"),
                           "newspaper")
            } else {
                List(listedItems, selection: $selectedItemID) { item in
                    // Same save/unsave path as the reader: a full metadata match, so a reused ID or changed link saves separately.
                    NewsStoryActionRow(chinese: chinese, selected: selectedItemID == item.id, state: NewsStoryQuickAction.feed(item, saved: store.state.saved),
                                       toggle: { bookmark(NewsRankedMember(item: item)) }) {
                        headline(item.title)
                        if item.revisionBaseID != nil, let discovered = item.discoveredAt {
                            Text(t("Revision found ", "发现修订于 ") + storyDate(discovered, full: true))
                                .font(.caption).foregroundStyle(Color.accentColor)
                        }
                    } meta: {
                        Text(metaLine(source: item.sourceTitle, date: item.published))
                            .font(.caption).foregroundStyle(.secondary)
                    } footer: {
                        if !item.snippet.isEmpty {
                            Text(item.snippet).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    .padding(.vertical, 3).tag(item.id)
                    .contextMenu {
                        NewsCompanyLinks(chinese: chinese, symbols: NewsCompany.symbols(item.title), open: openCompany, names: localNames, menu: true, chart: chart)
                        NewsActions(chinese: chinese, title: item.title, url: item.openableURL, saved: store.savedItem(NewsRankedMember(item: item)) != nil) { bookmark(NewsRankedMember(item: item)) }
                    }
                }
            }
        }
    }

    private func headline(_ title: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if filter.held(title) {
                Image(systemName: "briefcase.fill").foregroundStyle(Color.accentColor)
                    .accessibilityLabel(t("Holding", "涉及持仓"))
            }
            Text(title).font(.body.weight(.medium)).lineLimit(2)
        }
    }

    private var listTitle: String {
        switch selection {
        case .all: return t("All stories", "全部新闻")
        case .saved: return t("Saved", "已收藏")
        case .savedEvents: return t("Saved events", "收藏事件")
        case .ranked: return t("AI ranked events", "AI 排序事件")
        case .source(let id):
            let source = store.sources.first { $0.id == id }
            return source?.title ?? source?.url ?? t("Source", "订阅源")
        }
    }

    private func storyDate(_ date: Date, full: Bool = false) -> String {
        date.formatted(Date.FormatStyle(date: full ? .complete : .abbreviated, time: .shortened,
                                        locale: Locale(identifier: chinese ? "zh_CN" : "en_US")))
    }

    private func metaLine(source: String, date: Date?) -> String {
        guard let date else { return source + " · " + t("No date", "无日期") }
        return source + " · " + storyDate(date)
    }

    private func emptyState(_ title: String, _ detail: String, _ symbol: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.largeTitle).foregroundStyle(.tertiary)
            Text(title).font(.headline)
            Text(detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Reader

    /// Steps through the rows the list currently shows. Selection only: filters, search text and fetches stay untouched.
    private func readerNavigation(_ navigation: NewsReaderNavigation) -> some View {
        HStack(spacing: 8) {
            Button { step(to: navigation.previous) } label: {
                Label(t("Previous", "上一条"), systemImage: "chevron.up")
            }
            .disabled(navigation.previous == nil)
            .help(t("Previous item in the list", "列表中的上一条"))
            Text("\(navigation.position) / \(navigation.total)")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .accessibilityLabel(t("Item \(navigation.position) of \(navigation.total)", "第 \(navigation.position) 条，共 \(navigation.total) 条"))
            Button { step(to: navigation.next) } label: {
                Label(t("Next", "下一条"), systemImage: "chevron.down")
            }
            .disabled(navigation.next == nil)
            .help(t("Next item in the list", "列表中的下一条"))
            Spacer()
        }
        .controlSize(.small).labelStyle(.titleAndIcon)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(t("Reader navigation", "阅读导航"))
    }

    private func step(to id: String?) {
        guard let id else { return }
        selectedItemID = id
        steppedID = id
    }

    @ViewBuilder
    private var reader: some View {
        if selection == .savedEvents, let id = selectedItemID, let entry = store.savedEvents.entry(id) {
            eventReader(entry.event)
        } else if selection == .ranked, let id = selectedItemID, let event = store.event(id: id) {
            eventReader(event)
        } else if selection == .saved, let id = selectedItemID, let saved = store.savedItem(id) {
            switch store.savedReading(saved) {
            case .cached(let item): storyReader(item, saved: saved)
            case .changed: savedReader(saved, changed: true)
            case .missing: savedReader(saved, changed: false)
            }
        } else if selection != .saved && selection != .savedEvents && selection != .ranked, let id = selectedItemID, let item = store.item(id: id) {
            storyReader(item)
        } else if selection == .savedEvents {
            emptyState(t("Saved event details", "收藏事件详情"),
                       t("Select a saved event to review its sources and any matching historical brief.", "选择收藏事件，查看报道来源和对应的历史简报。"), "star.square")
        } else if selection == .ranked {
            emptyState(t("Ranked event details", "排序事件详情"),
                       t("Select an event to review the original reports.", "选择排序事件，查看原始报道。"), "newspaper")
        } else {
            emptyState(t("Select a story", "选择一条新闻"), t("Stories are shown from the feed snippet. Open the source for the full article.", "这里显示订阅提供的摘要，完整内容请打开原文。"), "doc.text")
        }
    }

    private func storyReader(_ item: NewsItem, saved: SavedNewsItem? = nil) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let back = eventReturn, back.applies(section: selection, selectedID: item.id) {
                    eventReturnButton(back)
                }
                Text(item.sourceTitle.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(item.title).font(.system(size: 26, weight: .bold, design: .serif)).textSelection(.enabled)
                if let saved {
                    savedDates(saved)
                    Text(t("Current feed snippet · stored separately from this bookmark", "当前订阅摘要 · 与收藏分开保存"))
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(item.published.map { storyDate($0, full: true) } ?? t("No publication date", "无发布日期"))
                        .font(.callout).foregroundStyle(.secondary)
                }
                NewsCompanyLinks(chinese: chinese, symbols: NewsCompany.symbols(item.title), open: openCompany, names: localNames, chart: chart)
                readerActions(title: item.title, link: item.openableURL, saved: store.savedItem(NewsRankedMember(item: item)) != nil) { bookmark(NewsRankedMember(item: item)) }
                Divider()
                Text(item.snippet.isEmpty ? t("This feed provides no text for the story.", "该订阅没有提供正文摘要。") : item.snippet)
                    .font(.system(size: 16, design: .serif)).lineSpacing(5).textSelection(.enabled)
                    .foregroundStyle(item.snippet.isEmpty ? .secondary : .primary)
                if store.aiSettings.enabled {
                    Divider()
                    let rowID = saved?.id ?? item.id
                    NewsSummaryPanel(chinese: chinese, item: item, settings: store.aiSettings, controller: summary, store: store,
                                     isSelected: { selectedItemID == rowID })
                        .onChange(of: item) { summary.reset() }
                        .onDisappear { summary.reset() }
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .top)
        }
    }

    private func eventReader(_ event: NewsRankedEvent) -> some View {
        let sources = NewsEventSources(event, chinese: chinese)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(event.importance.label(chinese: chinese).uppercased()).font(.caption.weight(.semibold))
                    .foregroundStyle(event.importance == .high ? .red : .secondary)
                Text(event.title).font(.system(size: 24, weight: .bold, design: .serif)).textSelection(.enabled)
                let publication = event.publication
                Text(publication.label(chinese: chinese))
                    .font(.callout).foregroundStyle(publication.inconsistent ? Color.orange : Color.secondary)
                Text(t("Model: \(event.model) · Ranked at ", "模型 \(event.model) · 入流时间 ") + storyDate(event.rankedAt)
                     + t(". Check the original stories.", "。请核对原始新闻。"))
                    .font(.caption).foregroundStyle(.secondary)
                Divider()
                NewsCompanyLinks(chinese: chinese, symbols: NewsCompany.symbols(event), open: openCompany, names: localNames, chart: chart)
                if let entry = store.savedEvents.entry(event.id) {
                    if entry.matches(event) {
                        Button(t("Remove saved event…", "移除收藏事件…")) { removingEvent = entry }
                    } else {
                        Text(t("Another version is saved.", "已收藏另一版本。")).foregroundStyle(.orange)
                    }
                } else {
                    Button { store.saveEvent(event) } label: {
                        Label(t("Save event", "收藏事件"), systemImage: "star")
                    }.help(t("Keep all source titles and links locally without snippets.", "本机保留整组来源标题和链接，不复制摘要。"))
                }
                if selection != .savedEvents {
                    NewsEventBriefPanel(event: event, store: store, chinese: chinese).id(event.id)
                } else {
                    SavedEventAnalysis(event: event, archive: store.briefArchive, chinese: chinese).id(event.id)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(t("Stories (\(event.members.count))", "新闻（\(event.members.count)）")).font(.headline)
                    if !sources.names.isEmpty {
                        let count = sources.names.count
                        Text(t(count == 1 ? "1 named source" : "\(count) named sources", "\(count) 个具名来源"))
                            .font(.caption).foregroundStyle(.secondary)
                            .help(sources.names.joined(separator: "\n"))
                    }
                }
                ForEach(event.members, id: \.itemID) { member in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(member.title).font(.body.weight(.medium)).textSelection(.enabled)
                        Text(metaLine(source: member.sourceTitle, date: member.published)).font(.caption).foregroundStyle(.secondary)
                        HStack {
                            let archived = selection == .savedEvents
                            let existing = archived ? store.archivedBookmark(member) : store.savedItem(member)
                            Button(existing != nil ? t("Unsave…", "取消收藏…") : t("Save", "收藏")) {
                                if let saved = archived ? store.archivedBookmark(member) : store.savedItem(member) { removing = saved }
                                else { store.saveStory(member) }
                            }
                            NewsActions.copyButton(member.title, chinese: chinese)
                        }.controlSize(.small)
                        HStack(spacing: 10) {
                            if let url = member.link.flatMap({ URL(string: $0) }).flatMap(Self.webURL) {
                                Button(t("Open source", "打开原文")) { NSWorkspace.shared.open(url) }
                            }
                            if selection == .savedEvents {
                                switch store.archivedReading(member) {
                                case .cached(let reviewed):
                                    Button(t("Read in feed", "在订阅中阅读")) {
                                        guard store.archivedReading(member) == .cached(reviewed) else { return }
                                        revealFeedItem(reviewed, from: event)
                                    }
                                case .changed:
                                    Text(t("Feed entry changed", "订阅条目已变更")).font(.caption).foregroundStyle(.orange)
                                case .missing:
                                    Text(t("No longer in the feed cache", "已不在订阅缓存中")).font(.caption).foregroundStyle(.tertiary)
                                }
                            } else if let item = store.item(id: member.itemID) {
                                Button(member.matchesSnapshot(item) ? t("Read in feed", "在订阅中阅读") : t("Read updated feed entry", "阅读已更新的订阅条目")) {
                                    guard store.item(id: item.id) == item else { return }
                                    revealFeedItem(item, from: event)
                                }
                            } else {
                                Text(t("No longer in the feed cache", "已不在订阅缓存中")).font(.caption).foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .top)
        }
    }

    @ViewBuilder private func savedDates(_ saved: SavedNewsItem) -> some View {
        let publication = NewsPublication([saved.published], recorded: saved.savedAt)
        Text(publication.label(chinese: chinese, saved: true))
            .font(.callout).foregroundStyle(publication.inconsistent ? Color.orange : Color.secondary)
        Text(t("Saved ", "收藏于 ") + storyDate(saved.savedAt))
            .font(.callout).foregroundStyle(.secondary)
        let groups = store.savedGroups(for: saved)
        if let first = groups.first {
            if groups.count == 1 {
                Button { revealGroup(first, from: saved) } label: {
                    Label(t("Open saved event", "查看收藏事件"), systemImage: "star.square")
                }.help(first.event.title + " · " + storyDate(first.savedAt))
            } else {
                Menu(t("Saved events (\(groups.count))", "收藏事件（\(groups.count)）")) {
                    ForEach(groups) { group in
                        Button(storyDate(group.savedAt) + " · " + group.event.title) { revealGroup(group, from: saved) }
                    }
                }.fixedSize()
            }
        }
        let matches = store.rankedMatches(for: saved)
        if let first = matches.first {
            if matches.count == 1 {
                Button { revealEvent(first, from: saved) } label: {
                    Label(t("Open ranked event", "查看关联事件"), systemImage: "newspaper")
                }.help(first.title + " · " + storyDate(first.rankedAt))
            } else {
                Menu(t("Ranked events (\(matches.count))", "关联事件（\(matches.count)）")) {
                    ForEach(matches) { event in
                        Button(storyDate(event.rankedAt) + " · " + event.title) { revealEvent(event, from: saved) }
                    }
                }.fixedSize()
            }
        }
    }

    private func savedEventRow(_ row: NewsSavedEvents.Entry, filter: NewsSelection, market: NewsMarket, now: Date) -> some View {
        let event = row.event
        let sources = NewsEventSources(event, chinese: chinese)
        let count = event.members.count
        // The saved snapshot itself drives the actions; the current ranking never replaces it.
        return NewsEventActionRow(chinese: chinese, spacing: 4, selected: selectedItemID == row.id, saved: .saved(row),
                                  source: NewsEventQuickAction.firstSource(event), save: {}, remove: { removingEvent = $0 }) {
            NewsEventHeader(event: event, sources: sources, filter: filter, market: market, now: now, chinese: chinese, openCompany: openCompany)
        } meta: {
            Text(t(count == 1 ? "1 story" : "\(count) stories", "\(count) 条新闻") + t(" · Saved ", " · 收藏于 ") + storyDate(row.savedAt))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2).tag(row.id).help(sources.headlines)
        .contextMenu {
            NewsCompanyLinks(chinese: chinese, symbols: NewsCompany.symbols(event), open: openCompany, names: filter.names, menu: true, chart: chart)
            Button(t("Remove event…", "移除事件…")) { removingEvent = row }
            NewsActions.copyButton(event.title, chinese: chinese)
            ForEach(event.members, id: \.itemID) { member in
                Menu(member.sourceTitle + " · " + String(member.title.prefix(60))) {
                    NewsActions(chinese: chinese, title: member.title,
                                url: member.link.flatMap { URL(string: $0) }.flatMap(Self.webURL),
                                saved: store.archivedBookmark(member) != nil) {
                        guard store.savedEvents.entry(row.id) == row else { return }
                        if let saved = store.archivedBookmark(member) { removing = saved }
                        else { store.saveStory(member) }
                    }
                }
            }
        }
    }

    private func revealFeedItem(_ item: NewsItem, from event: NewsRankedEvent) {
        let back = NewsEventReturn(origin: returnPoint, event: event, itemID: item.id)
        storyQuery = ""
        onlyHeld = false
        selection = .all
        selectedItemID = item.id
        eventReturn = back
    }

    /// A manual list change or another story ends the reading; the jump itself still applies.
    private func dropEventReturn() {
        if let back = eventReturn, !back.applies(section: selection, selectedID: selectedItemID) { eventReturn = nil }
    }

    /// The event's list exactly as it was, or nil when the event is gone, changed or that list would no longer show it.
    private func eventReturnDestination(_ back: NewsEventReturn) -> NewsReturnPoint? {
        let current = back.origin.section == .ranked ? store.event(id: back.event.id) : store.savedEvents.entry(back.event.id)?.event
        return back.destination(current: current, rankedAvailable: store.aiSettings.enabled || !store.rankedEvents.isEmpty,
                                holdings: !filter.holdings.isEmpty) { point in
            let list = NewsSelection(positions: positions, onlyHeld: point.onlyHeld, query: point.query, localNames: localNames)
            return point.section == .ranked ? list.days(store.rankedEvents, expanded: point.expandedDays).flatMap(\.visible).map(\.id)
                : list.savedDays(store.savedEvents.entries).flatMap { $0.entries.map(\.id) }
        }
    }

    private func returnToEvent(_ back: NewsEventReturn) {
        guard eventReturn == back, let point = eventReturnDestination(back) else { return }
        eventReturn = nil
        selection = point.section
        storyQuery = point.query
        onlyHeld = point.onlyHeld
        expandedDays = point.expandedDays
        selectedItemID = point.selectedID
        returnScroll = point.selectedID
    }

    @ViewBuilder private func eventReturnButton(_ back: NewsEventReturn) -> some View {
        let available = eventReturnDestination(back) != nil
        HStack(spacing: 8) {
            Button { returnToEvent(back) } label: {
                Label(t("Back to event", "返回原事件"), systemImage: "arrow.uturn.backward")
            }
            .disabled(!available)
            .help(back.event.title)
            if !available {
                Text(t("The event changed or is no longer in that list.", "原事件已变更或不在原列表中。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .controlSize(.small)
    }

    private func revealGroup(_ reviewed: NewsSavedEvents.Entry, from saved: SavedNewsItem) {
        guard store.savedGroups(for: saved).contains(reviewed) else { return }
        storyQuery = ""
        onlyHeld = false
        selection = .savedEvents
        selectedItemID = reviewed.id
    }

    private func revealEvent(_ reviewed: NewsRankedEvent, from saved: SavedNewsItem) {
        guard store.rankedMatches(for: saved).contains(reviewed) else { return }
        storyQuery = ""
        onlyHeld = false
        if reviewed.importance == .low { expandedDays.insert(Calendar.current.startOfDay(for: reviewed.rankedAt)) }
        selection = .ranked
        selectedItemID = reviewed.id
    }

    private func savedReader(_ saved: SavedNewsItem, changed: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(saved.sourceTitle.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(saved.title).font(.system(size: 26, weight: .bold, design: .serif)).textSelection(.enabled)
                savedDates(saved)
                NewsCompanyLinks(chinese: chinese, symbols: NewsCompany.symbols(saved.title), open: openCompany, names: localNames, chart: chart)
                readerActions(title: saved.title, link: saved.link.flatMap { URL(string: $0) }.flatMap(Self.webURL), saved: true) { removing = saved }
                Divider()
                Text(changed ? t("The feed entry changed. Its current snippet is hidden to preserve the saved story.",
                                 "订阅条目已变更。为避免混淆，已隐藏当前摘要。")
                             : t("This story is no longer in the feed cache. Bookmarks keep the title, source, date and link only.",
                                 "此报道已不在订阅缓存中。收藏仅保留标题、来源、日期和链接。"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .top)
        }
    }

    static func webURL(_ url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    private func readerActions(title: String, link: URL?, saved: Bool, toggle: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Button {
                if let link { NSWorkspace.shared.open(link) }
            } label: {
                Label(t("Open source", "打开原文"), systemImage: "safari")
            }
            .disabled(link == nil)
            .help(link?.absoluteString ?? t("No web link in the feed", "订阅中没有网页链接"))
            Button(action: toggle) {
                Label(saved ? t("Unsave", "取消收藏") : t("Save", "收藏"), systemImage: saved ? "star.fill" : "star")
            }
            NewsActions.copyButton(title, chinese: chinese)
            if let host = link?.host {
                Text(host).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

enum NewsSidebarSelection: Hashable {
    case all
    case saved
    case savedEvents
    case ranked
    case source(String)
}

/// Holds the two-step summary flow: prepare (shows exact payload), then explicit send.
@MainActor
@Observable
final class NewsSummaryController {
    enum Phase: Equatable {
        case idle
        case preview(NewsSummaryRequest)
        case sending(NewsSummaryRequest)
        case done(itemID: String, text: String)
        case failed(String)
    }

    var phase: Phase = .idle
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored let client: WebClient
    @ObservationIgnored let readKey: @Sendable (URL) throws -> String?

    init(client: WebClient = .live, readKey: @escaping @Sendable (URL) throws -> String? = { try Vault.read(NewsAISettings.account(for: $0)) }) {
        self.client = client
        self.readKey = readKey
    }

    func prepare(item: NewsItem, settings: NewsAISettings, chinese: Bool) {
        reset()
        guard settings.enabled else { return }
        do {
            phase = .preview(try NewsSummaryRequest.make(item: item, settings: settings, chinese: chinese))
        } catch let error as NewsSummaryError {
            phase = .failed(error.message(chinese: chinese))
        } catch let error as NewsFeedError {
            phase = .failed(error.message(chinese: chinese))
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Called only from the explicit Send button. Reads the key from the Vault at that moment.
    func send(_ request: NewsSummaryRequest, chinese: Bool) {
        guard phase == .preview(request) else { return }
        task?.cancel()
        phase = .sending(request)
        let client = client
        let readKey = readKey
        task = Task { [weak self] in
            guard !Task.isCancelled else { return }
            do {
                guard let key = try readKey(request.endpoint), !key.isEmpty else { throw NewsSummaryError.missingKey }
                let text = try await request.send(apiKey: key, client: client)
                guard !Task.isCancelled else { return }
                self?.phase = .done(itemID: request.itemID, text: text)
            } catch is CancellationError {
                guard !Task.isCancelled else { return }
                self?.phase = .idle
            } catch let error as NewsSummaryError {
                guard !Task.isCancelled else { return }
                self?.phase = .failed(error.message(chinese: chinese))
            } catch {
                guard !Task.isCancelled else { return }
                self?.phase = .failed(error.localizedDescription)
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        if case .sending = phase { phase = .idle }
    }

    func reset() {
        cancel()
        phase = .idle
    }
}

private struct NewsSummaryPanel: View {
    let chinese: Bool
    let item: NewsItem
    let settings: NewsAISettings
    let controller: NewsSummaryController
    let store: NewsStore
    /// Read at click time: the reader's current selection still shows this row.
    let isSelected: () -> Bool

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(t("Optional AI summary", "可选 AI 摘要"), systemImage: "sparkles").font(.headline)
            switch controller.phase {
            case .idle:
                Text(t("Nothing is sent until you review the request and click Send.", "在你检查请求并点击发送之前，不会发送任何内容。"))
                    .font(.callout).foregroundStyle(.secondary)
                Button(t("Prepare summary request…", "准备摘要请求…")) {
                    controller.prepare(item: item, settings: settings, chinese: chinese)
                }
            case .preview(let request), .sending(let request):
                preview(request)
            case .done(let itemID, let text) where itemID == item.id:
                Text(text).textSelection(.enabled).padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                Text(t("Generated by \(settings.model) from this story's title, source, date and feed snippet only. It may be inaccurate. The summary is not saved.",
                       "由 \(settings.model) 仅根据这条新闻的标题、来源、日期和订阅摘要生成，可能不准确。摘要不会被保存。"))
                    .font(.caption).foregroundStyle(.secondary)
                Button(t("Clear", "清除")) { controller.reset() }
            case .done:
                Button(t("Prepare summary request…", "准备摘要请求…")) {
                    controller.prepare(item: item, settings: settings, chinese: chinese)
                }
            case .failed(let message):
                Text(message).font(.callout).foregroundStyle(.red)
                Button(t("Back", "返回")) { controller.reset() }
            }
        }
    }

    private func preview(_ request: NewsSummaryRequest) -> some View {
        let sending: Bool = { if case .sending = controller.phase { return true } else { return false } }()
        return VStack(alignment: .leading, spacing: 8) {
            Text(t("This exact request will be sent:", "将发送以下完整请求："))
                .font(.callout.weight(.medium))
            Text("POST \(request.endpoint.absoluteString)\nContent-Type: application/json\nAuthorization: Bearer •••• " + t("(key from Keychain)", "（钥匙串中的密钥）"))
                .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            ScrollView {
                Text(request.bodyPreview)
                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            .frame(minHeight: 120, maxHeight: 240)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Button(sending ? t("Sending…", "发送中…") : t("Send to \(request.endpoint.host ?? "")", "发送到 \(request.endpoint.host ?? "")")) {
                    guard controller.phase == .preview(request) else { return }
                    guard request.itemID == item.id, isSelected() else { controller.reset(); return }
                    store.sendStorySummary(request, controller: controller, chinese: chinese)
                }
                .buttonStyle(.borderedProminent)
                .disabled(sending)
                Button(t("Cancel", "取消")) { controller.reset() }
            }
        }
    }
}

/// News AI settings. One endpoint, model and Keychain key serve every News AI feature. Reads the live store so the
/// stop notice lists only work that saving would actually stop; it adds no confirmation, setting or request.
struct NewsAISettingsSheet: View {
    let chinese: Bool
    let store: NewsStore
    @State var settings: NewsAISettings
    let onSave: (NewsAISettings) -> Void
    @State private var apiKey = ""
    @State private var keyMessage: String?
    @Environment(\.dismiss) private var dismiss

    init(chinese: Bool, store: NewsStore, draft: NewsAISettings? = nil, onSave: @escaping (NewsAISettings) -> Void) {
        self.chinese = chinese
        self.store = store
        _settings = State(initialValue: draft ?? store.aiSettings)
        self.onSave = onSave
    }

    /// What Done saves: a disabled configuration with an invalid endpoint falls back to the default endpoint.
    static func normalized(_ settings: NewsAISettings) -> NewsAISettings {
        var settings = settings
        if !settings.enabled, (try? NewsAISettings.validatedEndpoint(settings.endpoint)) == nil {
            settings.endpoint = NewsAISettings().endpoint
        }
        return settings
    }

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    private var uses: [(String, String)] {
        [(t("Story summary", "单篇摘要"),
          t("Sends the selected story's title, source, date and feed snippet, only after you review the request and click Send.",
            "仅在你检查请求并点击发送后，发送所选新闻的标题、来源、日期和订阅摘要。")),
         (t("Event brief", "事件简报"),
          t("Sends one ranked event's reports and any excerpts you attach, after you review the exact request.",
            "检查完整请求后，发送单个排序事件的报道及你附加的摘录。")),
         (t("Ranking", "排序"),
          t("Manual batches send after review. Automatic ranking needs its own authorization for selected feeds.",
            "手动批次在检查后发送。自动排序需对所选订阅单独授权。")),
         (t("24h overview", "24 小时总览"),
          t("Manual overviews send after review. The daily overview needs its own authorization in Daily overview.",
            "手动总览在检查后发送。每日总览需在“每日总览”中单独授权。"))]
    }

    private func bulleted(_ name: String, _ detail: String) -> AttributedString {
        var head = AttributedString("• " + name + t(": ", "："))
        head.inlinePresentationIntent = .stronglyEmphasized
        return head + AttributedString(detail)
    }

    private func label(_ stop: NewsStore.AISettingsStop) -> String {
        switch stop {
        case .automaticRanking: t("Automatic ranking for this session (sends scheduled batches)", "本次会话的自动排序（会定时发送批次）")
        case .refreshPreview: t("Preview after refresh · local only (prepares batches on this Mac, sends nothing)", "刷新后准备预览 · 仅本机（只在本机准备批次，不发送）")
        case .rankingSend: t("The ranking request being sent (a dispatched request may still be billed)", "正在发送的排序请求（已发出的请求仍可能计费）")
        case .rankingPreview: t("The ranking preview awaiting review", "待确认的排序预览")
        case .deferredRanking: t("The batch authorized to send after the next refresh", "已授权在下次刷新后发送的排序批次")
        case .dailyOverview(let hour):
            t("Daily overview after \(String(format: "%02d", hour)):00", "每日总览（\(String(format: "%02d", hour)):00 后）")
        }
    }

    var body: some View {
        let stops = store.aiSettingsStops(for: Self.normalized(settings))
        VStack(alignment: .leading, spacing: 14) {
            Text(t("News AI", "新闻 AI")).font(.title3.weight(.semibold))
            Toggle(t("Enable News AI", "启用新闻 AI"), isOn: $settings.enabled)
            VStack(alignment: .leading, spacing: 6) {
                Text(t("One OpenAI-compatible chat/completions HTTPS endpoint, model and your own API key serve all of these:",
                       "以下功能共用同一个兼容 OpenAI 的 chat/completions HTTPS 接口、模型和你自己的 API 密钥："))
                ForEach(Array(uses.enumerated()), id: \.offset) { _, use in
                    Text(bulleted(use.0, use.1)).fixedSize(horizontal: false, vertical: true)
                }
                Text(t("Saving here never turns on automatic ranking, preview after refresh or the daily overview; turn each on separately. Summaries, briefs and overviews have no fallback provider; only automatic ranking can use a backup model you authorize separately. Feed refresh never uses News AI.",
                       "在此保存不会开启自动排序、刷新后准备预览或每日总览，需分别单独开启。摘要、简报和总览不会切换到其他服务；只有自动排序可使用你单独授权的备用模型。订阅刷新不使用新闻 AI。"))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .font(.callout)
            Form {
                TextField(t("Endpoint", "接口地址"), text: $settings.endpoint)
                TextField(t("Model", "模型"), text: $settings.model)
                SecureField(t("API key", "API 密钥"), text: $apiKey)
            }
            HStack {
                Button(t("Save key to Keychain", "保存密钥到钥匙串")) {
                    do {
                        try Vault.save(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), for: NewsAISettings.account(for: NewsAISettings.validatedEndpoint(settings.endpoint)))
                        apiKey = ""
                        keyMessage = t("Key saved.", "密钥已保存。")
                    } catch {
                        keyMessage = error.localizedDescription
                    }
                }
                .disabled(apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                Button(t("Remove saved key", "删除已保存密钥"), role: .destructive) {
                    do {
                        try Vault.save(nil, for: NewsAISettings.account(for: NewsAISettings.validatedEndpoint(settings.endpoint)))
                        keyMessage = t("Key removed.", "密钥已删除。")
                    } catch {
                        keyMessage = error.localizedDescription
                    }
                }
            }
            if let keyMessage { Text(keyMessage).font(.caption).foregroundStyle(.secondary) }
            if !stops.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label(t("Saving this change stops:", "保存此更改将停止："), systemImage: "exclamationmark.triangle")
                        .font(.callout.weight(.medium)).foregroundStyle(.orange)
                    ForEach(Array(stops.enumerated()), id: \.offset) { _, stop in
                        Text("• " + label(stop)).fixedSize(horizontal: false, vertical: true)
                    }
                    Text(store.autoRefresh
                         ? t("Turn them on again separately if needed. Feed auto-refresh stays on.", "如需继续请分别重新开启。订阅自动刷新保持开启。")
                         : t("Turn them on again separately if needed. Feed refresh is not affected.", "如需继续请分别重新开启。订阅刷新不受影响。"))
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack {
                Spacer()
                Button(t("Cancel", "取消")) { dismiss() }
                Button(t("Done", "完成")) {
                    guard !settings.enabled || (try? NewsAISettings.validatedEndpoint(settings.endpoint)) != nil else {
                        keyMessage = t("Use HTTPS without query parameters or embedded credentials.", "请使用无查询参数和凭据的 HTTPS 地址。")
                        return
                    }
                    settings = Self.normalized(settings)
                    onSave(settings)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
