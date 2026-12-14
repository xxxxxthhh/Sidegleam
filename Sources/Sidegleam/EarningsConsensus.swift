import Foundation

// Consensus detail for one earnings entry: the supplied EPS trend (consensus now and N days ago),
// analyst coverage, analyst up/down revision counts, per-metric currency and timestamped
// pre-report snapshots. Pure values and rules only: no I/O, no network, no provider.
//
// Units follow EarningsModel.swift: EPS per share, revenue in whole currency units, each value in
// its own metric currency (EarningsEvent.epsCurrencyCode / revenueCurrencyCode). Values in
// different currencies are never compared and never converted. A nil value means "not supplied".

enum EarningsConsensusMetric: Hashable, Sendable {
    case eps, revenue

    func label(chinese: Bool) -> String {
        switch self {
        case .eps: chinese ? "每股收益" : "EPS"
        case .revenue: chinese ? "营收" : "Revenue"
        }
    }
}

/// Consensus EPS for this report now and 7/30/60/90 days earlier, as supplied (for example copied
/// from a provider's "EPS trend" table). Spans are the supplier's nominal days. Only used when
/// `current` agrees with the EPS estimate it is attached to, see `EarningsConsensus.check`.
struct EarningsEpsTrend: Codable, Hashable, Sendable {
    var current: Double
    var d7: Double?
    var d30: Double?
    var d60: Double?
    var d90: Double?
    /// nil means "same currency as the EPS estimate".
    var currency: String?

    enum CodingKeys: String, CodingKey {
        case current, d7 = "7daysAgo", d30 = "30daysAgo", d60 = "60daysAgo", d90 = "90daysAgo", currency
    }

    /// Past values that were supplied, oldest window last.
    var points: [(window: Int, value: Double)] {
        [(7, d7), (30, d30), (60, d60), (90, d90)].compactMap { w, v in v.map { (w, $0) } }
    }

    var isEmpty: Bool { points.isEmpty }

    /// Tolerance between the trend's current value and the estimate: identical in practice, with room for rounding.
    static func agrees(_ current: Double, _ estimate: Double) -> Bool {
        abs(current - estimate) <= max(0.005, abs(estimate) * 0.001)
    }
}

/// Analyst EPS estimate revisions for this report: how many raised or cut in the last 7 and 30 days.
/// A nil count means "not supplied"; zero is a real count.
struct EarningsRevisionCounts: Codable, Hashable, Sendable {
    var upLast7Days: Int?
    var downLast7Days: Int?
    var upLast30Days: Int?
    var downLast30Days: Int?

    var isEmpty: Bool { upLast7Days == nil && downLast7Days == nil && upLast30Days == nil && downLast30Days == nil }
}

/// The consensus for this report as observed at `takenAt`. Each value carries its own currency;
/// a nil currency means unknown, and an unknown currency is never compared.
struct EarningsConsensusSnapshot: Codable, Hashable, Sendable {
    var takenAt: Date
    var epsEstimate: Double?
    var epsCurrency: String?
    var revenueEstimate: Double?
    var revenueCurrency: String?
    var epsAnalysts: Int?
    var revenueAnalysts: Int?
    var epsTrend: EarningsEpsTrend?

    func value(_ metric: EarningsConsensusMetric) -> Double? { metric == .eps ? epsEstimate : revenueEstimate }
    func currency(_ metric: EarningsConsensusMetric) -> String? { metric == .eps ? epsCurrency : revenueCurrency }

    /// Equal apart from the time it was taken.
    func sameValues(_ other: EarningsConsensusSnapshot) -> Bool {
        var a = self
        a.takenAt = other.takenAt
        return a == other
    }

    /// Decodes one array element; a malformed snapshot becomes nil instead of failing the whole entry.
    struct Lossy: Decodable {
        let value: EarningsConsensusSnapshot?
        init(from decoder: Decoder) throws { value = try? EarningsConsensusSnapshot(from: decoder) }
    }
}

extension EarningsConsensusSnapshot {
    private enum CodingKeys: String, CodingKey {
        case takenAt, epsEstimate, epsCurrency, revenueEstimate, revenueCurrency, epsAnalysts, revenueAnalysts, epsTrend
    }

    /// `takenAt` accepts an ISO 8601 timestamp or a plain yyyy-MM-dd day (midnight UTC).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let date = try? c.decode(Date.self, forKey: .takenAt) {
            takenAt = date
        } else if let text = try? c.decode(String.self, forKey: .takenAt), let date = EarningsDay.date(text) {
            takenAt = date
        } else {
            throw DecodingError.dataCorruptedError(forKey: .takenAt, in: c, debugDescription: "takenAt must be ISO 8601 or yyyy-MM-dd")
        }
        epsEstimate = try c.decodeIfPresent(Double.self, forKey: .epsEstimate)
        epsCurrency = try c.decodeIfPresent(String.self, forKey: .epsCurrency)
        revenueEstimate = try c.decodeIfPresent(Double.self, forKey: .revenueEstimate)
        revenueCurrency = try c.decodeIfPresent(String.self, forKey: .revenueCurrency)
        epsAnalysts = (try? c.decodeIfPresent(Int.self, forKey: .epsAnalysts)) ?? nil
        revenueAnalysts = (try? c.decodeIfPresent(Int.self, forKey: .revenueAnalysts)) ?? nil
        epsTrend = (try? c.decodeIfPresent(EarningsEpsTrend.self, forKey: .epsTrend)) ?? nil
    }
}

// MARK: - Changes

/// One consensus change. Both ends are the same entry and the same currency.
struct EarningsEstimateChange: Hashable, Sendable {
    enum Source: Hashable, Sendable {
        /// The supplied EPS trend: the span is the supplier's nominal window.
        case trend
        /// Two local pre-report snapshots: the span is their actual distance.
        case local
    }

    enum Direction: Hashable, Sendable { case up, down, flat }

    var source: Source
    /// Nominal window in days: 7, 30, 60 or 90.
    var window: Int
    var from: Double
    var to: Double
    /// Actual span in seconds (nominal for the trend).
    var span: TimeInterval
    /// Start snapshot time; unknown for the trend.
    var fromAt: Date?
    var toAt: Date?
    var currency: String?

    var difference: Double { to - from }

    var direction: Direction {
        let d = to - from
        if abs(d) <= 1e-9 * max(1, abs(from)) { return .flat }
        return d > 0 ? .up : .down
    }

    /// Relative change. A loss or near-zero estimate at either end makes a percentage meaningless: nil, show the difference only.
    var ratio: Double? {
        guard from >= 0.01, to >= 0.01 else { return nil }
        return (to - from) / from
    }

    var spanDays: Int { Int((span / 86400).rounded()) }
}

/// Why a change could not be computed. Never replaced by a made-up number.
enum EarningsConsensusGap: Hashable, Sendable {
    case noSnapshot
    case noLatestValue
    case currencyUnknown
    case currencyMismatch(from: String?, to: String)
    case shortHistory(span: TimeInterval, window: Int)
    case trendMissing7
}

enum EarningsConsensusLine: Hashable, Sendable {
    case change(EarningsEstimateChange)
    case unavailable(EarningsConsensusGap)

    var change: EarningsEstimateChange? {
        if case let .change(c) = self { return c }
        return nil
    }
}

enum EarningsTrendProblem: Error, Hashable, Sendable {
    /// No EPS estimate to check the trend's current value against.
    case noEstimate
    /// The trend's current value does not match the EPS estimate.
    case mismatch
    /// The trend is in a different currency from the EPS estimate.
    case currency
}

enum EarningsConsensusNote: Hashable, Sendable {
    case trendRejected(EarningsTrendProblem)
    case lossOnlyDifference
    case thinCoverage(Int)
    case ignoredAfterReport(Int)
    case ignoredFuture(Int)
    case trendOutsideWindow
    case estimateFromSnapshot(EarningsConsensusMetric, Date)
}

/// Pre-report consensus picture for one entry.
struct EarningsConsensusSummary: Hashable, Sendable {
    /// Exclusive pre-report boundary for a frozen result or schedule.
    var frozenAt: Date?
    /// Time of the latest usable snapshot.
    var asOf: Date?
    var eps: [EarningsConsensusLine]
    var revenue: [EarningsConsensusLine]
    var epsAnalysts: Int?
    var revenueAnalysts: Int?
    var counts: EarningsRevisionCounts?
    /// EPS changes come from the checked, supplied trend rather than local snapshots.
    var epsFromTrend: Bool
    var notes: [EarningsConsensusNote]
    /// Usable pre-report snapshots, ascending.
    var snapshots: [EarningsConsensusSnapshot]
}

enum EarningsSnapshotOutcome: Hashable, Sendable {
    case recorded, unchanged, notNewer, afterReport, reported, noEstimate

    func message(chinese: Bool) -> String {
        switch self {
        case .recorded: chinese ? "已记录当前预期快照。" : "Recorded a snapshot of the current estimates."
        case .unchanged: chinese ? "预期与最近一次快照相同，20 小时内不重复记录。" : "Same values as the last snapshot; not repeated within 20 hours."
        case .notNewer: chinese ? "已有同一时间或更晚的快照。" : "A snapshot at the same time or later already exists."
        case .afterReport: chinese ? "报告日已开始，之后的值不能当作发布前预期。" : "The report day has begun; later values cannot count as pre-report consensus."
        case .reported: chinese ? "已有实际结果，不再记录发布前快照。" : "A result is recorded; pre-report snapshots are closed."
        case .noEstimate: chinese ? "没有每股收益或营收预期可记录。" : "There is no EPS or revenue estimate to record."
        }
    }
}

// MARK: - Rules

enum EarningsConsensus {
    static let maxSnapshots = 200
    /// Polling and manual entry jitter: a snapshot 6.5 days old still starts the 7-day window.
    static let tolerance: TimeInterval = 12 * 3600
    static let localWindows = [7, 30]
    /// Fewer analysts than this make a change less meaningful.
    static let thinCoverage = 3
    /// An unchanged snapshot is recorded again only after this long, as evidence the value was seen.
    static let cadence: TimeInterval = 20 * 3600
    /// Tracking entries keep every snapshot from the last 40 days plus the ones changes are computed from.
    static let trackingKeep: TimeInterval = 40 * 86400
    /// `day` is exchange-local with no time zone; UTC+14 is the earliest a calendar day can begin anywhere.
    static let earliestOffset: TimeInterval = 14 * 3600

    /// The earliest instant the exchange-local report day can begin. Snapshots at or after it are not pre-report.
    static func reportCutoff(_ day: String) -> Date? {
        EarningsDay.date(day).map { $0.addingTimeInterval(-earliestOffset) }
    }

    /// Only a completed publication can establish that a same-day snapshot preceded the result.
    static func publication(_ event: EarningsEvent, now: Date) -> Date? {
        guard event.isReported, !event.callOnly, let at = event.reportedTime?.instant, at <= now else { return nil }
        return at
    }

    static func comparisonCutoff(_ event: EarningsEvent, now: Date) -> Date? {
        publication(event, now: now) ?? reportCutoff(event.day)
    }

    static func isFrozen(_ e: EarningsEvent, now: Date) -> Bool {
        e.isReported || (reportCutoff(e.day).map { now >= $0 } ?? false)
    }

    /// Snapshots before `cutoff`, ascending, one per instant (the later duplicate wins).
    static func usable(_ snapshots: [EarningsConsensusSnapshot], before cutoff: Date?) -> [EarningsConsensusSnapshot] {
        var out: [EarningsConsensusSnapshot] = []
        for s in snapshots.filter({ s in cutoff.map { s.takenAt < $0 } ?? true }).sorted(by: { $0.takenAt < $1.takenAt }) {
            if out.last?.takenAt == s.takenAt { out.removeLast() }
            out.append(s)
        }
        return out
    }

    /// nil when there is no trend; otherwise the trend or why it cannot be used.
    static func check(_ trend: EarningsEpsTrend?, estimate: Double?, currency: String?) -> Result<EarningsEpsTrend, EarningsTrendProblem>? {
        guard let trend else { return nil }
        guard let estimate else { return .failure(.noEstimate) }
        guard EarningsEpsTrend.agrees(trend.current, estimate) else { return .failure(.mismatch) }
        if let t = trend.currency, let c = currency, t != c { return .failure(.currency) }
        return .success(trend)
    }

    /// The pre-report consensus picture, or nil when the entry has no consensus detail at all.
    struct CompanyRevision {
        let metric: EarningsConsensusMetric
        let changes: [EarningsEstimateChange]
        let asOf: Date
    }

    /// Each metric has its own endpoint. An imported EPS trend can be newer than the revenue snapshot.
    static func companyRevisions(_ event: EarningsEvent, now: Date) -> [CompanyRevision] {
        guard event.hasReleaseDay, let cutoff = comparisonCutoff(event, now: now) else { return [] }
        guard let summary = summary(for: event, now: now) else { return [] }
        return [EarningsConsensusMetric.eps, .revenue].compactMap { metric in
            let lines = metric == .eps ? summary.eps : summary.revenue
            let changes = lines.compactMap(\.change)
            guard let at = changes.first?.toAt, at <= now, at < cutoff else { return nil }
            return CompanyRevision(metric: metric, changes: changes, asOf: at)
        }
    }

    static func summary(for event: EarningsEvent, now: Date) -> EarningsConsensusSummary? {
        let cutoff = comparisonCutoff(event, now: now)
        var e = event
        var notes: [EarningsConsensusNote] = []
        let beforeReport = event.consensus.filter { s in cutoff.map { s.takenAt < $0 } ?? true }
        let ignored = event.consensus.count - beforeReport.count
        e.consensus = beforeReport.filter { $0.takenAt <= now }
        let future = beforeReport.count - e.consensus.count
        if future > 0 { notes.append(.ignoredFuture(future)) }
        if e.epsTrend != nil && (e.updatedAt > now || e.updatedAt.timeIntervalSince1970 <= 0 || (cutoff.map { e.updatedAt >= $0 } ?? false)) {
            e.epsTrend = nil
            notes.append(.trendOutsideWindow)
        }
        let pts = usable(e.consensus, before: nil)
        let latest = pts.last

        var trend: (value: EarningsEpsTrend, at: Date?, currency: String?)?
        switch check(e.epsTrend, estimate: e.epsEstimate, currency: e.epsCurrencyCode) {
        case .success(let t)?: if !t.isEmpty { trend = (t, e.updatedAt.timeIntervalSince1970 > 0 ? e.updatedAt : nil, e.epsCurrencyCode) }
        case .failure(let problem)?: notes.append(.trendRejected(problem))
        case nil: break
        }
        if trend == nil, let latest {
            switch check(latest.epsTrend, estimate: latest.epsEstimate, currency: latest.epsCurrency) {
            case .success(let t)?: if !t.isEmpty { trend = (t, latest.takenAt, latest.epsCurrency) }
            case .failure(let problem)?: if !notes.contains(.trendRejected(problem)) { notes.append(.trendRejected(problem)) }
            case nil: break
            }
        }

        var eps: [EarningsConsensusLine] = []
        if let trend {
            if trend.value.d7 == nil { eps.append(.unavailable(.trendMissing7)) }
            for (window, value) in trend.value.points {
                eps.append(.change(EarningsEstimateChange(source: .trend, window: window, from: value, to: trend.value.current,
                                                          span: Double(window) * 86400, fromAt: nil, toAt: trend.at,
                                                          currency: trend.value.currency ?? trend.currency)))
            }
        } else {
            eps = localLines(pts, .eps)
        }
        let revenue = localLines(pts, .revenue)

        let epsAnalysts = e.epsAnalysts ?? latest?.epsAnalysts
        let revenueAnalysts = e.revenueAnalysts ?? latest?.revenueAnalysts
        let counts = e.revisionCounts.flatMap { $0.isEmpty ? nil : $0 }
        guard ignored > 0 || !pts.isEmpty || trend != nil || !notes.isEmpty || epsAnalysts != nil || revenueAnalysts != nil || counts != nil else { return nil }

        if (eps + revenue).compactMap(\.change).contains(where: { $0.ratio == nil }) { notes.append(.lossOnlyDifference) }
        if let n = [epsAnalysts, revenueAnalysts].compactMap({ $0 }).min(), n < thinCoverage { notes.append(.thinCoverage(n)) }
        if ignored > 0 { notes.append(.ignoredAfterReport(ignored)) }
        for metric in [EarningsConsensusMetric.eps, .revenue] {
            if let filled = preReportEstimate(e, metric, now: now) { notes.append(.estimateFromSnapshot(metric, filled.at)) }
        }
        return EarningsConsensusSummary(
            frozenAt: isFrozen(e, now: now) ? cutoff : nil, asOf: latest?.takenAt ?? trend?.at,
            eps: eps, revenue: revenue, epsAnalysts: epsAnalysts, revenueAnalysts: revenueAnalysts, counts: counts,
            epsFromTrend: trend != nil, notes: notes, snapshots: pts)
    }

    /// Local changes ending at the latest snapshot. The start for each window is the latest snapshot at least
    /// that many days older (with 12 hours of slack) that has a value. Unknown or different currencies are not
    /// compared; a 30-day start equal to the 7-day start is not repeated.
    static func localLines(_ pts: [EarningsConsensusSnapshot], _ metric: EarningsConsensusMetric) -> [EarningsConsensusLine] {
        guard let latest = pts.last else { return [.unavailable(.noSnapshot)] }
        guard let to = latest.value(metric) else { return [.unavailable(.noLatestValue)] }
        guard let currency = latest.currency(metric) else { return [.unavailable(.currencyUnknown)] }
        var lines: [EarningsConsensusLine] = []
        var used: Set<Date> = []
        for window in localWindows {
            let target = latest.takenAt.addingTimeInterval(-Double(window) * 86400 + tolerance)
            guard let base = pts.last(where: { $0.takenAt <= target && $0.value(metric) != nil }) else {
                if window == localWindows[0] {
                    let first = pts.first { $0.value(metric) != nil }?.takenAt ?? latest.takenAt
                    lines.append(.unavailable(.shortHistory(span: latest.takenAt.timeIntervalSince(first), window: window)))
                }
                break
            }
            guard used.insert(base.takenAt).inserted, let from = base.value(metric) else { continue }
            guard base.currency(metric) == currency else {
                lines.append(.unavailable(.currencyMismatch(from: base.currency(metric), to: currency)))
                break
            }
            lines.append(.change(EarningsEstimateChange(source: .local, window: window, from: from, to: to,
                                                        span: latest.takenAt.timeIntervalSince(base.takenAt),
                                                        fromAt: base.takenAt, toAt: latest.takenAt, currency: currency)))
        }
        return lines
    }

    /// The snapshots a change computation can read: first and latest, and each window's start, per metric.
    static func essential(_ pts: [EarningsConsensusSnapshot]) -> [EarningsConsensusSnapshot] {
        let sorted = usable(pts, before: nil)
        guard let latest = sorted.last else { return [] }
        var keep: Set<Date> = [latest.takenAt]
        if let first = sorted.first { keep.insert(first.takenAt) }
        for metric in [EarningsConsensusMetric.eps, .revenue] {
            if let first = sorted.first(where: { $0.value(metric) != nil }) { keep.insert(first.takenAt) }
            if let last = sorted.last(where: { $0.value(metric) != nil }) { keep.insert(last.takenAt) }
            for window in localWindows {
                let target = latest.takenAt.addingTimeInterval(-Double(window) * 86400 + tolerance)
                if let base = sorted.last(where: { $0.takenAt <= target && $0.value(metric) != nil }) { keep.insert(base.takenAt) }
            }
        }
        return sorted.filter { keep.contains($0.takenAt) }
    }

    /// Reserve the comparison bases and the latest value of each metric before filling spare slots.
    /// Input is already ordered and unique. Reserve both boundaries so correcting a publication time
    /// back to a date-only record does not discard the conservative comparison.
    private static func bounded(_ sorted: [EarningsConsensusSnapshot], event: EarningsEvent? = nil,
                                now: Date = .now) -> [EarningsConsensusSnapshot] {
        guard sorted.count > maxSnapshots else { return sorted }
        var keep = Set(essential(sorted).map(\.takenAt))
        if let event {
            let cutoffs = Set([reportCutoff(event.day), event.isReported ? event.reportedTime?.instant : nil].compactMap { $0 })
            for cutoff in cutoffs {
                let prior = sorted.prefix { $0.takenAt < cutoff }
                keep.formUnion(essential(Array(prior)).map(\.takenAt))
                if now < cutoff {
                    keep.formUnion(essential(Array(prior.prefix { $0.takenAt <= now })).map(\.takenAt))
                }
            }
        }
        for point in sorted.reversed() {
            if keep.count >= maxSnapshots { break }
            keep.insert(point.takenAt)
        }
        return sorted.filter { keep.contains($0.takenAt) }
    }

    /// Bounded history for an entry still being tracked: the last 40 days plus the essential snapshots,
    /// so the computed changes stay identical.
    static func pruned(_ history: [EarningsConsensusSnapshot]) -> [EarningsConsensusSnapshot] {
        let sorted = usable(history, before: nil)
        guard let latest = sorted.last?.takenAt else { return [] }
        let keep = Set(essential(sorted).map(\.takenAt))
        return bounded(sorted.filter { keep.contains($0.takenAt) || latest.timeIntervalSince($0.takenAt) <= trackingKeep })
    }

    /// Adds `s` unless it is at or after the cutoff, not newer than the latest, or unchanged within the cadence.
    static func recorded(_ history: [EarningsConsensusSnapshot], _ s: EarningsConsensusSnapshot, cutoff: Date?) -> [EarningsConsensusSnapshot] {
        if let cutoff, s.takenAt >= cutoff { return history }
        if let last = history.max(by: { $0.takenAt < $1.takenAt }) {
            guard s.takenAt > last.takenAt else { return history }
            if last.sameValues(s), s.takenAt.timeIntervalSince(last.takenAt) < cadence { return history }
        }
        return history + [s]
    }

    /// The entry's current estimates as a snapshot taken at `at` (whole seconds), or nil without any estimate.
    static func snapshot(of e: EarningsEvent, at: Date) -> EarningsConsensusSnapshot? {
        guard e.epsEstimate != nil || e.revenueEstimate != nil else { return nil }
        return EarningsConsensusSnapshot(
            takenAt: Date(timeIntervalSince1970: floor(at.timeIntervalSince1970)),
            epsEstimate: e.epsEstimate, epsCurrency: e.epsEstimate == nil ? nil : e.epsCurrencyCode,
            revenueEstimate: e.revenueEstimate, revenueCurrency: e.revenueEstimate == nil ? nil : e.revenueCurrencyCode,
            epsAnalysts: e.epsAnalysts, revenueAnalysts: e.revenueAnalysts,
            epsTrend: e.epsEstimate == nil ? nil : e.epsTrend)
    }

    /// Records the current estimates as a pre-report snapshot taken at `at`.
    static func record(_ e: EarningsEvent, at: Date) -> (event: EarningsEvent, outcome: EarningsSnapshotOutcome) {
        if e.isReported { return (e, .reported) }
        guard let s = snapshot(of: e, at: at) else { return (e, .noEstimate) }
        guard let cutoff = reportCutoff(e.day), s.takenAt < cutoff else { return (e, .afterReport) }
        let next = recorded(e.consensus, s, cutoff: cutoff)
        guard next.count != e.consensus.count else {
            return (e, e.consensus.allSatisfy { $0.takenAt < s.takenAt } ? .unchanged : .notNewer)
        }
        var out = e
        out.consensus = pruned(next)
        return (out, .recorded)
    }

    /// Automatic capture after an import, fetch or edit: the current estimates become a snapshot dated by
    /// `updatedAt`. Entries without a plausible `updatedAt` (missing, or in the future) are left alone.
    static func captured(_ e: EarningsEvent, now: Date) -> EarningsEvent {
        guard e.updatedAt.timeIntervalSince1970 > 0, e.updatedAt <= now.addingTimeInterval(300) else { return e }
        return record(e, at: e.updatedAt).event
    }

    /// For a reported metric with no estimate: the latest pre-report snapshot value in the same currency.
    static func preReportEstimate(_ e: EarningsEvent, _ metric: EarningsConsensusMetric, now: Date = .now) -> (value: Double, at: Date)? {
        let actual = metric == .eps ? e.epsActual : e.revenueActual
        let estimate = metric == .eps ? e.epsEstimate : e.revenueEstimate
        let currency = metric == .eps ? e.epsCurrencyCode : e.revenueCurrencyCode
        guard actual != nil, estimate == nil,
              let s = usable(e.consensus, before: comparisonCutoff(e, now: now)).last(where: { $0.takenAt <= now && $0.value(metric) != nil }),
              s.currency(metric) == currency, let value = s.value(metric) else { return nil }
        return (value, s.takenAt)
    }

    /// A display copy with missing estimates filled from pre-report snapshots. Stored data is not changed.
    static func attached(_ e: EarningsEvent, now: Date = .now) -> EarningsEvent {
        var out = e
        if let filled = preReportEstimate(e, .eps, now: now) { out.epsEstimate = filled.value }
        if let filled = preReportEstimate(e, .revenue, now: now) { out.revenueEstimate = filled.value }
        return out
    }

    /// True when `e` supplies anything for the metric, so its currency is meant for that metric.
    static func supplies(_ e: EarningsEvent, _ metric: EarningsConsensusMetric) -> Bool {
        switch metric {
        case .eps: e.epsEstimate != nil || e.epsActual != nil || e.epsTrend != nil || e.epsCurrency != nil
        case .revenue: e.revenueEstimate != nil || e.revenueActual != nil || e.revenueCurrency != nil
        }
    }

    // MARK: Normalization

    private static func finite(_ v: Double?) -> Double? { v.flatMap { $0.isFinite ? $0 : nil } }

    /// A trend with a non-finite current value or an invalid currency code is dropped.
    static func cleanTrend(_ trend: EarningsEpsTrend?) -> EarningsEpsTrend? {
        guard let trend, trend.current.isFinite else { return nil }
        var out = trend
        if let raw = trend.currency {
            guard let code = EarningsCodec.cleanCurrency(raw) else { return nil }
            out.currency = code
        }
        out.d7 = finite(trend.d7)
        out.d30 = finite(trend.d30)
        out.d60 = finite(trend.d60)
        out.d90 = finite(trend.d90)
        return out
    }

    /// Analyst counts below 1 mean "unknown".
    static func cleanAnalysts(_ n: Int?) -> Int? { n.flatMap { (1...100_000).contains($0) ? $0 : nil } }

    static func cleanCounts(_ counts: EarningsRevisionCounts?) -> EarningsRevisionCounts? {
        guard let counts else { return nil }
        func ok(_ n: Int?) -> Int? { n.flatMap { (0...100_000).contains($0) ? $0 : nil } }
        let out = EarningsRevisionCounts(upLast7Days: ok(counts.upLast7Days), downLast7Days: ok(counts.downLast7Days),
                                         upLast30Days: ok(counts.upLast30Days), downLast30Days: ok(counts.downLast30Days))
        return out.isEmpty ? nil : out
    }

    /// Finite values, valid or unknown currencies, at least one estimate, one snapshot per instant (the later
    /// one wins), ascending, at most `maxSnapshots`.
    static func cleanSnapshots(_ list: [EarningsConsensusSnapshot], event: EarningsEvent? = nil, now: Date = .now) -> [EarningsConsensusSnapshot] {
        var byTime: [Date: EarningsConsensusSnapshot] = [:]
        for raw in list {
            let t = raw.takenAt.timeIntervalSince1970
            guard t.isFinite, t > 0 else { continue }
            var s = raw
            s.epsEstimate = finite(raw.epsEstimate)
            s.revenueEstimate = finite(raw.revenueEstimate)
            s.epsCurrency = s.epsEstimate == nil ? nil : raw.epsCurrency.flatMap(EarningsCodec.cleanCurrency)
            s.revenueCurrency = s.revenueEstimate == nil ? nil : raw.revenueCurrency.flatMap(EarningsCodec.cleanCurrency)
            s.epsAnalysts = cleanAnalysts(raw.epsAnalysts)
            s.revenueAnalysts = cleanAnalysts(raw.revenueAnalysts)
            s.epsTrend = cleanTrend(raw.epsTrend)
            guard s.epsEstimate != nil || s.revenueEstimate != nil else { continue }
            byTime[s.takenAt] = s
        }
        return bounded(byTime.values.sorted { $0.takenAt < $1.takenAt }, event: event, now: now)
    }

    /// Import and fetch merge of snapshot lists: incoming wins at the same instant.
    static func union(_ old: [EarningsConsensusSnapshot], _ new: [EarningsConsensusSnapshot], event: EarningsEvent? = nil, now: Date = .now) -> [EarningsConsensusSnapshot] {
        cleanSnapshots(old + new, event: event, now: now)
    }
}

// MARK: - Text

/// Bilingual text for consensus lines. Directions use neutral words; red and green stay reserved for prices.
enum EarningsConsensusText {
    private static let us = Locale(identifier: "en_US")

    /// EPS with 2 to 4 decimals; revenue abbreviated (K/M/B/T or 万/亿/万亿). No currency.
    static func value(_ v: Double, _ metric: EarningsConsensusMetric, chinese: Bool) -> String {
        switch metric {
        case .eps:
            return v.formatted(.number.grouping(.never).precision(.fractionLength(2...4)).locale(us))
        case .revenue:
            let a = abs(v)
            let steps: [(Double, String)] = chinese ? [(1e12, "万亿"), (1e8, "亿"), (1e4, "万")] : [(1e12, "T"), (1e9, "B"), (1e6, "M"), (1e3, "K")]
            let sign = v < 0 ? "-" : ""
            for (scale, unit) in steps where a >= scale { return sign + String(format: "%.2f", a / scale) + unit }
            return sign + String(format: "%.0f", a)
        }
    }

    static func span(_ c: EarningsEstimateChange, chinese: Bool) -> String {
        switch c.source {
        case .trend:
            return chinese ? "近 \(c.window) 天" : "Last \(c.window) days"
        case .local:
            if c.span < 86400 {
                let hours = max(1, Int((c.span / 3600).rounded()))
                return chinese ? "本机 \(hours) 小时" : "Local \(hours) h"
            }
            return chinese ? "本机 \(c.spanDays) 天" : "Local \(c.spanDays) " + (c.spanDays == 1 ? "day" : "days")
        }
    }

    static func delta(_ c: EarningsEstimateChange, _ metric: EarningsConsensusMetric, chinese: Bool) -> String {
        if let r = c.ratio { return String(format: "%+.1f%%", r * 100) }
        let d = (c.difference >= 0 ? "+" : "") + value(c.difference, metric, chinese: chinese)
        return chinese ? "差 \(d)" : "diff \(d)"
    }

    /// "Last 7 days 1.20→1.25 USD +4.2% · Last 30 days +13.6%"; a line that cannot be computed shows its reason.
    static func line(_ lines: [EarningsConsensusLine], _ metric: EarningsConsensusMetric, chinese: Bool) -> String {
        guard !lines.isEmpty else { return chinese ? "没有快照" : "No snapshots" }
        var parts: [String] = []
        var full = false
        for line in lines {
            switch line {
            case .change(let c):
                if full {
                    parts.append("\(span(c, chinese: chinese)) \(delta(c, metric, chinese: chinese))")
                } else {
                    full = true
                    let currency = c.currency.map { " " + $0 } ?? ""
                    parts.append("\(span(c, chinese: chinese)) \(value(c.from, metric, chinese: chinese))→\(value(c.to, metric, chinese: chinese))\(currency) \(delta(c, metric, chinese: chinese))")
                }
            case .unavailable(let gap):
                parts.append(self.gap(gap, metric, chinese: chinese))
            }
        }
        return parts.joined(separator: " · ")
    }

    static func gap(_ gap: EarningsConsensusGap, _ metric: EarningsConsensusMetric, chinese: Bool) -> String {
        let name = metric.label(chinese: chinese)
        switch gap {
        case .noSnapshot:
            return chinese ? "没有发布前快照" : "No pre-report snapshot"
        case .noLatestValue:
            return chinese ? "最新快照没有\(name)预期" : "Latest snapshot has no \(name) estimate"
        case .currencyUnknown:
            return chinese ? "\(name)预期币种未知，不比较" : "\(name) estimate currency unknown, not compared"
        case .currencyMismatch(let from, let to):
            return chinese ? "\(name)预期币种不一致（\(from ?? "未知") → \(to)），不比较"
                           : "\(name) estimate currency differs (\(from ?? "unknown") → \(to)), not compared"
        case .shortHistory(let span, let window):
            if span < 86400 {
                return chinese ? "本机只有不到 1 天的发布前快照，不足 \(window) 天" : "Less than 1 day of pre-report snapshots, \(window) days needed"
            }
            let days = Int((span / 86400).rounded(.down))
            return chinese ? "本机快照只跨 \(days) 天，不足 \(window) 天"
                           : "Snapshots span only \(days) " + (days == 1 ? "day" : "days") + ", \(window) needed"
        case .trendMissing7:
            return chinese ? "趋势没有 7 天前的值" : "The trend has no 7-day-ago value"
        }
    }

    static func note(_ note: EarningsConsensusNote, chinese: Bool, zone: TimeZone = .current) -> String {
        switch note {
        case .trendRejected(.mismatch):
            return chinese ? "提供的 EPS 趋势当前值与每股收益预期对不上，未采用，EPS 改用本机快照。"
                           : "The supplied EPS trend's current value does not match the EPS estimate, so it is not used; EPS changes come from local snapshots."
        case .trendRejected(.noEstimate):
            return chinese ? "没有每股收益预期，无法核对提供的 EPS 趋势，未采用。"
                           : "The supplied EPS trend cannot be checked without an EPS estimate, so it is not used."
        case .trendRejected(.currency):
            return chinese ? "提供的 EPS 趋势与每股收益预期币种不同，未采用。"
                           : "The supplied EPS trend is in a different currency from the EPS estimate, so it is not used."
        case .lossOnlyDifference:
            return chinese ? "亏损或接近 0 的预期只写差额，不算百分比。" : "Loss or near-zero estimates show the difference only, not a percentage."
        case .thinCoverage(let n):
            return chinese ? "分析师少于 \(EarningsConsensus.thinCoverage) 位（\(n) 位），变化参考性有限。"
                           : "Fewer than \(EarningsConsensus.thinCoverage) analysts (\(n)); changes carry limited weight."
        case .ignoredFuture(let n):
            return chinese ? "已忽略 \(n) 条晚于查看时刻的快照。" : "Ignored \(n) snapshot(s) later than the viewing time."
        case .trendOutsideWindow:
            return chinese ? "每股收益趋势缺少有效的发布前时间，或晚于查看时刻，未采用。" : "Excluded the EPS trend because its timestamp is missing, outside the pre-report period or later than the viewing time."
        case .ignoredAfterReport(let n):
            return chinese ? "已忽略 \(n) 条达到或晚于冻结时刻的快照。" : "Ignored \(n) snapshot(s) at or after the cutoff."
        case .estimateFromSnapshot(let metric, let at):
            let day = EarningsFormat.dayShort(EarningsDay.string(at, in: zone), chinese: chinese)
            return chinese ? "\(metric.label(chinese: true))预期取自 \(day) 的发布前快照（原条目未填）。"
                           : "The \(metric.label(chinese: false)) estimate comes from the pre-report snapshot of \(day) (the entry had none)."
        }
    }

    static func direction(_ d: EarningsEstimateChange.Direction?, chinese: Bool) -> String {
        switch d {
        case .up?: chinese ? "上调" : "Raised"
        case .down?: chinese ? "下调" : "Cut"
        case .flat?: chinese ? "未变" : "Unchanged"
        case nil: chinese ? "不比较" : "Not compared"
        }
    }

    static func analysts(eps: Int?, revenue: Int?, chinese: Bool) -> String {
        let parts = [eps.map { chinese ? "每股收益 \($0) 位" : "EPS \($0)" }, revenue.map { chinese ? "营收 \($0) 位" : "revenue \($0)" }].compactMap { $0 }
        guard !parts.isEmpty else { return chinese ? "分析师数未知" : "Analyst count unknown" }
        return (chinese ? "分析师：" : "Analysts: ") + parts.joined(separator: chinese ? "、" : ", ")
    }

    /// "Last 7 days: 3 raised · 1 cut". nil when neither count for the window was supplied.
    static func counts(_ c: EarningsRevisionCounts, window: Int, chinese: Bool) -> String? {
        let (up, down) = window == 7 ? (c.upLast7Days, c.downLast7Days) : (c.upLast30Days, c.downLast30Days)
        guard up != nil || down != nil else { return nil }
        func n(_ v: Int?) -> String { v.map(String.init) ?? "—" }
        return chinese ? "近 \(window) 天：上调 \(n(up)) · 下调 \(n(down))" : "Last \(window) days: \(n(up)) raised · \(n(down)) cut"
    }
}
