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

    enum RangeRefresh: Equatable {
        case restored, remaining(IntradayAlertCoverage.Issue), changed, wait(Date), failed

        func label(_ zh: Bool) -> String {
            switch self {
            case .restored: zh ? "已补齐并重新检查" : "History restored and checked"
            case .remaining(let issue): issue.label(zh)
            case .changed: zh ? "请核对最新检查结果和行情设置" : "Check current coverage and market settings"
            case .wait(let date): (zh ? "请稍后重试 · " : "Retry after ") + date.formatted(date: .omitted, time: .standard)
            case .failed: zh ? "日线刷新失败，请检查行情页" : "Refresh failed. Check Markets."
            }
        }
    }

    func refreshAlertRange(_ symbol: String, issue: IntradayAlertCoverage.Issue, alerts: PriceAlertStore,
                           onAttempt: (Date) -> Bool = { _ in true }, allowed: () -> Bool) async -> RangeRefresh {
        let now = clock()
        guard allowed(), !Task.isCancelled, !isRefreshing, !damaged, options.regular,
              alerts.state.trackExtremes, !alerts.state.paused, !alerts.archiveLocked,
              issue.canRefresh, alerts.intradayCoverage?.rangeSkipped[symbol] == issue,
              AlertEvaluator.watchedSymbols(positions, includeWatchOnly: alerts.state.includeWatchOnly).contains(symbol),
              let history = quotes[symbol], history.symbol == symbol, let tick = ticks[symbol],
              tick.phase == .regular, tick.declaredDelay == 0, tick.valid(for: history, at: now),
              let receipt = lastTickReceipt[symbol], tick.timestamp <= receipt, receipt <= now,
              now.timeIntervalSince(tick.timestamp) <= 600 else { return .changed }
        var dates: [AlertEvaluator.RangeCalendar: [String]] = [:]
        guard case .failure(let currentIssue) = AlertEvaluator.intradayRange(history, tick: tick, now: now, dates: &dates),
              currentIssue == issue else { return .changed }
        let deadline = max(history.fetchedAt + 60, dailyRetryAfter(symbol, at: now) ?? .distantPast)
        guard now >= deadline else { return .wait(deadline) }
        guard onAttempt(now) else { return .changed }
        let result = await refreshDaily(symbol, authorized: true)
        guard allowed(), !Task.isCancelled, alerts.state.trackExtremes, !alerts.state.paused,
              !alerts.archiveLocked, options.regular else { return .changed }
        let finished = clock()
        guard result == .saved else {
            if let deadline = dailyRetryAfter(symbol, at: finished) { return .wait(deadline) }
            return .failed
        }
        checkIntradayAlerts(alerts, at: finished)
        guard let coverage = alerts.intradayCoverage, coverage.checkedAt == finished,
              AlertEvaluator.watchedSymbols(positions, includeWatchOnly: alerts.state.includeWatchOnly).contains(symbol) else { return .changed }
        if let reason = coverage.skipped[symbol] ?? coverage.rangeSkipped[symbol] { return .remaining(reason) }
        return .restored
    }

    func checkIntradayAlerts(_ alerts: PriceAlertStore, at now: Date) {
        guard alerts.state.trackIntraday || alerts.state.trackExtremes else { return }
        alerts.checkIntraday(positions: positions, quotes: quotes, ticks: ticks, receipts: lastTickReceipt,
                             now: now, regularEnabled: options.regular)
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

    static func syntheticContributionBoard() throws -> Watchlist {
        let model = try syntheticBoardMinutes()
        guard let stock = model.quotes["NVDA"] else { throw PositionFile.Issue.invalid }
        let bars = stock.bars.enumerated().dropFirst(8).dropLast(2).map { i, bar in
            DailyPrice(day: bar.day, close: 5000 + Double(i) * 1.8 + 75 * sin(Double(i) / 15))
        }
        model.archive.positions.append(Position(symbol: "^GSPC", shares: 0))
        model.archive.quotes["^GSPC"] = QuoteHistory(symbol: "^GSPC", currency: "USD", timezone: "America/New_York",
                                                    bars: bars, fetchedAt: stock.fetchedAt, instrumentType: "Index")
        return model
    }

    /// Previews and tests only: installs synthetic intraday quotes as held cache, without receipts, failures, retries or
    /// scheduling. Live code never calls it.
    func seedPreviewTicks(_ quotes: [IntradayQuote]) {
        for quote in quotes { ticks[quote.symbol] = quote }
    }

    static func syntheticBoardMinutes() throws -> Watchlist {
        let model = try synthetic()
        model.archive.localNames = ["AAPL": "Apple", "MSFT": "Microsoft", "NVDA": "NVIDIA", "AMZN": "Amazon"]
        let now = ISO8601DateFormatter().date(from: "2026-12-14T15:30:00Z")!
        for (index, position) in model.positions.enumerated() {
            guard let q = model.quotes[position.symbol], let base = TickSource.reference(q, at: now, phase: .regular) else { continue }
            let bars = (0...60).compactMap { i -> MinutePoint? in
                guard index != 0 || !(25...31).contains(i) else { return nil }
                let x = Double(i), sign = index.isMultiple(of: 2) ? 1.0 : -1.0
                let price = base * (1 + sign * x / 3500 + sin(x / 4 + Double(index)) / 200)
                return MinutePoint(time: now + (x - 60) * 60, price: price, run: index == 0 && i > 31 ? 1 : 0)
            }
            model.ticks[position.symbol] = IntradayQuote(symbol: position.symbol, currency: q.currency,
                price: bars.last!.price, timestamp: now, phase: .regular, base: base, minutes: bars)
        }
        return model
    }

    static func syntheticExtendedContribution(overnight: Bool = false, missingPrior: Bool = false) throws -> Watchlist {
        let model = Watchlist(file: nil, key: { nil })
        let now = try Date("2026-10-23T23:00:00Z", strategy: .iso8601)
        try model.replace([Position(symbol: "SHORT", shares: -2, cost: 90), Position(symbol: "LONG", shares: 1, cost: 95)])
        for row in model.positions {
            let day = missingPrior && row.symbol == "SHORT" ? "2026-10-21" : "2026-10-22"
            let bars = [DailyPrice(day: day, close: 100), DailyPrice(day: "2026-10-23", close: 110)]
            model.archive.quotes[row.symbol] = QuoteHistory(symbol: row.symbol, currency: "USD", timezone: "America/New_York",
                                                           bars: bars, fetchedAt: now - 600)
        }
        let trade = try overnight ? Date("2026-10-26T03:55:00Z", strategy: .iso8601) : now
        model.ticks["SHORT"] = IntradayQuote(symbol: "SHORT", currency: "USD", price: 85, timestamp: trade,
                                              phase: overnight ? .overnight : .afterHours, base: 110, declaredDelay: overnight ? 900 : 0)
        return model
    }

    /// Synthetic US overnight across midnight for `market-overnight` and `market-overnight-replay`: QZNT trades on the
    /// delayed overnight feed at Sunday 2026-12-13 23:55 ET, viewed (and its daily series fetched) Monday 2026-12-14
    /// 00:10 ET. The segment runs Sunday 21:00 to Monday 04:00, so the quote belongs to the 2026-12-14 trading day and is
    /// priced against the Friday 2026-12-11 close. The cached Friday regular replay (base Thursday 12-10) stays eligible
    /// until the Monday 09:30 open.
    static func syntheticOvernightDates() throws -> Watchlist {
        let model = Watchlist(file: nil, key: { nil })
        let now = try Date("2026-12-14T05:10:00Z", strategy: .iso8601)
        try model.replace([Position(symbol: "QZNT", shares: 10, cost: 95)])
        model.archive.quotes["QZNT"] = QuoteHistory(symbol: "QZNT", currency: "USD", timezone: "America/New_York",
                                                   bars: [DailyPrice(day: "2026-12-09", close: 99.2), DailyPrice(day: "2026-12-10", close: 100),
                                                          DailyPrice(day: "2026-12-11", close: 102)], fetchedAt: now)
        model.ticks["QZNT"] = IntradayQuote(symbol: "QZNT", currency: "USD", price: 103.4,
                                            timestamp: try Date("2026-12-14T04:55:00Z", strategy: .iso8601),
                                            phase: .overnight, base: 102, declaredDelay: 900)
        let open = try Date("2026-12-11T14:30:00Z", strategy: .iso8601)
        let minutes = (0..<390).map { i -> MinutePoint in
            let x = Double(i)
            return MinutePoint(time: open + x * 60, price: ((100.4 + x / 240 + 0.35 * sin(x / 21)) * 100).rounded() / 100, run: 0)
        }
        model.regularMinutes["QZNT"] = IntradayQuote(symbol: "QZNT", currency: "USD", price: minutes.last!.price,
                                                     timestamp: minutes.last!.time, phase: .regular, base: 100, minutes: minutes)
        return model
    }

    /// Synthetic US regular replay that stops short of the close, for `replay-tail` and `company-replay-tail`: QZRT's
    /// cached Friday 2026-12-11 regular minutes run 09:30–15:30 ET (361 bars, last bar 15:30) against the Thursday 12-10
    /// close 100, while the scheduled close is 16:00. The daily series (with the 12-11 close) was fetched, and the view is,
    /// Friday 16:40 ET, so the replay stays eligible until the Monday open. No minutes are added after 15:30.
    static func syntheticReplayTail() throws -> Watchlist {
        let model = Watchlist(file: nil, key: { nil })
        let now = try Date("2026-12-11T21:40:00Z", strategy: .iso8601)
        try model.replace([Position(symbol: "QZRT", shares: 10, cost: 96)])
        model.archive.quotes["QZRT"] = QuoteHistory(symbol: "QZRT", currency: "USD", timezone: "America/New_York",
                                                   bars: [DailyPrice(day: "2026-12-09", close: 99.2), DailyPrice(day: "2026-12-10", close: 100),
                                                          DailyPrice(day: "2026-12-11", close: 101.9)], fetchedAt: now)
        let open = try Date("2026-12-11T14:30:00Z", strategy: .iso8601)
        let minutes = (0...360).map { i -> MinutePoint in
            let x = Double(i)
            return MinutePoint(time: open + x * 60, price: ((100.3 + x / 260 + 0.3 * sin(x / 19)) * 100).rounded() / 100, run: 0)
        }
        model.regularMinutes["QZRT"] = IntradayQuote(symbol: "QZRT", currency: "USD", price: minutes.last!.price,
                                                     timestamp: minutes.last!.time, phase: .regular, base: 100, minutes: minutes)
        return model
    }

    /// Synthetic Shanghai 2026 daily bars after the Spring Festival closure (Feb 15–23), viewed 2026-02-24 15:30 local.
    /// Every listing carries weekend and closure placeholder rows (2/16, 2/17, 2/20). Expected outcomes:
    /// FULL.SH passes against 2/13, GAP.SH lacks the 2/13 prior close, LATE.SH misses the 2/24 close, EARLY.SH was
    /// retrieved 59 seconds after the close and AHEAD.SH carries a row dated 2/25.
    static func syntheticShanghaiDaily() throws -> (list: Watchlist, now: Date) {
        let model = Watchlist(file: nil, key: { nil })
        let now = try Date("2026-02-24T07:30:00Z", strategy: .iso8601)
        let close = try Date("2026-02-24T07:00:00Z", strategy: .iso8601)
        let symbols = ["FULL.SH", "GAP.SH", "LATE.SH", "EARLY.SH", "AHEAD.SH"]
        try model.replace(symbols.map { Position(symbol: $0, shares: 100) })
        func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
        let placeholders = ["2026-02-16", "2026-02-17", "2026-02-20"].map { bar($0, 99.8) }
        let before = [bar("2026-02-11", 98.6), bar("2026-02-12", 99.2)]
        let full = before + [bar("2026-02-13", 99.8)] + placeholders + [bar("2026-02-24", 101.5)]
        let rows: [String: ([DailyPrice], Date)] = [
            "FULL.SH": (full, close + 60),
            "GAP.SH": (before + placeholders + [bar("2026-02-24", 101.5)], close + 60),
            "LATE.SH": (before + [bar("2026-02-13", 99.8)] + placeholders, close + 60),
            "EARLY.SH": (full, close + 59),
            "AHEAD.SH": (full + [bar("2026-02-25", 102.2)], close + 60),
        ]
        for (symbol, row) in rows {
            model.archive.quotes[symbol] = QuoteHistory(symbol: symbol, currency: "CNY", timezone: "Asia/Shanghai",
                                                        bars: row.0, fetchedAt: row.1)
        }
        return (model, now)
    }

    /// Synthetic Tokyo (JPX) daily bars for the daily-tokyo preview, each scene viewed 16:00 local. `[0]` 2026-01-05:
    /// FULL.T pairs 1/5 with the fixed 2025-12-30 close although 12/31, 1/1 and 1/2 carry placeholder rows, GAP.T lacks
    /// 12/30, EARLY.T was retrieved one second before 15:31 and LATE.T misses the 1/5 close. `[1]` 2027-01-04: NEXT.T
    /// opens on 2026-12-30 past the 12/31 placeholder. `[2]` 2026-05-07: GOLD.T skips the 5/4–5/6 placeholders to 5/1.
    static func syntheticTokyoDaily() throws -> [(list: Watchlist, now: Date)] {
        let instant = { (text: String) in try Date(text, strategy: .iso8601) }
        func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
        func model(_ rows: [String: ([DailyPrice], String)], cost: Double) throws -> Watchlist {
            let model = Watchlist(file: nil, key: { nil })
            try model.replace(rows.keys.sorted().map { Position(symbol: $0, shares: 100, cost: cost) })
            for (symbol, row) in rows {
                model.archive.quotes[symbol] = QuoteHistory(symbol: symbol, currency: "JPY", timezone: "Asia/Tokyo", bars: row.0,
                                                            fetchedAt: try instant(row.1), instrumentType: "Common Stock")
            }
            return model
        }
        let yearEnd = [bar("2025-12-29", 2_400), bar("2025-12-30", 2_430), bar("2025-12-31", 9_999), bar("2026-01-01", 9_999),
                       bar("2026-01-02", 9_999)]
        let first = bar("2026-01-05", 2_490)
        let newYear = try model([
            "FULL.T": (yearEnd + [first], "2026-01-05T06:31:00Z"),
            "GAP.T": (yearEnd.filter { $0.day != "2025-12-30" } + [first], "2026-01-05T06:31:00Z"),
            "EARLY.T": (yearEnd + [first], "2026-01-05T06:30:59Z"),
            "LATE.T": (yearEnd, "2026-01-05T06:31:00Z"),
        ], cost: 2_000)
        let nextYear = try model(["NEXT.T": ([bar("2026-12-29", 2_950), bar("2026-12-30", 3_000), bar("2026-12-31", 9_999),
                                              bar("2027-01-01", 9_999), bar("2027-01-04", 3_060)], "2027-01-04T06:31:00Z")], cost: 2_800)
        let golden = try model(["GOLD.T": ([bar("2026-04-30", 2_480), bar("2026-05-01", 2_500), bar("2026-05-04", 9_999),
                                            bar("2026-05-05", 9_999), bar("2026-05-06", 9_999), bar("2026-05-07", 2_550)],
                                           "2026-05-07T06:31:00Z")], cost: 2_300)
        return [(newYear, try instant("2026-01-05T07:00:00Z")), (nextYear, try instant("2027-01-04T07:00:00Z")),
                (golden, try instant("2026-05-07T07:00:00Z"))]
    }

    /// Synthetic Hong Kong (HKEX) daily bars for the daily-hk preview. Asia/Hong_Kong is UTC+8; a close counts from
    /// 16:11 (12:11 after a half day). `[0]` 2026-01-02 16:30: FULL.HK pairs 1/2 with the fixed 2025-12-31 half day
    /// past the 1/1 holiday placeholder, GAP.HK lacks 12/31, EARLY.HK was retrieved at 16:10:59 and LATE.HK misses the 1/2
    /// close. `[1]` 2026-02-20 16:30: SPRING.HK skips the 2/17–2/19 holiday placeholders to the 2/16 half day. `[2]`
    /// 2026-12-24 12:30: HALF.HK closes the Christmas Eve half day, retrieved at 12:11. `[3]` 2027-01-04 16:30: NEXT.HK
    /// opens on the 2026-12-31 half day past the 2027-01-01 placeholder.
    static func syntheticHongKongDaily() throws -> [(list: Watchlist, now: Date)] {
        let instant = { (text: String) in try Date(text, strategy: .iso8601) }
        func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
        func model(_ rows: [String: ([DailyPrice], String)], cost: Double) throws -> Watchlist {
            let model = Watchlist(file: nil, key: { nil })
            try model.replace(rows.keys.sorted().map { Position(symbol: $0, shares: 100, cost: cost) })
            for (symbol, row) in rows {
                model.archive.quotes[symbol] = QuoteHistory(symbol: symbol, currency: "HKD", timezone: "Asia/Hong_Kong",
                                                            bars: row.0, fetchedAt: try instant(row.1), instrumentType: "Common Stock")
            }
            return model
        }
        let yearEnd = [bar("2025-12-30", 49.2), bar("2025-12-31", 50), bar("2026-01-01", 99.99)]
        let first = bar("2026-01-02", 51)
        let newYear = try model([
            "FULL.HK": (yearEnd + [first], "2026-01-02T08:11:00Z"),
            "GAP.HK": (yearEnd.filter { $0.day != "2025-12-31" } + [first], "2026-01-02T08:11:00Z"),
            "EARLY.HK": (yearEnd + [first], "2026-01-02T08:10:59Z"),
            "LATE.HK": (yearEnd, "2026-01-02T08:11:00Z"),
        ], cost: 45)
        let spring = try model(["SPRING.HK": ([bar("2026-02-13", 60), bar("2026-02-16", 61), bar("2026-02-17", 99.99),
                                               bar("2026-02-18", 99.99), bar("2026-02-19", 99.99), bar("2026-02-20", 62.22)],
                                              "2026-02-20T08:11:00Z")], cost: 55)
        let half = try model(["HALF.HK": ([bar("2026-12-22", 39.6), bar("2026-12-23", 40), bar("2026-12-24", 40.4)],
                                          "2026-12-24T04:11:00Z")], cost: 38)
        let nextYear = try model(["NEXT.HK": ([bar("2026-12-30", 52), bar("2026-12-31", 52.5), bar("2027-01-01", 99.99),
                                               bar("2027-01-04", 53.55)], "2027-01-04T08:11:00Z")], cost: 50)
        return [(newYear, try instant("2026-01-02T08:30:00Z")), (spring, try instant("2026-02-20T08:30:00Z")),
                (half, try instant("2026-12-24T04:30:00Z")), (nextYear, try instant("2027-01-04T08:30:00Z"))]
    }

    /// Synthetic Taipei (TWSE) daily bars for the daily-tw preview. Asia/Taipei is UTC+8; regular trading 09:00–13:30 and
    /// a close counts from 13:31 (close + 60 s). Invented symbols and closes only. `[0]` 2026-01-02 14:00: FULL.TW pairs
    /// 1/2 with the fixed 2025-12-31 close past the 1/1 holiday placeholder, GAP.TW lacks 12/31, EARLY.TW was retrieved
    /// at 13:30:59, LATE.TW misses the 1/2 close and the ^TWII index keeps unchecked daily bars. `[1]` 2026-02-23 14:00:
    /// SPRING.TW skips the 2/12–2/13 settlement-only and 2/16–2/20 holiday placeholders to 2/11. `[2]` 2027-01-04 14:00:
    /// NEXT.TW opens on 2026-12-31 past the 2027-01-01 placeholder. `[3]` 2027-02-11 14:00: LUNAR.TW reopens on 2/1.
    static func syntheticTaipeiDaily() throws -> [(list: Watchlist, now: Date)] {
        let instant = { (text: String) in try Date(text, strategy: .iso8601) }
        func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
        func model(_ rows: [String: ([DailyPrice], String)], cost: Double) throws -> Watchlist {
            let model = Watchlist(file: nil, key: { nil })
            try model.replace(rows.keys.sorted().map { Position(symbol: $0, shares: $0.hasPrefix("^") ? 0 : 1_000, cost: $0.hasPrefix("^") ? nil : cost) })
            for (symbol, row) in rows {
                model.archive.quotes[symbol] = QuoteHistory(symbol: symbol, currency: "TWD", timezone: "Asia/Taipei", bars: row.0,
                                                            fetchedAt: try instant(row.1),
                                                            instrumentType: symbol.hasPrefix("^") ? "Index" : "Common Stock")
            }
            return model
        }
        let yearEnd = [bar("2025-12-30", 600), bar("2025-12-31", 610), bar("2026-01-01", 9_999)]
        let first = bar("2026-01-02", 622.2)
        let newYear = try model([
            "FULL.TW": (yearEnd + [first], "2026-01-02T05:31:00Z"),
            "GAP.TW": (yearEnd.filter { $0.day != "2025-12-31" } + [first], "2026-01-02T05:31:00Z"),
            "EARLY.TW": (yearEnd + [first], "2026-01-02T05:30:59Z"),
            "LATE.TW": (yearEnd, "2026-01-02T05:31:00Z"),
            "^TWII": ([bar("2025-12-31", 28_000), bar("2026-01-01", 99_999), bar("2026-01-02", 28_280)], "2026-01-02T05:31:00Z"),
        ], cost: 580)
        let spring = try model(["SPRING.TW": ([bar("2026-02-10", 690), bar("2026-02-11", 700), bar("2026-02-12", 9_999),
                                               bar("2026-02-13", 9_999), bar("2026-02-20", 9_999), bar("2026-02-23", 714)],
                                              "2026-02-23T05:31:00Z")], cost: 650)
        let nextYear = try model(["NEXT.TW": ([bar("2026-12-30", 800), bar("2026-12-31", 810), bar("2027-01-01", 9_999),
                                               bar("2027-01-04", 826.2)], "2027-01-04T05:31:00Z")], cost: 760)
        let lunar = try model(["LUNAR.TW": ([bar("2027-01-29", 890), bar("2027-02-01", 900), bar("2027-02-02", 9_999),
                                             bar("2027-02-10", 9_999), bar("2027-02-11", 918)], "2027-02-11T05:31:00Z")], cost: 850)
        return [(newYear, try instant("2026-01-02T06:00:00Z")), (spring, try instant("2026-02-23T06:00:00Z")),
                (nextYear, try instant("2027-01-04T06:00:00Z")), (lunar, try instant("2027-02-11T06:00:00Z"))]
    }

    /// Synthetic Seoul (KRX 2026) daily bars for the daily-kr preview. Asia/Seoul is UTC+9; a close counts 60 s after that
    /// session's own close (`TradingSchedule.closeConfirmation`). Invented symbols and closes only. `[0]` 2026-01-02 16:00
    /// (10:00 delayed open, 15:30 close): FULL.KS pairs 1/2 with the fixed 2025-12-30 close past the 12/31 and 1/1
    /// placeholders, GAP.KS lacks 12/30 (neither 12/31 nor 12/29 substitutes), EARLY.KS was retrieved at 15:30:59, LATE.KS
    /// misses the 1/2 close and the ^KS11 index keeps unchecked daily bars. `[1]` 2026-02-19 16:00: SPRING.KS skips the
    /// 2/16–2/18 Seollal placeholders to 2/13. `[2]` 2026-11-19 17:00 (exam day 10:00–16:30): EXAM.KS confirmed at 16:31,
    /// EXAMEARLY.KS retrieved at 16:30:59. `[3]` 2026-12-31 16:00 (closure): YEAREND.KS keeps 12/30 against 12/29.
    static func syntheticSeoulDaily() throws -> [(list: Watchlist, now: Date)] {
        let instant = { (text: String) in try Date(text, strategy: .iso8601) }
        func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
        func model(_ rows: [String: ([DailyPrice], String)], cost: Double) throws -> Watchlist {
            let model = Watchlist(file: nil, key: { nil })
            try model.replace(rows.keys.sorted().map { Position(symbol: $0, shares: $0.hasPrefix("^") ? 0 : 10, cost: $0.hasPrefix("^") ? nil : cost) })
            for (symbol, row) in rows {
                model.archive.quotes[symbol] = QuoteHistory(symbol: symbol, currency: "KRW", timezone: "Asia/Seoul", bars: row.0,
                                                            fetchedAt: try instant(row.1),
                                                            instrumentType: symbol.hasPrefix("^") ? "Index" : "Common Stock")
            }
            return model
        }
        let yearEnd = [bar("2025-12-29", 49_000), bar("2025-12-30", 50_000), bar("2025-12-31", 99_999), bar("2026-01-01", 99_999)]
        let first = bar("2026-01-02", 51_000)
        let newYear = try model([
            "FULL.KS": (yearEnd + [first], "2026-01-02T06:31:00Z"),
            "GAP.KS": (yearEnd.filter { $0.day != "2025-12-30" } + [first], "2026-01-02T06:31:00Z"),
            "EARLY.KS": (yearEnd + [first], "2026-01-02T06:30:59Z"),
            "LATE.KS": (yearEnd, "2026-01-02T06:31:00Z"),
            "^KS11": ([bar("2025-12-30", 4_200), bar("2025-12-31", 99_999), bar("2026-01-02", 4_284)], "2026-01-02T06:31:00Z"),
        ], cost: 45_000)
        let spring = try model(["SPRING.KS": ([bar("2026-02-12", 59_000), bar("2026-02-13", 60_000), bar("2026-02-16", 99_999),
                                               bar("2026-02-18", 99_999), bar("2026-02-19", 61_200)], "2026-02-19T06:31:00Z")], cost: 52_000)
        let examDay = [bar("2026-11-18", 70_000), bar("2026-11-19", 71_400)]
        let exam = try model(["EXAM.KS": (examDay, "2026-11-19T07:31:00Z"), "EXAMEARLY.KS": (examDay, "2026-11-19T07:30:59Z")],
                             cost: 65_000)
        let close = try model(["YEAREND.KS": ([bar("2026-12-29", 80_000), bar("2026-12-30", 80_800), bar("2026-12-31", 99_999)],
                                              "2026-12-31T07:00:00Z")], cost: 75_000)
        return [(newYear, try instant("2026-01-02T07:00:00Z")), (spring, try instant("2026-02-19T07:00:00Z")),
                (exam, try instant("2026-11-19T08:00:00Z")), (close, try instant("2026-12-31T07:00:00Z"))]
    }

    /// Synthetic Shanghai 2026 YTD board. `opening` holds WAIT.SH (2025-12-30, the exact 2025-12-31 close of 24 and a
    /// 2026-01-01 closure placeholder, retrieved 2025-12-31 15:05) with a same-price first trade at 2026-01-05 11:00.
    /// `board` is viewed 2026-01-06 10:30 local: LONG.SH and SHORT.SH have valid ticks against the 1/5 close, FLAT.SH
    /// trades at its year-end close, ENTRY.SH was opened 1/5 at cost without a 2025 row, NOBASE.SH has 12/30 but not
    /// 12/31, OPEN.SH has today's open daily row only, PRE.SH and FUTURE.SH open after the latest quote or today, and
    /// STALE.SH carries a 1/5 close retrieved 30 seconds after 15:00.
    static func syntheticShanghaiYear() throws -> (opening: Watchlist, board: Watchlist, boardNow: Date) {
        let zone = "Asia/Shanghai"
        let instant = { (text: String) in try Date(text, strategy: .iso8601) }
        func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
        let opening = Watchlist(file: nil, key: { nil })
        try opening.replace([Position(symbol: "WAIT.SH", shares: 0)])
        opening.archive.quotes["WAIT.SH"] = QuoteHistory(symbol: "WAIT.SH", currency: "CNY", timezone: zone,
            bars: [bar("2025-12-30", 23.9), bar("2025-12-31", 24), bar("2026-01-01", 99_999)],
            fetchedAt: try instant("2025-12-31T07:05:00Z"))
        opening.ticks["WAIT.SH"] = IntradayQuote(symbol: "WAIT.SH", currency: "CNY", price: 24,
            timestamp: try instant("2026-01-05T03:00:00Z"), phase: .regular, base: 24)

        let board = Watchlist(file: nil, key: { nil })
        let now = try instant("2026-01-06T02:30:00Z")
        let settled = try instant("2026-01-05T07:05:00Z")
        let trade = try instant("2026-01-06T02:25:00Z")
        try board.replace([
            Position(symbol: "LONG.SH", shares: 300, cost: 9), Position(symbol: "SHORT.SH", shares: -200, cost: 21),
            Position(symbol: "FLAT.SH", shares: 100, cost: 7), Position(symbol: "ENTRY.SH", shares: 50, cost: 30, since: "2026-01-05"),
            Position(symbol: "NOBASE.SH", shares: 100, cost: 14), Position(symbol: "OPEN.SH", shares: 100, cost: 45),
            Position(symbol: "PRE.SH", shares: 100, cost: 12, since: "2026-01-06"),
            Position(symbol: "FUTURE.SH", shares: -50, cost: 40, since: "2026-01-08"),
            Position(symbol: "STALE.SH", shares: 100, cost: 60, since: "2026-01-05"),
        ])
        let rows: [String: ([DailyPrice], Date)] = [
            "LONG.SH": ([bar("2025-12-30", 9.8), bar("2025-12-31", 10), bar("2026-01-01", 99_999), bar("2026-01-05", 10.4)], settled),
            "SHORT.SH": ([bar("2025-12-31", 20), bar("2026-01-05", 19.5)], settled),
            "FLAT.SH": ([bar("2025-12-31", 8), bar("2026-01-05", 8)], settled),
            "ENTRY.SH": ([bar("2026-01-05", 31)], settled),
            "NOBASE.SH": ([bar("2025-12-30", 15), bar("2026-01-05", 15.6)], settled),
            "OPEN.SH": ([bar("2025-12-31", 50), bar("2026-01-05", 51), bar("2026-01-06", 52)], try instant("2026-01-06T02:20:00Z")),
            "PRE.SH": ([bar("2025-12-31", 12), bar("2026-01-05", 12.3)], settled),
            "FUTURE.SH": ([bar("2025-12-31", 40), bar("2026-01-05", 41)], settled),
            "STALE.SH": ([bar("2025-12-31", 60), bar("2026-01-05", 61)], try instant("2026-01-05T07:00:30Z")),
        ]
        for (symbol, row) in rows {
            board.archive.quotes[symbol] = QuoteHistory(symbol: symbol, currency: "CNY", timezone: zone, bars: row.0, fetchedAt: row.1)
        }
        for (symbol, price, base) in [("LONG.SH", 10.6, 10.4), ("SHORT.SH", 19.0, 19.5), ("FLAT.SH", 8.0, 8.0),
                                      ("ENTRY.SH", 32.0, 31.0), ("NOBASE.SH", 15.9, 15.6)] {
            board.ticks[symbol] = IntradayQuote(symbol: symbol, currency: "CNY", price: price, timestamp: trade, phase: .regular, base: base)
        }
        return (opening, board, now)
    }

    static func syntheticMinutes() throws -> Watchlist {
        let model = try synthetic()
        guard let quote = model.quotes["NVDA"], let base = quote.bars.last?.close else { throw PositionFile.Issue.invalid }
        let end = quote.fetchedAt
        let bars = (0...30).compactMap { i -> MinutePoint? in
            guard !(10...13).contains(i) else { return nil }
            return MinutePoint(time: end + Double(i - 30) * 60, price: base + Double(i) * 0.06 + sin(Double(i) / 2), run: i < 10 ? 0 : 1)
        }
        model.ticks[quote.symbol] = IntradayQuote(symbol: quote.symbol, currency: quote.currency, price: bars.last?.price ?? base,
            timestamp: end, phase: .afterHours, base: base, minutes: bars)
        return model
    }

    static func syntheticGold() throws -> Watchlist {
        let model = try synthetic()
        let symbol = CurrencyPair.gold
        try model.replace(model.positions + [Position(symbol: symbol, shares: 0)], pinning: [symbol])
        let end = Date(timeIntervalSince1970: 1_797_024_600)
        let bars = (0..<320).compactMap { i -> DailyPrice? in
            let date = end - Double(319 - i) * 86400
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            guard !calendar.isDateInWeekend(date) else { return nil }
            let value = 2800 + Double(i) * 1.2 + sin(Double(i) / 13) * 80 + cos(Double(i) / 4) * 22
            return DailyPrice(day: String(date.ISO8601Format().prefix(10)), close: value,
                              high: value + 18, low: value - 18, open: value + sin(Double(i)) * 12)
        }
        model.archive.quotes[symbol] = QuoteHistory(symbol: symbol, currency: "USD", timezone: "UTC", bars: bars,
                                                   fetchedAt: end, instrumentType: "Commodity")
        return model
    }

    static func syntheticYearContributions(withEntry: Bool = false) throws -> Watchlist {
        let model = try syntheticYearOpening()
        try model.replace(model.positions.map { item in
            Position(symbol: item.symbol, shares: item.symbol == "DOWN" ? -2 : 1, cost: 95, since: withEntry && item.symbol == "DOWN" ? "2026-01-02" : nil)
        })
        let now = try Date("2026-01-02T15:30:00Z", strategy: .iso8601)
        for (symbol, price, base) in [("DOWN", 96.0, 98.0), ("FLAT", 100.0, 100.0)] {
            model.ticks[symbol] = IntradayQuote(symbol: symbol, currency: "USD", price: price, timestamp: now, phase: .regular, base: base)
        }
        return model
    }

    static func syntheticYearOpening() throws -> Watchlist {
        let model = Watchlist(file: nil, key: { nil })
        let fetched = try Date("2025-12-31T21:30:00Z", strategy: .iso8601)
        try model.replace(["UP", "DOWN", "STALE", "FLAT"].map { Position(symbol: $0, shares: 0) })
        for item in model.positions {
            var bars = [DailyPrice(day: "2025-12-30", close: 100)]
            if item.symbol != "STALE" {
                let close = item.symbol == "UP" ? 102.0 : item.symbol == "DOWN" ? 98.0 : 100.0
                bars.append(DailyPrice(day: "2025-12-31", close: close))
            }
            model.archive.quotes[item.symbol] = QuoteHistory(symbol: item.symbol, currency: "USD", timezone: "America/New_York",
                                                             bars: bars, fetchedAt: fetched)
        }
        return model
    }

    static func syntheticYearIndicators() throws -> Watchlist {
        let model = Watchlist(file: nil, key: { nil })
        let names = ["UP", "DOWN", "FLAT", "SMALL", "MISSING", "POINTS", "YIELD"]
        let values = [112.35, 81.24, 100, 101.25, 107, 115, 4.35]
        try model.replace(names.map { Position(symbol: $0, shares: 0) })
        let now = try Date("2026-01-02T21:30:00Z", strategy: .iso8601)
        for (name, close) in zip(names, values) {
            let unit: IndicatorUnit = name == "YIELD" ? .basisPoints : name == "POINTS" ? .points : .percent
            try model.setIndicator(name, unit: unit)
            var bars = [DailyPrice(day: "2026-01-02", close: close)]
            if name != "MISSING" { bars.insert(DailyPrice(day: "2025-12-31", close: name == "YIELD" ? 4.2 : 100), at: 0) }
            model.archive.quotes[name] = QuoteHistory(symbol: name, currency: "USD", timezone: "America/New_York", bars: bars, fetchedAt: now)
        }
        return model
    }

    static func syntheticIndicators() throws -> Watchlist {
        let model = try syntheticGroups()
        try model.setIndicator("^SAMPLE", unit: .points, format: IndicatorFormat(name: "Demo Index", unit: .points, decimals: 3))
        try model.setIndicator("BTC/USD", unit: .percent)
        try model.setIndicator("EUR/USD", unit: .percent)
        return model
    }

    static func syntheticGroups() throws -> Watchlist {
        let model = try syntheticIndex()
        let pairs = try syntheticPairs()
        try model.replace(model.positions + pairs.positions + [Position(symbol: "ETH/USD", shares: 0), Position(symbol: "ABC/USD", shares: 0)])
        model.archive.quotes.merge(pairs.quotes) { first, _ in first }
        guard let btc = pairs.quotes["BTC/USD"] else { throw PositionFile.Issue.invalid }
        model.archive.quotes["ETH/USD"] = QuoteHistory(symbol: "ETH/USD", currency: "USD", timezone: "UTC",
            bars: btc.bars.map { DailyPrice(day: $0.day, close: $0.close / 30) }, fetchedAt: btc.fetchedAt, instrumentType: "Digital Currency")
        return model
    }

    static func syntheticIndex() throws -> Watchlist {
        let model = try synthetic()
        let index = Position(symbol: "^SAMPLE", shares: 0)
        try model.replace([index] + model.positions)
        guard let stock = model.quotes["AAPL"] else { throw PositionFile.Issue.invalid }
        let bars = stock.bars.enumerated().map { i, bar in
            DailyPrice(day: bar.day, close: 3800 + Double(i) * 1.2 + sin(Double(i) / 4) * 34 + bar.close)
        }
        model.archive.quotes[index.symbol] = QuoteHistory(symbol: index.symbol, currency: "USD", timezone: stock.timezone,
                                                          bars: bars, fetchedAt: stock.fetchedAt, instrumentType: "Index")
        return model
    }

    static func syntheticPairs() throws -> Watchlist {
        let model = Watchlist(file: nil, key: { nil })
        try model.replace([Position(symbol: "EUR/USD", shares: 500, cost: 1.04), Position(symbol: "BTC/USD", shares: 0.02)])
        let anchor = Date(timeIntervalSince1970: 1_797_024_600)
        for (symbol, kind, price) in [("EUR/USD", "Physical Currency", 1.0823), ("BTC/USD", "Digital Currency", 80500.0)] {
            let bars = (0..<64).map { i in
                let date = anchor - Double(63 - i) * 86400
                let value = price * (1 + 0.01 * sin(Double(i) * 0.4) + Double(i) * 0.0003)
                return DailyPrice(day: EarningsDay.string(date, in: EarningsDay.utc), close: value)
            }
            model.archive.quotes[symbol] = QuoteHistory(symbol: symbol, currency: "USD", timezone: "UTC", bars: bars,
                                                        fetchedAt: anchor, instrumentType: kind)
        }
        return model
    }

    /// Synthetic mixed-market list for `market-zones` and MarketSessionLabelsTests, interleaved as a user might order it.
    /// `overnight` views it Tuesday 2026-12-15 12:30 HKT (Monday 23:30 ET): QZEN has a valid overnight quote, QZAL (stored
    /// as `US/Eastern`) shares its New York timetable without one, Toronto (QZEN.TO, the same local name as QZEN) has
    /// closed, Hong Kong is at lunch, Tokyo trades its afternoon and Seoul trades on the KRX 2026 calendar. Otherwise Monday
    /// 2026-12-14 10:00 ET, with a regular minute quote for QZEN. BTC/USD is a pair, QZLN (Europe/London) has no exchange
    /// timetable and QZNA has no quote. Daily bars end at the latest expected close and were fetched five minutes earlier.
    static func syntheticMarketZones(overnight: Bool) throws -> (list: Watchlist, now: Date) {
        let model = Watchlist(file: nil, key: { nil })
        let now = try Date(overnight ? "2026-12-15T04:30:00Z" : "2026-12-14T15:00:00Z", strategy: .iso8601)
        try model.replace([Position(symbol: "QZEN", shares: 1_234_567.891, cost: 88), Position(symbol: "QZHK", shares: 12_000),
                           Position(symbol: "QZEN.TO", shares: -4_200), Position(symbol: "BTC/USD", shares: 0.5),
                           Position(symbol: "QZJP", shares: 3_500), Position(symbol: "QZAL", shares: 0),
                           Position(symbol: "QZLN", shares: 640), Position(symbol: "QZNA", shares: 10),
                           Position(symbol: "QZKR", shares: 80)],
                          importedNames: ["QZEN": "Demo Energy", "QZEN.TO": "Demo Energy", "QZHK": "Demo Harbour"])
        let northAmerica = overnight ? ("2026-12-11", "2026-12-14") : ("2026-12-10", "2026-12-11")
        let listings: [(String, String, String, (String, String), Double, Double)] = [
            ("QZEN", "America/New_York", "USD", northAmerica, 92.4, 94.15),
            ("QZAL", "US/Eastern", "USD", northAmerica, 41.2, 41.9),
            ("QZEN.TO", "America/Toronto", "CAD", northAmerica, 127.1, 128.02),
            ("QZHK", "Asia/Hong_Kong", "HKD", ("2026-12-11", "2026-12-14"), 318.4, 322.8),
            ("QZJP", "Asia/Tokyo", "JPY", ("2026-12-11", "2026-12-14"), 2_410, 2_386),
            ("QZKR", "Asia/Seoul", "KRW", ("2026-12-11", "2026-12-14"), 71_200, 72_100),
            ("BTC/USD", "UTC", "USD", ("2026-12-13", "2026-12-14"), 80_500, 81_240),
            ("QZLN", "Europe/London", "GBP", ("2026-12-10", "2026-12-11"), 12.4, 12.35),
        ]
        for (symbol, zone, currency, days, prior, last) in listings {
            model.archive.quotes[symbol] = QuoteHistory(symbol: symbol, currency: currency, timezone: zone,
                                                       bars: [DailyPrice(day: days.0, close: prior), DailyPrice(day: days.1, close: last)],
                                                       fetchedAt: now - 300, instrumentType: symbol == "BTC/USD" ? "Digital Currency" : nil)
        }
        guard let energy = model.archive.quotes["QZEN"],
              let base = TickSource.reference(energy, at: now, phase: overnight ? .overnight : .regular) else { throw PositionFile.Issue.invalid }
        if overnight {
            model.ticks["QZEN"] = IntradayQuote(symbol: "QZEN", currency: "USD", price: 95.02, timestamp: now - 90, phase: .overnight, base: base)
        } else {
            let open = now - 1800
            let minutes = (0..<30).map { i in
                MinutePoint(time: open + Double(i) * 60, price: ((base * (1 + Double(i) / 2400 + sin(Double(i) / 4) / 400)) * 100).rounded() / 100, run: 0)
            }
            model.ticks["QZEN"] = IntradayQuote(symbol: "QZEN", currency: "USD", price: minutes.last!.price, timestamp: minutes.last!.time,
                                                 phase: .regular, base: base, minutes: minutes)
        }
        return (model, now)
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

    /// One reviewed index only. The caller owns the temporary series.
    func loadBenchmark(currency: String, reviewed: String, allowed: () -> Bool) async throws -> QuoteHistory {
        guard allowed(), !isRefreshing, !damaged, !Task.isCancelled,
              let index = PortfolioAnalysis.ContributionBenchmark.marketIndex(currency),
              reviewed == index.symbol else { throw CancellationError() }
        if let until = retryAfter, until > clock() { throw MarketFailure.rateLimited(until.timeIntervalSince(clock())) }
        guard let secret = try key(), !secret.isEmpty else { throw MarketFailure.unauthorized }
        guard allowed(), !Task.isCancelled else { throw CancellationError() }
        let id = UUID()
        current = id
        isRefreshing = true
        defer { if current == id { cancel() } }
        recordRequest()
        do {
            let q = try await MarketData.fetch(symbol: reviewed, apiKey: secret, client: client, clock: clock)
            guard current == id, allowed(), !Task.isCancelled else { throw CancellationError() }
            guard q.symbol == reviewed, q.currency == currency, q.timezone == index.zone,
                  QuoteHistory.indexType(q.instrumentType), q.bars.count >= 2 else { throw MarketFailure.invalidData }
            return q
        } catch MarketFailure.rateLimited(let delay) {
            guard current == id, allowed(), !Task.isCancelled else { throw CancellationError() }
            var next = archive
            next.retryAfter = clock() + max(60, delay)
            do { try persist(next) } catch { status = .diskError; throw error }
            throw MarketFailure.rateLimited(delay)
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
