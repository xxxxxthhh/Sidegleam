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
                try autoreleasepool {
                    let dark = width == 1100
                    let root = Dashboard(chinese: chinese)
                        .frame(width: CGFloat(width), height: CGFloat(height))
                        .environment(\.colorScheme, dark ? .dark : .light)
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
                    let name = "\(chinese ? "zh" : "en")-\(width).png"
                    try png.write(to: directory.appendingPathComponent(name), options: .atomic)
                    print("Rendered \(name)")
                }
            }
        }
    }
}

struct SidegleamApp: App {
    var body: some Scene {
        Window("Sidegleam", id: "workspace") {
            Dashboard(chinese: Locale.preferredLanguages.first?.hasPrefix("zh") == true)
                .frame(minWidth: 1100, minHeight: 700)
        }
        .defaultSize(width: 1350, height: 830)
        .windowResizability(.contentMinSize)
    }
}
