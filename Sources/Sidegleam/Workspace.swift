import AppKit
import SwiftUI

/// What the View > Appearance menu edits: the visible page's own scheme binding and its language.
struct AppearanceControl {
    let scheme: Binding<ColorScheme?>
    let chinese: Bool
}

extension FocusedValues {
    @Entry var appearanceControl: AppearanceControl?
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
}

struct PersonalWorkspace: View {
    @Binding var chinese: Bool
    @Binding var scheme: ColorScheme?
    let exit: () -> Void
    @State private var list: Watchlist

    init(chinese: Binding<Bool>, scheme: Binding<ColorScheme?>, preview: Watchlist? = nil,
         section: SectionID = .overview, exit: @escaping () -> Void) {
        _chinese = chinese
        _scheme = scheme
        self.exit = exit
        _list = State(initialValue: preview ?? Watchlist())
        _page = State(initialValue: section)
    }
    @State private var alerts = PriceAlertStore()
    @State private var automatic = false
    @State private var refreshID = UUID()
    @State private var manual = false
    @State private var page = SectionID.overview
    @State private var screens = NSScreen.screens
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
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in screens = NSScreen.screens }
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
        .onDisappear { stop() }
    }

    private func stop() {
        automatic = false
        list.cancel()
        alerts.stopDelivery()
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .overview: Overview(chinese: chinese, positions: list.positions, quotes: list.quotes, page: $page)
        case .markets:
            MarketPane(chinese: chinese, list: list, refresh: { manual = true; refreshID = UUID() }, automatic: $automatic)
        case .portfolio: PortfolioView(chinese: chinese, positions: list.positions, quotes: list.quotes)
        case .news: NewsView(chinese: chinese)
        case .earnings: EarningsView(chinese: chinese, symbols: list.positions.map(\.symbol))
        case .tasks: TasksView(chinese: chinese)
        case .alerts: AlertsView(chinese: chinese, positions: list.positions, quotes: list.quotes).environment(alerts)
        }
    }

    private var options: some View {
        Menu {
            Picker(tr("Appearance", "外观"), selection: $scheme) {
                Text(tr("System", "跟随系统")).tag(nil as ColorScheme?)
                Text(tr("Light", "浅色")).tag(Optional(ColorScheme.light))
                Text(tr("Dark", "深色")).tag(Optional(ColorScheme.dark))
            }
            Picker(tr("Accent", "强调色"), selection: $accent) {
                Text(tr("Teal", "青绿")).tag(0)
                Text(tr("Indigo", "靛青")).tag(1)
                Text(tr("Amber", "琥珀")).tag(2)
            }
            Toggle(tr("Compact navigation", "紧凑导航"), isOn: $compact)
            Divider()
            Button(tr("Toggle full screen", "切换全屏")) { NSApp.mainWindow?.toggleFullScreen(nil) }
            Menu(tr("Move window", "移动窗口")) {
                ForEach(screens.indices, id: \.self) { i in
                    Button(screens[i].localizedName) {
                        guard screens.indices.contains(i), let window = NSApp.mainWindow else { return }
                        window.setFrame(screens[i].visibleFrame, display: true, animate: true)
                    }
                }
            }.disabled(NSApp.mainWindow?.styleMask.contains(.fullScreen) == true)
        } label: { Image(systemName: "slider.horizontal.3") }
        .menuStyle(.borderlessButton).fixedSize().help(tr("Workspace settings", "工作区设置"))
    }
}
