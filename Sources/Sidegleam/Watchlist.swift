import Foundation
import Observation

/// Only the three financial fields below cross the import boundary. Never retain input bytes.
enum PositionFile {
    enum Issue: Error { case invalid, duplicate, oversized }

    static func validated(_ values: [Position]) throws -> [Position] {
        guard values.count <= 100 else { throw Issue.oversized }
        var seen = Set<String>()
        return try values.map { value in
            let symbol = value.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard symbol.range(of: #"^[A-Z0-9][A-Z0-9.\-]{0,23}(:[A-Z0-9_]{1,15})?$"#, options: .regularExpression) != nil,
                  value.shares.isFinite, abs(value.shares) <= 1e12,
                  value.cost.map({ $0.isFinite && $0 > 0 && $0 <= 1e12 }) ?? true else { throw Issue.invalid }
            guard seen.insert(symbol).inserted else { throw Issue.duplicate }
            return Position(symbol: symbol, shares: value.shares, cost: value.cost)
        }
    }

    static func preview(_ data: Data) throws -> [Position] {
        guard data.count <= 2_000_000 else { throw Issue.oversized }
        struct Row: Decodable { let symbol: String; let shares: Double?; let cost: Double? }
        struct Legacy: Decodable {
            struct Session: Decodable { let stocks: [Row] }
            let sessions: [Session]
        }
        let decoder = JSONDecoder()
        let rows: [Row]
        if let list = try? decoder.decode([Row].self, from: data) { rows = list }
        else { rows = try decoder.decode(Legacy.self, from: data).sessions.flatMap(\.stocks) }
        guard !rows.isEmpty else { throw Issue.invalid }
        return try validated(rows.map { Position(symbol: $0.symbol, shares: $0.shares ?? 0, cost: $0.cost) })
    }
}

@MainActor @Observable
final class Watchlist {
    private struct Archive: Codable {
        var version = 1
        var positions: [Position] = []
        var quotes: [String: QuoteHistory] = [:]
        var retryAfter: Date?
        var resumeSymbol: String?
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
            let saved = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: file))
            guard saved.version == 1, try PositionFile.validated(saved.positions) == saved.positions,
                  saved.quotes.allSatisfy({ symbol, q in
                    q.symbol == symbol && saved.positions.contains { $0.symbol == symbol } && !q.bars.isEmpty &&
                    q.bars.allSatisfy { $0.close.isFinite && $0.close > 0 } &&
                    zip(q.bars, q.bars.dropFirst()).allSatisfy { $0.day < $1.day }
                  }) else { throw PositionFile.Issue.invalid }
            archive = saved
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

    func replace(_ positions: [Position]) throws {
        let list = try PositionFile.validated(positions)
        var next = archive
        next.positions = list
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
