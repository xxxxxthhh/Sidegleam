import AppKit
import SwiftUI

/// The personal workspace's one set of system clock observers. Wake, a calendar day change, a time-zone change and
/// reactivation re-read the local day for Tasks (`today`) and the reminder progress (no EventKit call), then ask for one
/// coalesced reminder refresh. Refreshes run only while visible, connected and not connecting, so a hidden window waits
/// until it is shown again. Signals missed during sleep are not replayed: wake counts once, like any other signal.
private struct ClockUpdates: ViewModifier {
    let model: RemindersModel
    let visible: Bool
    @Binding var today: String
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
    @State private var list: Watchlist

    init(chinese: Binding<Bool>, scheme: Binding<ColorScheme?>, preview: Watchlist? = nil,
         section: SectionID = .overview, exit: @escaping () -> Void) {
        _chinese = chinese
        _scheme = scheme
        self.exit = exit
        self.isPreview = preview != nil
        _list = State(initialValue: preview ?? Watchlist())
        _page = State(initialValue: section)
    }
    @State private var alerts = PriceAlertStore()
    @State private var automatic = false
    @State private var refreshID = UUID()
    @State private var manual = false
    @State private var page = SectionID.overview
    @State private var windowVisible = true
    @State private var reminders = RemindersModel(provider: EventKitRemindersProvider())
    /// Local day for Tasks grouping and overdue counts, re-read by `ClockUpdates` on clock signals.
    @State private var today = DayStamp.string(from: .now)
    @State private var screens = NSScreen.screens
    /// Session-only return display and the window it applies to; never stored.
    @State private var displayReturn = DisplayReturn()
    @State private var returnWindow: Int?
    @State private var showSettings = false
    @AppStorage("sidegleam.accent") private var accent = 0
    @AppStorage("sidegleam.compact") private var compact = false
    @Environment(\.colorScheme) private var effective
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private var tint: Color { accent == 1 ? .indigo : (accent == 2 ? .orange : .teal) }

    var body: some View {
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
                    }.buttonStyle(.plain)
                        .keyboardShortcut(KeyEquivalent(Character(String(tab.id + 1))), modifiers: .command)
                        .accessibilityAddTraits(tab == page ? .isSelected : [])
                }
                Spacer()
                if list.isRefreshing { ProgressView().controlSize(.small) }
                Button(chinese ? "EN" : "中文") { chinese.toggle() }.buttonStyle(.plain)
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
        .focusedSceneValue(\.workspaceSettings, WorkspaceSettingsControl(presented: $showSettings, chinese: chinese,
                                                                         available: !isPreview))
        .onChange(of: chinese, initial: true) { _, new in alerts.chinese = new }
        .onChange(of: automatic) { _, enabled in
            if !enabled { list.cancel() }
            manual = false
            refreshID = UUID()
        }
        .task(id: refreshID) {
            guard automatic || manual else { return }
            manual = false
            repeat {
                await list.refresh(authorized: WorkspaceAccess.shared.enabled) {
                    alerts.evaluate(positions: list.positions, quotes: list.quotes, now: .now)
                }
                guard automatic, !Task.isCancelled else { return }
                do { try await Task.sleep(for: .seconds(1800)) } catch { return }
            } while automatic && !Task.isCancelled
        }
        .modifier(ClockUpdates(model: reminders, visible: windowVisible && !isPreview, today: $today))
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { note in
            if let window = note.object as? NSWindow, window == NSApp.mainWindow {
                windowVisible = window.occlusionState.contains(.visible)
            }
        }
        .onDisappear { stop() }
    }

    private func stop() {
        automatic = false
        list.cancel()
        reminders.disconnect()
        alerts.stopDelivery()
        displayReturn.forget()
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .overview: Overview(chinese: chinese, positions: list.positions, quotes: list.quotes, page: $page)
        case .markets:
            MarketPane(chinese: chinese, list: list, refresh: { manual = true; refreshID = UUID() }, automatic: $automatic)
        case .portfolio: PortfolioView(chinese: chinese, positions: list.positions, quotes: list.quotes)
        case .news: NewsView(chinese: chinese)
        case .earnings: EarningsView(chinese: chinese, symbols: list.positions.map(\.symbol))
        case .tasks: TasksView(chinese: chinese, reminders: reminders, today: today)
        case .alerts: AlertsView(chinese: chinese, positions: list.positions, quotes: list.quotes).environment(alerts)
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
                WorkspaceSettingsPanel(chinese: chinese, scheme: $scheme,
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
