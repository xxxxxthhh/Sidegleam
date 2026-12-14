import Foundation

// Earnings price impact: first-day reaction, same-window peers and the after-hours observation.
// Pure functions over the earnings calendar, the on-device watchlist histories and the latest
// intraday quotes. Nothing here reads a file, a key or the network.
//
// Price basis: daily closes exactly as stored in QuoteHistory (provider-adjusted or not is as
// supplied). Changes are ratios (0.082 = +8.2%); "excess" is in percentage points. A missing
// value always carries a reason and is never treated as zero. No currency conversion.

enum EarningsImpact {
    // MARK: Values

    enum Reason: String, Sendable, Equatable, CaseIterable {
        /// No daily history for the symbol on this Mac.
        case awaitingPrices
        /// The calendar entry has no before-open / after-close timing.
        case timingUnknown
        /// Reported during the regular session: no clean close-to-close window.
        case duringMarket
        /// A weekday without a daily bar sits inside the window; a holiday cannot be told from a gap.
        case missingPrices
        /// The first full session after the report has not closed (or its close is not settled).
        case awaitingClose
        /// The close should exist by now, but the stored history ends before it.
        case needsRefresh
        /// The report date is still ahead.
        case notReportedYet
        /// The history trades on a different exchange calendar than the window.
        case otherMarket
        case afterHoursMarket
        case afterHoursBeforeOpen
        case afterHoursClosedDay
        case publishedAfterSession
        /// The after-hours session ended and no quote from it is on hand.
        case afterHoursGone
        /// The quote and the daily close disagree on currency or scale.
        case basisMismatch

        func label(chinese: Bool) -> String {
            switch self {
            case .awaitingPrices: chinese ? "待行情" : "Waiting for prices"
            case .timingUnknown: chinese ? "时点未知" : "Timing not set"
            case .duringMarket: chinese ? "盘中发布" : "Reported during market"
            case .missingPrices: chinese ? "缺行情" : "Missing prices"
            case .awaitingClose: chinese ? "待首日收盘" : "Awaiting first close"
            case .needsRefresh: chinese ? "行情待刷新" : "Prices need a refresh"
            case .notReportedYet: chinese ? "尚未发布" : "Not reported yet"
            case .otherMarket: chinese ? "非同一市场行情" : "Different market"
            case .afterHoursMarket: chinese ? "本市场盘后观察未支持" : "After-hours not supported for this market"
            case .afterHoursBeforeOpen: chinese ? "盘前发布·盘后不适用" : "Before-open report, after-hours not applicable"
            case .afterHoursClosedDay: chinese ? "休市日·盘后不适用" : "Closed day, after-hours not applicable"
            case .publishedAfterSession: chinese ? "公布时盘后交易已结束" : "Published after the extended session"
            case .afterHoursGone: chinese ? "盘后报价未保留" : "After-hours quote not kept"
            case .basisMismatch: chinese ? "价格口径不一致" : "Price bases differ"
            }
        }
    }

    /// Close-to-close move between two trading days, or the reason it is withheld.
    enum Move: Hashable, Sendable {
        case value(baseDay: String, base: Double, endDay: String, end: Double)
        case unavailable(Reason)

        var change: Double? {
            if case let .value(_, base, _, end) = self, base > 0 { return end / base - 1 }
            return nil
        }
        var reason: Reason? {
            if case let .unavailable(reason) = self { return reason }
            return nil
        }
    }

    /// Last close before the report to the first close after it, in one exchange calendar.
    struct Window: Hashable, Sendable {
        var baseDay: String
        var endDay: String
        var timezone: String
    }

    /// Standard regular sessions when the shared market calendar is unavailable.
    /// A timezone outside this table is treated conservatively: a bar counts as final only
    /// once the exchange-local day is over and the history was fetched after that day.
    /// Asia/Shanghai equities additionally take closed days from `TradingSchedule` (`ShanghaiClosures`),
    /// Asia/Tokyo listings from the JPX 2026–2027 calendar, Asia/Hong_Kong listings from the HKEX 2026–2027
    /// calendar with its half days and closing auction, Asia/Taipei listings from the TWSE 2026–2027 calendar and Asia/Seoul
    /// listings from the KRX 2026 calendar with its 2026-01-02 and 2026-11-19 special hours (`ListedSessions`). The Hong
    /// Kong, Taipei and Seoul rows are only the fallback for series without scheduled sessions or for uncovered years.
    static let sessions: [String: (open: Int, close: Int)] = [
        "America/New_York": (570, 960), "Asia/Seoul": (540, 930), "Asia/Tokyo": (540, 930),
        "Asia/Taipei": (540, 810), "Asia/Shanghai": (570, 900), "Asia/Hong_Kong": (570, 960),
    ]
    /// Minutes after the bell before a fetched daily bar counts as the official close. For Hong Kong listings the bell
    /// is the latest possible end of the closing auction (16:10, or 12:10 on a half day), so 16:25 or 12:25.
    static let settleMinutes = 15
    static let newYork = "America/New_York"
    static let hongKong = "Asia/Hong_Kong"
    /// The margin `TradingSchedule.closeConfirmation` adds after the latest end of trading for intraday reference closes.
    /// Removing it gives the conservative close the earnings rules use.
    private static let confirmationGrace: TimeInterval = 60

    // MARK: Calendar helpers

    private static func calendar(_ zone: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }

    private static func minuteOfDay(_ date: Date, _ cal: Calendar) -> Int {
        let p = cal.dateComponents([.hour, .minute], from: date)
        return (p.hour ?? 0) * 60 + (p.minute ?? 0)
    }

    private static func isWeekend(_ day: String) -> Bool? {
        guard let date = EarningsDay.date(day) else { return nil }
        let w = EarningsDay.calendar.component(.weekday, from: date)
        return w == 1 || w == 7
    }

    /// Shanghai, Tokyo, Hong Kong, Taipei and Seoul share the same session tables as daily charts, including the JPX year-end
    /// placeholder, the HKEX half days, the TWSE settlement-only days before Lunar New Year and the KRX special hours
    /// (10:00 open on 2026-01-02, 10:00–16:30 on 2026-11-19, both read from `TradingSchedule`). Uncovered years still use
    /// weekday hours, so a missing weekday cannot silently become a holiday.
    private struct ListedSessions {
        let history: QuoteHistory
        let table: SessionTable

        init?(_ history: QuoteHistory) {
            guard let table = SessionTable.of(history) else { return nil }
            self.table = table
            self.history = history
        }

        /// Close of an exchange-local `yyyy-MM-dd` day; nil for weekends, listed closures and placeholders.
        /// Shanghai, Tokyo, Taipei (13:30) and Seoul (15:30, 16:30 on 2026-11-19): the regular close. Hong Kong: the latest possible end of the HKEX closing auction, read
        /// from `TradingSchedule.closeConfirmation` minus its 60 s margin: 16:10, or 12:10 on a half day (including the
        /// fixed 2025-12-31 half day). The random actual end inside the auction is never guessed, so the auction and the
        /// lunch break stay during market. Other uncovered Hong Kong years keep the 16:00 regular close.
        func close(_ day: String) -> Date? {
            if table.isPlaceholder(day) { return nil }
            if history.timezone == EarningsImpact.hongKong {
                return TradingSchedule.closeConfirmation(history, onMarketDay: day)?.addingTimeInterval(-EarningsImpact.confirmationGrace)
            }
            return TradingSchedule.regularClose(history, onMarketDay: day)
        }

        /// Regular (morning) open of the same day; nil whenever `close(_:)` is nil. An opening auction is before it.
        func open(_ day: String) -> Date? {
            if table.isPlaceholder(day) { return nil }
            return TradingSchedule.regularOpen(history, onMarketDay: day)
        }
    }

    /// Whether a weekday lies strictly between two days. False when the second is not after the first.
    static func weekdayBetween(_ a: String, _ b: String) -> Bool {
        guard let n = EarningsDay.distance(from: a, to: b), n > 1 else { return false }
        for step in 1..<n {
            if let day = EarningsDay.shifted(a, by: step), isWeekend(day) == false { return true }
        }
        return false
    }

    /// Ascending, de-duplicated bars with a real date and a positive finite close.
    static func bars(_ history: QuoteHistory) -> [DailyPrice] {
        var seen = Set<String>()
        return history.bars
            .filter { $0.close.isFinite && $0.close > 0 && EarningsDay.date($0.day) != nil }
            .sorted { $0.day < $1.day }
            .filter { seen.insert($0.day).inserted }
    }

    // MARK: First-day reaction

    /// Close reaction on the first full regular session after the report.
    /// Before open: previous close to that day's close. After close, or a non-trading day:
    /// last close before the report to the next close. It is an observation, not the net
    /// effect of the report.
    static func reaction(day: String, session: EarningsSession, history: QuoteHistory?, now: Date) -> Move {
        guard let history, let zone = TimeZone(identifier: history.timezone) else { return .unavailable(.awaitingPrices) }
        let rows = bars(history)
        guard !rows.isEmpty, EarningsDay.date(day) != nil else { return .unavailable(.awaitingPrices) }
        let market = MarketCalendar(history)
        // Shanghai equities and Tokyo, Hong Kong, Taipei and Seoul listings read closed days from their closure calendars (Hong
        // Kong closes at the latest auction end). Uncovered years fall back to weekdays.
        let listed = market == nil ? ListedSessions(history) : nil
        guard session != .unknown else { return .unavailable(.timingUnknown) }
        let cal = calendar(zone)
        let today = EarningsDay.string(now, in: zone)
        if day > today { return .unavailable(.notReportedYet) }
        func closeMinute(_ stamp: String) -> Int {
            if let market, let date = localDay(stamp), let hours = market.hours(on: date) {
                return minuteOfDay(hours.close, cal)
            }
            if let listed, let close = listed.close(stamp) {
                return minuteOfDay(close, cal)
            }
            return sessions[history.timezone]?.close ?? 1440
        }
        func localDay(_ stamp: String) -> Date? {
            guard let utc = EarningsDay.date(stamp) else { return nil }
            return cal.date(from: calendar(TimeZone(secondsFromGMT: 0)!).dateComponents([.year, .month, .day], from: utc))
        }

        // A provider may include weekend or holiday placeholders. Only inspect the nearest
        // open sessions on either side, keeping the weekday fallback for unknown calendars.
        func isSessionDay(_ stamp: String) -> Bool {
            if let market {
                guard let date = localDay(stamp) else { return false }
                return market.hours(on: date) != nil
            }
            if let listed { return listed.close(stamp) != nil }
            return isWeekend(stamp) == false
        }
        func isSession(_ row: DailyPrice) -> Bool { isSessionDay(row.day) }
        /// First session day at or after the day; with after set, the day itself is excluded.
        func nextSession(_ stamp: String, after: Bool) -> String? {
            for step in (after ? 1 : 0)...20 {
                if let next = EarningsDay.shifted(stamp, by: step), isSessionDay(next) { return next }
            }
            return nil
        }
        let base: Int?
        let end: Int?
        if let i = rows.firstIndex(where: { $0.day == day && isSession($0) }) {
            switch session {
            case .beforeOpen: (base, end) = (rows[..<i].lastIndex(where: isSession), i)
            case .afterClose: (base, end) = (i, rows[(i + 1)...].firstIndex(where: isSession))
            default: return .unavailable(.duringMarket)
            }
        } else {
            base = rows.lastIndex { $0.day < day && isSession($0) }
            end = rows.firstIndex { $0.day > day && isSession($0) }
        }
        guard let base else { return .unavailable(.missingPrices) }
        // Missing weekdays must be accounted for by a known holiday. Shanghai, Tokyo, Hong Kong, Taipei and Seoul can only
        // bridge weekends, listed closures and the verified Tokyo and Seoul 2025-12-31 placeholder. An HKEX half day trades and
        // an unlisted weekday (including one in an uncovered year) is never skipped.
        if let end, weekdayBetween(rows[base].day, rows[end].day) {
            if listed != nil {
                guard let span = EarningsDay.distance(from: rows[base].day, to: rows[end].day), span > 1,
                      (1..<span).allSatisfy({ step in
                          EarningsDay.shifted(rows[base].day, by: step).map { !isSessionDay($0) } ?? false
                      }) else { return .unavailable(.missingPrices) }
            } else {
                guard let market, let date = localDay(rows[end].day),
                      market.previousTradingDay(before: date) == rows[base].day else { return .unavailable(.missingPrices) }
            }
        }
        guard let end else {
            // No polling here, so say whether the close is still ahead or the stored history is behind.
            let onReportDay = session == .beforeOpen || rows[base].day < day
            // The expected close is the next session on the same calendar, so a holiday stretch waits for reopening.
            guard let expected = nextSession(onReportDay ? day : rows[base].day, after: !onReportDay) else { return .unavailable(.awaitingClose) }
            let passed = today > expected || (today == expected && minuteOfDay(now, cal) >= closeMinute(expected) + settleMinutes)
            return .unavailable(passed ? .needsRefresh : .awaitingClose)
        }
        let endDay = rows[end].day
        let close = closeMinute(endDay)
        if endDay > today || (endDay == today && minuteOfDay(now, cal) < close) { return .unavailable(.awaitingClose) }
        // A bar fetched before the bell (or right after it) is not the official close yet.
        let fetchedDay = EarningsDay.string(history.fetchedAt, in: zone)
        if fetchedDay < endDay || (endDay == fetchedDay && minuteOfDay(history.fetchedAt, cal) < close + settleMinutes) {
            let settled = today > endDay || (today == endDay && minuteOfDay(now, cal) >= close + settleMinutes)
            return .unavailable(settled ? .needsRefresh : .awaitingClose)
        }
        return .value(baseDay: rows[base].day, base: rows[base].close, endDay: endDay, end: rows[end].close)
    }

    /// Project the actual publication into the price series without moving the saved calendar entry.
    static func publication(_ event: EarningsEvent, history: QuoteHistory) -> (day: String, session: EarningsSession, at: Date?) {
        guard let supplied = event.reportedTime else { return (event.day, event.staleDate ? .unknown : event.session, nil) }
        guard let at = supplied.instant, let zone = TimeZone(identifier: history.timezone) else {
            return (event.day, .unknown, nil)
        }
        let day = EarningsDay.string(at, in: zone)
        if let market = MarketCalendar(history) {
            // A closed day has no bar. The adjacent settled closes straddle publication.
            guard let hours = market.hours(on: at) else { return (day, .afterClose, at) }
            return (day, at < hours.open ? .beforeOpen : at >= hours.close ? .afterClose : .duringMarket, at)
        }
        // A listed Shanghai, Tokyo, Hong Kong, Taipei or Seoul closure has no session either: the adjacent settled closes straddle
        // publication. Lunch breaks stay during market.
        if closedDay(history, at: at) { return (day, .afterClose, at) }
        // Listed sessions read each day's open and close: a Hong Kong half day ends at 12:10 with no afternoon, an
        // ordinary Hong Kong day at 16:10 (closing auction included), and a Seoul special day opens at 10:00 (closing at 16:30
        // on 2026-11-19). Shanghai, Tokyo and Taipei match the table below.
        if let listed = ListedSessions(history), let open = listed.open(day), let close = listed.close(day) {
            return (day, at < open ? .beforeOpen : at >= close ? .afterClose : .duringMarket, at)
        }
        guard let hours = sessions[history.timezone] else { return (day, .unknown, at) }
        let minute = minuteOfDay(at, calendar(zone))
        return (day, minute < hours.open ? .beforeOpen : minute >= hours.close ? .afterClose : .duringMarket, at)
    }

    /// Whether an actual publication instant falls on a closed exchange day: the shared North American calendar,
    /// or a weekend or listed closure on the Shanghai (SSE), Tokyo (JPX 2026–2027, plus the 2025-12-31 placeholder),
    /// Hong Kong (HKEX 2026–2027; half days are open), Taipei (TWSE 2026–2027) or Seoul (KRX 2026, plus the 2025-12-31
    /// placeholder after the fixed 2025-12-30 year end) closure calendar. Uncovered weekdays and
    /// other markets are not classified and return false.
    static func closedDay(_ history: QuoteHistory, at: Date) -> Bool {
        if let market = MarketCalendar(history) { return market.hours(on: at) == nil }
        guard let listed = ListedSessions(history), let zone = TimeZone(identifier: history.timezone) else { return false }
        return listed.close(EarningsDay.string(at, in: zone)) == nil
    }

    static func reaction(_ event: EarningsEvent, history: QuoteHistory?, now: Date) -> Move {
        let series = verifiedHistory(history, for: event.symbol, now: now)
        return referenceReaction(event, history: series, now: now)
    }

    private static func referenceReaction(_ event: EarningsEvent, history: QuoteHistory?, now: Date) -> Move {
        if let at = event.reportedTime?.instant, at > now { return .unavailable(.notReportedYet) }
        guard let history else { return .unavailable(.awaitingPrices) }
        let result = publication(event, history: history)
        if result.session == .duringMarket, result.at != nil, isWeekend(result.day) == false { return .unavailable(.duringMarket) }
        return reaction(day: result.day, session: result.session, history: history, now: now)
    }

    // MARK: Same-window peers

    enum WindowOutcome: Hashable, Sendable {
        case window(Window)
        case unavailable(Reason)
    }

    static func verifiedHistory(_ history: QuoteHistory?, for symbol: String, now: Date) -> QuoteHistory? {
        guard let history, history.symbol == symbol, history.fetchedAt <= now else { return nil }
        return history
    }

    /// A benchmark series: verified like any history, and a `^` code also needs a confirmed index type, so a
    /// same-code listing or an unclassified series never stands in for an index.
    static func benchmarkHistory(_ quotes: [String: QuoteHistory], _ symbol: String, now: Date) -> QuoteHistory? {
        guard let history = verifiedHistory(quotes[symbol], for: symbol, now: now) else { return nil }
        return !symbol.hasPrefix("^") || QuoteHistory.indexType(history.instrumentType) ? history : nil
    }

    /// Stored `^` index histories that can be saved as a peer benchmark: the key is the exact saved code, the series
    /// carries that code and a confirmed index type. Read from local histories only; listings stay in `keyed`.
    static func indexBenchmarks(_ values: [String: QuoteHistory]) -> [String: QuoteHistory] {
        values.filter { key, history in
            key.hasPrefix("^") && EarningsImpactBook.cleanBenchmark(key) == key && history.symbol == key
                && QuoteHistory.indexType(history.instrumentType)
        }
    }

    /// Only peer windows can use a verified benchmark in place of the reporter's history.
    private static func windowReference(_ event: EarningsEvent, quotes: [String: QuoteHistory], benchmark: String?, now: Date) -> QuoteHistory? {
        let own = verifiedHistory(quotes[event.symbol], for: event.symbol, now: now)
        let bench = benchmark.flatMap { benchmarkHistory(quotes, $0, now: now) }
        return bench.flatMap { b in own == nil || own?.timezone == b.timezone ? b : nil } ?? own
    }

    static func window(_ event: EarningsEvent, quotes: [String: QuoteHistory], benchmark: String?, now: Date) -> WindowOutcome {
        let reference = windowReference(event, quotes: quotes, benchmark: benchmark, now: now)
        switch referenceReaction(event, history: reference, now: now) {
        case let .value(base, _, end, _): return .window(Window(baseDay: base, endDay: end, timezone: reference?.timezone ?? ""))
        case let .unavailable(reason): return .unavailable(reason)
        }
    }

    /// A company return can be shown separately while a verified benchmark blocks comparison.
    static func blockedBenchmark(_ event: EarningsEvent, quotes: [String: QuoteHistory], benchmark: String?,
                                 now: Date, reason: Reason) -> String? {
        guard [.missingPrices, .needsRefresh, .awaitingPrices, .awaitingClose].contains(reason),
              let benchmark, benchmark != event.symbol,
              windowReference(event, quotes: quotes, benchmark: benchmark, now: now)?.symbol == benchmark else { return nil }
        return benchmark
    }

    /// One symbol's move across the window. Both ends need a settled daily bar on the same
    /// exchange calendar; a missing weekday is never skipped.
    static func move(_ history: QuoteHistory?, _ window: Window, now: Date) -> Move {
        guard let history else { return .unavailable(.awaitingPrices) }
        guard history.timezone == window.timezone else { return .unavailable(.otherMarket) }
        let result = reaction(day: window.baseDay, session: .afterClose, history: history, now: now)
        if case let .value(base, _, end, _) = result, base != window.baseDay || end != window.endDay { return .unavailable(.missingPrices) }
        return result
    }

    /// Whether a member's own report falls inside the window.
    enum Timing: Hashable, Sendable {
        /// A result with an actual EPS or revenue belongs between the two closes.
        case reported
        /// An unconfirmed schedule or a result with ambiguous boundary timing.
        case undetermined
        /// No report found for this window (which is not proof that there was none).
        case other
    }

    static func timing(symbol: String, events: [EarningsEvent], _ window: Window) -> Timing {
        var undetermined = false
        for e in events where e.symbol == symbol {
            // A separate call date is evidence of possible activity only. Its source day
            // may differ from the date on the exchange that defines the peer window.
            if e.reportedTime == nil, let call = e.scheduledCall?.instant,
               let zone = TimeZone(identifier: window.timezone) {
                let day = EarningsDay.string(call, in: zone)
                if (!e.hasReleaseDay || day != e.day) && (window.baseDay...window.endDay).contains(day) {
                    undetermined = true
                }
            }
            guard !e.callOnly, e.hasReleaseDay || e.reportedTime != nil,
                  e.day >= window.baseDay, e.day <= window.endDay else { continue }
            if e.day == window.baseDay && (e.session == .beforeOpen || e.session == .duringMarket) { continue }
            if e.day == window.endDay && e.session == .afterClose { continue }
            let ambiguous = e.session == .unknown && (e.day == window.baseDay || e.day == window.endDay)
            if e.isReported && !ambiguous { return .reported }
            undetermined = true
        }
        return undetermined ? .undetermined : .other
    }

    struct Member: Identifiable, Hashable, Sendable {
        var symbol: String
        var move: Move
        /// Window return minus the benchmark's, in percentage points. Nil when either side is missing.
        var excess: Double?
        var timing: Timing
        var id: String { symbol }
    }

    /// Each denominator is explicit: members, members with a valid move, members comparable with the benchmark.
    struct Stats: Hashable, Sendable {
        var total: Int
        var valid: Int
        /// Members with a move above zero. Flat is not up.
        var up: Int
        var median: Double?
        var excessValid: Int
        var excessMedian: Double?

        init(_ members: [Member]) {
            let changes = members.compactMap(\.move.change)
            let excess = members.compactMap(\.excess)
            total = members.count
            valid = changes.count
            up = changes.filter { $0 > 0 }.count
            median = Self.median(changes)
            excessValid = excess.count
            excessMedian = Self.median(excess)
        }

        /// Fewer than three valid moves: numbers are shown, no sector-wide reading.
        var smallSample: Bool { valid < 3 }
        /// Valid moves cover less than 80% of the members: the median is not offered as a summary.
        var incomplete: Bool { Double(valid) < 0.8 * Double(total) }
        var summary: Double? { incomplete ? nil : median }

        static func median(_ values: [Double]) -> Double? {
            let s = values.sorted()
            guard !s.isEmpty else { return nil }
            return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
        }
    }

    enum Relation: Hashable, Sendable {
        /// A group that contains the reporting symbol (the reporter is counted).
        case own
        /// A group the user linked to the reporter; computed from its real members only.
        case related
    }

    struct GroupRow: Identifiable, Hashable, Sendable {
        var id: String
        var name: String
        var relation: Relation
        /// Members on the window's exchange calendar, sorted by symbol.
        var members: [Member]
        var all: Stats
        /// Subset of the full row: members known to report inside the window. Not additive with it.
        var reported: Stats
        var undetermined: [String]
        /// Members whose history trades on another exchange calendar: left out of the statistics.
        var excluded: [String]
    }

    enum BenchmarkIssue: Hashable, Sendable {
        case missing, wrongListing, futureReceipt
        /// A `^` benchmark whose stored series is not confirmed as an index.
        case notIndex

        func label(chinese: Bool) -> String {
            switch self {
            case .missing: chinese ? "缺少基准行情" : "Missing benchmark prices"
            case .wrongListing: chinese ? "基准行情代码不匹配" : "Benchmark listing mismatch"
            case .futureReceipt: chinese ? "基准行情获取时间晚于当前时间" : "Benchmark data timestamp is in the future"
            case .notIndex: chinese ? "基准行情未确认为指数" : "Benchmark series is not a confirmed index"
            }
        }
    }

    struct Observation: Hashable, Sendable {
        var window: Window
        /// Selected reference symbols plus confirmed reporters in the window.
        var anchors: [String]
        var benchmarkSymbol: String?
        var benchmarkIssue: BenchmarkIssue?
        var benchmark: Move?
        var groups: [GroupRow]
    }

    enum ObservationOutcome: Hashable, Sendable {
        case observation(Observation)
        case unavailable(Reason)
    }

    struct PeerWindow: Identifiable {
        let event: EarningsEvent
        let window: Window?
        var symbols: Set<String>
        var id: String { event.id }

        func label(chinese: Bool) -> String {
            guard let window else { return event.day + " · " + event.symbol + (chinese ? " · 不可比" : " · Unavailable") }
            return window.baseDay + " → " + window.endDay + " · " + window.timezone
        }
    }

    static func peerWindows(_ reports: [EarningsEvent], quotes: [String: QuoteHistory], book: EarningsImpactBook,
                            now: Date) -> [PeerWindow] {
        var grouped: [Window: PeerWindow] = [:]
        var missing: [PeerWindow] = []
        for event in reports {
            switch window(event, quotes: quotes, benchmark: book.benchmark, now: now) {
            case .window(let span):
                grouped[span, default: PeerWindow(event: event, window: span, symbols: [])].symbols.insert(event.symbol)
            case .unavailable:
                missing.append(PeerWindow(event: event, window: nil, symbols: [event.symbol]))
            }
        }
        return grouped.values.sorted {
            let lhs = $0.window?.endDay ?? "", rhs = $1.window?.endDay ?? ""
            return lhs == rhs ? $0.id < $1.id : lhs > rhs
        } + missing
    }

    static func observation(for event: EarningsEvent, events: [EarningsEvent], quotes: [String: QuoteHistory],
                            book: EarningsImpactBook, now: Date, reporters: Set<String> = []) -> ObservationOutcome {
        func historyFor(_ symbol: String) -> QuoteHistory? {
            verifiedHistory(quotes[symbol], for: symbol, now: now)
        }
        let benchmarkIssue = book.benchmark.flatMap { symbol -> BenchmarkIssue? in
            guard let history = quotes[symbol] else { return .missing }
            guard history.symbol == symbol else { return .wrongListing }
            if symbol.hasPrefix("^"), !QuoteHistory.indexType(history.instrumentType) { return .notIndex }
            return history.fetchedAt > now ? .futureReceipt : nil
        }
        let benchmark = benchmarkIssue == nil ? book.benchmark : nil
        let window: Window
        switch self.window(event, quotes: quotes, benchmark: benchmark, now: now) {
        case let .window(w): window = w
        case let .unavailable(reason): return .unavailable(reason)
        }
        let benchMove = benchmark.map { move(benchmarkHistory(quotes, $0, now: now), window, now: now) }
        let reference = windowReference(event, quotes: quotes, benchmark: benchmark, now: now)
        func matchesWindow(_ symbol: String) -> Bool {
            guard let series = historyFor(symbol) else { return true }
            return series.timezone == window.timezone
        }
        let grouped = Dictionary(grouping: events.compactMap { entry -> EarningsEvent? in
            if entry.staleDate && entry.reportedTime == nil && entry.scheduledCall == nil { return nil }
            // Project every instant onto the same exchange clock that defined this window.
            // Foreign listings stay in the excluded list, including for date-only entries.
            guard matchesWindow(entry.symbol) else { return nil }
            guard entry.reportedTime != nil, let reference else { return entry }
            let actual = publication(entry, history: reference)
            if let at = actual.at, at > now { return nil }
            var projected = entry
            projected.day = actual.day
            projected.session = actual.session
            return projected
        }, by: \.symbol)
        let market = reference.flatMap { MarketCalendar($0) }
        func sessionClose(_ day: String) -> Date? {
            if let market { return market.close(onMarketDay: day) }
            guard let reference, let listed = ListedSessions(reference) else { return nil }
            return listed.close(day)
        }
        let start = sessionClose(window.baseDay)
        let end = sessionClose(window.endDay)
        func classification(_ symbol: String) -> Timing {
            let entries = grouped[symbol] ?? []
            // A nearby actual release resolves competing schedule and call-only rows.
            if let start, let end {
                let margin: TimeInterval = 3 * 86400
                let releases = entries.compactMap { $0.isReported ? $0.reportedTime?.instant : nil }
                if releases.contains(where: { start <= $0 && $0 < end }) { return .reported }
                if releases.contains(where: { start - margin < $0 && $0 < end + margin }) { return .other }
            }
            return timing(symbol: symbol, events: entries, window)
        }
        var anchors = Set(grouped.keys.filter { classification($0) == .reported })
        let selected = reporters.filter(matchesWindow).union([event.symbol])
        anchors.formUnion(selected)

        var picked: [(EarningsImpactGroup, Relation)] = book.groups.filter { !selected.isDisjoint(with: $0.symbols) }.map { ($0, .own) }
        for id in selected.sorted().flatMap({ book.related[$0] ?? [] }) {
            if let group = book.groups.first(where: { $0.id == id }), !picked.contains(where: { $0.0.id == id }) { picked.append((group, .related)) }
        }
        let rows = picked.map { group, relation -> GroupRow in
            var members: [Member] = []
            var excluded: [String] = []
            for symbol in group.symbols.sorted() {
                let m = move(historyFor(symbol), window, now: now)
                if m.reason == .otherMarket { excluded.append(symbol); continue }
                let excess = m.change.flatMap { c in benchMove?.change.map { (c - $0) * 100 } }
                members.append(Member(symbol: symbol, move: m, excess: excess, timing: classification(symbol)))
            }
            return GroupRow(id: group.id, name: group.name, relation: relation, members: members, all: Stats(members),
                            reported: Stats(members.filter { $0.timing == .reported }),
                            undetermined: members.filter { $0.timing == .undetermined }.map(\.symbol), excluded: excluded)
        }
        return .observation(Observation(window: window, anchors: anchors.sorted(), benchmarkSymbol: benchmark, benchmarkIssue: benchmarkIssue, benchmark: benchMove,
                                        groups: rows.filter { !$0.members.isEmpty || !$0.excluded.isEmpty }))
    }

    // MARK: After-hours observation

    enum AfterHoursStage: Hashable, Sendable {
        /// The extended session is running and the quote is recent.
        case running
        /// Running, but the quote is more than 30 minutes old: the number is not headlined.
        case lagging
        /// The session ended and the last quote came from its final 15 minutes.
        case complete
        /// The session ended and the last quote is more than 15 minutes short of the extended close.
        case tailMissing

        func note(chinese: Bool) -> String? {
            switch self {
            case .running: chinese ? "盘后进行中" : "After-hours in progress"
            case .lagging: chinese ? "盘后报价滞后" : "After-hours quote is lagging"
            case .complete: nil
            case .tailMissing: chinese ? "盘后末段缺数据" : "Late after-hours data missing"
            }
        }
    }

    enum AfterHoursBase: Hashable, Sendable {
        /// The settled daily close of the report day.
        case officialClose
        /// The reference price carried by the intraday quote, used while no settled daily close is stored.
        case quoteBase
    }

    struct AfterHoursSnapshot: Hashable, Sendable {
        var baseDay: String
        var base: Double
        var baseKind: AfterHoursBase
        var price: Double
        var at: Date
        var currency: String
        var stage: AfterHoursStage
        var change: Double { price / base - 1 }
    }

    enum AfterHoursOutcome: Hashable, Sendable {
        case value(AfterHoursSnapshot)
        case unavailable(Reason)

        var change: Double? {
            if case let .value(s) = self { return s.change }
            return nil
        }
    }

    static let afterHoursLag: TimeInterval = 1800
    static let afterHoursTail: TimeInterval = 900

    /// After-hours price against the report day's regular close, for an after-close report on a
    /// New York weekday. It includes any drift between the bell and the release; it is not the
    /// effect of the report and not a tick-by-tick price.
    static func afterHours(_ event: EarningsEvent, history: QuoteHistory?, quote: IntradayQuote?, now: Date) -> AfterHoursOutcome {
        guard let history else { return .unavailable(.awaitingPrices) }
        guard history.timezone == newYork, let zone = TimeZone(identifier: newYork) else { return .unavailable(.afterHoursMarket) }
        let result = publication(event, history: history)
        if let at = result.at, at > now { return .unavailable(.notReportedYet) }
        switch result.session {
        case .unknown: return .unavailable(.timingUnknown)
        case .beforeOpen: return .unavailable(.afterHoursBeforeOpen)
        case .duringMarket: return .unavailable(.duringMarket)
        case .afterClose: break
        }
        let cal = calendar(zone)
        guard let utc = EarningsDay.date(result.day),
              let reportDay = cal.date(from: EarningsDay.calendar.dateComponents([.year, .month, .day], from: utc)) else {
            return .unavailable(.awaitingPrices)
        }
        guard history.supportsExtended, let hours = MarketCalendar(history)?.hours(on: reportDay),
              let end = hours.extendedClose else { return .unavailable(.afterHoursClosedDay) }
        let start = hours.close
        if let at = result.at, at >= end { return .unavailable(.publishedAfterSession) }
        if now < start { return .unavailable(.notReportedYet) }
        guard let quote, quote.symbol == event.symbol, history.symbol == event.symbol, quote.phase == .afterHours, quote.price.isFinite, quote.price > 0,
              quote.timestamp >= (result.at ?? start), quote.timestamp >= start, quote.timestamp < end, quote.timestamp <= now else {
            return .unavailable(now < end ? .awaitingPrices : .afterHoursGone)
        }
        // The daily bar must have been fetched at least 15 minutes after the bell to be the official close.
        let settled = history.fetchedAt >= start.addingTimeInterval(TimeInterval(settleMinutes * 60))
        let official = settled ? bars(history).first(where: { $0.day == result.day })?.close : nil
        let quoteBase = quote.base.isFinite && quote.base > 0 ? quote.base : nil
        if quote.currency != history.currency { return .unavailable(.basisMismatch) }
        // A quote reference more than 25% away from the daily close points at a split or unit mismatch.
        if let official, let quoteBase, abs(quoteBase / official - 1) > 0.25 { return .unavailable(.basisMismatch) }
        guard let base = official ?? quoteBase else { return .unavailable(.awaitingPrices) }
        let stage: AfterHoursStage = now < end
            ? (now.timeIntervalSince(quote.timestamp) > afterHoursLag ? .lagging : .running)
            : (end.timeIntervalSince(quote.timestamp) > afterHoursTail ? .tailMissing : .complete)
        return .value(AfterHoursSnapshot(baseDay: result.day, base: base, baseKind: official != nil ? .officialClose : .quoteBase,
                                         price: quote.price, at: quote.timestamp, currency: quote.currency, stage: stage))
    }

    // MARK: Headline

    enum HeadlineKind: Hashable, Sendable { case firstDay, afterHours, lagging, reason }

    struct Headline: Hashable, Sendable {
        var kind: HeadlineKind
        var change: Double?
        var reason: Reason?

        func text(chinese: Bool) -> String {
            switch kind {
            case .firstDay: (chinese ? "首日 " : "First day ") + EarningsImpact.percent(change)
            case .afterHours: (chinese ? "盘后 " : "After-hours ") + EarningsImpact.percent(change)
            case .lagging: chinese ? "盘后报价滞后" : "After-hours quote lagging"
            case .reason: reason?.label(chinese: chinese) ?? "—"
            }
        }
    }

    /// One price per row: the first-day reaction when it exists, otherwise the after-hours
    /// observation (a lagging quote is named without a number), otherwise the reason the
    /// first-day reaction is withheld. The percentage always names its stage.
    static func headline(_ reaction: Move, _ afterHours: AfterHoursOutcome) -> Headline {
        if let change = reaction.change { return Headline(kind: .firstDay, change: change, reason: nil) }
        if case let .value(snapshot) = afterHours {
            return snapshot.stage == .lagging ? Headline(kind: .lagging, change: nil, reason: nil)
                                              : Headline(kind: .afterHours, change: snapshot.change, reason: nil)
        }
        return Headline(kind: .reason, change: nil, reason: reaction.reason)
    }

    /// Signed percent from a ratio, one decimal. "—" when missing.
    static func percent(_ ratio: Double?) -> String {
        guard let ratio, ratio.isFinite else { return "—" }
        return String(format: "%+.1f%%", ratio * 100)
    }

    /// Signed percentage points, one decimal.
    static func points(_ value: Double?, chinese: Bool) -> String {
        guard let value, value.isFinite else { return "—" }
        return String(format: "%+.1f", value) + (chinese ? " 个百分点" : " pp")
    }

    /// "10/15 close → 10/16 close" in the window's exchange calendar.
    static func windowLabel(_ baseDay: String, _ endDay: String, chinese: Bool) -> String {
        func md(_ day: String) -> String {
            let p = day.split(separator: "-").compactMap { Int($0) }
            return p.count == 3 ? "\(p[1])/\(p[2])" : day
        }
        return chinese ? "\(md(baseDay)) 收盘 → \(md(endDay)) 收盘" : "\(md(baseDay)) close → \(md(endDay)) close"
    }

    /// Values keyed by the calendar's symbol form, so watchlist spelling does not matter.
    static func keyed<T>(_ values: [String: T]) -> [String: T] {
        var out: [String: T] = [:]
        for key in values.keys.sorted() {
            if let clean = EarningsCodec.cleanSymbol(key), out[clean] == nil { out[clean] = values[key] }
        }
        return out
    }
}
