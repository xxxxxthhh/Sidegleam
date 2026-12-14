import Foundation

/// Joins only exact exchange-qualified symbols. No ticker guessing or currency conversion.
struct CompanyContext {
    struct Badge {
        let stance: ResearchStance
        let attention: Int
    }
    var badges: [String: Badge] = [:]
    var reports: [String: [EarningsEvent]] = [:]
    private var calls: [String: [EarningsEvent]] = [:]
    private(set) var staleReleases: [String: [EarningsEvent]] = [:]
    private(set) var expectedMonths: [String: String]
    private(set) var undatedListings: Set<String>

    func nextCall(_ symbol: String, after now: Date) -> EarningsEvent? {
        calls[symbol]?.compactMap { event -> (Date, EarningsEvent)? in
            guard let date = event.callTime?.instant, date > now else { return nil }
            return (date, event)
        }.min { ($0.0, $0.1.id) < ($1.0, $1.1.id) }?.1
    }

    func recentReports(_ symbol: String, today: String) -> [EarningsEvent] {
        Array((reports[symbol] ?? []).filter { $0.isReported && $0.day <= today }
            .sorted { $0.day > $1.day }.prefix(4))
    }
    private(set) var benchmark = ""
    var marketVerdicts: [ResearchVerdict] { choices.values.flatMap { $0 } }
    private var choices: [String: [ResearchVerdict]] = [:]
    private var staleHistory: [String: ResearchVerdict] = [:]

    func staleVerdict(_ symbol: String) -> ResearchVerdict? { staleHistory[symbol] }

    func latestVerdict(_ symbol: String) -> ResearchVerdict? { choices[symbol]?.first }

    func candidates(for event: EarningsEvent) -> [ResearchVerdict] {
        event.source == .sample ? [] : choices[event.symbol] ?? []
    }

    func verdict(for event: EarningsEvent) -> ResearchVerdict? {
        let rows = candidates(for: event)
        if let id = event.researchID { return rows.first { $0.id == id } }
        return rows.first
    }

    /// A chosen verdict that no longer resolves (archived, removed, stale, future-dated, moved, or a sample entry).
    func linkUnavailable(_ event: EarningsEvent) -> Bool {
        event.researchID != nil && verdict(for: event) == nil
    }

    /// A dated current or explicitly linked view, never a reconstructed pre-release stance.
    func earningsStance(_ event: EarningsEvent, chinese: Bool) -> String? {
        guard event.source != .sample, !event.callOnly else { return nil }
        let linked = event.researchID != nil
        guard let row = verdict(for: event) else {
            guard linked else { return nil }
            return chinese ? "研究关联失效" : "Research link unavailable"
        }
        let source = linked ? (chinese ? "已关联观点" : "Linked stance") : (chinese ? "最新观点" : "Latest stance")
        return [source, row.stance.label(chinese: chinese), row.stanceDay].joined(separator: " · ")
    }

    struct Evidence: Identifiable {
        let item: ResearchMonitorItem
        let coverage: ResearchCoverage?
        let sourceCoverage: ResearchCoverage?
        var id: String { item.id }
    }

    struct Monitoring {
        let stanceDay: String
        /// The verdict these rows came from (automatic or chosen); an Earnings edit link reopens this exact ID.
        let verdict: String
        let rows: [Evidence]
        /// Released-report rows whose personal reading predates the report or has an unverified period, in row order.
        /// A matched source never fills a personal gap; pending rows (nil coverage) are never counted.
        var unmatchedPersonal: [Evidence] { rows.filter { $0.coverage == .predates || $0.coverage == .unverified } }
    }

    func monitoring(for event: EarningsEvent, today: String) -> Monitoring? {
        guard event.source != .sample, let verdict = verdict(for: event), !verdict.monitoring.isEmpty else { return nil }
        let released = event.isReported && event.day <= today
        return Monitoring(stanceDay: verdict.stanceDay, verdict: verdict.id, rows: verdict.monitoring.map { item in
            Evidence(item: item, coverage: released ? ResearchCoverage.assess(item, report: event, today: today) : nil,
                     sourceCoverage: released ? ResearchCoverage.assessSource(item, report: event, today: today) : nil)
        })
    }
    var unavailable = false

    init(verdicts: [ResearchVerdict] = [], events: [EarningsEvent] = [], expectedMonths: [String: String] = [:], today: String = ResearchDay.string(.now)) {
        undatedListings = Set(expectedMonths.compactMap { symbol, value in
            value == EarningsCodec.unknownMonth && EarningsCodec.cleanSymbol(symbol) == symbol ? symbol : nil
        })
        self.expectedMonths = expectedMonths.filter { EarningsCodec.cleanSymbol($0.key) == $0.key && EarningsCodec.validMonth($0.value) }
        for v in verdicts.sorted(by: { ($0.stanceDay, $0.id) > ($1.stanceDay, $1.id) }) where !v.archived && !v.sample && v.stanceDay <= today {
            if v.stale == true {
                if staleHistory[v.symbol] == nil { staleHistory[v.symbol] = v }
                continue
            }
            choices[v.symbol, default: []].append(v)
            guard badges[v.symbol] == nil else { continue }
            badges[v.symbol] = Badge(stance: v.stance, attention: v.monitoring.count { ResearchMath.status(of: $0, today: today).needsAttention })
        }
        staleReleases = Dictionary(grouping: events.filter(\.needsReleaseReview), by: \.symbol)
        calls = Dictionary(grouping: events.filter { $0.source != .sample && $0.callTime != nil && $0.callStatus != .stale }, by: \.symbol)
        reports = Dictionary(grouping: events.filter { $0.source != .sample && $0.hasReleaseDay }, by: \.symbol)
    }

    func lastReport(_ symbol: String, today: String) -> EarningsEvent? {
        reports[symbol]?.filter { $0.isReported && $0.day <= today }.max { $0.day < $1.day }
    }

    /// Alphabet's two US share classes share company-level research and reports. Only the bare codes pair; a code with an
    /// exchange suffix (such as `GOOGL.MX`) or any other listing never does.
    static let shareClasses = ["GOOGL": "GOOG", "GOOG": "GOOGL"]

    /// The other share class's own records, for an explicitly labeled company-drawer link only. Every exact match stays as
    /// it is: price, position, valuation, badges, stance, earnings and news keep reading the selected code. `verdictID` is the
    /// other code's latest usable verdict (non-sample, active, not future-dated); `hasReports` means a registered non-sample
    /// release date. Nil when neither exists.
    func relatedListing(for symbol: String) -> (symbol: String, verdictID: String?, hasReports: Bool)? {
        guard let other = Self.shareClasses[symbol] else { return nil }
        let verdictID = latestVerdict(other)?.id
        let hasReports = reports[other]?.isEmpty == false
        guard verdictID != nil || hasReports else { return nil }
        return (other, verdictID, hasReports)
    }

    func nextReport(_ symbol: String, today: String, now: Date? = nil, quote: QuoteHistory? = nil) -> EarningsEvent? {
        EarningsPlacement.nextRelease(reports[symbol] ?? [], today: today, now: now, quote: quote)
    }

    func readingsSinceReport(_ verdict: ResearchVerdict, today: String) -> Int? {
        guard let last = lastReport(verdict.symbol, today: today) else { return nil }
        return verdict.monitoring.count { item in
            guard item.reading != nil, let date = item.readingAsOf else { return false }
            return date > last.day && date <= today
        }
    }

    /// Read-only access never invokes a store's corrupt-file migration or creates an archive.
    static func read(research: URL?, earnings: URL?, today: String) -> Self {
        var failed = false
        var verdicts: [ResearchVerdict] = []
        var events: [EarningsEvent] = []
        var months: [String: String] = [:]
        var benchmark = ""
        if let research, FileManager.default.fileExists(atPath: research.path) {
            do {
                let content = try ResearchCodec.decode(Data(contentsOf: research))
                verdicts = content.verdicts
                benchmark = content.benchmark ?? ""
                failed = content.skipped > 0
            } catch { failed = true }
        }
        if let earnings, FileManager.default.fileExists(atPath: earnings.path) {
            do {
                let content = try EarningsCodec.decode(Data(contentsOf: earnings))
                events = content.events
                months = content.months
                failed = failed || content.skipped > 0
            } catch { failed = true }
        }
        var value = Self(verdicts: verdicts, events: events, expectedMonths: months, today: today)
        value.benchmark = benchmark
        value.unavailable = failed
        return value
    }
}
