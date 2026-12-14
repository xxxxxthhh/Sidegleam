import Foundation
import Observation

// User-defined peer groups for the earnings same-window observation. Groups hold only symbols
// the user put there; nothing is suggested, bundled or fetched. Stored beside the earnings
// calendar in Sidegleam's own Application Support folder and written only on a user edit.

struct EarningsImpactGroup: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    /// Symbols in the calendar's canonical form, unique, in the order the user added them.
    var symbols: [String]
}

struct EarningsImpactBook: Equatable, Sendable {
    static let format = "sidegleam.earnings.peers"
    static let version = 1
    static let maxBytes = 500_000
    static let maxGroups = 24
    static let maxSymbols = 60
    static let maxNameLength = 40

    /// Optional benchmark symbol chosen by the user from symbols with history. Never defaulted.
    /// A listing uses the calendar form; a `^` index keeps its watchlist code (see `cleanBenchmark`).
    var benchmark: String?
    var groups: [EarningsImpactGroup] = []
    /// Reporter symbol to the ids of groups the user linked as related (not containing the reporter).
    var related: [String: [String]] = [:]

    static func cleanName(_ raw: String) -> String? {
        let name = raw.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        return name.isEmpty ? nil : String(name.prefix(maxNameLength))
    }

    /// Adds a group with a unique name. Returns false for an empty or duplicate name or a full book.
    @discardableResult
    mutating func addGroup(name: String, id: String) -> Bool {
        guard let name = Self.cleanName(name), !id.isEmpty, groups.count < Self.maxGroups,
              !groups.contains(where: { $0.id == id || $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return false }
        groups.append(EarningsImpactGroup(id: id, name: name, symbols: []))
        return true
    }

    @discardableResult
    mutating func rename(_ id: String, to raw: String) -> Bool {
        guard let name = Self.cleanName(raw), let i = groups.firstIndex(where: { $0.id == id }),
              !groups.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return false }
        groups[i].name = name
        return true
    }

    mutating func removeGroup(_ id: String) {
        groups.removeAll { $0.id == id }
        related = related.compactMapValues { ids -> [String]? in
            let rest = ids.filter { $0 != id }
            return rest.isEmpty ? nil : rest
        }
    }

    @discardableResult
    mutating func add(symbol raw: String, to id: String) -> Bool {
        guard let symbol = EarningsCodec.cleanSymbol(raw), let i = groups.firstIndex(where: { $0.id == id }),
              !groups[i].symbols.contains(symbol), groups[i].symbols.count < Self.maxSymbols else { return false }
        groups[i].symbols.append(symbol)
        // A group that now contains the reporter is its own group, not a related one.
        if let ids = related[symbol]?.filter({ $0 != id }) { related[symbol] = ids.isEmpty ? nil : ids }
        return true
    }

    mutating func remove(symbol: String, from id: String) {
        guard let i = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[i].symbols.removeAll { $0 == symbol }
    }

    mutating func setRelated(_ id: String, for raw: String, on: Bool) {
        guard let symbol = EarningsCodec.cleanSymbol(raw), let group = groups.first(where: { $0.id == id }) else { return }
        var ids = (related[symbol] ?? []).filter { $0 != id }
        if on, !group.symbols.contains(symbol) { ids.append(id) }
        related[symbol] = ids.isEmpty ? nil : ids
    }

    mutating func setBenchmark(_ raw: String?) {
        benchmark = raw.flatMap(Self.cleanBenchmark)
    }

    /// Benchmark-only symbol rule. Listings keep `EarningsCodec.cleanSymbol`. A `^` index (trimmed, upper-cased)
    /// must pass the watchlist code check with exactly one leading caret and an optional exchange suffix; empty or
    /// repeated carets and currency pairs are rejected. Indices never become calendar or group symbols.
    static func cleanBenchmark(_ raw: String) -> String? {
        let symbol = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard symbol.hasPrefix("^") else { return EarningsCodec.cleanSymbol(raw) }
        guard !symbol.contains("/"), CurrencyPair(symbol) == nil,
              (try? PositionFile.validated([Position(symbol: symbol, shares: 0)]))?.first?.symbol == symbol else { return nil }
        return symbol
    }

    /// The same book with every untrusted value cleaned or dropped.
    var sanitized: EarningsImpactBook {
        var out = EarningsImpactBook()
        out.benchmark = benchmark.flatMap(Self.cleanBenchmark)
        var ids = Set<String>()
        for group in groups.prefix(Self.maxGroups) {
            guard !group.id.isEmpty, group.id.count <= 64, ids.insert(group.id).inserted, out.addGroup(name: group.name, id: group.id) else { continue }
            for symbol in group.symbols { out.add(symbol: symbol, to: group.id) }
        }
        for symbol in related.keys.sorted() {
            for id in related[symbol] ?? [] { out.setRelated(id, for: symbol, on: true) }
        }
        return out
    }
}

extension EarningsImpactBook: Codable {
    private enum CodingKeys: String, CodingKey { case format, version, benchmark, groups, related }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let format = try c.decodeIfPresent(String.self, forKey: .format)
        let version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        guard format == nil || format == Self.format, (1...Self.version).contains(version) else {
            throw DecodingError.dataCorruptedError(forKey: .format, in: c, debugDescription: "unsupported peer group file")
        }
        var raw = EarningsImpactBook()
        raw.benchmark = try c.decodeIfPresent(String.self, forKey: .benchmark)
        raw.groups = try c.decodeIfPresent([EarningsImpactGroup].self, forKey: .groups) ?? []
        raw.related = try c.decodeIfPresent([String: [String]].self, forKey: .related) ?? [:]
        self = raw.sanitized
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.format, forKey: .format)
        try c.encode(Self.version, forKey: .version)
        try c.encodeIfPresent(benchmark, forKey: .benchmark)
        try c.encode(groups, forKey: .groups)
        try c.encode(related, forKey: .related)
    }

    static func decode(_ data: Data) throws -> EarningsImpactBook {
        guard data.count <= maxBytes else { throw CocoaError(.fileReadTooLarge) }
        return try JSONDecoder().decode(EarningsImpactBook.self, from: data)
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(sanitized)
    }
}

@MainActor @Observable
final class EarningsImpactStore {
    private(set) var book = EarningsImpactBook()
    private(set) var loaded = false
    /// True when the last read or write failed. The UI turns this into a bilingual line.
    private(set) var storageFailed = false
    @ObservationIgnored let fileURL: URL

    init(fileURL: URL) { self.fileURL = fileURL }

    /// The peer file that lives beside a given earnings calendar file.
    nonisolated static func fileURL(beside calendar: URL) -> URL {
        calendar.deletingLastPathComponent().appendingPathComponent("peer-groups.json")
    }

    func load() {
        guard !loaded else { return }
        loaded = true
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            book = try EarningsImpactBook.decode(Data(contentsOf: fileURL))
        } catch {
            // Keep the unreadable file instead of overwriting it on the next edit.
            let aside = fileURL.deletingLastPathComponent().appendingPathComponent("peer-groups.corrupt.json")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: fileURL, to: aside)
            storageFailed = true
        }
    }

    /// Applies one user edit and writes the file when the book changed.
    func update(_ change: (inout EarningsImpactBook) -> Void) {
        var next = book
        change(&next)
        guard next != book else { return }
        book = next
        persist()
    }

    @discardableResult
    func addGroup(name: String) -> Bool {
        let before = book.groups.count
        update { $0.addGroup(name: name, id: UUID().uuidString) }
        return book.groups.count > before
    }

    private func persist() {
        do {
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try book.encoded().write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            storageFailed = false
        } catch {
            storageFailed = true
        }
    }
}
