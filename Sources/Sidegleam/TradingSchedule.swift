import Foundation

enum TradingPhase: String, Sendable {
    case regular, preMarket, afterHours, overnight, lunch, closed, unknown

    func label(chinese: Bool) -> String {
        switch self {
        case .regular: chinese ? "交易中" : "Market open"
        case .preMarket: chinese ? "盘前" : "Pre-market"
        case .afterHours: chinese ? "盘后" : "After-hours"
        case .overnight: chinese ? "夜盘" : "Overnight"
        case .lunch: chinese ? "午休" : "Lunch break"
        case .closed: chinese ? "休市" : "Market closed"
        case .unknown: chinese ? "交易时段未知" : "Session unavailable"
        }
    }
}

struct TradingSchedule: Sendable {
    /// Result of the exact prior-session lookup used by intraday reference closes.
    enum PreviousTradingDay: Equatable, Sendable {
        /// The latest regular session before the local day, from a verified closure calendar.
        case day(String)
        /// The calendar is verified, but no session was found within the search window.
        case unavailable
        /// No verified closure calendar covers every searched day. Callers keep their own fallback.
        case uncovered
    }

    let phase: TradingPhase
    /// The current segment uses a half-open range. Closed and unknown phases have no interval.
    let interval: DateInterval?
    /// Chart history only. Live quotes must always belong to interval.
    var morning: DateInterval? = nil

    static func current(_ history: QuoteHistory, at now: Date) -> TradingSchedule {
        Exchange(history)?.current(at: now, extended: true) ?? TradingSchedule(phase: .unknown, interval: nil)
    }

    static func regularClose(_ history: QuoteHistory, on day: Date) -> Date? {
        Exchange(history)?.regularClose(on: day)
    }

    /// True when the symbol follows a scheduled exchange. False for pairs, futures, 24-hour products and unknown zones.
    static func hasExchangeSessions(_ history: QuoteHistory) -> Bool {
        Exchange(history) != nil
    }

    /// Shanghai-specific gate for the remaining SSE-only Markets index labels. Alerts, daily bars and earnings windows
    /// read the shared `SessionTable` (SSE, JPX, HKEX and TWSE) instead, so Tokyo, Hong Kong and Taipei never enable this flag.
    /// Days outside `ShanghaiClosures.coveredYears` still fall back to weekdays in `regularClose(_:onMarketDay:)`,
    /// so callers must not treat an uncovered weekday without a bar as a holiday.
    static func hasClosureCalendar(_ history: QuoteHistory) -> Bool {
        Exchange(history)?.hasClosureCalendar ?? false
    }

    /// Regular close of a `yyyy-MM-dd` exchange-local day. Nil for closed days and markets without a fixed close.
    static func regularClose(_ history: QuoteHistory, onMarketDay day: String) -> Date? {
        Exchange(history)?.regularClose(onMarketDay: day)
    }

    /// Regular open of a `yyyy-MM-dd` exchange-local day (the morning open where a lunch break exists).
    /// Nil for closed days and markets without a fixed session.
    static func regularOpen(_ history: QuoteHistory, onMarketDay day: String) -> Date? {
        Exchange(history)?.regularOpen(onMarketDay: day)
    }

    /// Earliest fetch time at which a daily bar of the `yyyy-MM-dd` exchange-local day counts as that day's confirmed
    /// close for intraday reference closes. Kept apart from continuous trading: `regularClose` still ends at 12:00 or
    /// 16:00. Hong Kong 2026–2027 (`HongKongClosures`) waits for the latest possible end of the HKEX closing auction,
    /// which ends at a random time between 8 and 10 minutes after continuous trading, plus the usual 60 seconds: 16:11,
    /// or 12:11 on a half day. The only earlier day with this rule is the fixed 2025-12-31 half day (12:11), the prior
    /// close of 2026-01-02; the rest of 2025 is unchanged. Every other market and year uses the regular close + 60 s.
    /// Nil when the day has no regular session.
    static func closeConfirmation(_ history: QuoteHistory, onMarketDay day: String) -> Date? {
        Exchange(history)?.closeConfirmation(onMarketDay: day)
    }

    /// True for scheduled `Asia/Hong_Kong` symbols in a year whose HKEX holidays and half days shape sessions
    /// (2026–2027), the same years as Hong Kong's `coversSessionCalendar` and its `SessionTable`. It never opens
    /// `hasClosureCalendar`, so the SSE-only Markets index labels stay off.
    static func coversHongKongSessions(_ history: QuoteHistory, year: Int) -> Bool {
        Exchange(history)?.coversHongKongSessions(year: year) ?? false
    }

    /// Exact previous regular session for Asian schedules with a verified closure calendar: Shanghai (SSE) 2026,
    /// Tokyo (JPX) 2026–2027, Hong Kong (HKEX) 2026–2027, where a half day counts as a session, Taipei (TWSE) 2026–2027
    /// and Seoul (KRX) 2026. Searches back at most 14 days. Crossing from a covered year into an unlisted prior year
    /// returns the fixed year-end entry (`ShanghaiClosures.yearEndSessions`: 2025-12-31 for 2026-01-05;
    /// `TokyoClosures.yearEndSessions`: 2025-12-30 for 2026-01-05; `HongKongClosures.yearEndSessions`: the 2025-12-31
    /// half day for 2026-01-02; `TaipeiClosures.yearEndSessions`: 2025-12-31 for 2026-01-02;
    /// `SeoulClosures.yearEndSessions`: 2025-12-30 for 2026-01-02, so a 2025-12-31 placeholder never counts), never an
    /// inferred weekday; without that entry it is `.uncovered`. Tokyo 2027-01-04 resolves to 2026-12-30, Hong Kong 2027-01-04 to the 2026-12-31 half day and Taipei
    /// 2027-01-04 to 2026-12-31 inside the covered years; Seoul 2027 is uncovered. Other markets and uncovered years return
    /// `.uncovered`. This does not set `hasClosureCalendar`, so Tokyo, Hong Kong, Taipei and Seoul stay off the SSE-only labels.
    static func previousTradingDay(_ history: QuoteHistory, before now: Date) -> PreviousTradingDay {
        Exchange(history)?.previousTradingDay(before: now) ?? .uncovered
    }

    /// True when the exchange-local `year` is covered by a verified closure calendar used for exact previous sessions
    /// and cross-day regular replay: Shanghai (SSE) 2026, Tokyo (JPX) 2026–2027, Hong Kong (HKEX) 2026–2027, Taipei
    /// (TWSE) 2026–2027 and Seoul (KRX) 2026. False for every other market and year. Daily rules of non-index equities read
    /// the same years through `SessionTable`; indices only follow the sessions.
    static func coversSessionCalendar(_ history: QuoteHistory, year: Int) -> Bool {
        Exchange(history)?.coversCalendar(year: year) ?? false
    }

    /// The verified closure-calendar years behind `coversSessionCalendar` (SSE, JPX, HKEX, TWSE and KRX tables, read from
    /// the schedule itself) with the exchange-local year at `now`, from one schedule lookup. Nil for markets without a
    /// year-bound table: New York and Toronto (`MarketCalendar` rules), pairs, `=X`, `=F` and unknown zones. Display only.
    static func calendarCoverage(_ history: QuoteHistory, at now: Date) -> (years: ClosedRange<Int>, currentYear: Int)? {
        guard let exchange = Exchange(history), let years = exchange.coveredYears else { return nil }
        return (years, exchange.year(at: now))
    }

    /// Finds the next regular-session start, including a same-day reopening after lunch.
    static func nextOpen(_ history: QuoteHistory, after now: Date) -> Date? {
        Exchange(history)?.nextOpen(after: now)
    }

    /// Computes a per-symbol due time from the last successful fetch, even when already overdue.
    static func deadline(_ history: QuoteHistory, fetchedAt: Date, visible: Bool, base: TimeInterval,
                         extended: Bool, at now: Date) -> Date {
        let exchange = Exchange(history)
        let phase = exchange?.current(at: now, extended: extended).phase ?? .unknown
        let cadence = refreshCadence(phase: phase, visible: visible, base: base)
        let due = fetchedAt.addingTimeInterval(cadence)
        guard let boundary = exchange?.firstRefresh(after: fetchedAt, before: due, extended: extended) else {
            return due
        }
        return boundary
    }

    static func refreshCadence(phase: TradingPhase, visible: Bool, base: TimeInterval) -> TimeInterval {
        let minimum: TimeInterval
        switch phase {
        case .regular, .unknown: minimum = visible ? 0 : 300
        case .lunch: minimum = 300
        case .preMarket, .afterHours: minimum = visible ? 60 : 600
        case .overnight: minimum = visible ? 120 : 600
        case .closed: minimum = 1800
        }
        return max(base.isFinite ? base : 0, minimum)
    }

    private struct Segment {
        let phase: TradingPhase
        let interval: DateInterval

        init(_ phase: TradingPhase, _ start: Date, _ end: Date) {
            self.phase = phase
            interval = DateInterval(start: start, end: end)
        }

        func contains(_ date: Date) -> Bool {
            interval.start <= date && date < interval.end
        }
    }

    private struct Exchange {
        private enum Hours {
            case northAmerican(MarketCalendar)
            case weekdays(open: Int, close: Int, lunch: Range<Int>? = nil)
        }

        private static let boundaryGrace: TimeInterval = 30
        private static let closeGrace: TimeInterval = 60
        private static let searchDays = 14

        private let calendar: Calendar
        private let hours: Hours
        private let supportsOvernight: Bool
        private let shanghaiClosures: Bool
        /// Asia/Hong_Kong: HKEX holidays and half days shape sessions, exact previous sessions, cross-day replay and the
        /// HKEX `SessionTable` (`calendarYears` 2026–2027), plus the closing-auction `closeConfirmation`.
        private let hongKong: Bool
        /// Listed weekday closures applied by `segments(on:extended:)`: SSE days for Asia/Shanghai, JPX days for
        /// Asia/Tokyo, HKEX days for Asia/Hong_Kong, TWSE days for Asia/Taipei, empty elsewhere. Only `shanghaiClosures`
        /// sets `hasClosureCalendar`.
        private let closureDays: Set<String>
        /// Listed half days: the morning session only, with no lunch break and no afternoon (HKEX for Asia/Hong_Kong).
        private let halfDays: Set<String>
        /// Listed special trading hours (local minutes, open..<close) that replace the day's regular session: the KRX
        /// 2026 delayed opening 2026-01-02 (10:00–15:30) and college entrance exam day 2026-11-19 (10:00–16:30) for
        /// Asia/Seoul only, empty elsewhere.
        private let specialHours: [String: Range<Int>]
        /// Years whose closure list is verified, for exact previous sessions and cross-day replay (SSE 2026, JPX, HKEX and
        /// TWSE 2026–27, KRX 2026).
        private let calendarYears: ClosedRange<Int>?
        /// Fixed final regular session of the unlisted year before a covered year. Never inferred from weekdays.
        private let yearEndSessions: [Int: String]

        init?(_ history: QuoteHistory) {
            let ticker = history.symbol.split(separator: ":", maxSplits: 1).first ?? ""
            guard !history.isPair, !ticker.hasSuffix("=X"), !ticker.hasSuffix("=F"),
                  let zone = TimeZone(identifier: history.timezone) else { return nil }
            var marketCalendar = Calendar(identifier: .gregorian)
            marketCalendar.timeZone = zone
            // Match the stored, case-sensitive identifier before selecting a market.
            switch history.timezone {
            case "America/New_York", "US/Eastern", "America/Toronto", "Canada/Eastern":
                guard let northAmerican = MarketCalendar(history) else { return nil }
                hours = .northAmerican(northAmerican)
                marketCalendar = northAmerican.calendar
            case "Asia/Shanghai": hours = .weekdays(open: 570, close: 900, lunch: 690..<780)
            case "Asia/Hong_Kong": hours = .weekdays(open: 570, close: 960, lunch: 720..<780)
            case "Asia/Tokyo": hours = .weekdays(open: 540, close: 930, lunch: 690..<750)
            case "Asia/Seoul": hours = .weekdays(open: 540, close: 930)
            case "Asia/Taipei": hours = .weekdays(open: 540, close: 810)
            default: return nil
            }
            calendar = marketCalendar
            supportsOvernight = (history.timezone == "America/New_York" || history.timezone == "US/Eastern")
                && history.supportsExtended
            shanghaiClosures = history.timezone == "Asia/Shanghai"
            hongKong = history.timezone == "Asia/Hong_Kong"
            halfDays = hongKong ? HongKongClosures.halfDays : []
            specialHours = history.timezone == "Asia/Seoul" ? SeoulClosures.specialHours : [:]
            switch history.timezone {
            case "Asia/Shanghai":
                (closureDays, calendarYears, yearEndSessions) = (ShanghaiClosures.days, ShanghaiClosures.coveredYears,
                                                                 ShanghaiClosures.yearEndSessions)
            case "Asia/Tokyo":
                (closureDays, calendarYears, yearEndSessions) = (TokyoClosures.days, TokyoClosures.coveredYears,
                                                                 TokyoClosures.yearEndSessions)
            case "Asia/Hong_Kong":
                // Exact previous sessions, cross-day replay and the HKEX `SessionTable` behind the daily rules.
                (closureDays, calendarYears, yearEndSessions) = (HongKongClosures.days, HongKongClosures.coveredYears,
                                                                 HongKongClosures.yearEndSessions)
            case "Asia/Taipei":
                // Sessions, exact previous sessions, cross-day replay and the TWSE `SessionTable` behind the daily rules
                // (close + 60 s confirmation, 13:31).
                (closureDays, calendarYears, yearEndSessions) = (TaipeiClosures.days, TaipeiClosures.coveredYears,
                                                                 TaipeiClosures.yearEndSessions)
            case "Asia/Seoul":
                // Sessions (including the two special-hour days), exact previous sessions, cross-day replay and the KRX
                // `SessionTable` behind the daily rules (confirmation 60 s after each session's own close: 15:31, 16:31 on 11-19).
                (closureDays, calendarYears, yearEndSessions) = (SeoulClosures.days, SeoulClosures.coveredYears,
                                                                 SeoulClosures.yearEndSessions)
            default:
                (closureDays, calendarYears, yearEndSessions) = ([], nil, [:])
            }
        }

        var hasClosureCalendar: Bool { shanghaiClosures }

        func coversCalendar(year: Int) -> Bool { calendarYears?.contains(year) ?? false }

        var coveredYears: ClosedRange<Int>? { calendarYears }

        func year(at now: Date) -> Int { calendar.component(.year, from: now) }

        func coversHongKongSessions(year: Int) -> Bool { hongKong && HongKongClosures.covers(year: year) }

        func current(at now: Date, extended: Bool) -> TradingSchedule {
            let day = calendar.startOfDay(for: now)
            let segments = segments(on: day, extended: extended)
            if let segment = segments.first(where: { $0.contains(now) }) {
                let morning = (segment.phase == .regular || segment.phase == .lunch) && segments.contains(where: { $0.phase == .lunch })
                    ? segments.first(where: { $0.phase == .regular && $0.interval.end <= segment.interval.start })?.interval : nil
                return TradingSchedule(phase: segment.phase, interval: segment.interval, morning: morning)
            }
            // The evening portion of an overnight session belongs to the next local trading day.
            if extended, supportsOvernight,
               let tomorrow = calendar.date(byAdding: .day, value: 1, to: day),
               let overnight = self.segments(on: tomorrow, extended: true).first,
               overnight.phase == .overnight, overnight.contains(now) {
                return TradingSchedule(phase: overnight.phase, interval: overnight.interval)
            }
            return TradingSchedule(phase: .closed, interval: nil)
        }

        func nextOpen(after now: Date) -> Date? {
            let today = calendar.startOfDay(for: now)
            for offset in 0...Self.searchDays {
                guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { break }
                if let next = segments(on: day, extended: false).first(where: {
                    $0.phase == .regular && $0.interval.start > now
                }) {
                    return next.interval.start
                }
            }
            return nil
        }

        func firstRefresh(after receipt: Date, before cadence: Date, extended: Bool) -> Date? {
            let receiptDay = calendar.startOfDay(for: receipt)
            let cadenceDay = calendar.startOfDay(for: cadence)
            // An overnight boundary can precede its trading day by one calendar day.
            let finalOffset = extended && supportsOvernight ? 1 : 0
            let finalDay = calendar.date(byAdding: .day, value: finalOffset, to: cadenceDay) ?? cadenceDay
            for offset in 0...Self.searchDays {
                guard let day = calendar.date(byAdding: .day, value: offset, to: receiptDay), day <= finalDay else { break }
                let segments = segments(on: day, extended: extended)
                let regular = segments.filter { $0.phase == .regular }
                guard let open = regular.first?.interval.start, let close = regular.last?.interval.end else { continue }
                var boundaries = [open, close.addingTimeInterval(Self.closeGrace)]
                // Hong Kong 2026–2027: also refetch once the closing auction has certainly ended (16:11, 12:11 half day).
                if coversHongKongSessions(year: calendar.component(.year, from: day)) {
                    boundaries.append(close.addingTimeInterval(HongKongClosures.auctionSettle))
                }
                if let lunch = segments.first(where: { $0.phase == .lunch }) {
                    boundaries.append(lunch.interval.end)
                }
                if let post = segments.first(where: { $0.phase == .afterHours }) {
                    // The ordinary open stays immediate. A fetch inside the grace window can retry after it.
                    boundaries += [open.addingTimeInterval(Self.boundaryGrace),
                                   post.interval.start.addingTimeInterval(Self.boundaryGrace),
                                   post.interval.end.addingTimeInterval(Self.closeGrace)]
                    for segment in segments where segment.phase == .preMarket || segment.phase == .overnight {
                        boundaries.append(segment.interval.start.addingTimeInterval(Self.boundaryGrace))
                    }
                }
                if let boundary = boundaries.filter({ receipt < $0 && $0 < cadence }).min() {
                    return boundary
                }
            }
            return nil
        }

        func regularClose(on day: Date) -> Date? {
            segments(on: calendar.startOfDay(for: day), extended: false).last(where: { $0.phase == .regular })?.interval.end
        }

        func regularClose(onMarketDay text: String) -> Date? {
            guard let day = date(fromMarketDay: text) else { return nil }
            return regularClose(on: day)
        }

        func regularOpen(onMarketDay text: String) -> Date? {
            guard let day = date(fromMarketDay: text) else { return nil }
            return segments(on: calendar.startOfDay(for: day), extended: false).first(where: { $0.phase == .regular })?.interval.start
        }

        func closeConfirmation(onMarketDay text: String) -> Date? {
            guard let day = date(fromMarketDay: text) else { return nil }
            if hongKong {
                if HongKongClosures.yearEndHalfDays.contains(text), case .weekdays(_, _, let lunch?) = hours {
                    return time(lunch.lowerBound, on: day)?.addingTimeInterval(HongKongClosures.auctionSettle)
                }
                if coversHongKongSessions(year: calendar.component(.year, from: day)) {
                    return regularClose(on: day)?.addingTimeInterval(HongKongClosures.auctionSettle)
                }
            }
            return regularClose(on: day)?.addingTimeInterval(Self.closeGrace)
        }

        /// Walks every day of `calendarYears` once with the same segments the live schedule uses. Nil without a
        /// verified closure calendar.
        func sessionTable() -> SessionTable? {
            guard let calendarYears else { return nil }
            var ordered: [String] = []
            var previous: [String: String] = [:]
            var last: String?
            for year in calendarYears {
                if !coversCalendar(year: year - 1) { last = yearEndSessions[year] }
                guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) else { continue }
                for offset in 0..<367 {
                    guard let day = calendar.date(byAdding: .day, value: offset, to: start),
                          calendar.component(.year, from: day) == year else { break }
                    let text = marketDay(day)
                    if let last { previous[text] = last }
                    if segments(on: day, extended: false).contains(where: { $0.phase == .regular }) {
                        ordered.append(text)
                        last = text
                    }
                }
            }
            return SessionTable(years: calendarYears, sessions: Set(ordered), ordered: ordered, previous: previous,
                                yearEnd: yearEndSessions[calendarYears.lowerBound])
        }

        func previousTradingDay(before now: Date) -> PreviousTradingDay {
            let today = calendar.startOfDay(for: now)
            guard coversCalendar(year: calendar.component(.year, from: today)) else { return .uncovered }
            for offset in 1...Self.searchDays {
                guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { break }
                // Crossing into an unlisted year cannot prove which days were open: only the verified final session of
                // the prior year counts (no session of this year precedes it, since the walk found none).
                guard coversCalendar(year: calendar.component(.year, from: day)) else {
                    return yearEndSessions[calendar.component(.year, from: day) + 1].map { .day($0) } ?? .uncovered
                }
                if segments(on: day, extended: false).contains(where: { $0.phase == .regular }) {
                    return .day(marketDay(day))
                }
            }
            return .unavailable
        }

        private func marketDay(_ day: Date) -> String {
            let parts = calendar.dateComponents([.year, .month, .day], from: day)
            return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        }

        private func date(fromMarketDay text: String) -> Date? {
            let parts = text.split(separator: "-", omittingEmptySubsequences: false)
            guard text.utf8.count == 10, parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]),
                  let day = Int(parts[2]), year > 0,
                  let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
                  marketDay(date) == text else { return nil }
            return date
        }

        private func segments(on day: Date, extended: Bool) -> [Segment] {
            switch hours {
            case .northAmerican(let market):
                guard let session = market.hours(on: day) else { return [] }
                let regular = Segment(.regular, session.open, session.close)
                guard extended, supportsOvernight, let pre = session.premarket,
                      let postEnd = time(20 * 60, on: day),
                      let yesterday = calendar.date(byAdding: .day, value: -1, to: day),
                      let overnightStart = time(21 * 60, on: yesterday) else { return [regular] }
                // DeskBoard's after-hours window ends at 20:00 ET on early-close days too.
                return [Segment(.overnight, overnightStart, pre), Segment(.preMarket, pre, session.open),
                        regular, Segment(.afterHours, session.close, postEnd)]
            case .weekdays(let open, let close, let lunch):
                let listed = closureDays.isEmpty && halfDays.isEmpty && specialHours.isEmpty ? nil : marketDay(day)
                // A listed special day (KRX only) replaces the regular hours; Seoul has no lunch break.
                let hours = listed.flatMap { specialHours[$0] } ?? open..<close
                guard (2...6).contains(calendar.component(.weekday, from: day)), !(listed.map(closureDays.contains) ?? false),
                      let start = time(hours.lowerBound, on: day), let end = time(hours.upperBound, on: day) else { return [] }
                guard let lunch, let lunchStart = time(lunch.lowerBound, on: day),
                      let resume = time(lunch.upperBound, on: day) else { return [Segment(.regular, start, end)] }
                // A half day keeps only the morning: continuous trading ends at the usual lunch start, no afternoon.
                if let listed, halfDays.contains(listed) { return [Segment(.regular, start, lunchStart)] }
                return [Segment(.regular, start, lunchStart), Segment(.lunch, lunchStart, resume),
                        Segment(.regular, resume, end)]
            }
        }

        private func time(_ minute: Int, on day: Date) -> Date? {
            calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day)
        }
    }
}

/// Regular sessions of one exchange's verified closure years (SSE and KRX 2026, JPX, HKEX and TWSE 2026–2027), derived once per
/// market from `TradingSchedule`'s own segments (weekdays minus listed closures; an HKEX half day is a session) with its
/// `calendarYears` and `yearEndSessions`. Calendar data only, never quotes. Clock times, including the HKEX
/// closing-auction confirmation (`TradingSchedule.closeConfirmation`), stay in `TradingSchedule`.
struct SessionTable: Sendable {
    /// Covered exchange-local years.
    let years: ClosedRange<Int>
    /// Every regular session day (`yyyy-MM-dd`) of the covered years.
    let sessions: Set<String>
    /// The same sessions, oldest first, so year-to-date lists are slices of this array rather than calendar walks.
    let ordered: [String]
    /// Every calendar day of the covered years mapped to the regular session before it. The first days of the first
    /// covered year map to the fixed year-end entry (SSE and TWSE 2025-12-31, JPX and KRX 2025-12-30, the HKEX 2025-12-31 half day),
    /// never to an inferred weekday.
    let previous: [String: String]
    /// The fixed final session of the year before the first covered year, nil when none is listed.
    let yearEnd: String?

    private static let shanghai = build(symbol: "SSE", currency: "CNY", zone: "Asia/Shanghai")
    private static let tokyo = build(symbol: "JPX", currency: "JPY", zone: "Asia/Tokyo")
    private static let hongKong = build(symbol: "HKEX", currency: "HKD", zone: "Asia/Hong_Kong")
    private static let taipei = build(symbol: "TWSE", currency: "TWD", zone: "Asia/Taipei")
    private static let seoul = build(symbol: "KRX", currency: "KRW", zone: "Asia/Seoul")

    private static func build(symbol: String, currency: String, zone: String) -> SessionTable? {
        TradingSchedule.sessionTable(QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: [],
                                                  fetchedAt: .distantPast))
    }

    /// The table of the listing's exchange: `Asia/Shanghai` (SSE 2026), `Asia/Tokyo` (JPX 2026–2027), `Asia/Hong_Kong`
    /// (HKEX 2026–2027), `Asia/Taipei` (TWSE 2026–2027: 243 and 242 sessions, fixed 2025-12-31 year end) or `Asia/Seoul`
    /// (KRX 2026: 244 sessions, fixed 2025-12-30 year end, so 2025-12-31 is a placeholder; 2027 uncovered) symbols with
    /// scheduled sessions (pairs, `=X` and `=F` excluded, as in `TradingSchedule`). Nil for every other market.
    static func of(_ history: QuoteHistory) -> SessionTable? {
        guard TradingSchedule.hasExchangeSessions(history) else { return nil }
        switch history.timezone {
        case "Asia/Shanghai": return shanghai
        case "Asia/Tokyo": return tokyo
        case "Asia/Hong_Kong": return hongKong
        case "Asia/Taipei": return taipei
        case "Asia/Seoul": return seoul
        default: return nil
        }
    }

    /// True only for a regular session of a covered year. Invalid dates in a covered year are never sessions.
    func isSession(_ day: String) -> Bool { sessions.contains(day) }
    /// The previous regular session of a covered-year day, nil for invalid or uncovered days.
    func previousSession(before day: String) -> String? { previous[day] }
    /// Final session of the year before `day`'s covered year: the fixed entry for the first covered year (SSE and TWSE
    /// 2025-12-31, JPX 2025-12-30, the HKEX 2025-12-31 half day), otherwise the table's own (JPX 2026-12-30, TWSE
    /// 2026-12-31 and the HKEX 2026-12-31 half day for 2027). Nil for uncovered days.
    func yearAnchor(for day: String) -> String? { previousSession(before: String(day.prefix(4)) + "-01-01") }
    /// Regular sessions of `day`'s covered year strictly before `day`, oldest first: `day` itself, weekends, listed
    /// closures and other years are excluded. Nil when the year is uncovered or has no `yearAnchor(for:)`.
    func yearSessions(before day: String) -> [String]? {
        guard covers(day), yearAnchor(for: day) != nil else { return nil }
        let start = String(day.prefix(4)) + "-01-01"
        return Array(ordered.drop(while: { $0 < start }).prefix(while: { $0 < day }))
    }
    /// True when the day string's year is a covered year.
    func covers(_ day: String) -> Bool {
        Int(day.prefix(4)).map(years.contains) ?? false
    }
    /// A row the daily rules hide: in a covered year anything but a listed session (weekend, closure, invalid date);
    /// before it only the days after the fixed year-end session (JPX and KRX 2025-12-31). Older history is kept.
    func isPlaceholder(_ day: String) -> Bool {
        if covers(day) { return !isSession(day) }
        guard let yearEnd else { return false }
        return day > yearEnd && day < String(format: "%04d-01-01", years.lowerBound)
    }
}

extension TradingSchedule {
    fileprivate static func sessionTable(_ history: QuoteHistory) -> SessionTable? {
        Exchange(history)?.sessionTable()
    }
}

/// Shanghai Stock Exchange market closures for `Asia/Shanghai` equity schedules.
///
/// Source: SSE 2026 holiday trading notice,
/// https://www.sse.com.cn/disclosure/dealinstruc/closed/c/c_20251222_10802510.shtml
/// 2026 closures: Jan 1–3, Feb 15–23, Apr 4–6, May 1–5, Jun 19–21, Sep 25–27 and Oct 1–7. Weekends stay closed,
/// including weekend make-up working days. Only 2026 is listed. Other years keep the weekday-only fallback; Tokyo
/// sessions use `TokyoClosures`, Hong Kong sessions `HongKongClosures`, Taipei sessions `TaipeiClosures` and Seoul
/// sessions `SeoulClosures`. Every symbol in the Asia/Shanghai time zone uses this calendar,
/// including intraday reference closes, the shared `SessionTable` behind closing rules and intraday YTD ranges
/// (`AlertEvaluator`) and the earnings first-day reaction and peer windows (`EarningsImpact`).
enum ShanghaiClosures {
    static let source = "https://www.sse.com.cn/disclosure/dealinstruc/closed/c/c_20251222_10802510.shtml"
    static let coveredYears = 2026...2026
    static let days: Set<String> = [
        "2026-01-01", "2026-01-02", "2026-01-03",
        "2026-02-15", "2026-02-16", "2026-02-17", "2026-02-18", "2026-02-19", "2026-02-20", "2026-02-21",
        "2026-02-22", "2026-02-23",
        "2026-04-04", "2026-04-05", "2026-04-06",
        "2026-05-01", "2026-05-02", "2026-05-03", "2026-05-04", "2026-05-05",
        "2026-06-19", "2026-06-20", "2026-06-21",
        "2026-09-25", "2026-09-26", "2026-09-27",
        "2026-10-01", "2026-10-02", "2026-10-03", "2026-10-04", "2026-10-05", "2026-10-06", "2026-10-07",
    ]

    /// Fixed final regular session of the previous year, the intraday YTD anchor. Never inferred from weekdays.
    /// 2025-12-31 (Wednesday) is not a closure in the SSE 2025 holiday trading notice, `priorYearSource`.
    static let priorYearSource = "https://www.sse.com.cn/disclosure/announcement/general/c/c_20241223_10767108.shtml"
    static let yearEndSessions: [Int: String] = [2026: "2025-12-31"]

    static func covers(year: Int) -> Bool { coveredYears.contains(year) }
    static func contains(_ day: String) -> Bool { days.contains(day) }
}

/// Japan Exchange Group cash-equity market holidays for `Asia/Tokyo` sessions.
///
/// Source: JPX market holiday calendar, https://www.jpx.co.jp/english/corporate/about-jpx/calendar/
/// Only weekday closures are listed: 19 in 2026 and 17 in 2027 (Jan 3 and May 3 2026, Jan 2–3 and Mar 21 2027 fall on
/// weekends, which are already closed). Other years keep the weekday-only fallback. The list only shapes the shared
/// session segments: `current`, `nextOpen`, `regularOpen`/`regularClose`, refresh deadlines and minute-bar
/// acceptance, plus the exact `previousTradingDay` used by intraday reference closes and cross-day regular replay
/// (2026–2027; crossing into 2025 uses only `yearEndSessions`), and the shared daily rules of non-index equities
/// (`SessionTable`, `SessionDaily`: daily health, display, adjacent closes, Markets YTD and charts, closing alert rules and
/// intraday YTD ranges). It does not set `hasClosureCalendar`. Earnings use the JPX table for first-day reactions and
/// peer windows.
enum TokyoClosures {
    static let source = "https://www.jpx.co.jp/english/corporate/about-jpx/calendar/"
    static let coveredYears = 2026...2027
    static let days: Set<String> = [
        "2026-01-01", "2026-01-02", "2026-01-12", "2026-02-11", "2026-02-23", "2026-03-20", "2026-04-29",
        "2026-05-04", "2026-05-05", "2026-05-06", "2026-07-20", "2026-08-11", "2026-09-21", "2026-09-22",
        "2026-09-23", "2026-10-12", "2026-11-03", "2026-11-23", "2026-12-31",
        "2027-01-01", "2027-01-11", "2027-02-11", "2027-02-23", "2027-03-22", "2027-04-29", "2027-05-03",
        "2027-05-04", "2027-05-05", "2027-07-19", "2027-08-11", "2027-09-20", "2027-09-23", "2027-10-11",
        "2027-11-03", "2027-11-23", "2027-12-31",
    ]

    /// Fixed final regular session of 2025, the anchor when a 2026 lookup crosses into the unlisted year. JPX stated
    /// that the last trading day of 2025 is December 30 (`priorYearSource`). Never inferred from weekdays.
    static let priorYearSource = "https://www.jpx.co.jp/corporate/news/monthly-headline/202512.html"
    static let yearEndSessions: [Int: String] = [2026: "2025-12-30"]

    static func covers(year: Int) -> Bool { coveredYears.contains(year) }
}

/// Hong Kong Exchanges and Clearing (HKEX) securities market holidays and half days for `Asia/Hong_Kong` sessions.
///
/// Sources: HKEX circulars CT/075/25 (2026) and CT/077/26 (2027), `sources`. Weekday closures only: 14 in 2026 and 13 in
/// 2027, leaving 247 and 248 sessions, each with three half days (Lunar New Year's Eve, Christmas Eve and New Year's
/// Eve) that trade 09:30–12:00 only, with no lunch break and no afternoon session. Ordinary days keep continuous trading
/// 09:30–12:00 and 13:00–16:00. Opening and closing auctions and securities that keep trading through the lunch break
/// are not regular trading here. The list shapes the shared session segments: `current`, `nextOpen`,
/// `regularOpen`/`regularClose`, refresh deadlines and minute-bar acceptance, plus `closeConfirmation` for intraday
/// reference closes and confirmed daily closes, and as `calendarYears` (2026–2027) the exact `previousTradingDay`,
/// cross-day regular replay (crossing into 2025 uses only `yearEndSessions`) and the HKEX `SessionTable` behind the
/// shared daily rules of non-index equities (`SessionDaily`). It does not set `hasClosureCalendar`. Other years keep
/// the weekday fallback.
enum HongKongClosures {
    static let sources = [
        "https://www.hkex.com.hk/-/media/HKEX-Market/Services/Circulars-and-Notices/Participant-and-Members-Circulars/SEHK/2025/ce_SEHK_CT_075_2025.pdf",
        "https://www.hkex.com.hk/-/media/HKEX-Market/Services/Circulars-and-Notices/Participant-and-Members-Circulars/SEHK/2026/ce_SEHK_CT_077_2026.pdf",
    ]
    static let coveredYears = 2026...2027
    static let days: Set<String> = [
        "2026-01-01", "2026-02-17", "2026-02-18", "2026-02-19", "2026-04-03", "2026-04-06", "2026-04-07",
        "2026-05-01", "2026-05-25", "2026-06-19", "2026-07-01", "2026-10-01", "2026-10-19", "2026-12-25",
        "2027-01-01", "2027-02-08", "2027-02-09", "2027-03-26", "2027-03-29", "2027-04-05", "2027-05-13",
        "2027-06-09", "2027-07-01", "2027-09-16", "2027-10-01", "2027-10-08", "2027-12-27",
    ]
    static let halfDays: Set<String> = [
        "2026-02-16", "2026-12-24", "2026-12-31",
        "2027-02-05", "2027-12-24", "2027-12-31",
    ]

    /// 2025-12-31 was a half day and the last trading day of 2025 (CT/166/25, `priorYearSource`). It is the fixed prior
    /// session of 2026-01-02 (`yearEndSessions`), confirmed at 12:11; 2025 sessions themselves keep the weekday fallback.
    static let priorYearSource =
        "https://www.hkex.com.hk/-/media/HKEX-Market/Services/Circulars-and-Notices/Participant-and-Members-Circulars/SEHK/2025/ce_SEHK_CT_166_2025.pdf"
    static let yearEndHalfDays: Set<String> = ["2025-12-31"]
    static let yearEndSessions: [Int: String] = [2026: "2025-12-31"]

    /// The closing auction ends at a random time up to 10 minutes after continuous trading; plus the usual 60 seconds.
    static let auctionSettle: TimeInterval = 10 * 60 + 60

    static func covers(year: Int) -> Bool { coveredYears.contains(year) }
}

/// Taiwan Stock Exchange (TWSE) market closures for `Asia/Taipei` sessions (regular trading 09:00–13:30, no lunch break).
///
/// Sources: TWSE holiday schedules for 2026 and 2027, `sources`. Only weekday days without trading are listed: 18 in 2026
/// and 19 in 2027, leaving 243 and 242 sessions. Days the official table marks as the first or last trading day, and
/// weekends, are not closures. The two weekdays before each Lunar New Year closure (2026-02-12–13, 2027-02-02–03) are
/// settlement-only days without trading, so they are closures here: 2026-02-11 reopens on 02-23 and 2027-02-01 on 02-11.
/// 2027-12-31 is a substitute holiday, so 2027-12-30 is the last session of 2027. The list shapes the shared session
/// segments (`current`, `nextOpen`, `regularOpen`/`regularClose`, refresh deadlines and minute-bar acceptance) and, as
/// `calendarYears`, the exact `previousTradingDay` and cross-day regular replay (crossing into 2025 uses only
/// `yearEndSessions`; 2027-01-04 resolves to 2026-12-31 inside the table). Closes confirm at 13:31 (close + 60 s). It
/// also backs the TWSE `SessionTable` behind the shared daily rules of non-index equities (`SessionDaily`); indices
/// only follow the sessions. It does not set `hasClosureCalendar`. Other years keep the weekday fallback.
enum TaipeiClosures {
    static let sources = [
        "https://www.twse.com.tw/holidaySchedule/holidaySchedule?response=json&date=20260101",
        "https://www.twse.com.tw/holidaySchedule/holidaySchedule?response=json&date=20270101",
    ]
    static let coveredYears = 2026...2027
    static let days: Set<String> = [
        "2026-01-01", "2026-02-12", "2026-02-13", "2026-02-16", "2026-02-17", "2026-02-18", "2026-02-19", "2026-02-20",
        "2026-02-27", "2026-04-03", "2026-04-06", "2026-05-01", "2026-06-19", "2026-09-25", "2026-09-28", "2026-10-09",
        "2026-10-26", "2026-12-25",
        "2027-01-01", "2027-02-02", "2027-02-03", "2027-02-04", "2027-02-05", "2027-02-08", "2027-02-09", "2027-02-10",
        "2027-03-01", "2027-04-05", "2027-04-06", "2027-04-30", "2027-06-09", "2027-09-15", "2027-09-28", "2027-10-11",
        "2027-10-25", "2027-12-24", "2027-12-31",
    ]

    /// Fixed final regular session of 2025, the prior session of 2026-01-02 (the official TWSE closing report for
    /// 2025-12-31, `priorYearSource`). Never inferred from weekdays; 2025 sessions themselves keep the weekday fallback.
    static let priorYearSource = "https://www.twse.com.tw/exchangeReport/MI_INDEX?response=json&date=20251231&type=IND"
    static let yearEndSessions: [Int: String] = [2026: "2025-12-31"]

    static func covers(year: Int) -> Bool { coveredYears.contains(year) }
}

/// Korea Exchange (KRX) stock market closures and special trading hours for `Asia/Seoul` sessions (regular trading
/// 09:00–15:30, no lunch break).
///
/// Source: the KRX 2026 market holiday calendar (`source`). Direct requests to that page returned HTTP 403, so the 17
/// weekday closures were read section by section from public search-index copies of the same official page and
/// cross-checked item by item against the independent public table https://www.kospi24.com/guide/krx-holidays-2026. Only 2026
/// is listed: 261 weekdays minus 17 closures leave 244 sessions. Two KRX notices change the hours of a session
/// (`specialSources`, `specialHours`): 2026-01-02 opens at 10:00 and closes at 15:30, and 2026-11-19, the college entrance
/// exam day, trades 10:00–16:30. The list shapes the shared session segments (`current`, `nextOpen`,
/// `regularOpen`/`regularClose`, refresh deadlines and minute-bar acceptance), briefing windows and, as
/// `calendarYears`, the exact `previousTradingDay` and cross-day regular replay. Crossing into 2025 uses only
/// `yearEndSessions`: the KRX notice (`priorYearSource`) makes 2025-12-30 the last session of 2025 and closes 12-31, so a
/// 2025-12-31 placeholder bar never counts. Closes confirm at the regular close + 60 s (15:31, 16:31 on 2026-11-19).
/// It also backs the KRX `SessionTable` behind the shared daily rules of non-index equities (`SessionDaily`); indices
/// only follow the sessions. It does not set `hasClosureCalendar`. 2027 and other years keep the weekday estimate.
enum SeoulClosures {
    static let source = "https://global.krx.co.kr/contents/GLB/05/0501/0501110000/GLB0501110000.jsp"
    /// KRX notices: the 2025 year-end closure and 2026-01-02 delayed opening, and two notices of the 2026-11-19 exam-day hours.
    static let specialSources = [
        "https://kind.krx.co.kr/external/2025/12/18/000057/20251217000864/99303.htm",
        "https://kind.krx.co.kr/external/2026/11/05/000141/20261105000216/99303.htm",
        "https://kind.krx.co.kr/external/2026/11/05/000145/20261104001218/70780.htm",
    ]
    static let coveredYears = 2026...2026
    static let days: Set<String> = [
        "2026-01-01", "2026-02-16", "2026-02-17", "2026-02-18", "2026-03-02", "2026-05-01", "2026-05-05", "2026-05-25",
        "2026-06-03", "2026-07-17", "2026-08-17", "2026-09-24", "2026-09-25", "2026-10-05", "2026-10-09", "2026-12-25",
        "2026-12-31",
    ]
    /// Exchange-local minutes (open..<close) replacing 09:00–15:30 on these sessions only.
    static let specialHours: [String: Range<Int>] = ["2026-01-02": 600..<930, "2026-11-19": 600..<990]

    /// Fixed final regular session of 2025, the prior session of 2026-01-02. Never inferred from weekdays; 2025 sessions
    /// themselves keep the weekday fallback.
    static let priorYearSource = "https://kind.krx.co.kr/external/2025/12/18/000057/20251217000864/99303.htm"
    static let yearEndSessions: [Int: String] = [2026: "2025-12-30"]

    static func covers(year: Int) -> Bool { coveredYears.contains(year) }
}
