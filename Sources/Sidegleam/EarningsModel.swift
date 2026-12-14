import Foundation
import Observation

// Earnings calendar domain: values, JSON codec, merge rules, local store and the
// opt-in Twelve Data provider. Nothing in this file performs I/O until a caller
// asks for it. Independent of research and of the demo dashboard.
//
// Units: EPS is per share in `currency` exactly as supplied (GAAP vs adjusted basis is
// not known). Revenue is in whole currency units. A nil value means "not supplied".

// MARK: - Values

enum EarningsSession: String, Codable, Sendable, CaseIterable {
    case beforeOpen, duringMarket, afterClose, unknown

    func label(chinese: Bool) -> String {
        switch self {
        case .beforeOpen: chinese ? "盘前" : "Before open"
        case .duringMarket: chinese ? "盘中" : "During market"
        case .afterClose: chinese ? "盘后" : "After close"
        case .unknown: chinese ? "交易时段未定" : "Session unknown"
        }
    }
}

enum EarningsSource: String, Codable, Sendable {
    case manual, imported, twelveData, sample

    func label(chinese: Bool) -> String {
        switch self {
        case .manual: chinese ? "手动录入" : "Manual"
        case .imported: chinese ? "JSON 导入" : "JSON import"
        case .twelveData: "Twelve Data"
        case .sample: chinese ? "合成示例" : "Synthetic sample"
        }
    }
}

/// Estimates as they stood on `asOf` (yyyy-MM-dd), before a later change replaced them.
struct EarningsRevision: Codable, Hashable, Sendable {
    var asOf: String
    var epsEstimate: Double?
    var revenueEstimate: Double?
}

enum EarningsVerdict: String, Codable, Sendable { case beat, miss, inline }

enum EarningsOutcome: Sendable, Equatable {
    case beat, miss, inline
    /// Not reported yet and the date is today or later.
    case upcoming
    /// The date has passed but no actual value was recorded.
    case awaiting
    case callOnly
    case stale
    /// Reported, but there is no estimate to compare against.
    case noEstimate

    func label(chinese: Bool) -> String {
        switch self {
        case .beat: chinese ? "超预期" : "Beat"
        case .miss: chinese ? "不及预期" : "Miss"
        case .inline: chinese ? "符合预期" : "In line"
        case .upcoming: chinese ? "待发布" : "Upcoming"
        case .callOnly: chinese ? "仅会议" : "Call only"
        case .stale: chinese ? "日期失效" : "Stale date"
        case .awaiting: chinese ? "缺少结果" : "No result"
        case .noEstimate: chinese ? "无预期" : "No estimate"
        }
    }
}

enum EarningsCertainty: String, Codable, CaseIterable, Sendable {
    case unknown, estimated, recorded, stale
    case confirmed = "issuer-confirmed"

    func label(_ chinese: Bool) -> String {
        switch self {
        case .unknown: chinese ? "未核实" : "Unverified"
        case .estimated: chinese ? "预估" : "Estimated"
        case .stale: chinese ? "日期已失效" : "Stale date"
        case .recorded: chinese ? "已记录" : "Recorded"
        case .confirmed: chinese ? "发行方已确认" : "Issuer-confirmed"
        }
    }
}

struct EarningsCallOrigin: Codable, Hashable, Sendable {
    let source: EarningsSource
    let updatedAt: Date
    let moment: EarningsMoment
}

struct EarningsEvent: Codable, Identifiable, Hashable, Sendable {
    var symbol: String
    var companyTarget: String? {
        guard source != .sample, EarningsCodec.cleanSymbol(symbol) == symbol else { return nil }
        return symbol
    }
    /// Exchange day for reports. Standalone calls sort by their source day and omit day on disk.
    var day: String
    var callOnly = false
    var session: EarningsSession = .unknown
    var fiscalPeriod: String?
    var researchID: String? = nil
    var checkedAt: Date? = nil
    var callOrigin: EarningsCallOrigin? = nil
    var dateStatus: EarningsCertainty? = nil
    var callStatus: EarningsCertainty? = nil
    var releaseTime: EarningsMoment? = nil
    var callTime: EarningsMoment? = nil
    var reportedTime: EarningsMoment? = nil
    var currency: String = "USD"
    var epsEstimate: Double?
    var epsActual: Double?
    var revenueEstimate: Double?
    var revenueActual: Double?
    /// Older estimate snapshots, ascending by `asOf`. The current estimate is not repeated here.
    var revisions: [EarningsRevision] = []
    var source: EarningsSource = .manual
    var updatedAt: Date
    /// Per-metric currency. nil means the entry's `currency`. EPS and revenue may differ, for example EPS per
    /// depositary share in USD and revenue in the issuer's home currency. Never converted.
    var epsCurrency: String? = nil
    var revenueCurrency: String? = nil
    /// Supplied consensus EPS trend for this report. See EarningsConsensus.swift.
    var epsTrend: EarningsEpsTrend? = nil
    /// Analysts behind the EPS and revenue consensus. nil means unknown.
    var epsAnalysts: Int? = nil
    var revenueAnalysts: Int? = nil
    /// Analyst EPS revisions up and down over the last 7 and 30 days.
    var revisionCounts: EarningsRevisionCounts? = nil
    /// Timestamped pre-report consensus snapshots, ascending by `takenAt`.
    var consensus: [EarningsConsensusSnapshot] = []

    var id: String { symbol + (callOnly ? "|call|" : "|") + day }
    var hasReleaseDay: Bool { !callOnly && !staleDate }

    var epsCurrencyCode: String { epsCurrency ?? currency }
    var revenueCurrencyCode: String { revenueCurrency ?? currency }

    mutating func retainLocalEvidence(from prior: EarningsEvent) {
        let sameReport = symbol == prior.symbol && fiscalPeriod == prior.fiscalPeriod
        checkedAt = sameReport && hasReleaseDay && day == prior.day && dateStatus == prior.dateStatus &&
            session == prior.session && releaseTime == prior.releaseTime ? prior.checkedAt : nil
        callOrigin = sameReport && callTime?.instant == prior.callTime?.instant && callStatus == prior.callStatus
            ? prior.callOrigin : nil
    }

    var isReported: Bool { epsActual != nil || revenueActual != nil }
    var staleDate: Bool { dateStatus == .stale }

    func outcome(today: String, now: Date? = nil) -> EarningsOutcome {
        if let actual = epsActual {
            switch EarningsMath.verdict(actual: actual, estimate: epsEstimate, tolerance: EarningsMath.epsTolerance) {
            case .beat?: return .beat
            case .miss?: return .miss
            case .inline?: return .inline
            case nil: return .noEstimate
            }
        }
        if revenueActual != nil {
            switch revenueVerdict {
            case .beat?: return .beat
            case .miss?: return .miss
            case .inline?: return .inline
            case nil: return .noEstimate
            }
        }
        if callOnly { return .callOnly }
        if staleDate { return .stale }
        if let now, let at = releaseTime?.instant { return at > now ? .upcoming : .awaiting }
        return day >= today ? .upcoming : .awaiting
    }

    var epsSurprise: Double? { EarningsMath.difference(actual: epsActual, estimate: epsEstimate) }
    var epsSurprisePercent: Double? { EarningsMath.surprisePercent(actual: epsActual, estimate: epsEstimate) }
    var revenueSurprise: Double? { EarningsMath.difference(actual: revenueActual, estimate: revenueEstimate) }
    var revenueSurprisePercent: Double? { EarningsMath.surprisePercent(actual: revenueActual, estimate: revenueEstimate) }
    var revenueVerdict: EarningsVerdict? {
        guard let actual = revenueActual, let estimate = revenueEstimate else { return nil }
        return EarningsMath.verdict(actual: actual, estimate: estimate, tolerance: abs(estimate) * EarningsMath.revenueRelativeTolerance)
    }

    /// Every known estimate snapshot in order, ending with the current one.
    func estimateHistory() -> [EarningsRevision] {
        var rows = revisions.sorted { $0.asOf < $1.asOf }
        if epsEstimate != nil || revenueEstimate != nil || !rows.isEmpty {
            rows.append(EarningsRevision(asOf: EarningsDay.string(updatedAt, in: EarningsDay.utc), epsEstimate: epsEstimate, revenueEstimate: revenueEstimate))
        }
        return rows
    }
}

extension EarningsEvent {
    private enum CodingKeys: String, CodingKey {
        case symbol, day, callOnly, session, fiscalPeriod, researchID, checkedAt, callOrigin, dateStatus, callStatus, releaseTime, callTime, reportedTime, currency, epsEstimate, epsActual, revenueEstimate, revenueActual, revisions, source, updatedAt
        case epsCurrency, revenueCurrency, epsTrend, epsAnalysts, revenueAnalysts, revisionCounts, consensus
    }

    // Tolerant decoding: only symbol and day are required. Unknown enum values fall back.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        symbol = try c.decode(String.self, forKey: .symbol)
        callOnly = try c.decodeIfPresent(Bool.self, forKey: .callOnly) ?? false
        if callOnly {
            guard !c.contains(.day) else { throw EarningsCodecError.notEarningsDocument }
            day = try c.decode(EarningsMoment.self, forKey: .callTime).day
        } else { day = try c.decode(String.self, forKey: .day) }
        session = (try c.decodeIfPresent(String.self, forKey: .session)).flatMap(EarningsSession.init(rawValue:)) ?? .unknown
        fiscalPeriod = try c.decodeIfPresent(String.self, forKey: .fiscalPeriod)
        researchID = try c.decodeIfPresent(String.self, forKey: .researchID)
        checkedAt = try c.decodeIfPresent(Date.self, forKey: .checkedAt)
        callOrigin = try c.decodeIfPresent(EarningsCallOrigin.self, forKey: .callOrigin)
        dateStatus = try c.decodeIfPresent(EarningsCertainty.self, forKey: .dateStatus)
        callStatus = try c.decodeIfPresent(EarningsCertainty.self, forKey: .callStatus)
        releaseTime = try c.decodeIfPresent(EarningsMoment.self, forKey: .releaseTime)
        callTime = try c.decodeIfPresent(EarningsMoment.self, forKey: .callTime)
        reportedTime = try c.decodeIfPresent(EarningsMoment.self, forKey: .reportedTime)
        currency = try c.decodeIfPresent(String.self, forKey: .currency) ?? "USD"
        epsEstimate = try c.decodeIfPresent(Double.self, forKey: .epsEstimate)
        epsActual = try c.decodeIfPresent(Double.self, forKey: .epsActual)
        revenueEstimate = try c.decodeIfPresent(Double.self, forKey: .revenueEstimate)
        revenueActual = try c.decodeIfPresent(Double.self, forKey: .revenueActual)
        revisions = try c.decodeIfPresent([EarningsRevision].self, forKey: .revisions) ?? []
        source = (try c.decodeIfPresent(String.self, forKey: .source)).flatMap(EarningsSource.init(rawValue:)) ?? .imported
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date(timeIntervalSince1970: 0)
        epsCurrency = try c.decodeIfPresent(String.self, forKey: .epsCurrency)
        revenueCurrency = try c.decodeIfPresent(String.self, forKey: .revenueCurrency)
        // Consensus detail is optional: a malformed part is dropped instead of skipping the row.
        epsTrend = (try? c.decodeIfPresent(EarningsEpsTrend.self, forKey: .epsTrend)) ?? nil
        epsAnalysts = (try? c.decodeIfPresent(Int.self, forKey: .epsAnalysts)) ?? nil
        revenueAnalysts = (try? c.decodeIfPresent(Int.self, forKey: .revenueAnalysts)) ?? nil
        revisionCounts = (try? c.decodeIfPresent(EarningsRevisionCounts.self, forKey: .revisionCounts)) ?? nil
        consensus = ((try? c.decodeIfPresent([EarningsConsensusSnapshot.Lossy].self, forKey: .consensus)) ?? nil)?.compactMap(\.value) ?? []
    }

    /// Same output as before for the original keys; consensus keys appear only when supplied.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(symbol, forKey: .symbol)
        if callOnly { try c.encode(true, forKey: .callOnly) }
        else { try c.encode(day, forKey: .day) }
        try c.encode(session, forKey: .session)
        try c.encodeIfPresent(fiscalPeriod, forKey: .fiscalPeriod)
        try c.encodeIfPresent(researchID, forKey: .researchID)
        try c.encodeIfPresent(dateStatus, forKey: .dateStatus)
        try c.encodeIfPresent(checkedAt, forKey: .checkedAt)
        try c.encodeIfPresent(callOrigin, forKey: .callOrigin)
        try c.encodeIfPresent(callStatus, forKey: .callStatus)
        try c.encodeIfPresent(releaseTime, forKey: .releaseTime)
        try c.encodeIfPresent(callTime, forKey: .callTime)
        try c.encodeIfPresent(reportedTime, forKey: .reportedTime)
        try c.encode(currency, forKey: .currency)
        try c.encodeIfPresent(epsEstimate, forKey: .epsEstimate)
        try c.encodeIfPresent(epsActual, forKey: .epsActual)
        try c.encodeIfPresent(revenueEstimate, forKey: .revenueEstimate)
        try c.encodeIfPresent(revenueActual, forKey: .revenueActual)
        try c.encode(revisions, forKey: .revisions)
        try c.encode(source, forKey: .source)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encodeIfPresent(epsCurrency, forKey: .epsCurrency)
        try c.encodeIfPresent(revenueCurrency, forKey: .revenueCurrency)
        try c.encodeIfPresent(epsTrend, forKey: .epsTrend)
        try c.encodeIfPresent(epsAnalysts, forKey: .epsAnalysts)
        try c.encodeIfPresent(revenueAnalysts, forKey: .revenueAnalysts)
        try c.encodeIfPresent(revisionCounts, forKey: .revisionCounts)
        if !consensus.isEmpty { try c.encode(consensus, forKey: .consensus) }
    }
}

// MARK: - Calendar days

enum EarningsDay {
    static let utc = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0)!
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = utc
        return c
    }()

    /// Midnight UTC for a strict yyyy-MM-dd string, nil when the string is not a real date.
    static func date(_ day: String) -> Date? {
        let parts = day.split(separator: "-", omittingEmptySubsequences: false)
        guard day.utf8.count == 10, parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              day.allSatisfy({ $0 == "-" || ("0"..."9").contains($0) }),
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]), (1900...2200).contains(y) else { return nil }
        var comps = DateComponents()
        comps.year = y
        comps.month = m
        comps.day = d
        guard let date = calendar.date(from: comps) else { return nil }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        return back.year == y && back.month == m && back.day == d ? date : nil
    }

    static func string(_ date: Date, in zone: TimeZone = .current) -> String {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        let p = c.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }

    static func shifted(_ day: String, by days: Int) -> String? {
        guard let base = date(day), let moved = calendar.date(byAdding: .day, value: days, to: base) else { return nil }
        return string(moved, in: utc)
    }

    /// Whole days from `from` to `to`; positive when `to` is later.
    static func distance(from: String, to: String) -> Int? {
        guard let a = date(from), let b = date(to) else { return nil }
        return calendar.dateComponents([.day], from: a, to: b).day
    }
}

// MARK: - Math and merge rules

struct EarningsStats: Equatable, Sendable {
    var upcoming = 0
    var upcomingSoon = 0
    var next: EarningsEvent?
    struct Call: Equatable, Sendable {
        let event: EarningsEvent
        let instant: Date

        func caption(now: Date, chinese: Bool, zone: TimeZone = .current) -> String {
            guard let stamp = event.scheduledCall?.local(in: zone) else { return "—" }
            let minutes = Int(ceil(instant.timeIntervalSince(now) / 60))
            let prefix = chinese ? "本地 " : "Local "
            guard (1...60).contains(minutes) else { return prefix + stamp }
            return prefix + stamp + (chinese ? " · 还剩\(minutes)分" : " · in \(minutes)m")
        }
    }
    var nextCall: Call?
    var compared: Int { beats + misses + inline }
    var surpriseCount = 0
    var beats = 0
    var misses = 0
    var inline = 0
    var awaiting = 0
    var averageSurprisePercent: Double?
    var beatRate: Double? { compared > 0 ? Double(beats) / Double(compared) * 100 : nil }
}

/// Compares the printed quarter and optional year without inferring an issuer's fiscal calendar.
struct EarningsQuarter: Equatable {
    let number: Int
    let year: Int?

    func conflicts(with other: Self) -> Bool {
        number != other.number || (year != nil && other.year != nil && year != other.year)
    }

    init?(_ text: String?) {
        guard let text else { return nil }
        let value = text.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        for number in 1...4 {
            let q = "Q\(number)"
            if value == q || value == "\(number)Q" { self.number = number; year = nil; return }
            for token in [q, "\(number)Q"] {
                let remainder: String
                if value.hasPrefix(token) { remainder = String(value.dropFirst(2)) }
                else if value.hasSuffix(token) { remainder = String(value.dropLast(2)) }
                else { continue }
                let digits = remainder.hasPrefix("FY") ? String(remainder.dropFirst(2)) : remainder
                if digits.count == 4, digits.allSatisfy(\.isNumber), let year = Int(digits) { self.number = number; self.year = year; return }
            }
        }
        return nil
    }
}

struct EarningsMergeSummary: Equatable, Sendable {
    var added = 0
    var updated = 0
    var revised = 0
    var removed = 0
    var periodConflicts: [String] = []
}

enum EarningsMath {
    /// EPS within half a cent of the estimate counts as in line.
    static let epsTolerance = 0.005
    /// Revenue within 0.05% of the estimate counts as in line.
    static let revenueRelativeTolerance = 0.0005

    static func difference(actual: Double?, estimate: Double?) -> Double? {
        guard let actual, let estimate, actual.isFinite, estimate.isFinite else { return nil }
        return actual - estimate
    }

    /// Percentage points relative to the absolute estimate. Unavailable for a zero or missing estimate.
    static func surprisePercent(actual: Double?, estimate: Double?) -> Double? {
        guard let diff = difference(actual: actual, estimate: estimate), let estimate, estimate != 0 else { return nil }
        return diff / abs(estimate) * 100
    }

    static func verdict(actual: Double?, estimate: Double?, tolerance: Double) -> EarningsVerdict? {
        guard let diff = difference(actual: actual, estimate: estimate) else { return nil }
        if diff == 0 || abs(diff) < tolerance { return .inline }
        return diff > 0 ? .beat : .miss
    }

    static func sorted(_ events: [EarningsEvent]) -> [EarningsEvent] {
        events.sorted { ($0.day, $0.symbol, $0.id) < ($1.day, $1.symbol, $1.id) }
    }

    static func stats(_ events: [EarningsEvent], today: String, now: Date? = nil,
                      quotes: [String: QuoteHistory] = [:], local: TimeZone? = nil) -> EarningsStats {
        var s = EarningsStats()
        var surprises: [Double] = []
        let soonLimit = EarningsDay.shifted(today, by: 14) ?? today
        var first: EarningsPlacement.Item?
        for e in sorted(events) {
            if let now, let instant = e.scheduledCall?.instant, instant > now,
               s.nextCall.map({ (instant, e.id) < ($0.instant, $0.event.id) }) ?? true {
                s.nextCall = .init(event: e, instant: instant)
            }
            switch e.outcome(today: today, now: now) {
            case .upcoming:
                s.upcoming += 1
                let position = EarningsPlacement.release(e, quote: quotes[e.symbol], local: local)
                let item = EarningsPlacement.Item(event: e, position: position)
                if position.day <= soonLimit { s.upcomingSoon += 1 }
                if first.map({ EarningsPlacement.Item.earlier(item, $0) }) ?? true {
                    first = item
                    s.next = e
                }
            case .callOnly, .stale: break
            case .awaiting: s.awaiting += 1
            case .beat, .miss, .inline, .noEstimate: break
            }
            // A reported row can have a revenue-only verdict. EPS statistics cannot.
            guard let eps = verdict(actual: e.epsActual, estimate: e.epsEstimate, tolerance: epsTolerance) else { continue }
            switch eps {
            case .beat: s.beats += 1
            case .miss: s.misses += 1
            case .inline: s.inline += 1
            }
            if let p = e.epsSurprisePercent, p.isFinite { surprises.append(p) }
        }
        s.surpriseCount = surprises.count
        s.averageSurprisePercent = surprises.isEmpty ? nil : surprises.reduce(0) { $0 + $1 / Double(surprises.count) }
        return s
    }

    /// The snapshot to keep when `old` estimates are about to be replaced, or nil when nothing changed.
    static func snapshot(of old: EarningsEvent, replacedByEps eps: Double?, revenue: Double?) -> EarningsRevision? {
        guard old.epsEstimate != nil || old.revenueEstimate != nil else { return nil }
        guard old.epsEstimate != eps || old.revenueEstimate != revenue else { return nil }
        let row = EarningsRevision(asOf: EarningsDay.string(old.updatedAt, in: EarningsDay.utc), epsEstimate: old.epsEstimate, revenueEstimate: old.revenueEstimate)
        return old.revisions.contains(row) ? nil : row
    }

    private static func tidy(_ revisions: [EarningsRevision]) -> [EarningsRevision] {
        var seen = Set<EarningsRevision>()
        return Array(revisions.filter { seen.insert($0).inserted }.sorted { $0.asOf < $1.asOf }.suffix(EarningsCodec.maxRevisions))
    }

    /// A user edit replaces the event wholesale (so values can be cleared) but keeps estimate history.
    static func applyEdit(_ edited: EarningsEvent, over old: EarningsEvent?) -> EarningsEvent {
        guard let old else { return edited }
        var out = edited
        out.retainLocalEvidence(from: old)
        var history = old.revisions + edited.revisions
        if let row = snapshot(of: old, replacedByEps: edited.epsEstimate, revenue: edited.revenueEstimate) { history.append(row) }
        out.revisions = tidy(history)
        return out
    }

    /// Import and provider merge. Incoming values win where present; a missing incoming value never
    /// erases a stored one. A changed estimate pushes the previous estimate into the revision history.
    ///
    /// Currency is per metric: a metric the incoming row does not supply keeps its stored currency, and a
    /// metric whose currency changes does not carry stored values over (they would be relabelled). Ids in
    /// `currencyOmitted` came from rows without a `currency` key, so the stored currencies are kept.
    /// Rows the user owns (manual or imported) keep their source label, so a provider refresh can never
    /// turn them into provider rows that a later reschedule could drop.
    static func merge(existing: [EarningsEvent], incoming: [EarningsEvent], currencyOmitted: Set<String> = [], now: Date = .now) -> (events: [EarningsEvent], summary: EarningsMergeSummary) {
        var byID = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        var summary = EarningsMergeSummary()
        for raw in incoming {
            guard let old = byID[raw.id] else {
                var fresh = raw
                fresh.revisions = tidy(raw.revisions)
                byID[raw.id] = fresh
                summary.added += 1
                continue
            }
            var new = raw
            if currencyOmitted.contains(raw.id) {
                new.currency = old.currency
                if new.epsCurrency == nil { new.epsCurrency = old.epsCurrency }
                if new.revenueCurrency == nil { new.revenueCurrency = old.revenueCurrency }
            }
            let epsCode = EarningsConsensus.supplies(raw, .eps) ? new.epsCurrencyCode : old.epsCurrencyCode
            let revenueCode = EarningsConsensus.supplies(raw, .revenue) ? new.revenueCurrencyCode : old.revenueCurrencyCode
            let keepEps = epsCode == old.epsCurrencyCode
            let keepRevenue = revenueCode == old.revenueCurrencyCode
            var out = old
            out.session = new.session == .unknown ? old.session : new.session
            out.fiscalPeriod = new.fiscalPeriod ?? old.fiscalPeriod
            out.releaseTime = new.releaseTime ?? old.releaseTime
            out.callTime = new.callTime ?? old.callTime
            let periodChanged = old.fiscalPeriod != nil && old.fiscalPeriod != out.fiscalPeriod
            out.dateStatus = new.dateStatus ?? (periodChanged && !old.staleDate ? nil : old.dateStatus)
            out.callStatus = new.callStatus ?? (periodChanged || out.callTime != old.callTime ? nil : old.callStatus)
            out.retainLocalEvidence(from: old)
            out.currency = new.currency
            out.epsCurrency = epsCode == out.currency ? nil : epsCode
            out.revenueCurrency = revenueCode == out.currency ? nil : revenueCode
            out.epsEstimate = new.epsEstimate ?? (keepEps ? old.epsEstimate : nil)
            out.epsActual = new.epsActual ?? (keepEps ? old.epsActual : nil)
            out.epsTrend = new.epsTrend ?? (keepEps ? old.epsTrend : nil)
            out.revisionCounts = new.revisionCounts ?? (keepEps ? old.revisionCounts : nil)
            out.revenueEstimate = new.revenueEstimate ?? (keepRevenue ? old.revenueEstimate : nil)
            out.revenueActual = new.revenueActual ?? (keepRevenue ? old.revenueActual : nil)
            out.reportedTime = out.isReported ? (new.reportedTime ?? old.reportedTime) : nil
            out.epsAnalysts = new.epsAnalysts ?? old.epsAnalysts
            out.revenueAnalysts = new.revenueAnalysts ?? old.revenueAnalysts
            out.consensus = EarningsConsensus.union(old.consensus, new.consensus, event: out, now: now)
            var history = old.revisions + new.revisions
            if let row = snapshot(of: old, replacedByEps: out.epsEstimate, revenue: out.revenueEstimate) {
                history.append(row)
                summary.revised += 1
            }
            out.revisions = tidy(history)
            out.source = old.source == .manual || old.source == .imported ? old.source : new.source
            out.updatedAt = max(old.updatedAt, new.updatedAt)
            if out != old { summary.updated += 1 }
            byID[new.id] = out
        }
        return (sorted(Array(byID.values)), summary)
    }

    /// True when the row holds nothing a provider refresh would not supply again: no revenue, no fiscal
    /// period, no consensus detail. Only such rows may be dropped by a reconcile.
    static func providerOnly(_ e: EarningsEvent) -> Bool {
        e.source == .twelveData && e.revenueEstimate == nil && e.revenueActual == nil && e.fiscalPeriod == nil && e.researchID == nil
            && e.checkedAt == nil && e.dateStatus == nil && e.callStatus == nil
            && e.releaseTime == nil && e.callTime == nil && e.reportedTime == nil
            && e.epsTrend == nil && e.epsAnalysts == nil && e.revenueAnalysts == nil && e.revisionCounts == nil && e.consensus.isEmpty
    }

    /// Provider refresh for one symbol. Unreported provider-only rows dated today or later that the provider
    /// no longer lists are dropped first, so a rescheduled report does not leave a stale duplicate. Rows with
    /// any user-supplied detail are never dropped.
    static func reconcile(existing: [EarningsEvent], fetched: [EarningsEvent], symbol: String, today: String) -> (events: [EarningsEvent], summary: EarningsMergeSummary) {
        let ids = Set(fetched.map(\.id))
        let kept = existing.filter { !(!fetched.isEmpty && $0.symbol == symbol && providerOnly($0) && !$0.isReported && $0.day >= today && !ids.contains($0.id)) }
        var result = merge(existing: kept, incoming: fetched)
        result.summary.removed = existing.count - kept.count
        return result
    }
}

// MARK: - JSON document

enum EarningsCodecError: Error, Equatable {
    case tooLarge, notEarningsDocument, unsupportedVersion(Int), tooManyEvents

    func message(chinese: Bool) -> String {
        switch self {
        case .tooLarge: chinese ? "文件超过 2 MB，未导入。" : "The file is larger than 2 MB and was not imported."
        case .notEarningsDocument: chinese ? "这不是 Sidegleam 财报日历 JSON 文件。" : "This is not a Sidegleam earnings calendar JSON file."
        case .unsupportedVersion(let v): chinese ? "不支持的文件版本 \(v)。" : "Unsupported file version \(v)."
        case .tooManyEvents: chinese ? "文件中的条目超过 5000 条，未导入。" : "The file has more than 5000 entries and was not imported."
        }
    }

    /// Shown when a change is refused because the saved calendar could no longer be read back.
    func storeMessage(chinese: Bool) -> String {
        switch self {
        case .tooManyEvents: chinese ? "日历将超过 5000 条，修改未应用。请先删除部分条目。" : "The calendar would exceed 5000 entries, so the change was not applied. Remove some entries first."
        case .tooLarge: chinese ? "日历文件将超过 2 MB，修改未应用。" : "The calendar file would exceed 2 MB, so the change was not applied."
        default: chinese ? "修改后的日历无法再次读取，修改未应用。" : "The changed calendar could not be read back, so the change was not applied."
        }
    }
}

struct EarningsImport: Equatable, Sendable {
    var months: [String: String] = [:]
    var events: [EarningsEvent]
    /// Rows dropped because the symbol, date or currency was not valid.
    var skipped: Int
    /// Ids of rows without a `currency` key. Merging keeps the stored currency for them instead of assuming USD.
    var currencyOmitted: Set<String> = []
    /// Import-only staging within the file byte cap. Never serialized or published as calendar rows.
    fileprivate var denseSnapshots: [String: [EarningsConsensusSnapshot]] = [:]
}

enum EarningsCodec {
    static let format = "sidegleam.earnings"
    static let version = 1
    static let maxBytes = 2_000_000
    static let maxEvents = 5000
    static let maxRevisions = 200

    private struct Document: Codable {
        var format: String?
        var version: Int?
        var exportedAt: Date?
        var events: [Row]
        var months: [String: String]?
        var undated: [String]?
    }

    // A row that fails to decode is counted as skipped instead of failing the whole file.
    private struct Row: Codable {
        private struct Probe: Decodable { let currency: String? }
        var event: EarningsEvent?
        var currencyOmitted = false
        init(_ event: EarningsEvent) { self.event = event }
        init(from decoder: Decoder) throws {
            event = try? EarningsEvent(from: decoder)
            currencyOmitted = ((try? Probe(from: decoder))?.currency) == nil
        }
        func encode(to encoder: Encoder) throws { try event?.encode(to: encoder) }
    }

    static func cleanSymbol(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard (1...20).contains(s.count), s.unicodeScalars.allSatisfy({ c in
            ("A"..."Z").contains(c) || ("0"..."9").contains(c) || c == "." || c == "-" || c == ":"
        }) else { return nil }
        return s
    }

    static func cleanCurrency(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return s.count == 3 && s.unicodeScalars.allSatisfy({ ("A"..."Z").contains($0) }) ? s : nil
    }

    private static func finite(_ v: Double?) -> Double? { v.flatMap { $0.isFinite ? $0 : nil } }

    /// Canonical form of one event, or nil when it cannot be trusted.
    static func normalized(_ raw: EarningsEvent) -> EarningsEvent? {
        normalized(raw, now: .now)
    }

    private static func normalized(_ raw: EarningsEvent, now: Date) -> EarningsEvent? {
        guard let symbol = cleanSymbol(raw.symbol), EarningsDay.date(raw.day) != nil, let currency = cleanCurrency(raw.currency) else { return nil }
        var e = raw
        if let release = raw.releaseTime, release.day != raw.day || release.instant == nil { return nil }
        if let call = raw.callTime, call.instant == nil { return nil }
        if raw.callOnly {
            guard raw.callTime?.day == raw.day, raw.session == .unknown, raw.dateStatus == nil,
                  raw.releaseTime == nil, raw.reportedTime == nil, !raw.isReported,
                  raw.epsEstimate == nil, raw.revenueEstimate == nil, raw.revisions.isEmpty,
                  raw.consensus.isEmpty, raw.epsTrend == nil, raw.revisionCounts == nil,
                  raw.epsAnalysts == nil, raw.revenueAnalysts == nil, raw.researchID == nil else { return nil }
        }
        if !e.hasReleaseDay { e.checkedAt = nil }
        if let origin = e.callOrigin, e.callOnly || origin.source == .sample || origin.moment.instant == nil || origin.moment.instant != e.callTime?.instant {
            e.callOrigin = nil
        }
        if raw.callStatus == .stale || (raw.callStatus != nil && raw.callTime == nil) { return nil }
        e.symbol = symbol
        e.currency = currency
        // Per-metric currency: an invalid code rejects the row like the main currency; the same code as the entry is implied.
        if let rawCode = raw.epsCurrency {
            guard let code = cleanCurrency(rawCode) else { return nil }
            e.epsCurrency = code == currency ? nil : code
        }
        if let rawCode = raw.revenueCurrency {
            guard let code = cleanCurrency(rawCode) else { return nil }
            e.revenueCurrency = code == currency ? nil : code
        }
        e.epsTrend = EarningsConsensus.cleanTrend(raw.epsTrend)
        e.epsAnalysts = EarningsConsensus.cleanAnalysts(raw.epsAnalysts)
        e.revenueAnalysts = EarningsConsensus.cleanAnalysts(raw.revenueAnalysts)
        e.revisionCounts = EarningsConsensus.cleanCounts(raw.revisionCounts)
        e.consensus = EarningsConsensus.cleanSnapshots(raw.consensus, event: e, now: now)
        let period = raw.fiscalPeriod?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        e.fiscalPeriod = period.isEmpty ? nil : String(period.prefix(40))
        e.epsEstimate = finite(raw.epsEstimate)
        e.epsActual = finite(raw.epsActual)
        e.revenueEstimate = finite(raw.revenueEstimate)
        e.revenueActual = finite(raw.revenueActual)
        if let result = raw.reportedTime, !e.isReported || result.instant == nil { return nil }
        var seen = Set<EarningsRevision>()
        e.revisions = Array(raw.revisions
            .filter { EarningsDay.date($0.asOf) != nil }
            .map { EarningsRevision(asOf: $0.asOf, epsEstimate: finite($0.epsEstimate), revenueEstimate: finite($0.revenueEstimate)) }
            .filter { ($0.epsEstimate != nil || $0.revenueEstimate != nil) && seen.insert($0).inserted }
            .sorted { $0.asOf < $1.asOf }
            .suffix(maxRevisions))
        return e
    }

    static func withoutLinks(_ events: [EarningsEvent]) -> [EarningsEvent] {
        events.map { event in
            var copy = event
            copy.researchID = nil
            copy.checkedAt = nil
            copy.callOrigin = nil
            return copy
        }
    }

    // In-memory forecast marker only. The wire format stores undated listings separately.
    static let unknownMonth = "unknown"

    static func validMonth(_ value: String) -> Bool {
        value.utf8.count == 7 && EarningsDay.date(value + "-01") != nil
    }

    static func encode(_ events: [EarningsEvent], now: Date, months: [String: String] = [:]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let known = months.filter { $0.value != unknownMonth }
        let undated = months.filter { $0.value == unknownMonth }.keys.sorted()
        let doc = Document(format: format, version: version, exportedAt: now, events: EarningsMath.sorted(events).map(Row.init),
                           months: known.isEmpty ? nil : known, undated: undated.isEmpty ? nil : undated)
        return try encoder.encode(doc)
    }

    static func decode(_ data: Data, markAs source: EarningsSource? = nil, now: Date = .now) throws -> EarningsImport {
        guard data.count <= maxBytes else { throw EarningsCodecError.tooLarge }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let doc = try? decoder.decode(Document.self, from: data) else { throw EarningsCodecError.notEarningsDocument }
        if let f = doc.format, f != format { throw EarningsCodecError.notEarningsDocument }
        if let v = doc.version, v != version { throw EarningsCodecError.unsupportedVersion(v) }
        guard doc.events.count + (doc.months?.count ?? 0) + (doc.undated?.count ?? 0) <= maxEvents else { throw EarningsCodecError.tooManyEvents }
        var byID: [String: EarningsEvent] = [:]
        var omitted = Set<String>()
        var denseSnapshots: [String: [EarningsConsensusSnapshot]] = [:]
        var skipped = 0
        for row in doc.events {
            guard let raw = row.event, var event = normalized(raw, now: now) else { skipped += 1; continue }
            if source == .imported, let at = event.reportedTime?.instant, at > now { skipped += 1; continue }
            if let source {
                event.source = source
                event.researchID = nil
                event.checkedAt = nil
                event.callOrigin = nil
            }
            byID[event.id] = event
            // Last valid row wins, including a replacement that no longer needs staging.
            if source == .imported {
                denseSnapshots[event.id] = raw.consensus.count > EarningsConsensus.maxSnapshots ? raw.consensus : nil
            }
            if row.currencyOmitted { omitted.insert(event.id) } else { omitted.remove(event.id) }
        }
        var months = (doc.months ?? [:]).filter { cleanSymbol($0.key) == $0.key && validMonth($0.value) }
        skipped += (doc.months?.count ?? 0) - months.count
        for symbol in doc.undated ?? [] {
            guard cleanSymbol(symbol) == symbol, months[symbol] == nil else { skipped += 1; continue }
            months[symbol] = unknownMonth
        }
        return EarningsImport(months: months, events: EarningsMath.sorted(Array(byID.values)), skipped: skipped, currencyOmitted: omitted, denseSnapshots: denseSnapshots)
    }
}

// MARK: - Synthetic sample

/// Deterministic, invented companies. Used for the exportable template and the optional sample load.
enum EarningsSample {
    static func events(today: String) -> [EarningsEvent] {
        let stamp = EarningsDay.date(today) ?? Date(timeIntervalSince1970: 0)
        func day(_ offset: Int) -> String { EarningsDay.shifted(today, by: offset) ?? today }
        func make(_ symbol: String, _ offset: Int, _ session: EarningsSession, _ period: String, eps: (Double?, Double?), revenue: (Double?, Double?), revisions: [EarningsRevision] = []) -> EarningsEvent {
            EarningsEvent(symbol: symbol, day: day(offset), session: session, fiscalPeriod: period, currency: "USD",
                          epsEstimate: eps.0, epsActual: eps.1, revenueEstimate: revenue.0, revenueActual: revenue.1,
                          revisions: revisions, source: .sample, updatedAt: stamp)
        }
        func snap(_ offset: Int, _ eps: Double?, _ revenue: Double?) -> EarningsConsensusSnapshot {
            EarningsConsensusSnapshot(takenAt: stamp.addingTimeInterval(Double(offset) * 86400),
                                      epsEstimate: eps, epsCurrency: eps == nil ? nil : "USD",
                                      revenueEstimate: revenue, revenueCurrency: revenue == nil ? nil : "USD")
        }
        var nextA = make("SMPL.A", 9, .afterClose, "Q4", eps: (1.42, nil), revenue: (8.65e9, nil), revisions: [
            EarningsRevision(asOf: day(-60), epsEstimate: 1.31, revenueEstimate: 8.40e9),
            EarningsRevision(asOf: day(-21), epsEstimate: 1.38, revenueEstimate: 8.58e9)
        ])
        nextA.epsTrend = EarningsEpsTrend(current: 1.42, d7: 1.40, d30: 1.38, d60: 1.33, d90: 1.31)
        nextA.epsAnalysts = 24
        nextA.revenueAnalysts = 22
        nextA.revisionCounts = EarningsRevisionCounts(upLast7Days: 3, downLast7Days: 0, upLast30Days: 7, downLast30Days: 1)
        nextA.consensus = [snap(-60, 1.31, 8.40e9), snap(-21, 1.38, 8.58e9), snap(-9, 1.40, 8.62e9), snap(-2, 1.42, 8.65e9)]
        var lastA = make("SMPL.A", -82, .afterClose, "Q3", eps: (1.25, 1.36), revenue: (8.10e9, 8.31e9), revisions: [
            EarningsRevision(asOf: day(-140), epsEstimate: 1.19, revenueEstimate: 7.95e9)
        ])
        lastA.consensus = [snap(-140, 1.19, 7.95e9), snap(-90, 1.25, 8.10e9)]
        var nextB = make("SMPL.B", 23, .beforeOpen, "Q3", eps: (-0.18, nil), revenue: (4.2e8, nil), revisions: [
            EarningsRevision(asOf: day(-30), epsEstimate: -0.12, revenueEstimate: 4.4e8)
        ])
        nextB.epsAnalysts = 2
        nextB.revenueAnalysts = 2
        nextB.consensus = [snap(-30, -0.12, 4.4e8), snap(-5, -0.18, 4.2e8)]
        var oldB = make("SMPL.B", -159, .beforeOpen, "Q1", eps: (nil, -0.40), revenue: (nil, 3.3e8))
        oldB.consensus = [snap(-170, -0.35, 3.45e8)]
        // SMPL.C reports EPS per depositary share in USD and revenue in EUR.
        var halfC = make("SMPL.C", -3, .duringMarket, "H1", eps: (2.10, nil), revenue: (1.25e10, nil))
        halfC.revenueCurrency = "EUR"
        var lastC = make("SMPL.C", -185, .duringMarket, "H2", eps: (1.95, 2.20), revenue: (1.18e10, 1.21e10))
        lastC.revenueCurrency = "EUR"
        return EarningsMath.sorted([
            nextA,
            lastA,
            make("SMPL.A", -173, .afterClose, "Q2", eps: (1.18, 1.12), revenue: (7.80e9, 7.74e9)),
            make("SMPL.A", -264, .afterClose, "Q1", eps: (1.05, 1.052), revenue: (7.40e9, 7.401e9)),
            make("SMPL.A", -355, .afterClose, "Q4", eps: (0.98, 1.07), revenue: (7.10e9, 7.32e9)),
            nextB,
            make("SMPL.B", -68, .beforeOpen, "Q2", eps: (-0.25, -0.31), revenue: (3.9e8, 3.6e8)),
            oldB,
            make("SMPL.C", 51, .unknown, "H2", eps: (nil, nil), revenue: (nil, nil)),
            halfC,
            lastC
        ])
    }
}

// MARK: - Local store

/// Owns the user's calendar file. `init` touches nothing; the file is read on `load()` and
/// written only after a user-initiated change. Every write is checked first: the encoded calendar must
/// fit the import limits and decode back to the same entries, otherwise the change is not applied.
@MainActor @Observable
final class EarningsStore {
    private(set) var events: [EarningsEvent] = []
    private(set) var months: [String: String] = [:]
    private(set) var loaded = false
    /// True when the last read or write failed. The UI turns this into a bilingual notice.
    private(set) var storageFailed = false
    private(set) var recoveredCorruptFile = false
    /// File name the unreadable calendar was moved to, for example `earnings.corrupt-2.json`.
    private(set) var corruptBackupName: String?
    /// Set when the last change was refused because the result could not be saved and read back.
    private(set) var lastRejection: EarningsCodecError?
    /// An unreadable file could not be moved aside, so nothing is written over it.
    private(set) var writeBlocked = false
    @ObservationIgnored let fileURL: URL

    @ObservationIgnored private let onCommit: (([EarningsEvent], Set<String>) -> Void)?
    @ObservationIgnored private var storedResults: Set<String> = []
    let historyArchive: EarningsHistoryArchive

    init(fileURL: URL, onCommit: (([EarningsEvent], Set<String>) -> Void)? = nil) {
        self.fileURL = fileURL
        historyArchive = EarningsHistoryArchive(calendar: fileURL)
        self.onCommit = onCommit
    }

    /// A Sidegleam-only location. Never shared with, or derived from, any other app's storage.
    nonisolated static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Sidegleam", isDirectory: true)
            .appendingPathComponent("Earnings", isDirectory: true)
            .appendingPathComponent("earnings.json")
    }

    func load() {
        guard !loaded else { return }
        loaded = true
        historyArchive.load()
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoded = try EarningsCodec.decode(data)
            events = decoded.events
            months = decoded.months
            storedResults = Set(events.filter(\.isReported).map(\.id))
        } catch {
            // Keep the unreadable file for the user. Earlier backups are never replaced: the first free name wins.
            storageFailed = true
            let dir = fileURL.deletingLastPathComponent()
            for n in 1...50 {
                let name = n == 1 ? "earnings.corrupt.json" : "earnings.corrupt-\(n).json"
                let aside = dir.appendingPathComponent(name)
                guard !FileManager.default.fileExists(atPath: aside.path) else { continue }
                if (try? FileManager.default.moveItem(at: fileURL, to: aside)) != nil {
                    recoveredCorruptFile = true
                    corruptBackupName = name
                }
                break
            }
            writeBlocked = !recoveredCorruptFile
        }
    }

    func event(id: String?) -> EarningsEvent? { id.flatMap { id in events.first { $0.id == id } } }

    /// Save a user edit. `replacing` is the id before the edit, so a changed symbol or date moves the entry.
    /// The edited estimates are also kept as a pre-report consensus snapshot dated by `updatedAt`.
    @discardableResult
    func save(edited: EarningsEvent, replacing oldID: String?, now: Date = Date()) -> Bool {
        guard var event = EarningsCodec.normalized(edited) else { return false }
        let old = self.event(id: oldID) ?? self.event(id: event.id)
        event.researchID = old?.symbol == event.symbol ? old?.researchID : nil
        var rest = events.filter { $0.id != oldID && $0.id != event.id }
        rest.append(EarningsConsensus.captured(EarningsMath.applyEdit(event, over: old), now: now))
        let movedResult = old.map { storedResults.contains($0.id) } == true
        return commit(EarningsMath.sorted(rest), correctedResultID: movedResult ? event.id : nil)
    }

    func linkResearch(_ verdict: ResearchVerdict?, to eventID: String, today: String) {
        guard let index = events.firstIndex(where: { $0.id == eventID }), events[index].source != .sample else { return }
        if let verdict {
            guard verdict.active, !verdict.sample, verdict.stanceDay <= today,
                  verdict.symbol == events[index].symbol, !verdict.id.isEmpty else { return }
        }
        var copy = events
        copy[index].researchID = verdict?.id
        commit(copy)
    }

    func delete(id: String) {
        commit(events.filter { $0.id != id })
    }

    func remove(source: EarningsSource) {
        commit(events.filter { $0.source != source })
    }

    func removeAll() {
        commit([], months: [:])
    }

    @discardableResult
    func addUndated(_ symbol: String) -> Bool {
        guard EarningsCodec.cleanSymbol(symbol) == symbol, months[symbol] == nil else { return false }
        var next = months
        next[symbol] = EarningsCodec.unknownMonth
        return commit(events, months: next) && !storageFailed
    }

    @discardableResult
    func setMonth(_ month: String?, symbol: String) -> Bool {
        guard EarningsCodec.cleanSymbol(symbol) == symbol, month.map(EarningsCodec.validMonth) ?? true else { return false }
        var next = months
        next[symbol] = month
        return commit(events, months: next) && !storageFailed
    }

    @discardableResult
    func recordCheck(_ reviewed: EarningsEvent, at date: Date?) -> Bool {
        guard !storageFailed, reviewed.hasReleaseDay, reviewed.source != .sample,
              let index = events.firstIndex(of: reviewed) else { return false }
        var candidate = events
        candidate[index].checkedAt = date
        return commit(candidate, requireWrite: true, evidenceOnly: true) && !storageFailed
    }

    func attachCall(_ plan: EarningsCallLink) -> Bool {
        guard !storageFailed, event(id: plan.call.id) == plan.call, event(id: plan.report.id) == plan.report,
              let merged = EarningsCodec.normalized(plan.merged) else { return false }
        let remaining = events.filter { $0.id != plan.call.id && $0.id != plan.report.id }
        return commit(EarningsMath.sorted(remaining + [merged]), requireWrite: true) && !storageFailed
    }

    func resolveMonth(_ month: String, symbol: String, day: String, now: Date) -> Bool {
        guard months[symbol] == month, month == EarningsCodec.unknownMonth || day.hasPrefix(month + "-"), EarningsDay.date(day) != nil else { return false }
        let event = EarningsEvent(symbol: symbol, day: day, updatedAt: now)
        guard self.event(id: event.id) == nil else { return false }
        var next = months
        next[symbol] = nil
        return commit(EarningsMath.sorted(events + [event]), months: next) && !storageFailed
    }

    @discardableResult
    func merge(_ incoming: [EarningsEvent], currencyOmitted: Set<String> = [], now: Date = Date()) -> EarningsMergeSummary {
        let clean = incoming.compactMap(EarningsCodec.normalized)
        let result = EarningsMath.merge(existing: events, incoming: clean, currencyOmitted: currencyOmitted)
        guard commit(capture(result.events, ids: Set(clean.map(\.id)), now: now)) else { return EarningsMergeSummary() }
        return result.summary
    }

    /// Merge a decoded import, keeping stored currencies for rows that did not name one.
    @discardableResult
    func merge(import file: EarningsImport, now: Date = Date()) -> EarningsMergeSummary {
        var clean = EarningsCodec.withoutLinks(file.events).compactMap(EarningsCodec.normalized)
        let existing = Dictionary(uniqueKeysWithValues: events.map { ($0.id, $0) })
        var conflicts: [String] = []
        clean = clean.compactMap { row in
            guard let old = existing[row.id], let a = EarningsQuarter(old.fiscalPeriod),
                  let b = EarningsQuarter(row.fiscalPeriod) else { return row }
            if a.conflicts(with: b) {
                conflicts.append(row.symbol + " · " + row.day)
                return nil
            }
            var compatible = row
            if a.year != nil || b.year == nil { compatible.fiscalPeriod = old.fiscalPeriod }
            return compatible
        }
        if !file.denseSnapshots.isEmpty {
            for index in clean.indices {
                let id = clean[index].id
                guard existing[id] != nil, let staged = file.denseSnapshots[id] else { continue }
                // Only matching rows pass through union, which validates and caps the complete
                // history after resolving actuals, currencies and the effective publication time.
                clean[index].consensus = staged
            }
        }
        let next = months.merging(file.months) { current, _ in current }
        if clean.isEmpty && next == months && !conflicts.isEmpty {
            lastRejection = nil
            return EarningsMergeSummary(periodConflicts: conflicts)
        }
        var result = EarningsMath.merge(existing: events, incoming: clean, currencyOmitted: file.currencyOmitted, now: now)
        result.summary.periodConflicts = conflicts
        guard commit(capture(result.events, ids: Set(clean.map(\.id)), now: now), months: next) else { return EarningsMergeSummary() }
        return result.summary
    }

    @discardableResult
    func reconcile(fetched: [EarningsEvent], symbol: String, today: String, now: Date = Date()) -> EarningsMergeSummary {
        let clean = fetched.compactMap(EarningsCodec.normalized)
        let result = EarningsMath.reconcile(existing: events, fetched: clean, symbol: symbol, today: today)
        guard commit(capture(result.events, ids: Set(clean.map(\.id)), now: now)) else { return EarningsMergeSummary() }
        return result.summary
    }

    /// Record the entry's current estimates as a pre-report snapshot taken now.
    @discardableResult
    func recordSnapshot(id: String, now: Date = Date()) -> EarningsSnapshotOutcome {
        guard let index = events.firstIndex(where: { $0.id == id }) else { return .noEstimate }
        let result = EarningsConsensus.record(events[index], at: now)
        guard result.outcome == .recorded else { return result.outcome }
        var next = events
        next[index] = result.event
        return commit(next) ? .recorded : .notNewer
    }

    private func capture(_ list: [EarningsEvent], ids: Set<String>, now: Date) -> [EarningsEvent] {
        list.map { ids.contains($0.id) ? EarningsConsensus.captured($0, now: now) : $0 }
    }

    /// Applies `candidate` only when its encoded form stays within the import limits and decodes back to the
    /// same entries, so the saved calendar is always readable. A disk failure keeps the change in memory.
    @discardableResult
    private func commit(_ candidate: [EarningsEvent], correctedResultID: String? = nil, months proposed: [String: String]? = nil, requireWrite: Bool = false, evidenceOnly: Bool = false) -> Bool {
        let publishAfterWrite = proposed != nil || requireWrite
        let next = proposed ?? months
        let monthsOnly = proposed != nil && candidate == events
        let data: Data
        do {
            data = try EarningsCodec.encode(candidate, now: Date(), months: next)
        } catch {
            lastRejection = .notEarningsDocument
            return false
        }
        if candidate.count + next.count > EarningsCodec.maxEvents { lastRejection = .tooManyEvents; return false }
        if data.count > EarningsCodec.maxBytes { lastRejection = .tooLarge; return false }
        guard let back = try? EarningsCodec.decode(data), back.months == next, back.events.map(\.id) == EarningsMath.sorted(candidate).map(\.id) else {
            lastRejection = .notEarningsDocument
            return false
        }
        lastRejection = nil
        if !publishAfterWrite { events = candidate }
        guard !writeBlocked else {
            storageFailed = true
            return true
        }
        do {
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            storageFailed = false
            if publishAfterWrite { months = next; events = candidate }
            if monthsOnly || evidenceOnly { return true }
            let results = Set(candidate.filter(\.isReported).map(\.id))
            var received = results.subtracting(storedResults)
            if let correctedResultID { received.remove(correctedResultID) }
            storedResults = results
            historyArchive.retain(candidate)
            onCommit?(candidate, received)
        } catch {
            storageFailed = true
        }
        return true
    }
}

// MARK: - Twelve Data (opt-in)

enum EarningsFetchError: Error, Equatable {
    case missingKey, invalidSymbol, unauthorized, planUnavailable, rateLimited, notFound, malformed, network, server(Int)

    /// Errors that will repeat for every symbol, so a batch should stop.
    var stopsBatch: Bool {
        switch self {
        case .missingKey, .unauthorized, .planUnavailable, .rateLimited, .network: true
        default: false
        }
    }

    func message(chinese: Bool) -> String {
        switch self {
        case .missingKey: chinese ? "尚未保存 Twelve Data 密钥。请先在“行情”中保存。" : "No Twelve Data key is saved. Save one in Markets first."
        case .invalidSymbol: chinese ? "代码格式无效" : "invalid symbol"
        case .unauthorized: chinese ? "密钥被拒绝" : "the key was rejected"
        case .planUnavailable: chinese ? "当前 Twelve Data 套餐不包含财报接口" : "your Twelve Data plan does not include the earnings endpoint"
        case .rateLimited: chinese ? "已达到请求频率上限，请稍后再试" : "rate limit reached, try again later"
        case .notFound: chinese ? "未找到该代码" : "symbol not found"
        case .malformed: chinese ? "返回内容无法识别" : "the response could not be read"
        case .network: chinese ? "网络请求失败" : "the network request failed"
        case .server(let code): chinese ? "服务返回错误 \(code)" : "the service returned error \(code)"
        }
    }
}

/// One GET per symbol to https://api.twelvedata.com/earnings. The key travels in the
/// Authorization header only, never in the URL. The endpoint supplies EPS but no revenue.
struct TwelveDataEarnings: Sendable {
    static let host = "api.twelvedata.com"
    static let maxBytes = 4_000_000
    let client: WebClient

    static func request(symbol: String, key: String) throws -> URLRequest {
        guard let symbol = EarningsCodec.cleanSymbol(symbol) else { throw EarningsFetchError.invalidSymbol }
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.count <= 200, key.unicodeScalars.allSatisfy({ $0.isASCII && $0.value > 0x20 && $0.value < 0x7F }) else {
            throw EarningsFetchError.missingKey
        }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = host
        parts.path = "/earnings"
        parts.queryItems = [URLQueryItem(name: "symbol", value: symbol), URLQueryItem(name: "outputsize", value: "40")]
        guard let url = parts.url else { throw EarningsFetchError.invalidSymbol }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "GET"
        request.setValue("apikey \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private struct Loose: Decodable {
        let value: Double?
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let d = try? c.decode(Double.self) {
                value = d.isFinite ? d : nil
            } else if let s = try? c.decode(String.self), let d = Double(s.trimmingCharacters(in: .whitespaces)), d.isFinite {
                value = d
            } else {
                value = nil
            }
        }
    }

    private struct Envelope: Decodable {
        struct Meta: Decodable { let currency: String?; let symbol: String?; let exchange: String? }
        struct Item: Decodable {
            let date: String?
            let time: String?
            let eps_estimate: Loose?
            let eps_actual: Loose?
        }
        let status: String?
        let code: Int?
        let message: String?
        let meta: Meta?
        let earnings: [Item]?
    }

    static func classify(code: Int, message: String) -> EarningsFetchError {
        let text = message.lowercased()
        if code == 429 { return .rateLimited }
        if code == 401 { return .unauthorized }
        if code == 403 || text.contains("plan") || text.contains("upgrade") || text.contains("subscription") { return .planUnavailable }
        if code == 404 { return .notFound }
        return .server(code)
    }

    static func session(_ time: String?) -> EarningsSession {
        let t = (time ?? "").lowercased()
        if t.contains("pre") || t.contains("before") { return .beforeOpen }
        if t.contains("after") || t.contains("post") { return .afterClose }
        if t.contains("during") { return .duringMarket }
        return .unknown
    }

    /// Provider error bodies often arrive with HTTP 200, so the body is inspected before the status.
    static func parse(_ data: Data, status: Int, symbol: String, now: Date) throws -> [EarningsEvent] {
        guard let symbol = EarningsCodec.cleanSymbol(symbol) else { throw EarningsFetchError.invalidSymbol }
        guard data.count <= maxBytes else { throw EarningsFetchError.malformed }
        let body = try? JSONDecoder().decode(Envelope.self, from: data)
        if let body, body.status == "error" || (body.code ?? 0) >= 400 {
            throw classify(code: body.code ?? status, message: body.message ?? "")
        }
        guard (200..<300).contains(status) else { throw classify(code: status, message: "") }
        guard let body, let items = body.earnings else { throw EarningsFetchError.malformed }
        guard !items.isEmpty else { return [] }
        let components = symbol.split(separator: ":")
        guard let meta = body.meta, let ticker = components.first,
              meta.symbol?.uppercased() == String(ticker),
              components.count == 1 || meta.exchange?.uppercased() == String(components[1]),
              let raw = meta.currency, raw == raw.lowercased() || raw == raw.uppercased(),
              let currency = EarningsCodec.cleanCurrency(raw) else { throw EarningsFetchError.malformed }
        var byID: [String: EarningsEvent] = [:]
        for item in items {
            guard let day = item.date.map({ String($0.prefix(10)) }), EarningsDay.date(day) != nil else { continue }
            let event = EarningsEvent(symbol: symbol, day: day, session: session(item.time), fiscalPeriod: nil, currency: currency,
                                      epsEstimate: item.eps_estimate?.value, epsActual: item.eps_actual?.value,
                                      revenueEstimate: nil, revenueActual: nil, revisions: [], source: .twelveData, updatedAt: now)
            byID[event.id] = event
        }
        guard !byID.isEmpty else { throw EarningsFetchError.malformed }
        return EarningsMath.sorted(Array(byID.values))
    }

    func fetch(symbol: String, key: String, now: Date = Date()) async throws -> [EarningsEvent] {
        let request = try Self.request(symbol: symbol, key: key)
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await client.send(request)
        } catch {
            throw EarningsFetchError.network
        }
        return try Self.parse(data, status: response.statusCode, symbol: symbol, now: now)
    }
}

// MARK: - Formatting

enum EarningsFormat {
    private static let us = Locale(identifier: "en_US")

    static func eps(_ v: Double?, currency: String) -> String {
        guard let v, v.isFinite else { return "—" }
        return v.formatted(.currency(code: currency).locale(us).precision(.fractionLength(2)))
    }

    static func signedEps(_ v: Double?, currency: String) -> String {
        guard let v, v.isFinite else { return "—" }
        return (v >= 0 ? "+" : "") + eps(v, currency: currency)
    }

    static func percent(_ v: Double?) -> String {
        guard let v, v.isFinite else { return "—" }
        return String(format: "%+.1f%%", v)
    }

    /// Whole-currency amount abbreviated for the locale: K/M/B/T in English, 万/亿/万亿 in Chinese.
    static func amount(_ v: Double?, currency: String, chinese: Bool, signed: Bool = false) -> String {
        guard let v, v.isFinite else { return "—" }
        let a = abs(v)
        let steps: [(Double, String)] = chinese
            ? [(1e12, "万亿"), (1e8, "亿"), (1e4, "万")]
            : [(1e12, "T"), (1e9, "B"), (1e6, "M"), (1e3, "K")]
        let sign = v < 0 ? "-" : (signed ? "+" : "")
        for (scale, unit) in steps where a >= scale {
            return "\(sign)\(currency) " + String(format: "%.2f", a / scale) + unit
        }
        return "\(sign)\(currency) " + String(format: "%.0f", a)
    }

    private static func style(chinese: Bool) -> Date.FormatStyle {
        Date.FormatStyle(date: .abbreviated, time: .omitted, locale: Locale(identifier: chinese ? "zh_Hans_CN" : "en_US"),
                         calendar: EarningsDay.calendar, timeZone: EarningsDay.utc)
    }

    static func dayShort(_ day: String, chinese: Bool) -> String {
        guard let date = EarningsDay.date(day) else { return day }
        return date.formatted(style(chinese: chinese))
    }

    static func dayLong(_ day: String, chinese: Bool) -> String {
        guard let date = EarningsDay.date(day) else { return day }
        return date.formatted(style(chinese: chinese).weekday(.wide))
    }

    static func relative(_ day: String, today: String, chinese: Bool) -> String {
        guard let n = EarningsDay.distance(from: today, to: day) else { return "" }
        switch n {
        case 0: return chinese ? "今天" : "Today"
        case 1: return chinese ? "明天" : "Tomorrow"
        case -1: return chinese ? "昨天" : "Yesterday"
        case 2...: return chinese ? "\(n) 天后" : "in \(n) days"
        default: return chinese ? "\(-n) 天前" : "\(-n) days ago"
        }
    }
}
