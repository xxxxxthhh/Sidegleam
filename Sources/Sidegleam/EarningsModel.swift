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
        case .unknown: chinese ? "时间未定" : "Time not set"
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

enum EarningsVerdict: Sendable, Equatable { case beat, miss, inline }

enum EarningsOutcome: Sendable, Equatable {
    case beat, miss, inline
    /// Not reported yet and the date is today or later.
    case upcoming
    /// The date has passed but no actual value was recorded.
    case awaiting
    /// Reported, but there is no estimate to compare against.
    case noEstimate

    func label(chinese: Bool) -> String {
        switch self {
        case .beat: chinese ? "超预期" : "Beat"
        case .miss: chinese ? "不及预期" : "Miss"
        case .inline: chinese ? "符合预期" : "In line"
        case .upcoming: chinese ? "待发布" : "Upcoming"
        case .awaiting: chinese ? "缺少结果" : "No result"
        case .noEstimate: chinese ? "无预期" : "No estimate"
        }
    }
}

struct EarningsEvent: Codable, Identifiable, Hashable, Sendable {
    var symbol: String
    /// yyyy-MM-dd in the exchange's local calendar.
    var day: String
    var session: EarningsSession = .unknown
    var fiscalPeriod: String?
    var currency: String = "USD"
    var epsEstimate: Double?
    var epsActual: Double?
    var revenueEstimate: Double?
    var revenueActual: Double?
    /// Older estimate snapshots, ascending by `asOf`. The current estimate is not repeated here.
    var revisions: [EarningsRevision] = []
    var source: EarningsSource = .manual
    var updatedAt: Date

    var id: String { symbol + "|" + day }

    var isReported: Bool { epsActual != nil || revenueActual != nil }

    func outcome(today: String) -> EarningsOutcome {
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
        case symbol, day, session, fiscalPeriod, currency, epsEstimate, epsActual, revenueEstimate, revenueActual, revisions, source, updatedAt
    }

    // Tolerant decoding: only symbol and day are required. Unknown enum values fall back.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        symbol = try c.decode(String.self, forKey: .symbol)
        day = try c.decode(String.self, forKey: .day)
        session = (try c.decodeIfPresent(String.self, forKey: .session)).flatMap(EarningsSession.init(rawValue:)) ?? .unknown
        fiscalPeriod = try c.decodeIfPresent(String.self, forKey: .fiscalPeriod)
        currency = try c.decodeIfPresent(String.self, forKey: .currency) ?? "USD"
        epsEstimate = try c.decodeIfPresent(Double.self, forKey: .epsEstimate)
        epsActual = try c.decodeIfPresent(Double.self, forKey: .epsActual)
        revenueEstimate = try c.decodeIfPresent(Double.self, forKey: .revenueEstimate)
        revenueActual = try c.decodeIfPresent(Double.self, forKey: .revenueActual)
        revisions = try c.decodeIfPresent([EarningsRevision].self, forKey: .revisions) ?? []
        source = (try c.decodeIfPresent(String.self, forKey: .source)).flatMap(EarningsSource.init(rawValue:)) ?? .imported
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date(timeIntervalSince1970: 0)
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
    var compared = 0
    var beats = 0
    var misses = 0
    var inline = 0
    var awaiting = 0
    var averageSurprisePercent: Double?
    var beatRate: Double? { compared > 0 ? Double(beats) / Double(compared) * 100 : nil }
}

struct EarningsMergeSummary: Equatable, Sendable {
    var added = 0
    var updated = 0
    var revised = 0
    var removed = 0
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
        if abs(diff) < tolerance { return .inline }
        return diff > 0 ? .beat : .miss
    }

    static func sorted(_ events: [EarningsEvent]) -> [EarningsEvent] {
        events.sorted { ($0.day, $0.symbol) < ($1.day, $1.symbol) }
    }

    static func stats(_ events: [EarningsEvent], today: String) -> EarningsStats {
        var s = EarningsStats()
        var surprises: [Double] = []
        let soonLimit = EarningsDay.shifted(today, by: 14) ?? today
        for e in sorted(events) {
            switch e.outcome(today: today) {
            case .upcoming:
                s.upcoming += 1
                if e.day <= soonLimit { s.upcomingSoon += 1 }
                if s.next == nil { s.next = e }
            case .awaiting: s.awaiting += 1
            case .beat: s.beats += 1; s.compared += 1
            case .miss: s.misses += 1; s.compared += 1
            case .inline: s.inline += 1; s.compared += 1
            case .noEstimate: break
            }
            if let p = e.epsSurprisePercent { surprises.append(p) }
        }
        s.averageSurprisePercent = surprises.isEmpty ? nil : surprises.reduce(0, +) / Double(surprises.count)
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
        var history = old.revisions + edited.revisions
        if let row = snapshot(of: old, replacedByEps: edited.epsEstimate, revenue: edited.revenueEstimate) { history.append(row) }
        out.revisions = tidy(history)
        return out
    }

    /// Import and provider merge. Incoming values win where present; a missing incoming value never
    /// erases a stored one. A changed estimate pushes the previous estimate into the revision history.
    static func merge(existing: [EarningsEvent], incoming: [EarningsEvent]) -> (events: [EarningsEvent], summary: EarningsMergeSummary) {
        var byID = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        var summary = EarningsMergeSummary()
        for new in incoming {
            guard let old = byID[new.id] else {
                var fresh = new
                fresh.revisions = tidy(new.revisions)
                byID[new.id] = fresh
                summary.added += 1
                continue
            }
            var out = old
            out.session = new.session == .unknown ? old.session : new.session
            out.fiscalPeriod = new.fiscalPeriod ?? old.fiscalPeriod
            out.currency = new.currency
            out.epsEstimate = new.epsEstimate ?? old.epsEstimate
            out.epsActual = new.epsActual ?? old.epsActual
            out.revenueEstimate = new.revenueEstimate ?? old.revenueEstimate
            out.revenueActual = new.revenueActual ?? old.revenueActual
            var history = old.revisions + new.revisions
            if let row = snapshot(of: old, replacedByEps: out.epsEstimate, revenue: out.revenueEstimate) {
                history.append(row)
                summary.revised += 1
            }
            out.revisions = tidy(history)
            out.source = new.source
            out.updatedAt = max(old.updatedAt, new.updatedAt)
            if out != old { summary.updated += 1 }
            byID[new.id] = out
        }
        return (sorted(Array(byID.values)), summary)
    }

    /// Provider refresh for one symbol. Unreported provider rows dated today or later that the provider
    /// no longer lists are dropped first, so a rescheduled report does not leave a stale duplicate.
    static func reconcile(existing: [EarningsEvent], fetched: [EarningsEvent], symbol: String, today: String) -> (events: [EarningsEvent], summary: EarningsMergeSummary) {
        let ids = Set(fetched.map(\.id))
        let kept = existing.filter { !(!fetched.isEmpty && $0.symbol == symbol && $0.source == .twelveData && !$0.isReported && $0.day >= today && !ids.contains($0.id)) }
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
}

struct EarningsImport: Equatable, Sendable {
    var events: [EarningsEvent]
    /// Rows dropped because the symbol, date or currency was not valid.
    var skipped: Int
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
    }

    // A row that fails to decode is counted as skipped instead of failing the whole file.
    private struct Row: Codable {
        var event: EarningsEvent?
        init(_ event: EarningsEvent) { self.event = event }
        init(from decoder: Decoder) throws { event = try? EarningsEvent(from: decoder) }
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
        guard let symbol = cleanSymbol(raw.symbol), EarningsDay.date(raw.day) != nil, let currency = cleanCurrency(raw.currency) else { return nil }
        var e = raw
        e.symbol = symbol
        e.currency = currency
        let period = raw.fiscalPeriod?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        e.fiscalPeriod = period.isEmpty ? nil : String(period.prefix(40))
        e.epsEstimate = finite(raw.epsEstimate)
        e.epsActual = finite(raw.epsActual)
        e.revenueEstimate = finite(raw.revenueEstimate)
        e.revenueActual = finite(raw.revenueActual)
        var seen = Set<EarningsRevision>()
        e.revisions = Array(raw.revisions
            .filter { EarningsDay.date($0.asOf) != nil }
            .map { EarningsRevision(asOf: $0.asOf, epsEstimate: finite($0.epsEstimate), revenueEstimate: finite($0.revenueEstimate)) }
            .filter { ($0.epsEstimate != nil || $0.revenueEstimate != nil) && seen.insert($0).inserted }
            .sorted { $0.asOf < $1.asOf }
            .suffix(maxRevisions))
        return e
    }

    static func encode(_ events: [EarningsEvent], now: Date) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let doc = Document(format: format, version: version, exportedAt: now, events: EarningsMath.sorted(events).map(Row.init))
        return try encoder.encode(doc)
    }

    static func decode(_ data: Data, markAs source: EarningsSource? = nil) throws -> EarningsImport {
        guard data.count <= maxBytes else { throw EarningsCodecError.tooLarge }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let doc = try? decoder.decode(Document.self, from: data) else { throw EarningsCodecError.notEarningsDocument }
        if let f = doc.format, f != format { throw EarningsCodecError.notEarningsDocument }
        if let v = doc.version, v != version { throw EarningsCodecError.unsupportedVersion(v) }
        guard doc.events.count <= maxEvents else { throw EarningsCodecError.tooManyEvents }
        var byID: [String: EarningsEvent] = [:]
        var skipped = 0
        for row in doc.events {
            guard let raw = row.event, var event = normalized(raw) else { skipped += 1; continue }
            if let source { event.source = source }
            byID[event.id] = event
        }
        return EarningsImport(events: EarningsMath.sorted(Array(byID.values)), skipped: skipped)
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
        return EarningsMath.sorted([
            make("SMPL.A", 9, .afterClose, "Q4", eps: (1.42, nil), revenue: (8.65e9, nil), revisions: [
                EarningsRevision(asOf: day(-60), epsEstimate: 1.31, revenueEstimate: 8.40e9),
                EarningsRevision(asOf: day(-21), epsEstimate: 1.38, revenueEstimate: 8.58e9)
            ]),
            make("SMPL.A", -82, .afterClose, "Q3", eps: (1.25, 1.36), revenue: (8.10e9, 8.31e9), revisions: [
                EarningsRevision(asOf: day(-140), epsEstimate: 1.19, revenueEstimate: 7.95e9)
            ]),
            make("SMPL.A", -173, .afterClose, "Q2", eps: (1.18, 1.12), revenue: (7.80e9, 7.74e9)),
            make("SMPL.A", -264, .afterClose, "Q1", eps: (1.05, 1.052), revenue: (7.40e9, 7.401e9)),
            make("SMPL.A", -355, .afterClose, "Q4", eps: (0.98, 1.07), revenue: (7.10e9, 7.32e9)),
            make("SMPL.B", 23, .beforeOpen, "Q3", eps: (-0.18, nil), revenue: (4.2e8, nil), revisions: [
                EarningsRevision(asOf: day(-30), epsEstimate: -0.12, revenueEstimate: 4.4e8)
            ]),
            make("SMPL.B", -68, .beforeOpen, "Q2", eps: (-0.25, -0.31), revenue: (3.9e8, 3.6e8)),
            make("SMPL.B", -159, .beforeOpen, "Q1", eps: (nil, -0.40), revenue: (nil, 3.3e8)),
            make("SMPL.C", 51, .unknown, "H2", eps: (nil, nil), revenue: (nil, nil)),
            make("SMPL.C", -3, .duringMarket, "H1", eps: (2.10, nil), revenue: (1.25e10, nil)),
            make("SMPL.C", -185, .duringMarket, "H2", eps: (1.95, 2.20), revenue: (1.18e10, 1.21e10))
        ])
    }
}

// MARK: - Local store

/// Owns the user's calendar file. `init` touches nothing; the file is read on `load()` and
/// written only after a user-initiated change.
@MainActor @Observable
final class EarningsStore {
    private(set) var events: [EarningsEvent] = []
    private(set) var loaded = false
    /// True when the last read or write failed. The UI turns this into a bilingual notice.
    private(set) var storageFailed = false
    private(set) var recoveredCorruptFile = false
    @ObservationIgnored let fileURL: URL

    init(fileURL: URL) { self.fileURL = fileURL }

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
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            events = try EarningsCodec.decode(data).events
        } catch {
            // Keep the unreadable file for the user instead of overwriting it on the next save.
            let aside = fileURL.deletingLastPathComponent().appendingPathComponent("earnings.corrupt.json")
            try? FileManager.default.removeItem(at: aside)
            if (try? FileManager.default.moveItem(at: fileURL, to: aside)) != nil { recoveredCorruptFile = true }
            storageFailed = true
        }
    }

    func event(id: String?) -> EarningsEvent? { id.flatMap { id in events.first { $0.id == id } } }

    /// Save a user edit. `replacing` is the id before the edit, so a changed symbol or date moves the entry.
    @discardableResult
    func save(edited: EarningsEvent, replacing oldID: String?) -> Bool {
        guard let event = EarningsCodec.normalized(edited) else { return false }
        let old = self.event(id: oldID) ?? self.event(id: event.id)
        var rest = events.filter { $0.id != oldID && $0.id != event.id }
        rest.append(EarningsMath.applyEdit(event, over: old))
        events = EarningsMath.sorted(rest)
        persist()
        return true
    }

    func delete(id: String) {
        events.removeAll { $0.id == id }
        persist()
    }

    func remove(source: EarningsSource) {
        events.removeAll { $0.source == source }
        persist()
    }

    func removeAll() {
        events = []
        persist()
    }

    @discardableResult
    func merge(_ incoming: [EarningsEvent]) -> EarningsMergeSummary {
        let result = EarningsMath.merge(existing: events, incoming: incoming.compactMap(EarningsCodec.normalized))
        events = result.events
        persist()
        return result.summary
    }

    @discardableResult
    func reconcile(fetched: [EarningsEvent], symbol: String, today: String) -> EarningsMergeSummary {
        let result = EarningsMath.reconcile(existing: events, fetched: fetched.compactMap(EarningsCodec.normalized), symbol: symbol, today: today)
        events = result.events
        persist()
        return result.summary
    }

    private func persist() {
        do {
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try EarningsCodec.encode(events, now: Date()).write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            storageFailed = false
        } catch {
            storageFailed = true
        }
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
