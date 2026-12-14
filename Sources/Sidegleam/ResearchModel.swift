import Foundation

// Personal research workspace: verdicts, monitored items, evidence and macro indicators.
// Everything here is local and user-authored. Nothing is fetched, and no number is
// derived from a private source. See docs/Research.md for the file format and units.

// MARK: - Enums

enum ResearchStance: String, Codable, CaseIterable, Sendable {
    case constructive
    case neutralWatch = "neutral-watch"
    case cautious
    case bearishAvoid = "bearish-avoid"

    func label(chinese: Bool) -> String {
        switch self {
        case .constructive: chinese ? "积极" : "Constructive"
        case .neutralWatch: chinese ? "中性观察" : "Neutral watch"
        case .cautious: chinese ? "谨慎" : "Cautious"
        case .bearishAvoid: chinese ? "回避" : "Avoid"
        }
    }

    /// Sort order for lists: most constructive first.
    var rank: Int {
        switch self {
        case .constructive: 0
        case .neutralWatch: 1
        case .cautious: 2
        case .bearishAvoid: 3
        }
    }
}

enum ResearchConviction: String, Codable, CaseIterable, Sendable {
    case low, medium, high

    func label(chinese: Bool) -> String {
        switch self {
        case .low: chinese ? "低" : "Low"
        case .medium: chinese ? "中" : "Medium"
        case .high: chinese ? "高" : "High"
        }
    }
}

enum ResearchDirection: String, Codable, CaseIterable, Sendable {
    case supports, contradicts, context

    func label(chinese: Bool) -> String {
        switch self {
        case .supports: chinese ? "支持" : "Supports"
        case .contradicts: chinese ? "反驳" : "Contradicts"
        case .context: chinese ? "背景" : "Context"
        }
    }
}

enum ResearchThesis: String, Codable, CaseIterable, Sendable {
    case bull, bear, either

    func label(chinese: Bool) -> String {
        switch self {
        case .bull: chinese ? "看多" : "Bull"
        case .bear: chinese ? "看空" : "Bear"
        case .either: chinese ? "双向" : "Either"
        }
    }
}

/// The user's own reading of a monitored item. The app never decides whether a trigger was met.
enum ResearchReading: String, Codable, CaseIterable, Sendable {
    case within, unclear, breached

    func label(chinese: Bool) -> String {
        switch self {
        case .within: chinese ? "在范围内" : "Within range"
        case .unclear: chinese ? "不明确" : "Unclear"
        case .breached: chinese ? "已触发" : "Breached"
        }
    }
}

/// How a macro indicator's change is measured. Values are stored exactly as entered.
enum ResearchUnit: String, Codable, CaseIterable, Sendable {
    /// Relative change in percent. For prices and exchange rates.
    case pct
    /// Absolute change in basis points. The value is a rate in percent (4.25 means 4.25%).
    case bp
    /// Absolute change in the indicator's own points. For indices and spreads.
    case pt

    func label(chinese: Bool) -> String {
        switch self {
        case .pct: chinese ? "百分比变化" : "Percent change"
        case .bp: chinese ? "基点变化（利率）" : "Basis points (rates)"
        case .pt: chinese ? "点数变化" : "Point change"
        }
    }
}

// MARK: - Records

struct ResearchEvidence: Codable, Identifiable, Hashable, Sendable {
    var id: String
    /// yyyy-MM-dd, the day the evidence was recorded or published.
    var day: String
    var direction: ResearchDirection
    var title: String
    var detail: String
    /// Free-text citation typed by the user. Never opened or fetched.
    var source: String
}

struct ResearchSourceReading: Codable, Hashable, Sendable {
    let latest: String
    let reading: ResearchReading
    let day: String
}

struct ResearchMonitorItem: Codable, Identifiable, Hashable, Sendable {
    var sourceReading: ResearchSourceReading? = nil

    func sameDefinition(as other: Self) -> Bool {
        id == other.id && metric == other.metric && trigger == other.trigger && theme == other.theme && thesis == other.thesis
    }
    var id: String
    var thesis: ResearchThesis
    var theme: String
    var metric: String
    var trigger: String
    var latest: String
    /// yyyy-MM-dd or yyyy-MM. A month is due at the end of that month.
    var nextCheck: String?
    var reading: ResearchReading?
    /// yyyy-MM-dd the reading was recorded.
    var readingAsOf: String?
}

struct ResearchVerdict: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var symbol: String
    var company: String
    var stance: ResearchStance
    var conviction: ResearchConviction
    /// yyyy-MM-dd.
    var stanceDay: String
    /// Price when the stance was taken, in `currency`. Optional.
    var priceAtStance: Double?
    /// Manual last price in `currency`. A supplied quote with the same currency takes precedence.
    var lastPrice: Double?
    /// Three-letter code for the two prices above.
    var currency: String
    var thesis: String
    /// Closure and freshness are independent. Nil preserves older snapshot documents.
    var archived: Bool
    var stale: Bool? = nil
    var active: Bool { !archived && stale != true }
    var sample: Bool
    var evidence: [ResearchEvidence]
    var monitoring: [ResearchMonitorItem]
}

struct ResearchObservation: Codable, Hashable, Sendable {
    /// yyyy-MM-dd.
    var day: String
    var value: Double
}

struct ResearchIndicator: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    /// Optional quote symbol. When the host supplies daily bars for it they extend the series (manual days win).
    var symbol: String?
    var unit: ResearchUnit
    var decimals: Int
    var note: String
    var sample: Bool
    var observations: [ResearchObservation]
}

// MARK: - Days

/// Calendar-day helpers on `yyyy-MM-dd` strings, Gregorian, no time zone.
enum ResearchDay {
    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    static func date(_ day: String) -> Date? {
        let p = day.split(separator: "-", omittingEmptySubsequences: false)
        guard p.count == 3, p[0].count == 4, p[1].count == 2, p[2].count == 2,
              let y = Int(p[0]), let m = Int(p[1]), let d = Int(p[2]) else { return nil }
        var c = DateComponents()
        c.year = y; c.month = m; c.day = d
        guard let date = calendar.date(from: c) else { return nil }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        return back.year == y && back.month == m && back.day == d ? date : nil
    }

    static func isValid(_ day: String) -> Bool { date(day) != nil }

    static func string(_ date: Date, in zone: TimeZone = .current) -> String {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        let p = c.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", p.year ?? 1970, p.month ?? 1, p.day ?? 1)
    }

    static func shifted(_ day: String, by days: Int) -> String? {
        guard let d = date(day), let s = calendar.date(byAdding: .day, value: days, to: d) else { return nil }
        return string(s, in: calendar.timeZone)
    }

    /// Whole days from `from` to `to`; negative when `to` is earlier.
    static func distance(from: String, to: String) -> Int? {
        guard let a = date(from), let b = date(to) else { return nil }
        return calendar.dateComponents([.day], from: a, to: b).day
    }

    /// A due date as a day: `yyyy-MM-dd` unchanged, `yyyy-MM` as the last day of that month. Nil when malformed.
    static func due(_ value: String) -> String? {
        if isValid(value) { return value }
        guard value.count == 7, let first = date(value + "-01"),
              let next = calendar.date(byAdding: .month, value: 1, to: first),
              let last = calendar.date(byAdding: .day, value: -1, to: next) else { return nil }
        return string(last, in: calendar.timeZone)
    }
}

// MARK: - Performance

/// Daily bars are read only from the `quotes` the host passes in. Nothing is requested.
struct ResearchPerformance: Equatable, Sendable {
    enum Source: Equatable, Sendable { case quote, manual }
    var last: Double?
    var lastDay: String?
    var source: Source?
    /// Percentage points since the stance (-5.5 means -5.5%).
    var changePct: Double?
    var benchmarkChangePct: Double?
    var benchmarkStart: String?
    var benchmarkLatest: String?
    /// Percentage points: change minus benchmark change.
    var relativePct: Double?
    var daysHeld: Int?
    /// The verdict and the quote use different currencies, so no change is computed from the quote.
    var currencyMismatch: Bool
}

enum ResearchVisibility: CaseIterable {
    case active, stale, archived, all

    func includes(_ row: ResearchVerdict) -> Bool {
        switch self {
        case .active: row.active
        case .stale: row.stale == true && !row.archived
        case .archived: row.archived
        case .all: true
        }
    }

    func label(_ chinese: Bool) -> String {
        switch self {
        case .active: chinese ? "进行中" : "Active"
        case .stale: chinese ? "已过期" : "Stale"
        case .archived: chinese ? "已归档" : "Archived"
        case .all: chinese ? "全部" : "All"
        }
    }
}

enum ResearchMath {
    static func bars(for symbol: String, in quotes: [String: QuoteHistory]) -> QuoteHistory? {
        let key = symbol.uppercased()
        let history = quotes[key] ?? quotes[symbol] ?? quotes.first { $0.key.uppercased() == key }?.value
        return history?.symbol.uppercased() == key ? history : nil
    }

    private static func valid(_ bars: [DailyPrice]) -> [DailyPrice] {
        bars.filter { $0.close.isFinite && $0.close > 0 && ResearchDay.isValid($0.day) }.sorted { $0.day < $1.day }
    }

    static func performance(of v: ResearchVerdict, quotes: [String: QuoteHistory], benchmark: String, today: String) -> ResearchPerformance {
        var p = ResearchPerformance(last: nil, lastDay: nil, source: nil, changePct: nil, benchmarkChangePct: nil,
                                    relativePct: nil, daysHeld: nil, currencyMismatch: false)
        if let d = ResearchDay.distance(from: v.stanceDay, to: today), d >= 0 { p.daysHeld = d }
        guard p.daysHeld != nil else { return p }
        if let h = bars(for: v.symbol, in: quotes),
           let bar = valid(h.bars).last(where: { $0.day >= v.stanceDay && $0.day <= today }) {
            if !h.currency.isEmpty && h.currency.uppercased() == v.currency.uppercased() {
                p.last = bar.close; p.lastDay = bar.day; p.source = .quote
            } else { p.currencyMismatch = true }
        }
        if p.last == nil, let m = v.lastPrice, m.isFinite, m > 0 { p.last = m; p.source = .manual }
        if let last = p.last, let base = v.priceAtStance, base.isFinite, base > 0 {
            let change = (last / base - 1) * 100
            if change.isFinite { p.changePct = change }
        }
        guard !benchmark.isEmpty, let h = bars(for: benchmark, in: quotes) else { return p }
        let bars = valid(h.bars).filter { $0.day <= today }
        p.benchmarkLatest = bars.last?.day
        guard let start = bars.last(where: { $0.day <= v.stanceDay }) else { return p }
        p.benchmarkStart = start.day
        guard let end = p.lastDay, let match = bars.last(where: { $0.day == end }) else { return p }
        let change = (match.close / start.close - 1) * 100
        guard change.isFinite else { return p }
        p.benchmarkChangePct = change
        if let own = p.changePct, (own - change).isFinite { p.relativePct = own - change }
        return p
    }

    static func rankedByExcess(_ rows: [ResearchVerdict], quotes: [String: QuoteHistory], benchmark: String, today: String) -> [ResearchVerdict] {
        rows.map { ($0, performance(of: $0, quotes: quotes, benchmark: benchmark, today: today).relativePct ?? -.infinity) }
            .sorted { a, b in
                if a.1 != b.1 { return a.1 > b.1 }
                if a.0.stanceDay != b.0.stanceDay { return a.0.stanceDay > b.0.stanceDay }
                return a.0.id < b.0.id
            }.map(\.0)
    }

    // MARK: Monitoring

    static func status(of item: ResearchMonitorItem, today: String) -> ResearchMonitorStatus {
        if item.reading == .breached { return .breached }
        if let due = item.nextCheck.flatMap(ResearchDay.due), let gap = ResearchDay.distance(from: today, to: due) {
            if gap < 0, item.readingAsOf.map({ $0 < due }) ?? true { return .overdue }
            if (0...7).contains(gap) { return .dueSoon }
        }
        return item.reading == nil ? .unread : .ok
    }

    static func summary(_ verdicts: [ResearchVerdict], quotes: [String: QuoteHistory], positions: [Position], benchmark: String, today: String) -> ResearchSummary {
        var s = ResearchSummary()
        var changes: [Double] = [], relatives: [Double] = []
        let held = Set(positions.filter { $0.shares > 0 }.map { $0.symbol.uppercased() })
        for v in verdicts {
            if v.archived { s.archived += 1; continue }
            if v.stale == true { s.stale += 1; continue }
            s.open += 1
            s.byStance[v.stance, default: 0] += 1
            let p = performance(of: v, quotes: quotes, benchmark: benchmark, today: today)
            if let c = p.changePct { changes.append(c) }
            if let r = p.relativePct { relatives.append(r) }
            if v.stance == .bearishAvoid, held.contains(v.symbol) { s.heldAgainstStance += 1 }
            for item in v.monitoring {
                switch status(of: item, today: today) {
                case .breached: s.breached += 1
                case .overdue: s.overdue += 1
                default: break
                }
            }
        }
        s.averageChangePct = changes.isEmpty ? nil : changes.reduce(0, +) / Double(changes.count)
        s.comparable = relatives.count
        s.averageRelativePct = relatives.isEmpty ? nil : relatives.reduce(0, +) / Double(relatives.count)
        return s
    }

    /// Rows for the Monitoring tab: open verdicts only, most urgent first, then soonest due, then symbol.
    static func monitoringRows(_ verdicts: [ResearchVerdict], today: String) -> [ResearchMonitorRow] {
        var rows: [ResearchMonitorRow] = []
        for v in verdicts where v.active {
            for item in v.monitoring {
                rows.append(ResearchMonitorRow(verdictID: v.id, symbol: v.symbol, company: v.company, item: item, status: status(of: item, today: today)))
            }
        }
        return rows.sorted {
            if $0.status.rank != $1.status.rank { return $0.status.rank < $1.status.rank }
            let a = $0.item.nextCheck.flatMap(ResearchDay.due) ?? "9999-12-31", b = $1.item.nextCheck.flatMap(ResearchDay.due) ?? "9999-12-31"
            if a != b { return a < b }
            return ($0.symbol, $0.item.id) < ($1.symbol, $1.item.id)
        }
    }

    static func sorted(_ verdicts: [ResearchVerdict]) -> [ResearchVerdict] {
        verdicts.sorted { ($1.stanceDay, $0.symbol, $0.id) < ($0.stanceDay, $1.symbol, $1.id) }
    }

    // MARK: Macro

    /// Manual observations plus any daily bars for the indicator's symbol. A manual day replaces the bar on the same day.
    static func series(of ind: ResearchIndicator, quotes: [String: QuoteHistory]) -> [ResearchObservation] {
        var byDay: [String: Double] = [:]
        if let s = ind.symbol, let h = bars(for: s, in: quotes) {
            for bar in valid(h.bars) { byDay[bar.day] = bar.close }
        }
        for o in ind.observations where o.value.isFinite && ResearchDay.isValid(o.day) { byDay[o.day] = o.value }
        return byDay.map { ResearchObservation(day: $0.key, value: $0.value) }.sorted { $0.day < $1.day }
    }

    /// Change from `from` to `to` in the indicator's unit: percent, basis points, or points.
    static func change(from: Double, to: Double, unit: ResearchUnit) -> Double? {
        guard from.isFinite, to.isFinite else { return nil }
        switch unit {
        case .pct: return from == 0 ? nil : (to / from - 1) * 100
        case .bp: return (to - from) * 100
        case .pt: return to - from
        }
    }

    static func trend(of series: [ResearchObservation], unit: ResearchUnit, decimals: Int, today: String, window: Int = 30) -> ResearchTrend? {
        guard let latest = series.last else { return nil }
        var t = ResearchTrend(latest: latest, previous: nil, sinceLast: nil, windowStart: nil, windowChange: nil,
                              high: series.map(\.value).max() ?? latest.value, low: series.map(\.value).min() ?? latest.value,
                              direction: .unknown, staleDays: ResearchDay.distance(from: latest.day, to: today).map { max($0, 0) })
        if series.count >= 2 {
            let prev = series[series.count - 2]
            t.previous = prev
            t.sinceLast = change(from: prev.value, to: latest.value, unit: unit)
        }
        if let cutoff = ResearchDay.shifted(latest.day, by: -window), let start = series.last(where: { $0.day <= cutoff }) {
            t.windowStart = start
            t.windowChange = change(from: start.value, to: latest.value, unit: unit)
        }
        if let c = t.windowChange ?? t.sinceLast {
            let flat: Double
            switch unit {
            case .pct: flat = 0.005
            case .bp: flat = 0.5
            case .pt: flat = 0.5 * pow(10, -Double(max(0, min(decimals, 8))))
            }
            t.direction = abs(c) < flat ? .flat : (c > 0 ? .up : .down)
        }
        return t
    }
}

enum ResearchMonitorStatus: Equatable, Sendable {
    case breached, overdue, dueSoon, unread, ok

    var rank: Int {
        switch self {
        case .breached: 0
        case .overdue: 1
        case .dueSoon: 2
        case .unread: 3
        case .ok: 4
        }
    }

    var needsAttention: Bool { self == .breached || self == .overdue }

    func label(chinese: Bool) -> String {
        switch self {
        case .breached: chinese ? "已触发" : "Breached"
        case .overdue: chinese ? "已逾期" : "Overdue"
        case .dueSoon: chinese ? "7 天内到期" : "Due within 7 days"
        case .unread: chinese ? "尚无读数" : "No reading"
        case .ok: chinese ? "正常" : "On track"
        }
    }
}

struct ResearchMonitorRow: Identifiable, Equatable, Sendable {
    var verdictID: String
    var symbol: String
    var company: String
    var item: ResearchMonitorItem
    var status: ResearchMonitorStatus
    var id: String { verdictID + "/" + item.id }
}

struct ResearchSummary: Equatable, Sendable {
    var open = 0
    var archived = 0
    var stale = 0
    var byStance: [ResearchStance: Int] = [:]
    var overdue = 0
    var breached = 0
    var heldAgainstStance = 0
    var averageChangePct: Double?
    var averageRelativePct: Double?
    var comparable = 0
}

enum ResearchDirectionOfTrend: Equatable, Sendable { case up, down, flat, unknown }

struct ResearchTrend: Equatable, Sendable {
    var latest: ResearchObservation
    var previous: ResearchObservation?
    var sinceLast: Double?
    var windowStart: ResearchObservation?
    var windowChange: Double?
    var high: Double
    var low: Double
    var direction: ResearchDirectionOfTrend
    /// Days between the latest observation and today. Nil when a date is invalid.
    var staleDays: Int?
}

// MARK: - Formatting

enum ResearchFormat {
    static func number(_ v: Double?, decimals: Int = 2) -> String {
        guard let v, v.isFinite else { return "—" }
        return String(format: "%.\(max(0, min(decimals, 8)))f", v)
    }

    static func signed(_ v: Double?, decimals: Int = 2) -> String {
        guard let v, v.isFinite else { return "—" }
        return String(format: "%+.\(max(0, min(decimals, 8)))f", v)
    }

    /// Percentage points as a percent, for example -5.5 -> "-5.5%".
    static func percent(_ v: Double?) -> String {
        guard let v, v.isFinite else { return "—" }
        return String(format: "%+.1f%%", v)
    }

    static func change(_ c: Double?, unit: ResearchUnit, decimals: Int) -> String {
        guard let c, c.isFinite else { return "—" }
        switch unit {
        case .pct: return String(format: "%+.2f%%", c)
        case .bp: return String(format: "%+.0f bp", c)
        case .pt: return signed(c, decimals: decimals)
        }
    }

    static func day(_ day: String, chinese: Bool) -> String {
        guard let d = ResearchDay.date(day) else { return day }
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        let f = DateFormatter()
        f.calendar = c
        f.timeZone = c.timeZone
        f.locale = Locale(identifier: chinese ? "zh_Hans_CN" : "en_US")
        f.dateFormat = chinese ? "yyyy年M月d日" : "MMM d, yyyy"
        return f.string(from: d)
    }

    static func shares(_ v: Double) -> String {
        v == v.rounded() ? String(format: "%.0f", v) : String(format: "%.4g", v)
    }
}
