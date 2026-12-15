import AppKit
import SwiftUI

/// The personal workspace's one set of system clock observers. Wake, a calendar day change, a time-zone change and
/// reactivation re-read the local day for Tasks (`today`) and the reminder progress (no EventKit call), then ask for one
/// coalesced reminder refresh. Refreshes run only while visible, connected and not connecting, so a hidden window waits
/// until it is shown again. Signals missed during sleep are not replayed: wake counts once, like any other signal.
/// Wake alone also calls `wake`, which runs `EarningsWakeCheck`, lets automatic Markets refresh run its next due
/// check early and checks the automatic briefing after it (see `RefreshWake`), then runs one News scheduled tick.
private struct ClockUpdates: ViewModifier {
    let model: RemindersModel
    let visible: Bool
    @Binding var today: String
    let wake: () -> Void
    @State private var revision = 0

    private func schedule() {
        guard model.automaticRefreshAllowed(visible: visible) else { return }
        revision &+= 1
    }

    private func clockChanged() {
        model.noteClockChange()
        let day = DayStamp.string(from: .now)
        if day != today { today = day }
        schedule()
    }

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: EventKitRemindersProvider.changeNotification)) { _ in schedule() }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
                clockChanged()
                wake()
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in clockChanged() }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in clockChanged() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in clockChanged() }
            .onChange(of: visible) { _, shown in
                if shown { clockChanged() } else { revision = 0 }
            }
            .task(id: revision) {
                guard revision != 0 else { return }
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard model.automaticRefreshAllowed(visible: visible), WorkspaceAccess.shared.enabled, !Task.isCancelled else { return }
                await model.refreshIfConnected()
            }
    }
}

/// Wake checks only the after-hours plans already started in Personal. Each plan guards its own due time and
/// in-flight work, so a concurrent timer tick cannot duplicate a round. A batch may fetch several selected windows.
@MainActor enum EarningsWakeCheck {
    @discardableResult
    static func run(retry: EarningsHistoryRetry, daily: EarningsHistoryDaily, authorized: Bool, now: Date) -> [Task<Void, Never>] {
        guard authorized else { return [] }
        return [retry.tick(now), daily.tick(now)].compactMap { $0 }
    }
}

/// What the View > Appearance menu edits: the visible page's own scheme binding and its language.
struct AppearanceControl {
    let scheme: Binding<ColorScheme?>
    let chinese: Bool
}

extension FocusedValues {
    @Entry var appearanceControl: AppearanceControl?
    @Entry var workspaceSettings: WorkspaceSettingsControl?
}

/// What Sidegleam > Workspace Settings… (⌘,) opens: the personal workspace's own settings popover. Only the personal
/// workspace publishes it, so Demo leaves the command disabled and the command never switches spaces.
struct WorkspaceSettingsControl {
    let presented: Binding<Bool>
    let chinese: Bool
    /// False while a workspace sheet is open, so the popover never tries to appear behind it.
    let available: Bool
}

/// Compact settings popover for the personal workspace. Every control writes its binding immediately. Window actions are
/// closures, so previews pass fixed bindings and fictional display names and never move a window.
struct WorkspaceSettingsPanel: View {
    let chinese: Bool
    @Binding var marketLook: MarketLook
    @Binding var marketColors: MarketColors
    @Binding var scheme: ColorScheme?
    @Binding var accent: Int
    @Binding var compact: Bool
    /// Displays in screen order; `moveTo` receives the stable display ID, never an index or name.
    let displays: [DisplayChoice]
    let fullScreen: Bool
    let toggleFullScreen: () -> Void
    let moveTo: (UInt32) -> Void
    /// This session's return display (the last one chosen in the menu) and whether it is currently disconnected.
    let returnTarget: String?
    let returnAway: Bool
    let forgetReturn: () -> Void
    let close: () -> Void

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private func name(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(tr("Workspace Settings", "工作区设置"), systemImage: "slider.horizontal.3").font(.headline)
                Spacer()
                Button(tr("Done", "完成"), action: close).keyboardShortcut(.cancelAction)
            }
            GroupBox {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        name(tr("Appearance", "外观"))
                        Picker(tr("Appearance", "外观"), selection: $scheme) {
                            Text(tr("System", "跟随系统")).tag(nil as ColorScheme?)
                            Text(tr("Light", "浅色")).tag(Optional(ColorScheme.light))
                            Text(tr("Dark", "深色")).tag(Optional(ColorScheme.dark))
                        }.pickerStyle(.segmented).labelsHidden()
                    }
                    GridRow {
                        name(tr("Accent", "强调色"))
                        Picker(tr("Accent", "强调色"), selection: $accent) {
                            Text(tr("Teal", "青绿")).tag(0)
                            Text(tr("Indigo", "靛青")).tag(1)
                            Text(tr("Amber", "琥珀")).tag(2)
                        }.pickerStyle(.segmented).labelsHidden()
                    }
                    GridRow {
                        name(tr("Compact navigation", "紧凑导航"))
                        Toggle(tr("Compact navigation", "紧凑导航"), isOn: $compact).toggleStyle(.switch).controlSize(.small).labelsHidden()
                    }
                }.padding(4).frame(maxWidth: .infinity, alignment: .leading)
            } label: { Text(tr("Interface", "界面")).font(.subheadline.weight(.semibold)) }
            GroupBox {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        name(tr("Market style", "行情样式"))
                        Picker(tr("Market style", "行情样式"), selection: $marketLook) {
                            ForEach(MarketLook.allCases) { look in Text(look.label(chinese)).tag(look) }
                        }.pickerStyle(.segmented).labelsHidden()
                    }
                    GridRow(alignment: .firstTextBaseline) {
                        name(tr("Market colors", "涨跌配色"))
                        // Radio buttons keep every long English option fully readable.
                        Picker(tr("Market colors", "涨跌配色"), selection: $marketColors) {
                            ForEach(MarketColors.allCases) { colors in Text(colors.label(chinese)).tag(colors) }
                        }.pickerStyle(.radioGroup).labelsHidden().fixedSize()
                    }
                }.padding(4).frame(maxWidth: .infinity, alignment: .leading)
            } label: { Text(tr("Markets", "行情")).font(.subheadline.weight(.semibold)) }
            GroupBox {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        name(tr("Full screen", "全屏"))
                        Button(fullScreen ? tr("Exit full screen", "退出全屏") : tr("Enter full screen", "进入全屏"), action: toggleFullScreen)
                    }
                    GridRow {
                        name(tr("Display", "显示器"))
                        Menu(tr("Move window to…", "移动窗口到…")) {
                            ForEach(displays) { display in
                                Button(display.name) { moveTo(display.id) }
                            }
                        }.fixedSize().disabled(fullScreen || displays.isEmpty)
                    }
                    GridRow(alignment: .firstTextBaseline) {
                        name(tr("Return to", "回到"))
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                if let returnTarget {
                                    Text(returnAway ? tr("\(returnTarget) (disconnected)", "\(returnTarget)（已断开）") : returnTarget)
                                    Button(tr("Stop", "取消"), action: forgetReturn).controlSize(.small)
                                } else {
                                    Text(tr("Not set, macOS decides", "未设置，由 macOS 决定")).foregroundStyle(.secondary)
                                }
                            }
                            Text(tr("This session: if the chosen display disconnects, the window moves to the main display and returns when it reconnects. Drag the window to cancel.",
                                    "本次会话中，所选屏断开时窗口移到主屏，重连后自动返回。拖动窗口可取消。"))
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if fullScreen {
                        GridRow {
                            Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                            Text(tr("Exit full screen to move the window.", "退出全屏后才能移动窗口。"))
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }.padding(4).frame(maxWidth: .infinity, alignment: .leading)
            } label: { Text(tr("Window", "窗口")).font(.subheadline.weight(.semibold)) }
        }
        .padding(14)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// ⌘T follows DeskBoard's fixed order: System → Light → Dark → System.
enum AppearanceCycle {
    static func next(after scheme: ColorScheme?) -> ColorScheme? {
        switch scheme {
        case nil: .light
        case .light?: .dark
        default: nil
        }
    }
}

struct WorkspaceRoot: View {
    @State private var personal = false
    @State private var chinese: Bool
    @State private var scheme: ColorScheme?

    init(chinese: Bool) { _chinese = State(initialValue: chinese) }
    var body: some View {
        if personal {
            PersonalWorkspace(chinese: $chinese, scheme: $scheme) {
                WorkspaceAccess.shared.leave()
                personal = false
            }
            .preferredColorScheme(scheme)
            .environment(\.locale, Locale(identifier: chinese ? "zh-Hans" : "en_US"))
            .focusedSceneValue(\.appearanceControl, AppearanceControl(scheme: $scheme, chinese: chinese))
        } else {
            Dashboard(chinese: chinese, scheme: scheme) { language, appearance in
                chinese = language
                scheme = appearance
                WorkspaceAccess.shared.enter()
                personal = true
            }
        }
    }
}

enum SectionID: Int, CaseIterable, Identifiable {
    case overview, markets, portfolio, news, earnings, tasks, alerts
    var id: Int { rawValue }
    var icon: String {
        ["rectangle.grid.2x2", "chart.xyaxis.line", "wallet.bifold", "newspaper", "calendar", "checklist", "bell"][id]
    }
    func title(_ chinese: Bool) -> String {
        (chinese ? ["总览", "行情", "组合", "资讯", "财报", "待办", "预警"] : ["Overview", "Markets", "Portfolio", "News", "Earnings", "Tasks", "Alerts"])[id]
    }
    /// Pages that show the watchlist refresh button (⌘R) without their own quote refresh. Markets keeps Refresh all.
    /// Alerts refreshes the whole watchlist too; its rules still check only the selected scope.
    var showsWatchlistRefresh: Bool { self == .overview || self == .portfolio || self == .alerts }
}

/// The Overview, Portfolio and Alerts "Refresh watchlist" button: the same manual request as Markets > Refresh all, for every
/// watchlist symbol through the one refresh loop. The help names that scope, the enabled sources and the current Markets
/// status, so a missing key or rate limit shows on the button itself.
struct WatchlistRefresh {
    let enabled: Bool
    /// The Markets status line is a failure (missing key, rate limit, denied, partial, disk or Keychain error).
    let failing: Bool
    let help: String
    let action: () -> Void

    /// Never in a preview or without workspace access, never behind a workspace sheet or the settings popover, never
    /// for an empty watchlist or while a refresh runs.
    static func allowed(preview: Bool, authorized: Bool, modal: Bool, empty: Bool, refreshing: Bool) -> Bool {
        !preview && authorized && !modal && !empty && !refreshing
    }

    @MainActor init(list: Watchlist, chinese: Bool, preview: Bool, authorized: Bool, modal: Bool, action: @escaping () -> Void) {
        func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
        enabled = Self.allowed(preview: preview, authorized: authorized, modal: modal, empty: list.positions.isEmpty, refreshing: list.isRefreshing)
        failing = ![.idle, .saved].contains(list.status)
        let options = list.options
        var sources = [tr("Twelve Data daily", "Twelve Data 日线")]
        if options.regular { sources.append(tr("Twelve Data minutes", "Twelve Data 分时")) }
        if options.extended { sources.append(tr("Twelve Data pre/after-hours", "Twelve Data 盘前盘后")) }
        if options.night != .off { sources.append(tr("Alpaca overnight", "Alpaca 夜盘")) }
        let scope = tr("Refresh quotes for all \(list.positions.count) watchlist symbols (⌘R) · Enabled sources: ",
                       "刷新全部 \(list.positions.count) 个自选标的行情（⌘R）· 已启用数据源：") + sources.joined(separator: tr(", ", "、"))
        let status = MarketPane.statusText(list, chinese: chinese)
        help = failing ? status + "\n" + scope : scope + "\n" + status
        self.action = action
    }
}

struct WatchlistRefreshButton: View {
    let chinese: Bool
    let refresh: WatchlistRefresh

    var body: some View {
        Button(action: refresh.action) {
            Label(chinese ? "刷新自选行情" : "Refresh watchlist",
                  systemImage: refresh.failing ? "exclamationmark.arrow.triangle.2.circlepath" : "arrow.clockwise")
                .lineLimit(1)
        }
        .controlSize(.small).fixedSize()
        .disabled(!refresh.enabled)
        .keyboardShortcut("r", modifiers: .command)
        .help(refresh.help)
        .accessibilityHint(refresh.help)
    }
}

/// One explicit request to open Earnings for a symbol. Each request has a fresh id, so the calendar rebuilds even for the
/// symbol it already focused. Only the alert path supplies `alert`; only a clicked report date (Research, or the company
/// drawer opened from Markets or News) supplies `report`.
struct EarningsTarget: Identifiable {
    let id = UUID()
    let symbol: String
    var alert: EarningsAlert? = nil
    /// Exact `EarningsEvent.id` of the report date or call clicked in Research or the company drawer.
    var report: String? = nil

    /// The named entry only while it still exists under this exact symbol. Nil once it moved or was removed, never
    /// another quarter of the same company.
    static func destination(_ report: String, symbol: String, in events: [EarningsEvent]) -> String? {
        events.first { $0.id == report && $0.symbol == symbol && $0.source != .sample }?.id
    }
}

/// The personal workspace's plain holder for one page's return point (News, Earnings, Research). A plain reference, so
/// remembering never re-renders the workspace. In memory only, never written to disk. `end()` runs when the Personal
/// session stops: it forgets the point and rejects late writes from a view mounted under the previous session.
@MainActor
final class SessionMemory<Value> {
    private(set) var point: Value?
    private(set) var session = 0

    func remember(_ point: Value, session: Int) {
        guard session == self.session else { return }
        self.point = point
    }

    func end() {
        point = nil
        session &+= 1
    }
}

struct PersonalWorkspace: View {
    @Binding var chinese: Bool
    @Binding var scheme: ColorScheme?
    let exit: () -> Void
    let isPreview: Bool
    let previewLayout: MarketLayout?
    @State private var list: Watchlist

    init(chinese: Binding<Bool>, scheme: Binding<ColorScheme?>, preview: Watchlist? = nil,
         section: SectionID = .overview, previewGroup: MarketSelection.Group = .all, previewLayout: MarketLayout = .list, exit: @escaping () -> Void) {
        _chinese = chinese
        _scheme = scheme
        self.exit = exit
        self.isPreview = preview != nil
        self.previewLayout = preview != nil ? previewLayout : nil
        let watchlist = preview ?? Watchlist()
        _list = State(initialValue: watchlist)
        _closeRefresh = State(initialValue: EarningsCloseRefresh(allowed: { symbol in
            preview == nil && WorkspaceAccess.shared.enabled && watchlist.positions.contains { $0.symbol == symbol }
        }, history: { watchlist.quotes[$0] }, refresh: { symbol in
            await watchlist.refreshDaily(symbol, authorized: preview == nil && WorkspaceAccess.shared.enabled)
        }))
        _historyDaily = State(initialValue: EarningsHistoryDaily(quotes: { watchlist.quotes }, allowed: { preview == nil && WorkspaceAccess.shared.enabled }))
        _historyRetry = State(initialValue: EarningsHistoryRetry(current: { watchlist.quotes[$0] }, allowed: { preview == nil && WorkspaceAccess.shared.enabled }))
        _earningsPolling = State(initialValue: EarningsPolling(watched: { watchlist.positions.map(\.symbol) },
                                                              authorized: { preview == nil && WorkspaceAccess.shared.enabled }))
        if preview != nil {
            var selectedMarket = MarketSelection()
            selectedMarket.show(previewGroup)
            if previewLayout == .focus { selectedMarket.focus("AAPL") }
            if preview?.indicators.contains("^SAMPLE") == true { selectedMarket.inspect("^SAMPLE") }
            _market = State(initialValue: selectedMarket)
            _alerts = State(initialValue: PriceAlertStore(persistence: .memory, notifier: .none, calendar: .current))
        }
        _page = State(initialValue: section)
    }
    @State private var alerts = PriceAlertStore()
    @State private var briefing = BriefingStore()
    @State private var news = NewsStore.live()
    @State private var tool: WorkspaceTool?
    @State private var market = MarketSelection()
    @State private var researchSymbol: String?
    @State private var researchID: String?
    @State private var researchMonitor: String?
    @State private var stanceAlert: StanceChange?
    @State private var earningsTarget: EarningsTarget?
    @State private var earningsPolling: EarningsPolling
    @State private var historyRetry: EarningsHistoryRetry
    @State private var closeRefresh: EarningsCloseRefresh
    @State private var historyDaily: EarningsHistoryDaily
    @State private var researchPolling = ResearchPolling()
    @State private var company = CompanyContext()
    private func loadEarningsSchedule() {
        guard !isPreview, WorkspaceAccess.shared.enabled, alerts.state.earnings.enabled else { return }
        alerts.loadEarningsSchedule(file: EarningsStore.defaultFileURL())
        alerts.checkEarnings(positions: list.positions, quotes: list.quotes, now: .now)
    }

    private func checkNews() {
        guard !isPreview, WorkspaceAccess.shared.enabled, alerts.state.headlines.enabled else { return }
        news.loadIfNeeded()
        alerts.checkNews(news.state.ranking.events, positions: list.positions, now: .now)
    }

    private func checkFeeds() {
        guard !isPreview, WorkspaceAccess.shared.enabled, alerts.state.feeds.enabled else { return }
        news.loadIfNeeded()
        alerts.checkFeeds(news.state, now: .now)
    }

    private func checkResearch() {
        guard !isPreview, WorkspaceAccess.shared.enabled, alerts.state.research.enabled else { return }
        alerts.checkResearch(positions: list.positions, now: .now, file: ResearchStore.defaultFileURL())
    }

    /// The one Research sheet entry from Markets, News and Earnings: `id` names a verdict (nil resolves the latest), and a
    /// tracking-item Edit also names `monitor`, which Research looks up again only inside that verdict. Cleared on dismiss.
    private func openResearch(_ symbol: String?, _ id: String?, monitor: String? = nil) {
        researchSymbol = symbol
        researchID = id
        researchMonitor = monitor
        tool = .research
    }

    /// An explicit report or symbol replaces the previous calendar target. Returning to a mounted calendar keeps it.
    private func openEarnings(_ symbol: String, _ report: String?) {
        tool = nil
        earningsTarget = EarningsTarget(symbol: symbol, report: report)
        page = .earnings
    }

    private func refreshCompany() {
        guard !isPreview, WorkspaceAccess.shared.enabled, page == .markets || page == .earnings else { return }
        company = CompanyContext.read(research: ResearchStore.defaultFileURL(), earnings: nil, today: ResearchDay.string(.now))
    }
    @State private var windowVisible = true
    @State private var reminders = RemindersModel(provider: EventKitRemindersProvider())
    /// Local day for Tasks grouping and overdue counts, re-read by `ClockUpdates` on clock signals.
    @State private var today = DayStamp.string(from: .now)
    private var visibleSymbols: Set<String> {
        guard windowVisible else { return [] }
        switch page {
        case .markets: return Set(market.members(list.positions, quotes: list.quotes).map(\.symbol)).union(list.indicators)
        case .portfolio: return Set(list.positions.filter { $0.shares != 0 }.map(\.symbol))
        case .overview: return Set(list.positions.map(\.symbol))
        default: return []
        }
    }
    @State private var automatic = false
    @State private var refreshID = UUID()
    /// Shortens the automatic loop's wait on system wake; see `RefreshWake`.
    @State private var refreshWake = RefreshWake()
    @State private var manual = false
    @State private var page = SectionID.overview
    @State private var screens = NSScreen.screens
    /// Session-only return display and the window it applies to; never stored.
    @State private var displayReturn = DisplayReturn()
    @State private var returnWindow: Int?
    @State private var showSettings = false
    @AppStorage("sidegleam.accent") private var accent = 0
    @AppStorage("sidegleam.compact") private var compact = false
    @Environment(\.colorScheme) private var effective
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @AppStorage("sidegleam.marketLook") private var marketLook = MarketLook.standard
    @AppStorage("sidegleam.marketColors") private var marketColors = MarketColors.greenUp
    private var marketAppearance: MarketAppearance {
        let look = isPreview ? (previewLayout == .focus ? MarketLook.minimal : (previewLayout == .compact ? .terminal : .standard)) : marketLook
        let colors = isPreview ? (previewLayout == .compact ? MarketColors.redUp : (previewLayout == .focus ? .blueUp : .greenUp)) : marketColors
        return MarketAppearance(look: look, colors: colors, dark: effective == .dark, differentiate: differentiate)
    }
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private var tint: Color { accent == 1 ? .indigo : (accent == 2 ? .orange : .teal) }

    /// Markets > Refresh all and the Overview / Portfolio / Alerts button: one manual request through the single refresh loop
    /// below. Never from a preview or without workspace access.
    private func refreshWatchlist() {
        guard !isPreview, WorkspaceAccess.shared.enabled else { return }
        manual = true
        refreshID = UUID()
    }

    private var watchlistRefresh: WatchlistRefresh? {
        guard page.showsWatchlistRefresh else { return nil }
        return WatchlistRefresh(list: list, chinese: chinese, preview: isPreview, authorized: WorkspaceAccess.shared.enabled,
                                modal: tool != nil || showSettings, action: refreshWatchlist)
    }

    private var workspaceShell: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "rays").font(.title2).foregroundStyle(tint)
                Text("Sidegleam").font(.system(size: 17, weight: .bold, design: .rounded))
                Spacer()
                ForEach(SectionID.allCases) { tab in
                    Button { page = tab } label: {
                        Label(tab.title(chinese), systemImage: tab.icon)
                            .font(.system(size: 13, weight: .medium))
                            .padding(.horizontal, 6).padding(.vertical, 7)
                            .background(tab == page ? tint.opacity(0.17) : Color.clear, in: .rect(cornerRadius: 8))
                            .overlay(alignment: .topTrailing) {
                                if tab == .alerts, alerts.hasUnread {
                                    Circle().fill(.orange).frame(width: 7, height: 7)
                                        .accessibilityLabel(tr("Unread alerts", "未读预警"))
                                }
                            }
                    }.buttonStyle(.plain)
                        .keyboardShortcut(KeyEquivalent(Character(String(tab.id + 1))), modifiers: .command)
                        .accessibilityAddTraits(tab == page ? .isSelected : [])
                }
                Spacer()
                if list.isRefreshing { ProgressView().controlSize(.small) }
                Button(chinese ? "EN" : "中文") { chinese.toggle() }.buttonStyle(.plain)
                // Own 15-second timeline so an intraday failure from an earlier session stops counting without a page change.
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    let issues = WorkspaceHealthIssues(list: list, news: news, alerts: alerts, briefing: briefing,
                                                       research: researchPolling, earnings: earningsPolling, historyRetry: historyRetry,
                                                       historyDaily: historyDaily, closeRefresh: closeRefresh, at: context.date)
                    let summary = issues.summary(chinese)
                    // The menu item carries only the total; the categories stay in the help, accessibility label and page.
                    let headline = issues.headline(chinese)
                    Menu {
                        ForEach(WorkspaceTool.allCases) { item in
                            Button { tool = item } label: {
                                Label(item == .health ? [item.name(chinese), headline].compactMap { $0 }.joined(separator: " · ") : item.name(chinese),
                                      systemImage: item == .health && summary != nil ? "exclamationmark.triangle" : item.icon)
                            }
                        }
                    } label: {
                        Label(tr("Tools", "工具"), systemImage: "square.grid.2x2")
                    }
                        .menuStyle(.borderlessButton).fixedSize()
                        .overlay(alignment: .topLeading) {
                            if summary != nil {
                                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.orange).offset(x: 9, y: -4)
                                    .allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                        .help(tr("Briefings, research and data health", "交易简报、研究与数据健康") + (summary.map { tr(" · Data health: ", " · 数据健康：") + $0 } ?? ""))
                        .accessibilityLabel(tr("Tools", "工具") + (summary.map { tr(", data health: ", "，数据健康：") + $0 } ?? ""))
                }
                options
                Button(tr("Demo", "演示")) { stop(); exit() }.help(tr("Exit personal workspace", "退出个人空间"))
            }.padding(.horizontal, 18).frame(height: compact ? 43 : 56)
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(effective == .dark ? Color(red: 0.041, green: 0.078, blue: 0.09) : Color(red: 0.945, green: 0.955, blue: 0.95))
        .tint(tint)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            let current = NSScreen.screens
            screens = current
            followDisplays(current)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willMoveNotification)) { note in
            // Only a user drag posts willMove. macOS relocating the window after a display change and setFrame post
            // didMove alone, so they never cancel the return display.
            guard let window = note.object as? NSWindow, window.windowNumber == returnWindow else { return }
            displayReturn.forget()
        }
        .onChange(of: chinese, initial: true) { _, new in alerts.chinese = new }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { note in
            if let window = note.object as? NSWindow, window == NSApp.mainWindow {
                windowVisible = window.occlusionState.contains(.visible)
            }
        }
        .onChange(of: page, initial: true) { _, next in
            if next != .earnings { earningsTarget = nil }
            refreshCompany()
        }
    }

    private func recheckCachedAlerts(previousPositions: [Position]? = nil) {
        guard !isPreview, WorkspaceAccess.shared.enabled else { return }
        let now = Date()
        alerts.recheckCachedAlerts(positions: list.positions, quotes: list.quotes, now: now,
                                   previousPositions: previousPositions) {
            list.checkIntradayAlerts(alerts, at: now)
        }
    }

    private var workspaceWithAlerts: some View {
        workspaceShell
        .onChange(of: alerts.state.research.enabled) { checkResearch() }
        .onChange(of: alerts.state.feeds.enabled) { checkFeeds() }
        .onChange(of: news.state.failures) { checkFeeds() }
        .onChange(of: alerts.state.earnings.enabled) { loadEarningsSchedule() }
        .onChange(of: alerts.state.headlines.enabled) { checkNews() }
        .onChange(of: news.state.ranking.events) { checkNews() }
        .onChange(of: alerts.state.paused) { checkResearch(); checkFeeds(); checkNews() }
        .onChange(of: list.positions) { previous, _ in
            earningsPolling.validate()
            recheckCachedAlerts(previousPositions: previous)
            checkResearch()
            checkNews()
        }
        .onChange(of: alerts.state.includeWatchOnly) { checkResearch(); checkNews() }
    }

    var body: some View {
        workspaceWithAlerts
        .modifier(ClockUpdates(model: reminders, visible: windowVisible && !isPreview, today: $today) {
            let authorized = !isPreview && WorkspaceAccess.shared.enabled
            EarningsWakeCheck.run(retry: historyRetry, daily: historyDaily, authorized: authorized, now: Date())
            guard authorized else { return }
            briefing.loadIfNeeded()
            if refreshWake.wake(refreshing: automatic, briefing: briefing.isAutomatic) { tickBriefing(at: Date()) }
            news.scheduledTick()
        })
        .environment(\.marketAppearance, marketAppearance)
        .focusedSceneValue(\.workspaceSettings, WorkspaceSettingsControl(presented: $showSettings, chinese: chinese,
                                                                         available: !isPreview && tool == nil))
        .sheet(item: $tool, onDismiss: { researchSymbol = nil; researchID = nil; researchMonitor = nil; stanceAlert = nil; researchDetail = nil; refreshCompany(); checkResearch() }) { item in
            VStack(spacing: 0) {
                if item != .briefing {
                    HStack {
                        Label(item.name(chinese), systemImage: item.icon).font(.headline)
                        Spacer()
                        Button(tr("Done", "完成")) { tool = nil }.keyboardShortcut(.cancelAction)
                    }.padding(12)
                    Divider()
                }
                switch item {
                case .health:
                    WorkspaceHealth(chinese: chinese, list: list, news: news, alerts: alerts, briefing: briefing,
                                    automatic: automatic, visible: visibleSymbols, research: researchPolling, earnings: earningsPolling,
                                    historyRetry: historyRetry, historyDaily: historyDaily, closeRefresh: closeRefresh,
                                    retry: isPreview ? nil : { kind, symbol in
                                        switch kind {
                                        case .daily: await retryDaily(symbol)
                                        case .intraday: await list.retryFailedTick(symbol, authorized: WorkspaceAccess.shared.enabled)
                                        }
                                    }, openResearch: {
                                        // Fresh Research & macro: nothing from an earlier visit (symbol, verdict, tracking
                                        // item, stance alert, company card). Navigation only; the pause stays as it is.
                                        stanceAlert = nil
                                        researchDetail = nil
                                        openResearch(nil, nil)
                                    }, openEarnings: {
                                        // The task area sits at the top of Earnings. Already there: keep the view and its
                                        // browsing position. Otherwise open without a target, so no earlier report reopens.
                                        tool = nil
                                        if page != .earnings { earningsTarget = nil; page = .earnings }
                                    })
                case .briefing:
                    TimelineView(.periodic(from: .now, by: 30)) { time in
                        BriefingView(chinese: chinese, positions: list.positions, quotes: list.quotes, store: briefing,
                                     intraday: list.activeTicks(at: time.date))
                    }
                case .research:
                    ResearchView(chinese: chinese, positions: list.positions, quotes: list.quotes,
                                 staleChanged: { verdict in
                                     if !isPreview && WorkspaceAccess.shared.enabled { alerts.forgetResearchBaseline(verdict) }
                                 }, polling: researchPolling, focusSymbol: researchSymbol, focusID: researchID, focusMonitor: researchMonitor, stanceAlert: stanceAlert, openMarket: { verdict in
                        guard !isPreview, WorkspaceAccess.shared.enabled,
                              market.revealResearch(verdict, positions: list.positions) else { return false }
                        tool = nil
                        page = .markets
                        return true
                    }, openEarnings: openEarnings, calendarSymbol: ResearchView.calendarSource(page: page, symbol: researchSymbol),
                       openCompany: isPreview ? nil : { researchDetail = companySnapshot($0) },
                       returning: isPreview ? nil : researchReturn)
                }
            }.frame(width: 1050, height: 650)
            // Inside the one Research sheet: closing (X, Esc, backdrop, Back to research) keeps the selection and filters.
            .companyOverlay(chinese: chinese, list: list, detail: $researchDetail, origin: researchOrigin, news: isPreview ? nil : news,
                            research: { _, _ in }, earnings: { symbol, report in
                tool = nil
                guard let target = researchOrigin.earningsTarget(symbol, report: report) else { return }
                earningsTarget = target
                page = .earnings
            })
        }
        .task {
            guard !isPreview, WorkspaceAccess.shared.enabled else { return }
            alerts.loadIfNeeded()
            checkResearch()
            checkFeeds()
            checkNews()
            loadEarningsSchedule()
            while !Task.isCancelled && WorkspaceAccess.shared.enabled {
                let now = Date()
                news.expireDeferredRanking()
                news.tickDailyOverview()
                earningsPolling.tick(now)
                historyRetry.tick(now)
                historyDaily.tick(now)
                closeRefresh.tick(now)
                researchPolling.tick(now)
                list.checkIntradayAlerts(alerts, at: now)
                alerts.tickRanges(list, now: now) { WorkspaceAccess.shared.enabled }
                alerts.checkEarnings(positions: list.positions, quotes: list.quotes, now: now)
                market.update(MarketSelection.representatives(list.positions, list.quotes), now: now)
                // Held while a wake's due Markets check is outstanding, so older quotes never pre-empt it.
                if !refreshWake.briefingPending { tickBriefing(at: now) }
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
        .onChange(of: list.options) { _, options in
            if !options.regular { alerts.stopRanges() }
            if automatic { refreshID = UUID() }
        }
        .onChange(of: automatic) { _, enabled in
            if !enabled {
                list.cancel()
                refreshWake.cancelBriefing()
            }
            manual = false
            refreshID = UUID()
        }
        .task(id: refreshID) {
            guard automatic || manual else { return }
            manual = false
            // One loop: a wake shortens the 15 s wait or queues one follow-up due check, never a parallel request.
            await refreshWake.repeatChecks(interval: .seconds(15)) { dueOnly in
                if dueOnly, !automatic { return false }
                var received = false
                await list.refresh(authorized: WorkspaceAccess.shared.enabled, dueOnly: dueOnly, visible: visibleSymbols) {
                    received = true
                }
                if received, !Task.isCancelled, WorkspaceAccess.shared.enabled {
                    alerts.evaluate(positions: list.positions, quotes: list.quotes, now: .now)
                }
                guard automatic, !Task.isCancelled else { return false }
                if [.missingKey, .keyError, .denied, .diskError].contains(list.status) { automatic = false; return false }
                return true
            } answered: {
                // The due check owed to a wake finished: brief with the quotes and minute ticks it left.
                tickBriefing(at: Date())
            }
        }
        .onDisappear { stop() }
    }

    private func tickBriefing(at now: Date) {
        guard !isPreview, WorkspaceAccess.shared.enabled else { return }
        briefing.tick(now: now, positions: list.positions, quotes: list.quotes, chinese: chinese,
                      intraday: list.activeTicks(at: now))
    }

    private func stop() {
        automatic = false
        refreshWake.cancelBriefing()
        displayReturn.forget()
        list.cancel()
        earningsPolling.stop()
        historyRetry.stop()
        historyDaily.stop()
        closeRefresh.stop()
        researchPolling.stop()
        reminders.disconnect()
        alerts.stopRanges()
        alerts.stopDelivery()
        briefing.stopSession()
        news.stopSession()
        newsReturn.end()
        earningsReturn.end()
        researchReturn.end()
    }

    @State private var newsDetail: CompanySnapshot?
    @State private var earningsDetail: CompanySnapshot?
    @State private var researchDetail: CompanySnapshot?
    private var researchOrigin: CompanyOrigin {
        .research(calendarSymbol: ResearchView.calendarSource(page: page, symbol: researchSymbol))
    }
    @State private var newsTarget: NewsAlert.Target?
    /// Session-only News return point (section, search, Holdings only, expanded days, selected row); never stored.
    @State private var newsReturn = NewsReturnMemory()
    /// Session-only Earnings return point (scope, filters, week page, grouping, cards, selected entry); never stored.
    @State private var earningsReturn = EarningsReturnMemory()
    /// Session-only Research return point (tab, filters, sort, selected verdict and indicator); never stored.
    @State private var researchReturn = ResearchReturnMemory()

    private func companySnapshot(_ symbol: String) -> CompanySnapshot? {
        guard !isPreview, WorkspaceAccess.shared.enabled else { return nil }
        let now = Date()
        let context = CompanyContext.read(research: ResearchStore.defaultFileURL(), earnings: EarningsStore.defaultFileURL(), today: ResearchDay.string(now))
        let cached = news.companyNews()
        // Ranked rows offer event stars: read saved events alone, never `loadIfNeeded` (no session or journal recovery).
        if cached?.events.isEmpty == false { news.prepareCompanyEvents() }
        return CompanySnapshot(symbol: symbol, positions: list.positions, quotes: list.quotes,
                               context: context, news: cached?.items, now: now, events: cached?.events ?? [],
                               briefs: cached?.events.isEmpty == false ? news.briefArchive.companyBriefs() : [])
    }

    /// Single-symbol daily retry shared by Markets and Data health; a received series re-evaluates price alerts.
    private func retryDaily(_ symbol: String) async {
        guard await list.retryFailedDaily(symbol, authorized: WorkspaceAccess.shared.enabled),
              !Task.isCancelled, WorkspaceAccess.shared.enabled else { return }
        alerts.evaluate(positions: list.positions, quotes: list.quotes, now: .now)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .overview: Overview(chinese: chinese, list: list, news: news, briefing: briefing, preview: isPreview, reminders: reminders, page: $page, tool: $tool, market: $market,
                                 refresh: watchlistRefresh)
        case .markets:
            MarketPane(chinese: chinese, list: list, refresh: refreshWatchlist,
                       retryDaily: { await retryDaily($0) }, automatic: $automatic, market: $market, windowVisible: windowVisible, previewLayout: previewLayout,
                       company: company, research: { openResearch($0, $1) },
                       snapshot: { symbol in
                           guard list.positions.contains(where: { $0.symbol == symbol }) else { return nil }
                           return companySnapshot(symbol)
                       }, earnings: openEarnings,
                       news: isPreview ? nil : news, monitor: isPreview ? nil : { openResearch($0, $1, monitor: $2) },
                       rotationPreferences: isPreview ? nil : .standard)
        case .portfolio:
            TimelineView(.periodic(from: .now, by: 30)) { time in
                PortfolioView(chinese: chinese, positions: list.positions, quotes: list.quotes,
                              intraday: list.activeTicks(at: time.date), now: time.date, refresh: watchlistRefresh)
            }
        case .news:
            NewsView(chinese: chinese, store: news, positions: list.positions,
                     localNames: Dictionary(uniqueKeysWithValues: list.positions.compactMap { position in
                         list.localName(position.symbol).map { (position.symbol, $0) }
                     }), market: { NewsMarket(quotes: list.quotes, ticks: list.ticks) },
                     initialItem: newsTarget?.id, initialSection: newsTarget.map { $0 == .saved($0.id) ? .savedEvents : .ranked } ?? .all,
                     returning: isPreview ? nil : newsReturn, target: newsTarget, openCompany: { symbol in
                newsDetail = companySnapshot(symbol)
            }, openMarket: isPreview ? nil : { symbol in
                // Same jump as Earnings: the exact original-title code, rechecked against the latest watchlist at the click.
                guard WorkspaceAccess.shared.enabled, market.revealNews(symbol, positions: list.positions) else { return false }
                page = .markets
                return true
            })
            .companyOverlay(chinese: chinese, list: list, detail: $newsDetail, news: isPreview ? nil : news,
                            research: { openResearch($0, $1) },
                            earnings: openEarnings,
                            monitor: isPreview ? nil : { openResearch($0, $1, monitor: $2) })
            .onDisappear { newsDetail = nil; newsTarget = nil }
        case .earnings:
            TimelineView(.periodic(from: .now, by: 30)) { time in
                EarningsView(chinese: chinese, symbols: list.positions.map(\.symbol), localName: { list.localName($0) }, starPreferences: isPreview ? nil : .standard, now: time.date, quotes: list.quotes,
                             intraday: list.afterHours, company: company, focusSymbol: earningsTarget?.symbol, reportAlert: earningsTarget?.alert, reportEntry: earningsTarget?.report,
                             openCompany: isPreview ? nil : { earningsDetail = companySnapshot($0) },
                             openResearch: { openResearch($0, $1) },
                             editMonitor: { openResearch($0, $1, monitor: $2) },
                             // Same path as Research and price alerts: rechecked against the latest watchlist at the click.
                             openMarket: isPreview ? nil : { event in
                                 guard WorkspaceAccess.shared.enabled,
                                       market.revealEarnings(event, positions: list.positions) else { return false }
                                 page = .markets
                                 return true
                             },
                             workspaceModal: tool != nil || earningsDetail != nil, polling: earningsPolling, historyRetry: historyRetry, historyDaily: historyDaily, closeRefresh: closeRefresh,
                             dailyRefresh: { [list, isPreview] symbol in
                                 await list.refreshDaily(symbol, authorized: !isPreview && WorkspaceAccess.shared.enabled)
                             },
                             currentQuotes: { [list] in list.quotes },
                             returning: isPreview ? nil : earningsReturn,
                             onCommit: { [alerts, list, isPreview] events, received in
                                 guard !isPreview, WorkspaceAccess.shared.enabled else { return }
                                 alerts.checkEarnings(saved: events, newlyReported: received, positions: list.positions,
                                                      quotes: list.quotes, now: .now)
                             })
                    .id(earningsTarget?.id)
            }
            .companyOverlay(chinese: chinese, list: list, detail: $earningsDetail, origin: .calendar, news: isPreview ? nil : news,
                            research: { openResearch($0, $1) },
                            earnings: { _, _ in },
                            monitor: isPreview ? nil : { openResearch($0, $1, monitor: $2) })
            .onDisappear { earningsDetail = nil }
        case .tasks: TasksView(chinese: chinese, reminders: reminders, today: today)
        case .alerts:
            AlertsView(chinese: chinese, positions: list.positions, quotes: list.quotes, news: news, newsEvents: news.rankedEvents, recheckCachedAlerts: {
                guard page == .alerts else { return }
                recheckCachedAlerts()
            }, recheckIntraday: {
                guard !isPreview, WorkspaceAccess.shared.enabled, page == .alerts else { return }
                list.checkIntradayAlerts(alerts, at: .now)
            }, refreshRange: { symbol, issue in
                await list.refreshAlertRange(symbol, issue: issue, alerts: alerts) {
                    !isPreview && WorkspaceAccess.shared.enabled && page == .alerts
                }
            }, watchlistRefresh: watchlistRefresh, openPrice: { event in
                guard !isPreview, WorkspaceAccess.shared.enabled,
                      market.revealPrice(event, positions: list.positions, quotes: list.quotes) else { return }
                page = .markets
            }, openVerdict: { change in
                guard !isPreview, WorkspaceAccess.shared.enabled else { return }
                stanceAlert = change
                tool = .research
            }, openReport: { alert in
                guard !isPreview, WorkspaceAccess.shared.enabled else { return false }
                let events: [EarningsEvent]
                if let calendar = closeRefresh.calendar ?? historyDaily.calendar ?? historyRetry.calendar ?? earningsPolling.calendar {
                    guard calendar.loaded, !calendar.storageFailed else { return false }
                    events = calendar.events
                } else {
                    guard let data = try? Data(contentsOf: EarningsStore.defaultFileURL()),
                          let decoded = try? EarningsCodec.decode(data) else { return false }
                    events = decoded.events
                }
                guard alert.calendarDestination(in: events, quote: list.quotes[alert.symbol]) != nil else { return false }
                earningsTarget = EarningsTarget(symbol: alert.symbol, alert: alert)
                page = .earnings
                return true
            }, openNews: { alert, reviewed in
                guard news.alertTarget(alert, ranked: news.rankedEvents) == reviewed else { return }
                newsTarget = reviewed
                page = .news
            }).environment(alerts)
        }
    }

    private var options: some View {
        // The sliders button and Sidegleam > Workspace Settings… (⌘,) open this same popover; the shortcut lives only in the
        // command. `screens` keeps following display changes while it is open.
        Button { showSettings.toggle() } label: { Image(systemName: "slider.horizontal.3") }
            .buttonStyle(.plain)
            .help(tr("Workspace settings", "工作区设置"))
            .accessibilityLabel(tr("Workspace settings", "工作区设置"))
            .popover(isPresented: $showSettings, arrowEdge: .bottom) {
                // One display list per render feeds the menu, the move and the live return label; previews read no screens.
                let choices: [DisplayChoice] = isPreview ? [] : DisplayChoice.current(screens)
                WorkspaceSettingsPanel(chinese: chinese, marketLook: $marketLook, marketColors: $marketColors, scheme: $scheme,
                                       accent: $accent, compact: $compact,
                                       displays: choices,
                                       fullScreen: NSApp.mainWindow?.styleMask.contains(.fullScreen) == true,
                                       toggleFullScreen: {
                                           guard !isPreview, let window = NSApp.mainWindow else { return }
                                           showSettings = false
                                           window.toggleFullScreen(nil)
                                       },
                                       moveTo: { id in
                                           guard !isPreview, let window = NSApp.mainWindow, !window.styleMask.contains(.fullScreen),
                                                 let screen = screens.first(where: { DisplayChoice.id(of: $0) == id }),
                                                 let choice = choices.first(where: { $0.id == id }) else { return }
                                           showSettings = false
                                           window.setFrame(screen.visibleFrame, display: true, animate: true)
                                           // Recorded after the move, so the move itself can never count as a user drag.
                                           displayReturn.choose(choice, screens: Set(choices.map(\.id)))
                                           returnWindow = window.windowNumber
                                       },
                                       // Live label by ID while connected (repeated names can reorder); the chosen name only while away.
                                       returnTarget: isPreview ? nil : displayReturn.target.map { target in
                                           displayReturn.away ? target.name : choices.first { $0.id == target.id }?.name ?? target.name
                                       },
                                       returnAway: displayReturn.away,
                                       forgetReturn: { displayReturn.forget() },
                                       close: { showSettings = false })
                .tint(tint)
            }
    }

    /// Applies the session return display after a screen change: fills the main display when it disconnects and the same
    /// display ID when it reconnects. Frame only: no activation, ordering, full-screen toggle or other windows.
    private func followDisplays(_ current: [NSScreen]) {
        guard !isPreview else { return }
        let window = returnWindow.flatMap { NSApp.window(withWindowNumber: $0) }
        guard let fill = displayReturn.screensChanged(Set(current.compactMap { DisplayChoice.id(of: $0) }),
                                                      main: current.first.flatMap { DisplayChoice.id(of: $0) },
                                                      fullScreen: window?.styleMask.contains(.fullScreen) ?? true),
              let window, !window.isMiniaturized,
              let screen = current.first(where: { DisplayChoice.id(of: $0) == fill }) else { return }
        window.setFrame(screen.visibleFrame, display: true)
    }
}
