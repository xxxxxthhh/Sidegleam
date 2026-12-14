import Foundation
import Observation

/// Only the four financial fields below cross the import boundary. Never retain input bytes.
enum PositionFile {
    enum Issue: Error { case invalid, duplicate, oversized }

    enum Export: CaseIterable {
        case symbols, holdings

        var filename: String { self == .symbols ? "watchlist.json" : "positions.json" }

        func notice(_ chinese: Bool) -> String {
            switch self {
            case .symbols:
                chinese ? "包含全部自选代码，可能透露关注偏好。导入后仅关注。" : "Includes all watchlist symbols and may reveal your interests. Imports as watch-only."
            case .holdings:
                chinese ? "包含全部代码、数量、成本和建仓日期（如有）。请妥善保管。" : "Includes all symbols, units, costs and opening dates where present. Keep private."
            }
        }

        func data(_ positions: [Position]) throws -> Data {
            struct Symbol: Encodable { let symbol: String }
            guard !positions.isEmpty else { throw Issue.invalid }
            let rows = try PositionFile.validated(positions)
            switch self {
            case .symbols: return try JSONEncoder().encode(rows.map { Symbol(symbol: $0.symbol) })
            case .holdings: return try JSONEncoder().encode(rows)
            }
        }
    }

    static func validated(_ values: [Position]) throws -> [Position] {
        guard values.count <= 100 else { throw Issue.oversized }
        var seen = Set<String>()
        return try values.map { value in
            let symbol = value.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let index = symbol.hasPrefix("^")
            let code = index ? String(symbol.dropFirst()) : symbol
            guard value.since.map({ value.shares != 0 && Position.validStart($0) }) ?? true,
                  !index || (value.shares == 0 && value.cost == nil),
                  CurrencyPair(symbol) != nil || code.range(of: #"^[A-Z0-9][A-Z0-9.\-]{0,23}(:[A-Z0-9_]{1,15})?$"#, options: .regularExpression) != nil,
                  value.shares.isFinite, abs(value.shares) <= 1e12,
                  value.cost.map({ $0.isFinite && $0 > 0 && $0 <= 1e12 }) ?? true else { throw Issue.invalid }
            guard seen.insert(symbol).inserted else { throw Issue.duplicate }
            return Position(symbol: symbol, shares: value.shares, cost: value.cost, since: value.since)
        }
    }

    static func preview(_ data: Data) throws -> [Position] {
        guard data.count <= 2_000_000 else { throw Issue.oversized }
        struct Row: Decodable { let symbol: String; let shares: Double?; let cost: Double?; let since: String? }
        struct Legacy: Decodable {
            struct Session: Decodable { let stocks: [Row] }
            let sessions: [Session]
        }
        let decoder = JSONDecoder()
        let rows: [Row]
        if let list = try? decoder.decode([Row].self, from: data) { rows = list }
        else { rows = try decoder.decode(Legacy.self, from: data).sessions.flatMap(\.stocks) }
        guard !rows.isEmpty else { throw Issue.invalid }
        return try validated(rows.map { Position(symbol: $0.symbol, shares: $0.shares ?? 0, cost: $0.cost, since: $0.since) })
    }
}

@MainActor @Observable
final class Watchlist {
    private struct Archive: Codable {
        var version = 1
        var localNames: [String: String]?
        var indicatorUnits: [String: IndicatorUnit]?
        var indicatorFormats: [String: IndicatorFormat]?
        var positions: [Position] = []
        var quotes: [String: QuoteHistory] = [:]
        var retryAfter: Date?
        var resumeSymbol: String?
        var pendingDaily: Bool?
        var pendingTickStart: Date?

        mutating func clearPending() {
            resumeSymbol = nil
            pendingDaily = nil
            pendingTickStart = nil
        }
        var overnightRetry: Date?
    }
    private var archive = Archive()
    private let file: URL?
    private let client: WebClient
    private let key: () throws -> String?
    private let clock: () -> Date
    private var current: UUID?
    private(set) var isRefreshing = false
    private(set) var damaged = false
    private(set) var status: Status = .idle
    private(set) var failures: Set<String> = []
    var positions: [Position] { archive.positions }
    var quotes: [String: QuoteHistory] { archive.quotes }
    var retryAfter: Date? { archive.retryAfter }
    enum Status: Equatable { case idle, missingKey, rateLimited, denied, partial, saved, diskError, keyError }

    init(file: URL? = URL.applicationSupportDirectory.appending(path: "Sidegleam/markets-v1.json"),
         client: WebClient = .live, clock: @escaping () -> Date = { Date() },
         key: @escaping () throws -> String? = { try Vault.read("twelveData") }) {
        self.file = file
        self.client = client
        self.key = key
        self.clock = clock
        guard let file, FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            var saved = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: file))
            // Older versions accepted a currency classification for this code.
            // Retain positions but require fresh commodity metadata before pricing gold.
            if let gold = saved.quotes[CurrencyPair.gold], gold.symbol == CurrencyPair.gold,
               CurrencyPair.accepts(gold.instrumentType) { saved.quotes[CurrencyPair.gold] = nil }
            guard saved.version == 1, try PositionFile.validated(saved.positions) == saved.positions,
                  saved.quotes.allSatisfy({ symbol, q in
                    q.symbol == symbol && (!q.isPair || q.validPairMetadata) &&
                    (!symbol.hasPrefix("^") || QuoteHistory.indexType(q.instrumentType)) && saved.positions.contains { $0.symbol == symbol } && !q.bars.isEmpty &&
                    q.bars.allSatisfy { $0.close.isFinite && $0.close > 0 } &&
                    zip(q.bars, q.bars.dropFirst()).allSatisfy { $0.day < $1.day }
                  }) else { throw PositionFile.Issue.invalid }
            archive = saved
            archive.indicatorFormats = saved.indicatorFormats?.filter { symbol, _ in
                saved.indicatorUnits?[symbol] != nil && saved.positions.contains { $0.symbol == symbol }
            }
            archive.indicatorUnits = saved.indicatorUnits?.filter { saved.positions.map(\.symbol).contains($0.key) }
        } catch { damaged = true; status = .diskError }
    }

    private func persist(_ next: Archive) throws {
        guard !damaged else { throw CocoaError(.fileReadCorruptFile) }
        if let file {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: file, options: .atomic)
        }
        archive = next
    }

    var indicatorUnits: [String: IndicatorUnit] { archive.indicatorUnits ?? [:] }
    var indicatorFormats: [String: IndicatorFormat] { archive.indicatorFormats ?? [:] }
    var indicators: [String] { positions.map(\.symbol).filter { indicatorUnits[$0] != nil } }

    func setIndicator(_ symbol: String, unit: IndicatorUnit?, format: IndicatorFormat? = nil) throws {
        guard positions.contains(where: { $0.symbol == symbol }), format == nil || format?.unit == unit else {
            throw PositionFile.Issue.invalid
        }
        var next = archive
        var units = indicatorUnits
        units[symbol] = unit
        var formats = indicatorFormats
        if let unit, let display = format ?? formats[symbol] {
            guard let checked = IndicatorFormat(name: display.name ?? "", unit: unit, decimals: display.decimals) else {
                throw PositionFile.Issue.invalid
            }
            formats[symbol] = checked
        } else {
            formats[symbol] = nil
        }
        next.indicatorFormats = formats
        next.indicatorUnits = units
        try persist(next)
    }

    nonisolated static func checkedName(_ raw: String) throws -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        guard value.count <= 64, value.utf8.count <= 256,
              !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) })
        else { throw PositionFile.Issue.invalid }
        return value
    }

    func localName(_ symbol: String) -> String? {
        guard let raw = archive.localNames?[symbol] else { return nil }
        return try? Self.checkedName(raw)
    }

    /// `pinning` applies only to newly added symbols; already-held symbols are pinned only when listed in `pinningExisting`.
    /// Either way a symbol that is already pinned keeps its unit and format.
    func replace(_ positions: [Position], pinning: Set<String> = [], pinningExisting: Set<String> = [], formats: [String: IndicatorFormat] = [:],
                 nameEdit: (symbol: String, value: String)? = nil, importedNames: [String: String] = [:]) throws {
        let list = try PositionFile.validated(positions)
        var next = archive
        next.positions = list
        let symbols = Set(list.map(\.symbol))
        var names = (archive.localNames ?? [:]).filter { symbols.contains($0.key) }
        for (symbol, raw) in importedNames {
            guard symbols.contains(symbol), !archive.positions.contains(where: { $0.symbol == symbol }),
                  let name = try Self.checkedName(raw) else { throw PositionFile.Issue.invalid }
            names[symbol] = name
        }
        if let nameEdit {
            guard symbols.contains(nameEdit.symbol) else { throw PositionFile.Issue.invalid }
            names[nameEdit.symbol] = try Self.checkedName(nameEdit.value)
        }
        next.localNames = names.isEmpty ? nil : names
        if let symbol = next.resumeSymbol, !symbols.contains(symbol) {
            next.clearPending()
        }
        var units = indicatorUnits.filter { symbols.contains($0.key) }
        var display = indicatorFormats.filter { units[$0.key] != nil }
        let held = Set(archive.positions.map(\.symbol))
        for symbol in symbols where units[symbol] == nil && (held.contains(symbol) ? pinningExisting : pinning).contains(symbol) {
            units[symbol] = formats[symbol]?.unit ?? .percent
            display[symbol] = formats[symbol]
        }
        next.indicatorFormats = display
        next.indicatorUnits = units
        next.quotes = next.quotes.filter { pair in list.contains { $0.symbol == pair.key } }
        try persist(next)
        cancel()
        failures = []
        status = .idle
    }

    static func synthetic() throws -> Watchlist {
        let model = Watchlist(file: nil, key: { nil })
        let items = DemoMarket.instruments
        try model.replace(items.map { Position(symbol: $0.symbol, shares: $0.shares, cost: $0.cost) })
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let anchor = Date(timeIntervalSince1970: 1_797_024_600)
        for item in items {
            var date = anchor
            var bars = [DailyPrice]()
            for price in item.prices.reversed() {
                while calendar.isDateInWeekend(date) { date.addTimeInterval(-86400) }
                bars.append(DailyPrice(day: DayStamp.string(from: date, calendar: calendar), close: price))
                date.addTimeInterval(-86400)
            }
            model.archive.quotes[item.symbol] = QuoteHistory(symbol: item.symbol, currency: "USD", timezone: "America/New_York", bars: bars.reversed(), fetchedAt: anchor)
        }
        return model
    }

    func cancel() { current = nil; isRefreshing = false }

    func refresh(authorized: Bool, onQuote: () -> Void = {}) async {
        guard authorized, !Task.isCancelled, !isRefreshing, !damaged, !positions.isEmpty else { return }
        if let deadline = retryAfter, deadline > clock() { status = .rateLimited; return }
        let secret: String
        do {
            guard let stored = try key(), !stored.isEmpty else { status = .missingKey; return }
            secret = stored
        } catch { status = .keyError; return }
        let id = UUID()
        current = id
        isRefreshing = true
        failures = []
        status = .idle
        defer { if current == id { cancel() } }
        let offset = positions.firstIndex { $0.symbol == archive.resumeSymbol } ?? 0
        for position in positions.dropFirst(offset) + positions.prefix(offset) {
            guard current == id, !Task.isCancelled else { return }
            do {
                let history = try await MarketData.fetch(symbol: position.symbol, apiKey: secret, client: client)
                guard current == id, !Task.isCancelled else { return }
                var next = archive
                next.quotes[position.symbol] = history
                next.retryAfter = nil
                next.resumeSymbol = nil
                do { try persist(next) } catch { status = .diskError; return }
                onQuote()
            } catch {
                guard current == id, !Task.isCancelled else { return }
                failures.insert(position.symbol)
                if case MarketFailure.rateLimited(let delay) = error {
                    archive.resumeSymbol = position.symbol
                    archive.retryAfter = clock().addingTimeInterval(max(60, delay))
                    do { try persist(archive); status = .rateLimited } catch { status = .diskError }
                    return
                }
                if case MarketFailure.unauthorized = error { status = .denied; return }
            }
        }
        status = failures.isEmpty ? .saved : .partial
    }
}
