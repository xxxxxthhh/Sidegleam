import AppKit

/// One display in Workspace Settings. `id` is the NSScreenNumber (CGDirectDisplayID), which stays stable while names can
/// repeat and screen order can change.
struct DisplayChoice: Identifiable, Equatable {
    let id: UInt32
    let name: String

    /// Repeated names get a 1-based suffix in screen order so two identical monitors stay distinguishable.
    static func list(_ screens: [(id: UInt32, name: String)]) -> [DisplayChoice] {
        let counts = Dictionary(screens.map { ($0.name, 1) }, uniquingKeysWith: +)
        var seen: [String: Int] = [:]
        return screens.map { screen in
            guard counts[screen.name, default: 0] > 1 else { return DisplayChoice(id: screen.id, name: screen.name) }
            seen[screen.name, default: 0] += 1
            return DisplayChoice(id: screen.id, name: "\(screen.name) (\(seen[screen.name, default: 1]))")
        }
    }

    @MainActor static func id(of screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    @MainActor static func current(_ screens: [NSScreen]) -> [DisplayChoice] {
        list(screens.compactMap { screen in id(of: screen).map { (id: $0, name: screen.localizedName) } })
    }
}

/// Session-only "return to the chosen display" rule for the personal workspace window. Pure logic: the view feeds it display
/// IDs and fills the returned display's visible frame itself. Nothing is saved, so leaving the personal workspace or
/// relaunching forgets it, and without a choice macOS places the window as usual.
struct DisplayReturn: Equatable {
    /// The display last picked in Workspace Settings; nil leaves placement to macOS.
    private(set) var target: DisplayChoice?
    /// True while the target is disconnected (the window was sent to the main display unless it was in full screen).
    private(set) var away = false
    private var known: Set<UInt32> = []

    /// An explicit menu choice replaces any earlier target.
    mutating func choose(_ display: DisplayChoice, screens: Set<UInt32>) {
        target = display
        away = false
        known = screens
    }

    /// A user drag or Stop in Settings: macOS decides again from now on.
    mutating func forget() {
        target = nil
        away = false
    }

    /// Called for every screen-parameter change. Returns the display whose visible frame the window should fill: the main
    /// display right after the target disconnects, the target right after that same ID reconnects. Dock or menu bar changes,
    /// rearranging and unrelated displays leave the target's presence unchanged and return nil, so nothing refills or
    /// steals focus. Full screen keeps the bookkeeping but never moves the window.
    mutating func screensChanged(_ screens: Set<UInt32>, main: UInt32?, fullScreen: Bool) -> UInt32? {
        defer { known = screens }
        guard let id = target?.id else { return nil }
        let present = screens.contains(id)
        guard known.contains(id) != present else { return nil }
        away = !present
        guard !fullScreen else { return nil }
        return present ? id : main
    }
}
