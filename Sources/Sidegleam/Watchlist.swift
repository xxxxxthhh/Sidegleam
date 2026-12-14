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
    private let clock: @MainActor @Sendable () -> Date
    private var current: UUID?
    private var dirtyQuotes = 0
    private let overnightKeys: () throws -> OvernightKeys?
    private var lastAttempt: [String: Date] = [:]
    /// Session-calendar close confirmation (`TradingSchedule.closeConfirmation` of the expected close) already attempted
    /// per symbol, so one target is fetched once.
    private var settleAttempt: [String: Date] = [:]
    private var backoff: [String: Date] = [:]
    private var attempts: [String: Int] = [:]
    private var tickBackoff: [String: Date] = [:]
    private var tickAttempts: [String: Int] = [:]
    private var lastTickReceipt: [String: Date] = [:]
    private var failedTickStart: [String: Date] = [:]
    private(set) var restricted: Set<String> = []
    private(set) var ticks: [String: IntradayQuote] = [:]
    private(set) var afterHours: [String: IntradayQuote] = [:]
    private(set) var regularMinutes: [String: IntradayQuote] = [:]
    private(set) var tickFailures: [String: MarketFailure] = [:]
    private(set) var requestLog: [Date] = []
    private(set) var options = RefreshOptions()
    var overnightRetry: Date? { archive.overnightRetry }

    func configure(_ settings: RefreshOptions) {
        cancel()
        options = settings
        ticks = [:]
        afterHours = [:]
        regularMinutes = [:]
        tickFailures = [:]
        tickBackoff = [:]
        tickAttempts = [:]
        lastTickReceipt = [:]
        failedTickStart = [:]
        if let symbol = archive.resumeSymbol, let start = archive.pendingTickStart,
           pendingTickMatches(symbol, at: clock()) {
            failedTickStart[symbol] = start
            tickFailures[symbol] = .rateLimited(max(0, (archive.retryAfter ?? start).timeIntervalSince(clock())))
        }
        restricted = []
        lastAttempt = [:]
        settleAttempt = [:]
    }

    func activeTicks(at now: Date) -> [String: IntradayQuote] {
        ticks.filter { symbol, tick in quotes[symbol].map { tick.valid(for: $0, at: now) } ?? false }
    }

    private func pendingTickMatches(_ symbol: String, at now: Date) -> Bool {
        guard archive.pendingDaily == false, archive.resumeSymbol == symbol,
              let start = archive.pendingTickStart, start <= now, let history = quotes[symbol],
              let source = options.source(history, at: now), !source.isAlpaca,
              let window = TradingSchedule.current(history, at: now).interval else { return false }
        return start >= window.start && start < window.end
    }

    func currentTickFailure(_ symbol: String, at now: Date) -> MarketFailure? {
        guard let failure = tickFailures[symbol], let start = failedTickStart[symbol], start <= now,
              let history = quotes[symbol], options.source(history, at: now) != nil,
              let window = TradingSchedule.current(history, at: now).interval,
              start >= window.start, start < window.end else { return nil }
        return failure
    }

    func overdueTick(_ symbol: String, automatic: Bool, visible: Bool, at now: Date) -> Date? {
        guard automatic, let received = lastTickReceipt[symbol], let history = quotes[symbol],
              options.source(history, at: now) != nil else { return nil }
        let schedule = TradingSchedule.current(history, at: now)
        guard let interval = schedule.interval, received >= interval.start, received < interval.end else { return nil }
        let cadence = TradingSchedule.refreshCadence(phase: schedule.phase, visible: visible, base: options.base)
        return now.timeIntervalSince(received) > 2 * cadence ? received : nil
    }

    /// A pending interrupted daily fetch for `symbol` that an automatic or full round resumes first, ignoring its ordinary
    /// deadline: no daily provider cooldown (`dailyLimited`, captured by the caller), the saved resume marker and no
    /// symbol backoff at `now`. Shared by `refresh` and the Data health schedule; reads state only.
    func resumesDaily(_ symbol: String, dailyLimited: Bool, at now: Date) -> Bool {
        guard !dailyLimited, archive.resumeSymbol == symbol, archive.pendingDaily == true,
              (backoff[symbol] ?? .distantPast) <= now else { return false }
        return true
    }

    /// Whether an automatic round can refresh `symbol` from the Alpaca overnight quote on its cached daily series,
    /// without a Twelve Data request: overnight enabled, Alpaca selected now, a fresh cached series with an overnight
    /// reference, and, while the daily provider is available, not inside the 15-minute post-close settlement window.
    /// Shared by `refresh` (which adds its due-only, resume and single-symbol conditions) and the Data health schedule.
    func nightFromCache(_ symbol: String, dailyLimited: Bool, at date: Date) -> Bool {
        guard options.night != .off, let history = quotes[symbol],
              options.source(history, at: date)?.isAlpaca == true,
              !MarketData.isStale(history, at: date),
              TickSource.reference(history, at: date, phase: .overnight) != nil else { return false }
        // Keep the existing post-close daily settlement refresh when its provider is available.
        if !dailyLimited, let hours = MarketCalendar(history)?.hours(on: history.fetchedAt),
           history.fetchedAt >= hours.close, history.fetchedAt < hours.close + 900 { return false }
        return true
    }

    /// Display-only next automatic (due-only) round for one symbol, read from the same conditions as `refresh`.
    struct AutomaticRefresh: Equatable {
        /// The earliest time the automatic queue re-evaluates the symbol; at or before now means due.
        var at: Date
        /// Set only when the overnight-from-cache chance during a daily cooldown is the earliest one. It is a chance,
        /// not a promise: the symbol must still qualify then.
        var overnight: Bool
    }

    /// The earliest automatic re-evaluation of `symbol`: due when a pending daily fetch resumes now; otherwise the
    /// ordinary deadline, the end of the cooldown or backoff when that resumes the pending fetch, or, during a Twelve
    /// Data cooldown, the intraday-only deadline for a symbol eligible for overnight from cache, whichever is earliest.
    /// Nothing here fetches, schedules or stores.
    func automaticRefresh(for symbol: String, visible: Bool, at now: Date) -> AutomaticRefresh {
        let dailyLimited = (retryAfter ?? .distantPast) > now
        if resumesDaily(symbol, dailyLimited: dailyLimited, at: now) { return AutomaticRefresh(at: now, overnight: false) }
        var next = deadline(for: symbol, visible: visible, at: now)
        let reopen = max(retryAfter ?? .distantPast, backoff[symbol] ?? .distantPast)
        if reopen > now, resumesDaily(symbol, dailyLimited: false, at: reopen) { next = min(next, reopen) }
        if dailyLimited, nightFromCache(symbol, dailyLimited: true, at: now) {
            let night = deadline(for: symbol, visible: visible, at: now, intradayOnly: true)
            if night < next { return AutomaticRefresh(at: night, overnight: true) }
        }
        return AutomaticRefresh(at: next, overnight: false)
    }

    func deadline(for symbol: String, visible: Bool, at now: Date, intradayOnly: Bool = false) -> Date {
        let scheduled = scheduledDeadline(for: symbol, visible: visible, at: now, intradayOnly: intradayOnly)
        // The close confirmation is a daily-only deadline: never on the intraday path, never before a cooldown.
        guard !intradayOnly, let settle = closeSettlement(symbol, at: now) else { return scheduled }
        return min(scheduled, max(settle, backoff[symbol] ?? .distantPast, retryAfter ?? .distantPast))
    }

    /// Shanghai and Seoul 2026 and Tokyo, Hong Kong and Taipei 2026–2027 equities only (`SessionDaily`): the confirmation time
    /// (`TradingSchedule.closeConfirmation`: 15:01 Shanghai, 15:31 Tokyo and Seoul (16:31 on the KRX 2026-11-19 exam day),
    /// 13:31 Taipei, 16:11 Hong Kong or 12:11 on an HKEX half day,
    /// never a minute earlier) of the latest expected close (`SessionDaily.expectedDay`) when the cached daily
    /// series was retrieved before it and no automatic attempt has been made for that target yet. Only the latest target
    /// counts, so a missed day, weekend or long closure needs one fetch. Nil for indices, pairs, other markets, uncovered
    /// years and targets outside the selected table's covered years such as 2025-12-31 (Shanghai, Taipei, and the Hong
    /// Kong half day, which is never treated as a 16:00 close) or 2025-12-30.
    private func closeSettlement(_ symbol: String, at now: Date) -> Date? {
        guard let history = quotes[symbol], let scope = SessionDaily(history, at: now),
              let day = scope.expectedDay(history, at: now), scope.covers(day),
              let confirm = TradingSchedule.closeConfirmation(history, onMarketDay: day) else { return nil }
        guard history.fetchedAt < confirm, settleAttempt[symbol] != confirm else { return nil }
        return confirm
    }

    private func scheduledDeadline(for symbol: String, visible: Bool, at now: Date, intradayOnly: Bool) -> Date {
        let next: Date
        if let history = quotes[symbol], let stamp = lastAttempt[symbol] {
            let source = options.source(history, at: now)
            let phase = TradingSchedule.current(history, at: now).phase
            let idle = !history.isPair && source == nil && phase != .regular
            let base = idle ? max(options.base, 1800) : options.base
            let due = TradingSchedule.deadline(history, fetchedAt: stamp, visible: visible,
                                               base: base, extended: options.extended || options.night != .off, at: now)
            if source != nil, let tick = ticks[symbol], tick.valid(for: history, at: now) {
                let expires = tick.timestamp.addingTimeInterval(1200 + tick.declaredDelay)
                next = max(tickBackoff[symbol] ?? .distantPast, min(due, max(stamp + 60, expires - 30)))
            } else { next = due }
        } else { next = .distantPast }
        if intradayOnly { return max(next, tickBackoff[symbol] ?? .distantPast, overnightRetry ?? .distantPast) }
        return max(next, backoff[symbol] ?? .distantPast, retryAfter ?? .distantPast)
    }

    private func recordRequest() {
        let now = clock()
        requestLog = requestLog.filter { now.timeIntervalSince($0) < 3600 }
        requestLog.append(now)
    }
    private(set) var isRefreshing = false
    private(set) var damaged = false
    private(set) var status: Status = .idle
    private(set) var dailyFailures: [String: MarketFailure] = [:]
    var failures: Set<String> { Set(dailyFailures.keys) }
    var positions: [Position] { archive.positions }
    var quotes: [String: QuoteHistory] { archive.quotes }
    var retryAfter: Date? { archive.retryAfter }
    enum Status: Equatable { case idle, missingKey, rateLimited, denied, partial, saved, diskError, keyError }

    init(file: URL? = URL.applicationSupportDirectory.appending(path: "Sidegleam/markets-v1.json"),
         client: WebClient = .live, clock: @escaping @MainActor @Sendable () -> Date = { Date() },
         overnightKeys: @escaping () throws -> OvernightKeys? = { try OvernightKeys.load() },
         key: @escaping () throws -> String? = { try Vault.read("twelveData") }) {
        self.overnightKeys = overnightKeys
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
            let ceiling = clock() + 86_400
            archive.retryAfter = saved.retryAfter.map { min($0, ceiling) }
            archive.overnightRetry = saved.overnightRetry.map { min($0, ceiling) }
            if let symbol = archive.resumeSymbol, !saved.positions.contains(where: { $0.symbol == symbol }) {
                archive.clearPending()
            }
            restoreDailyLimit()
        } catch { damaged = true; status = .diskError }
    }

    private func restoreDailyLimit() {
        guard archive.pendingDaily == true, let symbol = archive.resumeSymbol else { return }
        dailyFailures[symbol] = .rateLimited(max(0, (archive.retryAfter ?? clock()).timeIntervalSince(clock())))
    }

    private func persist(_ next: Archive) throws {
        guard !damaged else { throw CocoaError(.fileReadCorruptFile) }
        if let file {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: file, options: .atomic)
        }
        archive = next
        dirtyQuotes = 0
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
        // Edits, pure reordering and pin-only imports keep every listing's progress.
        guard held != symbols else { return }
        // Adding or removing stops the in-flight round, so a late response for a removed listing is dropped. Retained
        // listings keep their in-memory minutes, after-hours and regular replay, failures, backoff and schedule; removed
        // ones lose theirs, so adding the code again starts fresh. Refresh settings and provider cooldowns are unchanged.
        cancel()
        retain(symbols)
        status = .idle
    }

    private func retain(_ symbols: Set<String>) {
        func keep<Value>(_ map: inout [String: Value]) { map = map.filter { symbols.contains($0.key) } }
        keep(&ticks); keep(&afterHours); keep(&regularMinutes); keep(&lastTickReceipt)
        keep(&tickFailures); keep(&failedTickStart); keep(&tickBackoff); keep(&tickAttempts)
        keep(&dailyFailures); keep(&backoff); keep(&attempts); keep(&lastAttempt); keep(&settleAttempt)
        restricted.formIntersection(symbols)
    }

    static func synthetic() throws -> Watchlist {
        let model = Watchlist(file: nil, key: { nil })
        let items = DemoMarket.instruments
        try model.replace(items.map { Position(symbol: $0.symbol, shares: $0.shares, cost: $0.cost) })
        let anchor = Date(timeIntervalSince1970: 1_797_024_600)
        let sample = QuoteHistory(symbol: "SAMPLE", currency: "USD", timezone: "America/New_York", bars: [], fetchedAt: anchor)
        guard let exchange = MarketCalendar(sample) else { throw PositionFile.Issue.invalid }
        let calendar = exchange.calendar
        for item in items {
            var date = anchor
            var bars = [DailyPrice]()
            for price in item.prices.reversed() {
                while exchange.hours(on: date) == nil { date.addTimeInterval(-86400) }
                bars.append(DailyPrice(day: DayStamp.string(from: date, calendar: calendar), close: price,
                                       high: price * 1.008, low: price * 0.992,
                                       open: price * (1 + 0.007 * sin(Double(bars.count) * 1.8))))
                date.addTimeInterval(-86400)
            }
            model.archive.quotes[item.symbol] = QuoteHistory(symbol: item.symbol, currency: "USD", timezone: "America/New_York", bars: bars.reversed(), fetchedAt: anchor)
        }
        return model
    }

    func cancel() {
        current = nil
        isRefreshing = false
        if dirtyQuotes > 0 {
            do { try persist(archive) } catch { status = .diskError }
        }
    }

    func dailyRetryAfter(_ symbol: String, at now: Date) -> Date? {
        let until = max(backoff[symbol] ?? .distantPast, retryAfter ?? .distantPast)
        return until > now ? until : nil
    }

    /// Explicit, single-listing retry. A recovered or removed listing cannot start a new fetch.
    func retryFailedDaily(_ symbol: String, authorized: Bool) async -> Bool {
        guard authorized, !damaged, !isRefreshing, !Task.isCancelled,
              dailyFailures[symbol] != nil, positions.contains(where: { $0.symbol == symbol }),
              dailyRetryAfter(symbol, at: clock()) == nil else { return false }
        var received = false
        await refresh(authorized: authorized, dailySymbol: symbol) { received = true }
        return received
    }

    /// A confirmed earnings lookup shares the market cooldown and writes only the selected daily series.
    func refreshDaily(_ symbol: String, authorized: Bool) async -> Status {
        guard authorized, !isRefreshing, !damaged, !Task.isCancelled,
              positions.contains(where: { $0.symbol == symbol }), !symbol.contains("/"), !symbol.hasPrefix("^") else { return .idle }
        var received = false
        await refresh(authorized: authorized, dailySymbol: symbol) { received = true }
        if received { return .saved }
        return status == .saved ? .partial : status
    }

    func refresh(authorized: Bool, dueOnly: Bool = false, visible: Set<String>? = nil, dailySymbol: String? = nil, onQuote: () -> Void = {}) async {
        guard authorized, !Task.isCancelled, !isRefreshing, !damaged, !positions.isEmpty else { return }
        let now = clock()
        let dailyLimited = retryAfter.map { $0 > now } ?? false
        if dailyLimited {
            status = .rateLimited
            guard dueOnly, dailySymbol == nil, options.night != .off else { return }
        }
        let ordered: [Position]
        if let dailySymbol {
            ordered = positions.filter { $0.symbol == dailySymbol }
        } else if let offset = positions.firstIndex(where: { $0.symbol == archive.resumeSymbol &&
            (archive.pendingTickStart == nil || pendingTickMatches($0.symbol, at: now)) }) {
            ordered = Array(positions.dropFirst(offset) + positions.prefix(offset))
        } else if let visible {
            ordered = positions.filter { visible.contains($0.symbol) } + positions.filter { !visible.contains($0.symbol) }
        } else { ordered = positions }
        func resumeDaily(_ symbol: String) -> Bool { resumesDaily(symbol, dailyLimited: dailyLimited, at: now) }
        func cachedNight(_ symbol: String, at date: Date) -> Bool {
            dueOnly && !resumeDaily(symbol) && dailySymbol == nil && nightFromCache(symbol, dailyLimited: dailyLimited, at: date)
        }
        // Symbols due only for the session-calendar close confirmation fetch daily history without a minute request.
        var settleOnly: Set<String> = []
        let queue = ordered.filter { position in
            let symbol = position.symbol
            if dailyLimited && !cachedNight(symbol, at: now) { return false }
            if !dueOnly || resumeDaily(symbol) { return true }
            let shown = visible?.contains(symbol) ?? true
            guard deadline(for: symbol, visible: shown, at: now, intradayOnly: dailyLimited) <= now else { return false }
            if !dailyLimited, closeSettlement(symbol, at: now) != nil,
               scheduledDeadline(for: symbol, visible: shown, at: now, intradayOnly: false) > now {
                settleOnly.insert(symbol)
            }
            return true
        }
        guard !queue.isEmpty else { return }
        let nightOnly = queue.allSatisfy { cachedNight($0.symbol, at: now) }
        let secret: String
        if nightOnly { secret = "" }
        else {
            do {
                guard let stored = try key(), !stored.isEmpty else { status = .missingKey; return }
                secret = stored
            } catch { status = .keyError; return }
        }
        let id = UUID()
        current = id
        isRefreshing = true
        status = .idle
        defer { if current == id { cancel() } }
        for position in queue {
            guard current == id, !Task.isCancelled else { return }
            let symbol = position.symbol
            let start = clock()
            if nightOnly && !cachedNight(symbol, at: start) { continue }
            let extra = settleOnly.contains(symbol)
            // A confirmation-only round keeps the ordinary schedule measured from the previous attempt.
            defer { if current == id, !Task.isCancelled, status != .rateLimited, !extra { lastAttempt[symbol] = clock() } }
            let restoring = resumeDaily(symbol)
            let skipNight = restoring && dueOnly && deadline(for: symbol, visible: visible?.contains(symbol) ?? true, at: start, intradayOnly: true) > start
            let cached = quotes[symbol]
            let settle = dueOnly && !nightOnly && !dailyLimited ? closeSettlement(symbol, at: start).flatMap { $0 <= start ? $0 : nil } : nil
            // Marked once attempted, except after an ordinary failure, which retries at the symbol backoff.
            var settleMark = settle
            defer { if let settleMark, current == id, !Task.isCancelled, status != .rateLimited { settleAttempt[symbol] = settleMark } }
            let needsDaily = cached.map { history in
                guard dueOnly, !history.isPair else { return true }
                if settle != nil { return true }
                let phase = TradingSchedule.current(history, at: start).phase
                if MarketCalendar(history) != nil && MarketData.isStale(history, at: start) { return true }
                if phase == .regular {
                    return options.source(history, at: start) == nil || history.fetchedAt + 1800 <= start
                }
                if let calendar = MarketCalendar(history) {
                    if let hours = calendar.hours(on: history.fetchedAt), history.fetchedAt >= hours.close,
                       history.fetchedAt < hours.close + 900, start >= hours.close + 900 { return true }
                    return false
                }
                return history.fetchedAt + 1800 <= start
            } ?? true
            if !nightOnly && (needsDaily || restoring) {
                do {
                    recordRequest()
                    let history = try await MarketData.fetch(symbol: symbol, apiKey: secret, client: client, clock: clock)
                    guard current == id, !Task.isCancelled else { return }
                    if let cached, cached.isIndex != history.isIndex { throw MarketFailure.invalidData }
                    if let cached, history.isPair, cached.instrumentType?.lowercased() != history.instrumentType?.lowercased() {
                        throw MarketFailure.invalidData
                    }
                    if let cached, MarketData.dailyRegresses(from: cached, to: history) { throw MarketFailure.invalidData }
                    var next = archive
                    next.quotes[symbol] = history
                    next.retryAfter = nil
                    if next.resumeSymbol == symbol && !pendingTickMatches(symbol, at: clock()) {
                        next.clearPending()
                    }
                    // Publish each response, checkpoint at most every ten successes and flush on exit.
                    if dirtyQuotes >= 9 || archive.resumeSymbol != nil || queue.count == 1 {
                        do { try persist(next) } catch { status = .diskError; return }
                    } else {
                        archive = next
                        dirtyQuotes += 1
                    }
                    restricted.remove(symbol)
                    dailyFailures[symbol] = nil
                    backoff[symbol] = nil
                    attempts[symbol] = nil
                    onQuote()
                } catch {
                    guard current == id, !Task.isCancelled else { return }
                    dailyFailures[symbol] = error as? MarketFailure ?? .unavailable
                    if case MarketFailure.rateLimited(let delay) = error {
                        let resume = dailySymbol == nil ? symbol : (archive.resumeSymbol ?? symbol)
                        limit(resume, delay, daily: resume == symbol || archive.pendingDaily == true)
                        return
                    }
                    if case MarketFailure.unauthorized = error { status = .denied; return }
                    if case MarketFailure.restricted = error {
                        restricted.insert(symbol)
                        backoff[symbol] = clock() + 1800
                        continue
                    }
                    let count = min(6, (attempts[symbol] ?? 0) + 1)
                    attempts[symbol] = count
                    backoff[symbol] = clock().addingTimeInterval(min(1800, 60 * pow(2, Double(count - 1))))
                    settleMark = nil
                    continue
                }
            }
            guard current == id, !Task.isCancelled else { return }
            if dailySymbol != nil { continue }
            if extra { continue }
            let requestStart = clock()
            guard let history = quotes[symbol], let source = options.source(history, at: requestStart) else {
                failedTickStart[symbol] = nil
                tickFailures[symbol] = nil
                continue
            }
            if nightOnly && !source.isAlpaca { continue }
            if skipNight && source.isAlpaca { continue }
            if dueOnly, let retry = tickBackoff[symbol], retry > clock() { continue }
            if source.isAlpaca, let retry = overnightRetry, retry > clock() {
                failedTickStart[symbol] = requestStart
                tickFailures[symbol] = .rateLimited(retry.timeIntervalSince(clock()))
                continue
            }
            guard await fetchTick(symbol, history: history, source: source, secret: secret, id: id, requestStart: requestStart) else { return }
        }
        status = dailyLimited ? .rateLimited : (failures.isEmpty && tickFailures.isEmpty ? .saved : .partial)
    }

    func tickRetryAfter(_ symbol: String, at now: Date) -> Date? {
        guard let history = quotes[symbol], let source = options.source(history, at: now) else { return nil }
        let provider = source.isAlpaca ? overnightRetry : retryAfter
        let until = max(tickBackoff[symbol] ?? .distantPast, provider ?? .distantPast)
        return until > now ? until : nil
    }

    func retryFailedTick(_ symbol: String, authorized: Bool) async {
        let start = clock()
        guard authorized, !damaged, !isRefreshing, !Task.isCancelled,
              positions.contains(where: { $0.symbol == symbol }),
              currentTickFailure(symbol, at: start) != nil, tickRetryAfter(symbol, at: start) == nil,
              let history = quotes[symbol], let source = options.source(history, at: start) else { return }
        let secret: String
        if source.isAlpaca { secret = "" }
        else {
            do {
                guard let stored = try key(), !stored.isEmpty else { status = .missingKey; return }
                secret = stored
            } catch { status = .keyError; return }
        }
        let id = UUID()
        current = id
        isRefreshing = true
        defer { if current == id { cancel() } }
        guard await fetchTick(symbol, history: history, source: source, secret: secret, id: id, requestStart: start) else { return }
        status = failures.isEmpty && tickFailures.isEmpty ? .saved : .partial
    }

    /// False stops the enclosing queue on cancellation, storage failure or provider-wide cooldown.
    private func fetchTick(_ symbol: String, history: QuoteHistory, source: TickSource, secret: String,
                           id: UUID, requestStart: Date) async -> Bool {
        do {
            let request = try source.request(symbol, key: secret, credentials: source.isAlpaca ? try overnightKeys() : nil)
            let sendTime = clock()
            guard current == id, !Task.isCancelled else { return false }
            guard options.source(history, at: sendTime) == source,
                  TradingSchedule.current(history, at: sendTime).interval == TradingSchedule.current(history, at: requestStart).interval else { return true }
            recordRequest()
            let (data, response) = try await client.send(request)
            guard current == id, !Task.isCancelled else { return false }
            let receivedAt = clock()
            // Honor provider errors even when the response crosses a session boundary.
            let latest = try source.decode(data, response: response, history: history, now: receivedAt)
            guard TradingSchedule.current(history, at: receivedAt).interval == TradingSchedule.current(history, at: requestStart).interval else { return true }
            if let prior = ticks[symbol], prior.timestamp > latest.timestamp { throw MarketFailure.invalidData }
            let tick = latest.retainingEarlierMinutes(from: ticks[symbol], history: history, at: receivedAt)
            if !source.isAlpaca, archive.resumeSymbol == symbol, archive.pendingDaily != true {
                var next = archive
                next.retryAfter = nil
                next.clearPending()
                do { try persist(next) } catch { status = .diskError; return false }
            }
            tickAttempts[symbol] = nil
            tickBackoff[symbol] = nil
            ticks[symbol] = tick
            lastTickReceipt[symbol] = receivedAt
            failedTickStart[symbol] = nil
            if tick.phase == .afterHours { afterHours[symbol] = tick }
            if tick.phase == .regular, !tick.minutes.isEmpty { regularMinutes[symbol] = tick }
            tickFailures[symbol] = nil
        } catch {
            guard current == id, !Task.isCancelled else { return false }
            let reason = error as? MarketFailure ?? .unavailable
            failedTickStart[symbol] = requestStart
            tickFailures[symbol] = reason
            let count = min(6, (tickAttempts[symbol] ?? 0) + 1)
            tickAttempts[symbol] = count
            tickBackoff[symbol] = clock() + min(1800, 60 * pow(2, Double(count - 1)))
            if case .rateLimited(let delay) = reason {
                if source.isAlpaca {
                    archive.overnightRetry = clock().addingTimeInterval(max(60, delay))
                    do { try persist(archive) } catch { status = .diskError; return false }
                } else { limit(symbol, delay, tickStart: requestStart); return false }
            }
        }
        return true
    }

    private func limit(_ symbol: String, _ delay: TimeInterval, daily: Bool = false, tickStart: Date? = nil) {
        archive.pendingTickStart = daily ? nil : (tickStart ?? archive.pendingTickStart)
        archive.resumeSymbol = symbol
        archive.pendingDaily = daily
        archive.retryAfter = clock().addingTimeInterval(max(60, delay))
        lastAttempt[symbol] = nil
        do { try persist(archive); status = .rateLimited } catch { status = .diskError }
    }
}
