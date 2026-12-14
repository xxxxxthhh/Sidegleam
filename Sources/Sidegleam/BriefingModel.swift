import Foundation

/// Session briefings: a pre-open preview and an after-close recap per exchange calendar.
/// The trading day is the exchange-local date of the regular session's opening bell.
enum BriefingKind: String, CaseIterable, Codable, Hashable, Sendable {
    case preMarket, afterHours

    func title(_ chinese: Bool) -> String {
        switch self {
        case .preMarket: chinese ? "盘前预览" : "Pre-open preview"
        case .afterHours: chinese ? "盘后回顾" : "After-close recap"
        }
    }
}

enum BriefingOrigin: String, Codable, Hashable, Sendable {
    case manual, automatic
}

struct BriefingSession: Equatable, Sendable {
    let open: Date
    let close: Date
}

/// One supported exchange calendar with the held symbols that trade on it.
/// Only symbols leave the holdings model. Shares and cost are never read here.
struct BriefingMarket: Identifiable {
    let id: String
    let symbols: [String]
    private let localCalendar: Calendar
    private let northAmerican: MarketCalendar?
    private let scheduleHistory: QuoteHistory?

    init(id: String, symbols: [String], calendar: MarketCalendar) {
        self.id = id
        self.symbols = symbols
        localCalendar = calendar.calendar
        northAmerican = calendar
        scheduleHistory = nil
    }

    private init(id: String, symbols: [String], scheduleHistory: QuoteHistory, timeZone: TimeZone) {
        self.id = id
        self.symbols = symbols
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        localCalendar = calendar
        northAmerican = nil
        self.scheduleHistory = scheduleHistory
    }

    var timeZone: TimeZone { localCalendar.timeZone }

    func name(_ chinese: Bool) -> String { Self.name(id, chinese: chinese) }

    static func name(_ id: String, chinese: Bool) -> String {
        switch id {
        case "US": chinese ? "美国" : "United States"
        case "CA": chinese ? "加拿大" : "Canada"
        case "CN": chinese ? "中国内地" : "Mainland China"
        case "HK": chinese ? "香港" : "Hong Kong"
        case "JP": chinese ? "日本" : "Japan"
        case "KR": chinese ? "韩国" : "South Korea"
        case "TW": chinese ? "台湾" : "Taiwan"
        default: id
        }
    }

    /// Briefing generation and its view opt in to the shared weekday schedules for Asian exchanges.
    static func markets(positions: [Position], quotes: [String: QuoteHistory],
                        includeAsian: Bool = false) -> [BriefingMarket] {
        let lookup = BriefingDigest.lookup(quotes)
        var grouped: [String: [String]] = [:]
        var seen = Set<String>()
        for position in positions {
            let symbol = BriefingDigest.normalized(position.symbol)
            guard !symbol.isEmpty, seen.insert(symbol).inserted,
                  let history = lookup[symbol], let id = marketID(symbol: symbol, history: history) else { continue }
            grouped[id, default: []].append(symbol)
        }
        let ids = ["US", "CA"] + (includeAsian ? ["CN", "HK", "JP", "KR", "TW"] : [])
        return ids.compactMap { id in
            guard let symbols = grouped[id], let first = symbols.first, let history = lookup[first] else { return nil }
            if id == "US" || id == "CA" {
                let zone = id == "CA" ? "America/Toronto" : "America/New_York"
                let exchange = QuoteHistory(symbol: id, currency: "USD", timezone: zone, bars: [], fetchedAt: .distantPast)
                guard let calendar = MarketCalendar(exchange) else { return nil }
                return BriefingMarket(id: id, symbols: symbols, calendar: calendar)
            }
            guard let zone = TimeZone(identifier: history.timezone) else { return nil }
            return BriefingMarket(id: id, symbols: symbols, scheduleHistory: history, timeZone: zone)
        }
    }

    /// Held symbols that cannot be scheduled yet, in holdings order.
    static func unscheduled(positions: [Position], quotes: [String: QuoteHistory],
                            includeAsian: Bool = false) -> [String] {
        let covered = Set(markets(positions: positions, quotes: quotes, includeAsian: includeAsian).flatMap(\.symbols))
        var seen = Set<String>()
        return positions.map { BriefingDigest.normalized($0.symbol) }
            .filter { !$0.isEmpty && !covered.contains($0) && seen.insert($0).inserted }
    }

    private static func marketID(symbol: String, history: QuoteHistory) -> String? {
        let ticker = BriefingDigest.ticker(history.symbol)
        switch history.timezone {
        case "America/Toronto", "Canada/Eastern": return "CA"
        case "America/New_York", "US/Eastern": return symbol.hasSuffix(":TSX") ? "CA" : "US"
        default: break
        }
        guard !ticker.hasSuffix("=X"), !ticker.hasSuffix("=F") else { return nil }
        return switch history.timezone {
        case "Asia/Shanghai": "CN"
        case "Asia/Hong_Kong": "HK"
        case "Asia/Tokyo": "JP"
        case "Asia/Seoul": "KR"
        case "Asia/Taipei": "TW"
        default: nil
        }
    }

    func tradingDay(_ date: Date) -> String { EarningsDay.string(date, in: timeZone) }

    /// One briefing day spans the first regular open to the final close, including any lunch break.
    func session(on date: Date) -> BriefingSession? {
        if let northAmerican {
            return northAmerican.hours(on: date).map { BriefingSession(open: $0.open, close: $0.close) }
        }
        let day = localCalendar.startOfDay(for: date)
        guard let scheduleHistory,
              let open = TradingSchedule.nextOpen(scheduleHistory, after: day.addingTimeInterval(-1)),
              localCalendar.isDate(open, inSameDayAs: day),
              let first = TradingSchedule.current(scheduleHistory, at: open).interval else { return nil }
        if let reopen = TradingSchedule.nextOpen(scheduleHistory, after: open),
           localCalendar.isDate(reopen, inSameDayAs: day),
           let final = TradingSchedule.current(scheduleHistory, at: reopen).interval {
            return BriefingSession(open: open, close: final.end)
        }
        return BriefingSession(open: open, close: first.end)
    }

    func previousTradingDay(before date: Date) -> String? {
        sessions(around: date, offsets: -14 ... -1).last.map { tradingDay($0.open) }
    }

    func sessions(around now: Date, offsets: ClosedRange<Int>) -> [BriefingSession] {
        let today = localCalendar.startOfDay(for: now)
        return offsets.compactMap { offset in
            localCalendar.date(byAdding: .day, value: offset, to: today).flatMap(session(on:))
        }
    }
}

/// One market, one regular session and one phase. Automatic runs happen inside window.
struct BriefingSlot {
    let market: BriefingMarket
    let session: BriefingSession
    let kind: BriefingKind

    var id: BriefingEntry.ID {
        .init(market: market.id, tradingDay: market.tradingDay(session.open), kind: kind)
    }

    /// Preview: the hour before the open. Recap: ten minutes to four hours after the close.
    var window: Range<Date> {
        switch kind {
        case .preMarket: session.open.addingTimeInterval(-3600)..<session.open
        case .afterHours: session.close.addingTimeInterval(600)..<session.close.addingTimeInterval(4 * 3600)
        }
    }

    /// Both phases of every session near now, ordered by window start, then market.
    static func slots(markets: [BriefingMarket], around now: Date, offsets: ClosedRange<Int>) -> [BriefingSlot] {
        var slots: [BriefingSlot] = []
        for market in markets {
            for session in market.sessions(around: now, offsets: offsets) {
                for kind in BriefingKind.allCases {
                    slots.append(BriefingSlot(market: market, session: session, kind: kind))
                }
            }
        }
        return slots.sorted(by: precedes)
    }

    private static func precedes(_ lhs: BriefingSlot, _ rhs: BriefingSlot) -> Bool {
        let left = lhs.window.lowerBound
        let right = rhs.window.lowerBound
        if left != right { return left < right }
        return lhs.market.id < rhs.market.id
    }
}

struct BriefingEntry: Identifiable, Codable, Equatable, Sendable {
    struct ID: Codable, Hashable, Sendable {
        let market: String
        let tradingDay: String
        let kind: BriefingKind
    }

    let id: ID
    var timeZone: String
    var generatedAt: Date
    var origin: BriefingOrigin
    /// Language the digest was written in. Stored text is not translated later.
    var chinese: Bool
    var digest: String
    /// The original AI disclosure: headlines and daily closes.
    var lines: [String]
    /// Counts every local generation for this market, trading day and phase.
    var revision = 1
    var highlights: String?
    var highlightsModel: String?
    var highlightsUnavailable = false
    /// Additional facts are eligible only for a manually reviewed request. Missing in older archives.
    var contextLines: [String]?

    var manualModelLines: [String] { lines + (contextLines ?? []) }
    var automaticModelLines: [String] { ["US", "CA"].contains(id.market) ? lines : [] }
}

/// Optional model settings. The API key is never stored here; it lives in the Vault under its own scope.
struct BriefingAISettings: Codable, Hashable, Sendable {
    var enabled = false
    var endpoint = "https://api.openai.com/v1/chat/completions"
    var model = "gpt-4o-mini"
    /// Separate consent: automatic briefings may send their lines without a per-call preview.
    var automatic = false

    func hasSameDestination(as other: BriefingAISettings) -> Bool {
        endpoint.trimmingCharacters(in: .whitespacesAndNewlines) == other.endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            && model.trimmingCharacters(in: .whitespacesAndNewlines) == other.model.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Edits one field of a settings draft. If the edit changes the trimmed endpoint or model, or leaves AI off, automatic
    /// consent is withdrawn at once and is not restored by undoing the edit; leading or trailing whitespace alone keeps it.
    /// Consent given after a destination edit applies to the new destination.
    mutating func edit<Value>(_ keyPath: WritableKeyPath<BriefingAISettings, Value>, _ value: Value) {
        let before = self
        self[keyPath: keyPath] = value
        if !enabled || !hasSameDestination(as: before) { automatic = false }
    }

    static func account(for endpoint: URL) -> String {
        "briefing.ai." + endpoint.absoluteString
    }

    /// HTTPS only, with a host and without credentials, query or fragment.
    static func validatedEndpoint(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: trimmed), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, let url = parts.url else {
            throw BriefingModelError.invalidEndpoint
        }
        return url
    }
}

struct BriefingArchive: Codable, Equatable, Sendable {
    static let currentVersion = 1
    static let historyLimit = 60
    static let automaticKeyLimit = 240

    var version = BriefingArchive.currentVersion
    var automatic = false
    var lastAutomaticAt: Date?
    /// Slots already produced by an automatic run. Kept apart from entries so that a manual
    /// briefing never consumes, and never repeats, the automatic run for the same slot.
    var automaticDone: [BriefingEntry.ID] = []
    var entries: [BriefingEntry] = []
    var ai = BriefingAISettings()
}

/// Local JSON storage. Nothing is opened until the store is first used in the Personal workspace.
struct BriefingPersistence: Sendable {
    let load: @Sendable () throws -> Data?
    let save: @Sendable (Data) throws -> Void

    static let disabled = BriefingPersistence(load: { nil }, save: { _ in })

    static let live: BriefingPersistence = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return .file(base.appendingPathComponent("Sidegleam/Briefings/briefings.json"))
    }()

    static func file(_ url: URL) -> BriefingPersistence {
        BriefingPersistence(load: {
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return try Data(contentsOf: url)
        }, save: { bytes in
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: url, options: [.atomic])
        })
    }
}

enum BriefingStorageError: Equatable, Sendable {
    case unreadable
    case unsupportedVersion(Int)
    case writeFailed

    /// A locked archive is never overwritten. New briefings and settings last for this run only.
    var locksArchive: Bool { self != .writeFailed }

    func message(chinese: Bool) -> String {
        switch self {
        case .unreadable:
            chinese ? "无法读取简报存档，原文件已保留。新简报和设置仅在本次运行中有效。"
                : "The briefing archive could not be read and was left untouched. New briefings and settings last for this run only."
        case .unsupportedVersion(let version):
            chinese ? "简报存档来自更新的版本（\(version)），原文件已保留。新简报和设置仅在本次运行中有效。"
                : "The briefing archive is from a newer version (\(version)) and was left untouched. New briefings and settings last for this run only."
        case .writeFailed:
            chinese ? "无法保存简报存档。" : "The briefing archive could not be saved."
        }
    }
}

/// The offline digest of one slot. Every line carries its source and time; missing data is stated, never guessed.
struct BriefingDigest {
    let news: [String]
    let headlines: [String]
    let quotes: [String]
    let upcomingEarnings: [String]
    let earningsResults: [String]
    let intradaySnapshots: [String]
    /// `intradaySnapshots` as shown in the local text: a valid US overnight line also names its exchange-local dates.
    /// Never part of `lines` or `contextLines`, so model payloads stay unchanged.
    private let intradayText: [String]
    /// Local text only, set when some but not all of this market's symbols have a confirmed close: the confirmed count,
    /// the scope size and the unconfirmed symbols in `market.symbols` order. Never part of `lines` or `contextLines`.
    private let closeCoverage: (confirmed: Int, total: Int, missing: [String])?
    let chinese: Bool

    static let newsLimit = 8
    static let headlineLimit = 5
    static let missingCloseLimit = 8

    /// `watchlist` is every watchlist code, zero shares included (not quote-cache keys). It only settles which listing a
    /// story names when one ticker is listed both bare and with an exchange suffix; empty means this market's symbols.
    init(slot: BriefingSlot, now: Date, news items: [NewsItem], quotes histories: [String: QuoteHistory], chinese: Bool,
         intraday: [String: IntradayQuote] = [:], earnings: [EarningsEvent] = [], watchlist: [String] = []) {
        self.chinese = chinese
        let market = slot.market
        let previous = market.sessions(around: slot.session.open, offsets: -14 ... -1).last
        // A recap covers the session itself. A preview covers everything since the previous close,
        // or since the previous open while that session is still trading.
        let from: Date = switch slot.kind {
        case .afterHours: slot.session.open
        case .preMarket: previous.map { now >= $0.close ? $0.close : $0.open } ?? slot.window.lowerBound
        }
        let through = slot.kind == .afterHours ? min(now, slot.window.upperBound) : now
        let listed = Set((market.symbols + watchlist).map(Self.normalized).filter { !$0.isEmpty })
        let listings = Dictionary(grouping: listed, by: Self.ticker)
        let venues = Self.bareVenues.union(listed.compactMap { symbol in
            symbol.split(separator: ":", maxSplits: 1).dropFirst().first.map(String.init)
        })
        var seen = Set<String>()
        var dated: [(NewsItem, Date)] = []
        for item in items {
            guard let published = item.published, published >= from, published <= through,
                  seen.insert(item.id).inserted else { continue }
            dated.append((item, published))
        }
        dated.sort { (lhs: (NewsItem, Date), rhs: (NewsItem, Date)) -> Bool in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            return lhs.0.id < rhs.0.id
        }
        var matched: [String] = []
        var other: [String] = []
        for (item, published) in dated {
            let title = Self.line(item.title)
            guard !title.isEmpty else { continue }
            let source = Self.line(item.sourceTitle, limit: 60)
            let label = source.isEmpty ? (chinese ? "来源未标注" : "source not stated") : source
            let stamp = Self.stamp(published)
            let text = item.title + "\n" + item.snippet
            let codes = Self.mentioned(market.symbols, in: text, listings: listings, venues: venues)
            if codes.isEmpty {
                other.append(chinese ? "\(title)（\(label) · 发布 \(stamp)）" : "\(title) (\(label) · published \(stamp))")
            } else {
                let joined = codes.joined(separator: chinese ? "、" : ", ")
                matched.append(chinese ? "\(joined) · \(title)（\(label) · 发布 \(stamp)）"
                    : "\(joined) · \(title) (\(label) · published \(stamp))")
            }
        }
        news = Array(matched.prefix(Self.newsLimit))
        headlines = Array(other.prefix(Self.headlineLimit))
        let lookup = Self.lookup(histories)
        let closes = Self.closeResults(slot: slot, previous: previous, lookup: lookup, now: now, chinese: chinese)
        quotes = closes.compactMap { $0.line }
        closeCoverage = Self.coverage(closes)
        let today = market.tradingDay(now)
        let upcomingThrough = EarningsDay.shifted(today, by: 7) ?? today
        let resultsFrom = market.tradingDay(from)
        let resultsThrough = slot.kind == .afterHours ? slot.id.tradingDay : today
        let held = Set(market.symbols)
        let available = EarningsMath.sorted(earnings.filter {
            held.contains($0.symbol) && $0.source != .sample && $0.hasReleaseDay && $0.updatedAt <= now
        })
        upcomingEarnings = available.lazy.filter { !$0.isReported && today <= $0.day && $0.day <= upcomingThrough }
            .prefix(10).map { Self.earningsLine($0, chinese: chinese) }
        earningsResults = available.reversed().lazy.filter { $0.isReported && resultsFrom <= $0.day && $0.day <= resultsThrough }
            .prefix(10).map { Self.earningsLine($0, chinese: chinese) }
        let ticks = Dictionary(intraday.sorted(by: { $0.key < $1.key }).map { (Self.normalized($0.key), $0.value) },
                               uniquingKeysWith: { first, _ in first })
        let snapshots = market.symbols.compactMap { symbol -> (line: String, text: String)? in
            guard let tick = ticks[symbol], let history = lookup[symbol], Self.normalized(tick.symbol) == symbol,
                  let line = Self.intradayLine(symbol, tick, history: history, now: now, chinese: chinese) else { return nil }
            // `intradayLine` already checked `valid(for:at:)`; only an overnight tick resolves dates.
            let night = OvernightDates.resolve(validated: tick, history: history, at: now)
            return (line, night.map { line + " · " + $0.label(chinese: chinese, includeBase: true) } ?? line)
        }
        intradaySnapshots = snapshots.map { $0.line }
        intradayText = snapshots.map { $0.text }
    }

    var isEmpty: Bool { lines.isEmpty && contextLines.isEmpty }

    private static func closeLines(slot: BriefingSlot, previous: BriefingSession?, lookup: [String: QuoteHistory],
                                   now: Date, chinese: Bool) -> [String] {
        closeResults(slot: slot, previous: previous, lookup: lookup, now: now, chinese: chinese).compactMap { $0.line }
    }

    /// One `quoteLine` evaluation per entry of `market.symbols`, in order; `line` is nil when no confirmed close exists.
    private static func closeResults(slot: BriefingSlot, previous: BriefingSession?, lookup: [String: QuoteHistory],
                                     now: Date, chinese: Bool) -> [(symbol: String, line: String?)] {
        slot.market.symbols.map { symbol in
            (symbol, lookup[symbol].flatMap { quoteLine(symbol, $0, slot: slot, previous: previous, now: now, chinese: chinese) })
        }
    }

    /// Partial coverage only, over this market's symbols deduplicated in order. Nil when none or all are confirmed.
    private static func coverage(_ results: [(symbol: String, line: String?)]) -> (confirmed: Int, total: Int, missing: [String])? {
        var seen = Set<String>()
        let scope = results.filter { seen.insert($0.symbol).inserted }
        let missing = scope.filter { $0.line == nil }.map { $0.symbol }
        guard !missing.isEmpty, missing.count < scope.count else { return nil }
        return (scope.count - missing.count, scope.count, missing)
    }

    /// For the schedule only: whether the digest would already hold a confirmed close line (same histories, target days
    /// and `quoteLine` rule), otherwise the earliest close confirmation among held listings with a known target day.
    /// Reads nothing beyond the given in-memory histories.
    static func closeWait(slot: BriefingSlot, now: Date, quotes histories: [String: QuoteHistory])
        -> (ready: Bool, day: String?, confirmedFrom: Date?) {
        let previous = slot.market.sessions(around: slot.session.open, offsets: -14 ... -1).last
        let lookup = lookup(histories)
        guard closeLines(slot: slot, previous: previous, lookup: lookup, now: now, chinese: false).isEmpty else {
            return (true, nil, nil)
        }
        var earliest: (day: String, confirmedFrom: Date)?
        for symbol in slot.market.symbols {
            guard let history = lookup[symbol],
                  let target = closeTarget(history, slot: slot, previous: previous, now: now) else { continue }
            if earliest.map({ target.confirmedFrom < $0.confirmedFrom }) ?? true { earliest = target }
        }
        return (false, earliest?.day, earliest?.confirmedFrom)
    }

    /// The trading day whose close `quoteLine` looks for and the earliest retrieval time that confirms it.
    private static func closeTarget(_ history: QuoteHistory, slot: BriefingSlot, previous: BriefingSession?,
                                    now: Date) -> (day: String, confirmedFrom: Date)? {
        if let scope = SessionDaily(history, at: now) {
            guard let target = sessionTarget(scope: scope, slot: slot, previous: previous),
                  let confirmed = TradingSchedule.closeConfirmation(history, onMarketDay: target) else { return nil }
            return (target, confirmed)
        }
        guard let session = slot.kind == .afterHours ? slot.session : previous else { return nil }
        return (slot.market.tradingDay(session.open), session.close)
    }

    /// The original fact lines remain the only fields eligible for automatic highlights.
    var lines: [String] { news + headlines + quotes }
    var contextLines: [String] { upcomingEarnings + earningsResults + intradaySnapshots }

    var text: String {
        [section(chinese ? "自选相关新闻" : "Watchlist news", news,
                 empty: chinese ? "此时段没有匹配的新闻。" : "No matching stories in this period."),
         section(chinese ? "订阅中的其他标题" : "Other headlines from your feeds", headlines,
                 empty: chinese ? "此时段没有其他标题。" : "No other headlines in this period."),
         section(chinese ? "收盘价（日线）" : "Closing prices (daily bars)", quotes,
                 empty: chinese ? "此时段没有可用的已确认收盘价。" : "No confirmed closing prices are available for this period.",
                 note: closeCoverageText),
         section(chinese ? "即将发布的财报" : "Upcoming earnings", upcomingEarnings,
                 empty: chinese ? "本地日历中未来七天暂无待发布财报。" : "No upcoming reports in the local calendar through the next seven days."),
         section(chinese ? "已收录的财报结果" : "Recorded earnings results", earningsResults,
                 empty: chinese ? "本地日历中此时段暂无含实际值的财报。" : "No results with actual values are recorded for this period."),
         section(chinese ? "盘中行情快照" : "Intraday price snapshots", intradayText,
                 empty: chinese ? "生成时没有可用的已启用盘中报价。" : "No enabled intraday quotes were valid at generation time.")]
            .joined(separator: "\n\n")
    }

    /// `note` is an unbulleted line between the title and a non-empty list.
    private func section(_ title: String, _ lines: [String], empty: String, note: String? = nil) -> String {
        title + "\n" + (lines.isEmpty ? empty : ((note.map { [$0] } ?? []) + lines.map { "• " + $0 }).joined(separator: "\n"))
    }

    /// For example "本市场自选已确认 1/3 · 未确认 BBB、CCC" or "Confirmed for 1 of 3 symbols in this market · not confirmed: BBB, CCC".
    private var closeCoverageText: String? {
        guard let coverage = closeCoverage else { return nil }
        let shown = coverage.missing.prefix(Self.missingCloseLimit).map { Self.line($0, limit: 24) }
        let rest = coverage.missing.count - shown.count
        if chinese {
            let names = shown.joined(separator: "、") + (rest > 0 ? " 及其余 \(rest) 个" : "")
            return "本市场自选已确认 \(coverage.confirmed)/\(coverage.total) · 未确认 \(names)"
        }
        let names = shown.joined(separator: ", ") + (rest > 0 ? " and \(rest) more" : "")
        return "Confirmed for \(coverage.confirmed) of \(coverage.total) symbols in this market · not confirmed: \(names)"
    }

    static func normalized(_ symbol: String) -> String {
        symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    static func lookup(_ quotes: [String: QuoteHistory]) -> [String: QuoteHistory] {
        var result: [String: QuoteHistory] = [:]
        for key in quotes.keys.sorted() {
            let symbol = normalized(key)
            guard let history = quotes[key], normalized(history.symbol) == symbol, result[symbol] == nil else { continue }
            result[symbol] = history
        }
        return result
    }

    /// The ticker without its exchange suffix, as it appears in headlines.
    static func ticker(_ symbol: String) -> String {
        String(symbol.split(separator: ":").first ?? "")
    }

    /// Whole-token, case-sensitive match. Tickers shorter than three characters must follow "$", ":" or "(".
    /// A token continued by "." or ":" and a letter or digit is a longer code: "BRK.B" does not name "BRK" and
    /// "ABC:TSX" does not name "ABC". Sentence punctuation such as "ABC." or "ABC: shares rise" still does.
    static func mentions(_ ticker: String, in text: String) -> Bool {
        let target = Array(ticker)
        let chars = Array(text)
        guard !target.isEmpty, chars.count >= target.count else { return false }
        func isWord(_ character: Character) -> Bool { character.isLetter || character.isNumber }
        for start in 0...(chars.count - target.count) {
            let end = start + target.count
            guard chars[start..<end].elementsEqual(target),
                  start == 0 || !isWord(chars[start - 1]),
                  end == chars.count || !isWord(chars[end]),
                  !(end + 1 < chars.count && ".:".contains(chars[end]) && isWord(chars[end + 1])),
                  !(start >= 2 && chars[start - 1] == "." && isWord(chars[start - 2])) else { continue }
            if target.count >= 3 { return true }
            if let marker = chars[..<start].last(where: { $0 != " " }), "$:(".contains(marker) { return true }
        }
        return false
    }

    /// US venue prefixes that name the bare listing, as in "(NYSE: ABC)" or "(NASDAQ:ABC)".
    private static let bareVenues: Set<String> = ["NYSE", "NASDAQ", "NYSEARCA", "NYSEAMERICAN", "AMEX", "CBOE", "BATS"]

    /// An untagged exchange-qualified code with no space after the colon, such as "ABC:TSX" or "TSX:ABC".
    private static let qualifiedCode = try! NSRegularExpression(pattern:
        #"(?<![A-Za-z0-9_.$:-])([A-Z0-9][A-Z0-9.-]{0,23}):([A-Z0-9][A-Z0-9_.-]{0,23})(?![A-Za-z0-9_:-]|\.[A-Za-z0-9])"#)

    /// Held `symbols` named in `text`, in `symbols` order. `listed` is the whole watchlist (zero shares included).
    /// - An exchange-qualified code names only that exact listing, never its bare ticker or venue: "ABC:TSX", "$ABC:TSX",
    ///   "[ABC:TSX]", "(TSX: ABC)" and "（TSX：ABC）" (tags as in `NewsAlerts.symbols(in:)`). A US venue prefix such as
    ///   "(NYSE: ABC)" names the bare listing.
    /// - A tagged bare code ("$ABC", "[ABC]") names the bare listing when listed, otherwise the only listed "ABC:…".
    /// - An untagged "ABC" follows `mentions`, and names nothing while both "ABC" and "ABC:…" (or two suffixed listings)
    ///   are listed; such a story stays among the other headlines.
    private static func mentioned(_ symbols: [String], in text: String, listings: [String: [String]], venues: Set<String>) -> [String] {
        let masked = NSMutableString(string: text)
        func blank(_ range: NSRange) {
            masked.replaceCharacters(in: range, with: String(repeating: " ", count: range.length))
        }
        var codes: [String] = []
        for tag in NewsAlerts.tags(in: text) {
            codes.append(tag.code)
            blank(tag.range)
        }
        let untagged = masked as String
        for match in qualifiedCode.matches(in: untagged, range: NSRange(location: 0, length: masked.length)) {
            let source = untagged as NSString
            let edges = CharacterSet(charactersIn: ".-")
            let left = source.substring(with: match.range(at: 1)).trimmingCharacters(in: edges)
            let right = source.substring(with: match.range(at: 2)).trimmingCharacters(in: edges)
            codes.append(left + ":" + right)
            blank(match.range)
        }
        var found = Set<String>()
        for tagged in codes {
            // Either order is accepted when exactly one side is a venue: "(ABC:TSX)" and "TSX:ABC" both mean ABC:TSX.
            var parts = tagged.split(separator: ":", maxSplits: 1).map(String.init)
            if parts.count == 2, venues.contains(parts[0]), !venues.contains(parts[1]) { parts.reverse() }
            let code = parts.joined(separator: ":")
            guard let base = parts.first, let candidates = listings[base] else { continue }
            if candidates.contains(code) {
                found.insert(code)
            } else if parts.count == 2 {
                if bareVenues.contains(parts[1]), candidates.contains(base) { found.insert(parts[0]) }
            } else if candidates.count == 1, let only = candidates.first {
                found.insert(only)
            }
        }
        let plain = masked as String
        for symbol in symbols where !found.contains(symbol) {
            let base = ticker(symbol)
            if listings[base]?.count == 1, mentions(base, in: plain) { found.insert(symbol) }
        }
        return symbols.filter(found.contains)
    }

    static func line(_ value: String, limit: Int = 200) -> String {
        String(value.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(limit))
    }

    static func stamp(_ date: Date) -> String {
        date.ISO8601Format().replacingOccurrences(of: "T", with: " ").replacingOccurrences(of: "Z", with: " UTC")
    }

    static func price(_ value: Double) -> String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private static func earningsLine(_ event: EarningsEvent, chinese: Bool) -> String {
        let currency = event.epsCurrencyCode == event.revenueCurrencyCode ? event.epsCurrencyCode : "EPS " + event.epsCurrencyCode + (chinese ? " / 营收 " : " / Revenue ") + event.revenueCurrencyCode
        let source = event.source.label(chinese: chinese)
        let session = event.session.label(chinese: chinese)
        let updated = stamp(event.updatedAt)
        var parts = [line(event.symbol, limit: 24), event.day, session, currency]
        if let period = event.fiscalPeriod.map({ line($0, limit: 40) }), !period.isEmpty { parts.append(period) }
        if let eps = event.epsActual {
            parts.append((chinese ? "实际每股收益 " : "Actual EPS ") + EarningsFormat.eps(eps, currency: event.epsCurrencyCode))
        }
        if let eps = event.epsEstimate {
            parts.append((chinese ? "预期每股收益 " : "Estimated EPS ") + EarningsFormat.eps(eps, currency: event.epsCurrencyCode))
        }
        if let revenue = event.revenueActual {
            parts.append((chinese ? "实际营收 " : "Actual revenue ") + EarningsFormat.amount(revenue, currency: event.revenueCurrencyCode, chinese: chinese))
        }
        if let revenue = event.revenueEstimate {
            parts.append((chinese ? "预期营收 " : "Estimated revenue ") + EarningsFormat.amount(revenue, currency: event.revenueCurrencyCode, chinese: chinese))
        }
        let provenance = chinese ? "（\(source) · 更新 \(updated)）" : " (\(source) · updated \(updated))"
        return parts.joined(separator: " · ") + provenance
    }

    private static func intradayLine(_ symbol: String, _ tick: IntradayQuote, history: QuoteHistory,
                                     now: Date, chinese: Bool) -> String? {
        guard tick.valid(for: history, at: now), tick.price.isFinite, tick.price > 0,
              tick.base.isFinite, tick.base > 0, tick.changePercent.isFinite else { return nil }
        let source: String
        let phase: String
        switch tick.phase {
        case .regular:
            source = chinese ? "Twelve Data 分钟线" : "Twelve Data 1-minute bar"
            phase = chinese ? "常规交易" : "Regular session"
        case .preMarket, .afterHours:
            source = chinese ? "Twelve Data 延长交易分钟线" : "Twelve Data extended-hours 1-minute bar"
            phase = tick.phase.label(chinese: chinese)
        case .overnight:
            source = tick.declaredDelay > 0 ? (chinese ? "Alpaca 延迟 15 分钟" : "Alpaca delayed 15m")
                                             : (chinese ? "Alpaca 最新成交" : "Alpaca latest trade")
            phase = tick.phase.label(chinese: chinese)
        case .lunch, .closed, .unknown: return nil
        }
        let value = price(tick.price) + " " + line(tick.currency, limit: 12)
        let timestamp = stamp(tick.timestamp)
        return "\(line(symbol, limit: 24)) · \(value) · \(phase) (\(source) · \(timestamp))"
    }

    /// A daily close is used only when its session has ended and the series was fetched after that close.
    /// A preview quotes the previous session, a recap the session itself. Older bars are never shown.
    /// Session-calendar equities (`SessionDaily`: Shanghai and Seoul 2026, Tokyo, Hong Kong and Taipei 2026–2027, indices excluded)
    /// use `sessionCloses` instead; every other market, index and year keeps the session-end rule below.
    private static func quoteLine(_ symbol: String, _ history: QuoteHistory, slot: BriefingSlot,
                                  previous: BriefingSession?, now: Date, chinese: Bool) -> String? {
        let closes: (day: String, bar: DailyPrice, base: Double?)
        if let scope = SessionDaily(history, at: now) {
            guard let found = sessionCloses(history, scope: scope, slot: slot, previous: previous, now: now) else { return nil }
            closes = found
        } else {
            guard let session = slot.kind == .afterHours ? slot.session : previous,
                  history.fetchedAt <= now, history.fetchedAt >= session.close, now >= session.close else { return nil }
            let day = slot.market.tradingDay(session.open)
            guard let index = history.bars.lastIndex(where: { $0.day == day }) else { return nil }
            // The percent change is shown only against the directly preceding trading day.
            let base = index > 0 && slot.market.previousTradingDay(before: session.open) == history.bars[index - 1].day
                ? history.bars[index - 1].close : nil
            closes = (day, history.bars[index], base)
        }
        let (day, bar) = (closes.day, closes.bar)
        guard bar.close.isFinite, bar.close > 0 else { return nil }
        let currency = line(history.currency, limit: 12)
        let value = price(bar.close) + (currency.isEmpty ? "" : " " + currency)
        var change = ""
        if let base = closes.base {
            let percent = (bar.close / base - 1) * 100
            if base.isFinite, base > 0, percent.isFinite {
                let text = String(format: "%+.2f%%", locale: Locale(identifier: "en_US_POSIX"), percent)
                change = chinese ? "，较前收 \(text)" : ", \(text) vs prior close"
            }
        }
        let fetched = stamp(history.fetchedAt)
        return chinese
            ? "\(line(symbol, limit: 24)) · \(day) 收盘 \(value)\(change)（日线收盘 · 取数 \(fetched)）"
            : "\(line(symbol, limit: 24)) · close \(value) on \(day)\(change) (daily close · fetched \(fetched))"
    }

    /// A preview needs the prior session, a recap its own close. Skip closure placeholders,
    /// but keep the confirmed price without a percentage if the exact baseline is missing.
    private static func sessionTarget(scope: SessionDaily, slot: BriefingSlot, previous: BriefingSession?) -> String? {
        let slotDay = slot.id.tradingDay
        return switch slot.kind {
        case .afterHours: scope.table.isSession(slotDay) ? slotDay : nil
        case .preMarket: scope.covers(slotDay) ? scope.previousSession(before: slotDay)
            : previous.map { slot.market.tradingDay($0.open) }.flatMap { scope.table.isSession($0) ? $0 : nil }
        }
    }

    private static func sessionCloses(_ history: QuoteHistory, scope: SessionDaily, slot: BriefingSlot,
                                      previous: BriefingSession?, now: Date)
        -> (day: String, bar: DailyPrice, base: Double?)? {
        guard let target = sessionTarget(scope: scope, slot: slot, previous: previous),
              history.fetchedAt <= now, !history.bars.contains(where: { $0.day > scope.today }),
              let confirmed = TradingSchedule.closeConfirmation(history, onMarketDay: target),
              history.fetchedAt >= confirmed,
              let index = history.bars.lastIndex(where: { $0.day == target }) else { return nil }
        var base: Double?
        if let expected = scope.previousSession(before: target),
           let prior = history.bars[..<index].last(where: { !scope.isPlaceholder($0.day) }), prior.day == expected {
            base = prior.close
        }
        return (target, history.bars[index], base)
    }
}

/// Why an open window with Automatic on has no briefing yet. Mirrors `BriefingStore.tick` from the archive and the
/// in-memory daily histories only: no news, earnings, file or network read, and no new schedule.
enum BriefingWait: Equatable {
    /// The global cooldown after the last automatic briefing holds every check until `until`.
    /// `pastWindow` when it lasts to the end of this window, which then ends without a briefing.
    case cooldown(until: Date, pastWindow: Bool)
    /// A held listing already has a confirmed close; the next check can write the briefing.
    case closeReady
    /// Waiting for a confirmed close of `day`, retrieved at or after `confirmedFrom` (exchange time in `zone`).
    /// From `fallback` (the last 15 minutes) other material may be used.
    case awaitingClose(day: String?, confirmedFrom: Date?, zone: TimeZone, fallback: Date)
    /// The last 15 minutes without a confirmed close: news, earnings or a valid snapshot may be used; empty writes nothing.
    case fallback

    init(slot: BriefingSlot, now: Date, archive: BriefingArchive, quotes: [String: QuoteHistory]) {
        let window = slot.window
        if let last = archive.lastAutomaticAt, (0..<BriefingStore.automaticCooldown).contains(now.timeIntervalSince(last)) {
            let until = last.addingTimeInterval(BriefingStore.automaticCooldown)
            self = .cooldown(until: until, pastWindow: until >= window.upperBound)
            return
        }
        let fallback = window.upperBound.addingTimeInterval(-BriefingStore.automaticFallbackLead)
        let close = BriefingDigest.closeWait(slot: slot, now: now, quotes: quotes)
        if close.ready {
            self = .closeReady
        } else if now >= fallback {
            self = .fallback
        } else {
            self = .awaitingClose(day: close.day, confirmedFrom: close.confirmedFrom, zone: slot.market.timeZone,
                                  fallback: fallback)
        }
    }

    /// A short status and one detail line. Cooldown and fallback times use `display`, like the window; the close
    /// confirmation uses the exchange's own clock, labelled with the market (`marketName`).
    func text(chinese: Bool, marketName: String, display: TimeZone) -> (status: String, detail: String) {
        func clock(_ date: Date, _ zone: TimeZone) -> String {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        }
        switch self {
        case .cooldown(let until, true):
            return chinese ? ("全局冷却中", "冷却到 \(clock(until, display))，本窗口结束前不再检查")
                : ("Global cooldown", "Until \(clock(until, display)), past this window's end")
        case .cooldown(let until, false):
            return chinese ? ("全局冷却中", "\(clock(until, display)) 起再检查")
                : ("Global cooldown", "Checks again from \(clock(until, display))")
        case .closeReady:
            return chinese ? ("已有确认收盘价", "待下一轮检查（约 30 秒）")
                : ("Confirmed close ready", "Waiting for the next check (about 30 s)")
        case .awaitingClose(let day, let confirmed, let zone, let fallback):
            var parts: [String] = []
            if let day {
                parts.append(chinese ? "\(day) 收盘" : "\(day) close")
            }
            if let confirmed {
                parts.append(chinese ? "\(marketName)时间 \(clock(confirmed, zone)) 起取数确认"
                                     : "quotes from \(clock(confirmed, zone)) \(marketName) time")
            }
            parts.append(chinese ? "本机 \(clock(fallback, display)) 起可用其他资料" : "other sources from \(clock(fallback, display)) local")
            return (chinese ? "等待确认收盘" : "Waiting for confirmed close", parts.joined(separator: " · "))
        case .fallback:
            return chinese ? ("最后 15 分钟仍无确认价", "可用新闻、财报或盘中快照，无资料时跳过")
                : ("No confirmed close, last 15 min", "Needs news, earnings or a snapshot to generate")
        }
    }
}

/// One row of the schedule shown next to the archive.
struct BriefingTimelineRow: Identifiable, Equatable {
    enum Status: Equatable { case upcoming, open, generated, missed }

    let id: BriefingEntry.ID
    let marketName: String
    let window: Range<Date>
    let status: Status
    let hasEntry: Bool
    /// Set only for an open window while Automatic is on.
    var wait: BriefingWait?

    /// Windows that are open, upcoming or ended within the last twelve hours, earliest first. Beyond `limit`, windows
    /// containing now are kept first, so several markets' earlier windows can never push an open one out.
    static func rows(markets: [BriefingMarket], now: Date, archive: BriefingArchive, chinese: Bool,
                     quotes: [String: QuoteHistory] = [:], limit: Int = 8) -> [BriefingTimelineRow] {
        let done = Set(archive.automaticDone)
        let stored = Set(archive.entries.map(\.id))
        let cutoff = now.addingTimeInterval(-12 * 3600)
        let candidates = BriefingSlot.slots(markets: markets, around: now, offsets: -1...5)
            .filter { $0.window.upperBound > cutoff }
        let current = candidates.indices.filter { candidates[$0].window.contains(now) }
        let others = candidates.indices.filter { !candidates[$0].window.contains(now) }
        let kept = Set((current + others).prefix(max(limit, 0)))
        return candidates.indices.filter(kept.contains).map { index in
            let slot = candidates[index]
            let window = slot.window
            let id = slot.id
            let status: Status
            if done.contains(id) {
                status = .generated
            } else if now < window.lowerBound {
                status = .upcoming
            } else if window.contains(now) {
                status = .open
            } else {
                status = .missed
            }
            let wait = status == .open && archive.automatic
                ? BriefingWait(slot: slot, now: now, archive: archive, quotes: quotes) : nil
            return BriefingTimelineRow(id: id, marketName: slot.market.name(chinese), window: window,
                                       status: status, hasEntry: stored.contains(id), wait: wait)
        }
    }
}
