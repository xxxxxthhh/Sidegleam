import Foundation

/// View-only ranking preferences. Never part of a calendar document.
@MainActor
struct EarningsBellwethers {
    static let key = "earnings.bellwethers.v1"
    private(set) var saved: Set<String> = []
    private(set) var blocked = false
    private var loaded = false

    private static func read(_ preferences: UserDefaults) -> Set<String>? {
        guard let value = preferences.object(forKey: key) else { return [] }
        guard let rows = value as? [String], rows.count <= EarningsCodec.maxEvents,
              rows.allSatisfy({ EarningsCodec.cleanSymbol($0) == $0 }), Set(rows).count == rows.count else { return nil }
        return Set(rows)
    }

    mutating func load(_ preferences: UserDefaults?, enabled: Bool) {
        self = Self()
        guard enabled, let preferences else { return }
        guard let values = Self.read(preferences) else { blocked = true; return }
        saved = values
        loaded = true
    }

    mutating func set(_ symbol: String, saved requested: Bool, in preferences: UserDefaults?, enabled: Bool) -> Bool {
        guard enabled, loaded, !blocked, let preferences, EarningsCodec.cleanSymbol(symbol) == symbol else { return false }
        guard Self.read(preferences) == saved else { blocked = true; return false }
        var next = saved
        if requested { next.insert(symbol) } else { next.remove(symbol) }
        guard next.count <= EarningsCodec.maxEvents else { return false }
        if next.isEmpty { preferences.removeObject(forKey: Self.key) }
        else { preferences.set(next.sorted(), forKey: Self.key) }
        guard Self.read(preferences) == next else { blocked = true; return false }
        saved = next
        return true
    }
}
