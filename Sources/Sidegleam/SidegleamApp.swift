import AppKit
import SwiftUI

@main
struct Entry {
    @MainActor static func main() throws {
        let args = CommandLine.arguments
        if args.count == 3, args[1] == "--render-demo" {
            try render(to: URL(fileURLWithPath: args[2], isDirectory: true))
            return
        }
        SidegleamApp.main()
    }

    // Exercise the same dashboard used by the app without opening a live window.
    @MainActor static func render(to directory: URL) throws {
        _ = NSApplication.shared
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for chinese in [false, true] {
            for (width, height) in [(1100, 700), (1920, 1080)] {
                let fixtureDir = FileManager.default.temporaryDirectory.appending(path: "sidegleam-render-" + UUID().uuidString)
                try FileManager.default.createDirectory(at: fixtureDir, withIntermediateDirectories: false)
                defer { try? FileManager.default.removeItem(at: fixtureDir) }
                let fixtures = try PreviewPages(folder: fixtureDir, chinese: chinese)
                let extras = width == 1100 ? PreviewPages.names : ["news", "earnings", "alerts", "replay-tail", "company-replay-tail"]
                for page in ["", "markets", "pairs", "index", "groups", "tiles", "compact", "focus", "minutes", "indicators", "gold", "portfolio", "overview"] + extras {
                    try autoreleasepool {
                        let dark = width == 1100
                        let view: AnyView
                        if extras.contains(page) {
                            view = fixtures.view(page)
                        } else if let section = SectionID.allCases.first(where: { String(describing: $0) == (["pairs", "index", "groups", "tiles", "compact", "focus", "minutes", "indicators", "gold"].contains(page) ? "markets" : page) }) {
                            let model: Watchlist
                            switch page {
                            case "gold": model = try .syntheticGold()
                            case "indicators": model = try .syntheticIndicators()
                            case "minutes": model = try .syntheticMinutes()
                            case "groups": model = try .syntheticGroups()
                            case "index": model = try .syntheticIndex()
                            case "pairs": model = try .syntheticPairs()
                            default: model = try .synthetic()
                            }
                            view = AnyView(PersonalWorkspace(chinese: .constant(chinese), scheme: .constant(nil), preview: model, section: section, previewGroup: page == "groups" ? .crypto : (page == "indicators" ? .stocks : (page == "gold" ? .commodities : .all)),
                                                               previewLayout: page == "tiles" ? .standard : (page == "compact" ? .compact : (page == "focus" ? .focus : .list)), exit: {})
                                .overlay(alignment: .bottomLeading) {
                                    Text(chinese ? "模拟数据" : "Synthetic data").font(.caption.bold()).padding(4).background(.regularMaterial)
                                })
                        } else {
                            view = AnyView(WorkspaceRoot(chinese: chinese))
                        }
                        let root = view
                            .frame(width: CGFloat(width), height: CGFloat(height))
                            .background(Color(nsColor: .windowBackgroundColor))
                            .overlay(alignment: .bottomLeading) {
                                if extras.contains(page) {
                                    Text(chinese ? "模拟数据" : "Synthetic data").font(.caption.bold()).padding(4).background(.regularMaterial)
                                }
                            }
                            .environment(\.marketAppearance, MarketAppearance(dark: dark))
                            .environment(\.colorScheme, dark ? .dark : .light)
                            .environment(\.locale, Locale(identifier: chinese ? "zh_Hans" : "en_US"))
                        let host = NSHostingView(rootView: root)
                        host.sizingOptions = []
                        let rect = NSRect(x: 0, y: 0, width: width, height: height)
                        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
                        window.isReleasedWhenClosed = false
                        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                        window.contentView = host
                        defer { window.close() }
                        host.layoutSubtreeIfNeeded()
                        guard host.bounds.size == rect.size, let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                            throw CocoaError(.fileWriteUnknown)
                        }
                        host.cacheDisplay(in: host.bounds, to: rep)
                        guard let png = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
                        let name = (page.isEmpty ? "" : page + "-") + "\(chinese ? "zh" : "en")-\(width).png"
                        try png.write(to: directory.appendingPathComponent(name), options: .atomic)
                        print("Rendered \(name)")
                    }
                }
            }
        }
    }
}

final class WindowLifecycle: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct SidegleamApp: App {
    @NSApplicationDelegateAdaptor(WindowLifecycle.self) private var lifecycle
    var body: some Scene {
        Window("Sidegleam", id: "workspace") {
            WorkspaceRoot(chinese: Locale.preferredLanguages.first?.hasPrefix("zh") == true)
                .frame(minWidth: 1100, minHeight: 700)
        }
        .defaultSize(width: 1350, height: 830)
        .windowResizability(.contentMinSize)
        .commands {
            AppearanceCommands()
            WorkspaceSettingsCommands()
        }
    }
}

/// Sidegleam > Workspace Settings… (⌘,) replaces the standard Settings item and opens the personal workspace's settings
/// popover through its focused binding. Demo publishes no binding, so the item stays disabled there and never switches spaces.
struct WorkspaceSettingsCommands: Commands {
    @FocusedValue(\.workspaceSettings) private var settings
    @FocusedValue(\.appearanceControl) private var appearance

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            let chinese = settings?.chinese ?? appearance?.chinese ?? (Locale.preferredLanguages.first?.hasPrefix("zh") == true)
            Button(chinese ? "工作区设置…" : "Workspace Settings…") {
                guard let settings, settings.available else { return }
                settings.presented.wrappedValue = true
            }
            .keyboardShortcut(",")
            .disabled(settings?.available != true)
        }
    }
}

/// View > Appearance: edits whichever page is showing (demo or personal) through its own binding, in its language.
struct AppearanceCommands: Commands {
    @FocusedValue(\.appearanceControl) private var control

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            let chinese = control?.chinese ?? (Locale.preferredLanguages.first?.hasPrefix("zh") == true)
            Menu(chinese ? "外观" : "Appearance") {
                Picker(chinese ? "外观" : "Appearance", selection: control?.scheme ?? .constant(nil)) {
                    Text(chinese ? "跟随系统" : "System").tag(nil as ColorScheme?)
                    Text(chinese ? "浅色" : "Light").tag(Optional(ColorScheme.light))
                    Text(chinese ? "深色" : "Dark").tag(Optional(ColorScheme.dark))
                }
                .pickerStyle(.inline).labelsHidden()
                Divider()
                Button(chinese ? "切换到下一种外观" : "Next Appearance") {
                    guard let control else { return }
                    control.scheme.wrappedValue = AppearanceCycle.next(after: control.scheme.wrappedValue)
                }
                .keyboardShortcut("t")
            }
            .disabled(control == nil)
        }
    }
}
