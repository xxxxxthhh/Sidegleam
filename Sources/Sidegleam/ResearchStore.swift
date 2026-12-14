import Foundation

// MARK: - JSON document

enum ResearchCodecError: Error, Equatable {
    case tooLarge, notResearchDocument, unsupportedVersion(Int), tooManyRows

    func message(chinese: Bool) -> String {
        switch self {
        case .tooLarge: chinese ? "文件超过 4 MB，未导入。" : "The file is larger than 4 MB and was not imported."
        case .notResearchDocument: chinese ? "这不是 Sidegleam 研究 JSON 文件。" : "This is not a Sidegleam research JSON file."
        case .unsupportedVersion(let v): chinese ? "不支持的文件版本 \(v)。" : "Unsupported file version \(v)."
        case .tooManyRows: chinese ? "文件中的条目过多，未导入。" : "The file has too many entries and was not imported."
        }
    }
}

struct ResearchImport: Equatable, Sendable {
    var verdicts: [ResearchVerdict]
    var indicators: [ResearchIndicator]
    var benchmark: String?
    /// Verdict or indicator rows dropped because a required field was missing or invalid.
    var skipped: Int
}

private extension KeyedDecodingContainer {
    func opt<T: Decodable>(_ key: Key) -> T? { (try? decodeIfPresent(T.self, forKey: key)) ?? nil }
}

private struct ResearchLossy<T: Decodable>: Decodable {
    var value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

extension ResearchEvidence {
    private enum K: String, CodingKey { case id, day, direction, title, detail, source }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = c.opt(.id) ?? ""
        day = try c.decode(String.self, forKey: .day)
        direction = c.opt(.direction) ?? .context
        title = try c.decode(String.self, forKey: .title)
        detail = c.opt(.detail) ?? ""
        source = c.opt(.source) ?? ""
    }
}

extension ResearchMonitorItem {
    private enum K: String, CodingKey { case id, thesis, theme, metric, trigger, latest, nextCheck, reading, readingAsOf, sourceReading }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = c.opt(.id) ?? ""
        thesis = c.opt(.thesis) ?? .either
        theme = c.opt(.theme) ?? ""
        metric = try c.decode(String.self, forKey: .metric)
        trigger = c.opt(.trigger) ?? ""
        latest = c.opt(.latest) ?? ""
        nextCheck = c.opt(.nextCheck)
        reading = c.opt(.reading)
        readingAsOf = c.opt(.readingAsOf)
        sourceReading = c.opt(.sourceReading)
    }
}

extension ResearchVerdict {
    private enum K: String, CodingKey {
        case id, symbol, company, stance, conviction, stanceDay, priceAtStance, lastPrice, currency, thesis, archived, stale, sample, evidence, monitoring
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = c.opt(.id) ?? ""
        symbol = try c.decode(String.self, forKey: .symbol)
        company = c.opt(.company) ?? ""
        stance = try c.decode(ResearchStance.self, forKey: .stance)
        conviction = c.opt(.conviction) ?? .medium
        stanceDay = try c.decode(String.self, forKey: .stanceDay)
        priceAtStance = c.opt(.priceAtStance)
        lastPrice = c.opt(.lastPrice)
        currency = c.opt(.currency) ?? "USD"
        thesis = c.opt(.thesis) ?? ""
        archived = c.opt(.archived) ?? false
        stale = try c.decodeIfPresent(Bool.self, forKey: .stale)
        sample = c.opt(.sample) ?? false
        evidence = ((try? c.decodeIfPresent([ResearchLossy<ResearchEvidence>].self, forKey: .evidence)) ?? nil)?.compactMap(\.value) ?? []
        monitoring = ((try? c.decodeIfPresent([ResearchLossy<ResearchMonitorItem>].self, forKey: .monitoring)) ?? nil)?.compactMap(\.value) ?? []
    }
}

extension ResearchIndicator {
    private enum K: String, CodingKey { case id, name, symbol, unit, decimals, note, sample, observations }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        id = c.opt(.id) ?? ""
        name = try c.decode(String.self, forKey: .name)
        symbol = c.opt(.symbol)
        unit = c.opt(.unit) ?? .pt
        decimals = c.opt(.decimals) ?? 2
        note = c.opt(.note) ?? ""
        sample = c.opt(.sample) ?? false
        observations = ((try? c.decodeIfPresent([ResearchLossy<ResearchObservation>].self, forKey: .observations)) ?? nil)?.compactMap(\.value) ?? []
    }
}

enum ResearchCodec {
    static let format = "sidegleam.research"
    static let version = 1
    static let maxBytes = 4_000_000
    static let maxVerdicts = 2000
    static let maxIndicators = 200
    static let maxEvidence = 200
    static let maxMonitoring = 100
    static let maxObservations = 5000

    private struct Document: Codable {
        var format: String?
        var version: Int?
        var exportedAt: Date?
        var benchmark: String?
        var verdicts: [Row<ResearchVerdict>]
        var indicators: [Row<ResearchIndicator>]

        enum CodingKeys: String, CodingKey { case format, version, exportedAt, benchmark, verdicts, indicators }
        init(format: String?, version: Int?, exportedAt: Date?, benchmark: String?, verdicts: [Row<ResearchVerdict>], indicators: [Row<ResearchIndicator>]) {
            self.format = format; self.version = version; self.exportedAt = exportedAt
            self.benchmark = benchmark; self.verdicts = verdicts; self.indicators = indicators
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            format = try c.decodeIfPresent(String.self, forKey: .format)
            version = try c.decodeIfPresent(Int.self, forKey: .version)
            exportedAt = try c.decodeIfPresent(Date.self, forKey: .exportedAt)
            benchmark = try c.decodeIfPresent(String.self, forKey: .benchmark)
            verdicts = try c.decodeIfPresent([Row<ResearchVerdict>].self, forKey: .verdicts) ?? []
            indicators = try c.decodeIfPresent([Row<ResearchIndicator>].self, forKey: .indicators) ?? []
        }
    }

    /// A row that fails to decode is counted as skipped instead of failing the whole file.
    private struct Row<T: Codable>: Codable {
        var value: T?
        init(_ value: T) { self.value = value }
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
        func encode(to encoder: Encoder) throws { try value?.encode(to: encoder) }
    }

    // MARK: Cleaning

    static func cleanSymbol(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard (1...24).contains(s.count), s.unicodeScalars.allSatisfy({ c in
            ("A"..."Z").contains(c) || ("0"..."9").contains(c) || ".-:^=_".unicodeScalars.contains(c)
        }) else { return nil }
        return s
    }

    static func cleanCurrency(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return s.count == 3 && s.unicodeScalars.allSatisfy({ ("A"..."Z").contains($0) }) ? s : nil
    }

    static func clip(_ s: String, _ n: Int) -> String { String(s.trimmingCharacters(in: .whitespacesAndNewlines).prefix(n)) }

    private static func finite(_ v: Double?, positive: Bool = false) -> Double? {
        guard let v, v.isFinite, !positive || v > 0 else { return nil }
        return v
    }

    private static func cleanID(_ raw: String, fallback: String, taken: inout Set<String>) -> String {
        var base = clip(raw, 80)
        if base.isEmpty { base = fallback }
        var id = base, n = 2
        while !taken.insert(id).inserted { id = "\(base)-\(n)"; n += 1 }
        return id
    }

    static func normalized(_ raw: ResearchVerdict) -> ResearchVerdict? {
        guard let symbol = cleanSymbol(raw.symbol), ResearchDay.isValid(raw.stanceDay),
              let currency = cleanCurrency(raw.currency) else { return nil }
        var v = raw
        v.symbol = symbol
        v.currency = currency
        v.company = clip(raw.company, 120)
        if v.company.isEmpty { v.company = symbol }
        v.id = clip(raw.id, 80)
        if v.id.isEmpty { v.id = "\(symbol.lowercased())-\(raw.stanceDay)" }
        v.priceAtStance = finite(raw.priceAtStance, positive: true)
        v.lastPrice = finite(raw.lastPrice, positive: true)
        v.thesis = clip(raw.thesis, 8000)

        var taken = Set<String>()
        v.evidence = raw.evidence.prefix(maxEvidence).enumerated().compactMap { i, e in
            guard ResearchDay.isValid(e.day) else { return nil }
            var e = e
            e.title = clip(e.title, 200)
            guard !e.title.isEmpty else { return nil }
            e.detail = clip(e.detail, 4000)
            e.source = clip(e.source, 300)
            e.id = cleanID(e.id, fallback: "e\(i + 1)", taken: &taken)
            return e
        }.sorted { ($1.day, $0.id) < ($0.day, $1.id) }

        taken = []
        v.monitoring = raw.monitoring.prefix(maxMonitoring).enumerated().compactMap { i, m in
            var m = m
            m.metric = clip(m.metric, 200)
            guard !m.metric.isEmpty else { return nil }
            m.theme = clip(m.theme, 60)
            m.trigger = clip(m.trigger, 1000)
            m.latest = clip(m.latest, 1000)
            if let source = m.sourceReading, !ResearchDay.isValid(source.day) || source.latest.isEmpty || clip(source.latest, 1000) != source.latest {
                m.sourceReading = nil
            }
            m.nextCheck = m.nextCheck.flatMap { ResearchDay.due($0) != nil ? $0 : nil }
            m.readingAsOf = m.readingAsOf.flatMap { ResearchDay.isValid($0) ? $0 : nil }
            if m.reading == nil { m.readingAsOf = nil }
            m.id = cleanID(m.id, fallback: "m\(i + 1)", taken: &taken)
            return m
        }
        return v
    }

    static func normalized(_ raw: ResearchIndicator) -> ResearchIndicator? {
        let name = clip(raw.name, 80)
        guard !name.isEmpty else { return nil }
        var i = raw
        i.name = name
        i.id = clip(raw.id, 80)
        if i.id.isEmpty { i.id = name.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: "-") }
        if i.id.isEmpty { return nil }
        i.symbol = raw.symbol.flatMap(cleanSymbol)
        i.decimals = max(0, min(raw.decimals, 6))
        i.note = clip(raw.note, 1000)
        var byDay: [String: Double] = [:]
        for o in raw.observations where o.value.isFinite && ResearchDay.isValid(o.day) { byDay[o.day] = o.value }
        i.observations = byDay.map { ResearchObservation(day: $0.key, value: $0.value) }.sorted { $0.day < $1.day }.suffix(maxObservations)
        return i
    }

    // MARK: Encode / decode

    static func encode(verdicts: [ResearchVerdict], indicators: [ResearchIndicator], benchmark: String, now: Date) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let doc = Document(format: format, version: version, exportedAt: now, benchmark: benchmark.isEmpty ? nil : benchmark,
                           verdicts: ResearchMath.sorted(verdicts).map(Row.init),
                           indicators: indicators.sorted { ($0.name, $0.id) < ($1.name, $1.id) }.map(Row.init))
        guard verdicts.count <= maxVerdicts, indicators.count <= maxIndicators,
              indicators.allSatisfy({ $0.observations.count <= maxObservations }) else { throw ResearchCodecError.tooManyRows }
        let data = try encoder.encode(doc)
        guard data.count <= maxBytes else { throw ResearchCodecError.tooLarge }
        return data
    }

    static func decode(_ data: Data, markAsSample: Bool? = nil) throws -> ResearchImport {
        guard data.count <= maxBytes else { throw ResearchCodecError.tooLarge }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let doc = try? decoder.decode(Document.self, from: data), doc.format == format else { throw ResearchCodecError.notResearchDocument }
        if let v = doc.version, v != version { throw ResearchCodecError.unsupportedVersion(v) }
        guard doc.verdicts.count <= maxVerdicts, doc.indicators.count <= maxIndicators else { throw ResearchCodecError.tooManyRows }
        var skipped = 0
        var vs: [String: ResearchVerdict] = [:]
        for row in doc.verdicts {
            guard let raw = row.value, var v = normalized(raw) else { skipped += 1; continue }
            if let s = markAsSample { v.sample = s }
            vs[v.id] = v
        }
        var inds: [String: ResearchIndicator] = [:]
        for row in doc.indicators {
            guard let raw = row.value, var i = normalized(raw) else { skipped += 1; continue }
            if let s = markAsSample { i.sample = s }
            inds[i.id] = i
        }
        return ResearchImport(verdicts: ResearchMath.sorted(Array(vs.values)),
                              indicators: inds.values.sorted { ($0.name, $0.id) < ($1.name, $1.id) },
                              benchmark: doc.benchmark.flatMap(cleanSymbol), skipped: skipped)
    }
}

// MARK: - Synthetic sample

/// Deterministic, invented companies and indicators. Used for the exportable template and the optional sample load.
enum ResearchSample {
    static func verdicts(today: String) -> [ResearchVerdict] {
        func day(_ offset: Int) -> String { ResearchDay.shifted(today, by: offset) ?? today }
        func ev(_ id: String, _ off: Int, _ d: ResearchDirection, _ title: String, _ detail: String, _ source: String) -> ResearchEvidence {
            ResearchEvidence(id: id, day: day(off), direction: d, title: title, detail: detail, source: source)
        }
        func mon(_ id: String, _ t: ResearchThesis, _ theme: String, _ metric: String, _ trigger: String, _ latest: String,
                 next: String?, reading: ResearchReading?, asOf: Int?) -> ResearchMonitorItem {
            ResearchMonitorItem(id: id, thesis: t, theme: theme, metric: metric, trigger: trigger, latest: latest,
                                nextCheck: next, reading: reading, readingAsOf: asOf.map(day))
        }
        let list = [
            ResearchVerdict(id: "smpl-a-sample", symbol: "SMPL.A", company: "Sample Alpha Corp (invented)", stance: .constructive, conviction: .medium,
                            stanceDay: day(-90), priceAtStance: 100, lastPrice: 112, currency: "USD",
                            thesis: "Invented example. Demand recovery plus margin expansion should outgrow the sector.",
                            archived: false, sample: true,
                            evidence: [
                                ev("e1", -85, .supports, "Orders grew two quarters in a row", "Invented figures for illustration.", "Sample filing, page 12"),
                                ev("e2", -40, .contradicts, "Input costs rose", "Margin guidance trimmed by 50 bp.", "Sample call transcript"),
                                ev("e3", -10, .context, "New competitor announced", "No share data yet.", "Sample news item"),
                            ],
                            monitoring: [
                                mon("m1", .bull, "demand", "Order backlog", "Backlog falls two quarters in a row", "Backlog up 4% quarter on quarter.",
                                    next: day(-12), reading: .within, asOf: -30),
                                mon("m2", .bear, "pricing", "Gross margin", "Gross margin below 40%", "41.5% in the latest report.",
                                    next: String(day(20).prefix(7)), reading: .unclear, asOf: -5),
                            ]),
            ResearchVerdict(id: "smpl-b-sample", symbol: "SMPL.B", company: "Sample Beta Ltd (invented)", stance: .cautious, conviction: .low,
                            stanceDay: day(-45), priceAtStance: 50, lastPrice: 47.5, currency: "USD",
                            thesis: "Invented example. Leverage is high and guidance looks stretched.",
                            archived: false, sample: true,
                            evidence: [ev("e1", -44, .supports, "Debt due next year", "Refinancing not yet announced.", "Sample balance sheet")],
                            monitoring: [
                                mon("m1", .bear, "execution", "Refinancing", "No refinancing by next report", "Nothing announced.", next: day(5), reading: .breached, asOf: -2),
                            ]),
            ResearchVerdict(id: "smpl-c-sample", symbol: "SMPL.C", company: "Sample Gamma plc (invented)", stance: .neutralWatch, conviction: .low,
                            stanceDay: day(-200), priceAtStance: 20, lastPrice: nil, currency: "USD",
                            thesis: "Invented example. Waiting for a clearer entry; closed for now.",
                            archived: true, sample: true, evidence: [], monitoring: []),
        ]
        return ResearchMath.sorted(list.compactMap(ResearchCodec.normalized))
    }

    static func indicators(today: String) -> [ResearchIndicator] {
        func series(count: Int, step: Int, base: Double, drift: Double, wave: Double) -> [ResearchObservation] {
            (0..<count).map { i in
                let off = -(count - 1 - i) * step
                // Triangle wave keeps the data deterministic without any random source.
                let phase = Double((i * 7) % 10) / 10
                let tri = abs(phase - 0.5) * 2 - 0.5
                return ResearchObservation(day: ResearchDay.shifted(today, by: off) ?? today, value: base + drift * Double(i) + wave * tri)
            }
        }
        return [
            ResearchIndicator(id: "sample-rate-10y", name: "Sample 10Y rate", symbol: nil, unit: .bp, decimals: 2,
                              note: "Invented yield in percent. Change shown in basis points.", sample: true,
                              observations: series(count: 16, step: 4, base: 4.0, drift: 0.02, wave: 0.12)),
            ResearchIndicator(id: "sample-vol", name: "Sample volatility index", symbol: nil, unit: .pt, decimals: 1,
                              note: "Invented index level. Change shown in points.", sample: true,
                              observations: series(count: 16, step: 4, base: 18, drift: -0.15, wave: 3)),
            ResearchIndicator(id: "sample-fx", name: "Sample FX rate", symbol: nil, unit: .pct, decimals: 4,
                              note: "Invented exchange rate. Change shown in percent.", sample: true,
                              observations: series(count: 16, step: 4, base: 1.08, drift: 0.001, wave: 0.01)),
        ]
    }
}

// MARK: - Store

struct ResearchMergeSummary: Equatable, Sendable {
    var verdictsAdded = 0, verdictsUpdated = 0, indicatorsAdded = 0, indicatorsUpdated = 0
}

/// Local persistence. Reads the file once when the view opens; writes only after a user-initiated change.
@MainActor @Observable
final class ResearchStore {
    private(set) var verdicts: [ResearchVerdict] = []
    private(set) var indicators: [ResearchIndicator] = []
    /// Quote symbol of the benchmark used for relative performance. Empty means none.
    private(set) var benchmark = ""
    private(set) var loaded = false
    private(set) var storageFailed = false
    private(set) var capacityExceeded = false
    private(set) var recoveredCorruptFile = false
    /// The unreadable file could not be moved aside, so nothing is written until the user resets.
    private(set) var writeBlocked = false
    @ObservationIgnored let fileURL: URL

    init(fileURL: URL) { self.fileURL = fileURL }

    /// A Sidegleam-only location, separate from earnings and from any other app's storage.
    nonisolated static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Sidegleam", isDirectory: true)
            .appendingPathComponent("Research", isDirectory: true)
            .appendingPathComponent("research.json")
    }

    func load() {
        guard !loaded else { return }
        loaded = true
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            let doc = try ResearchCodec.decode(data)
            verdicts = doc.verdicts
            indicators = doc.indicators
            benchmark = doc.benchmark ?? ""
        } catch {
            storageFailed = true
            let dir = fileURL.deletingLastPathComponent()
            for n in 1...20 {
                let aside = dir.appendingPathComponent(n == 1 ? "research.corrupt.json" : "research.corrupt-\(n).json")
                guard !FileManager.default.fileExists(atPath: aside.path) else { continue }
                if (try? FileManager.default.moveItem(at: fileURL, to: aside)) != nil { recoveredCorruptFile = true }
                break
            }
            writeBlocked = !recoveredCorruptFile
        }
    }

    func verdict(id: String?) -> ResearchVerdict? { id.flatMap { id in verdicts.first { $0.id == id } } }
    func indicator(id: String?) -> ResearchIndicator? { id.flatMap { id in indicators.first { $0.id == id } } }

    /// Save an edited verdict. `replacing` is the id before the edit; a clash with another verdict gets a numeric suffix.
    @discardableResult
    func save(_ edited: ResearchVerdict, replacing oldID: String?) -> ResearchVerdict? {
        guard var v = ResearchCodec.normalized(edited) else { return nil }
        let others = verdicts.filter { $0.id != oldID }
        if oldID != v.id || verdict(id: v.id) == nil {
            let base = v.id
            var n = 2
            while others.contains(where: { $0.id == v.id }) { v.id = "\(base)-\(n)"; n += 1 }
        }
        verdicts = ResearchMath.sorted(others + [v])
        persist()
        return v
    }

    func deleteVerdict(id: String) {
        verdicts.removeAll { $0.id == id }
        persist()
    }

    func setStale(_ stale: Bool, id: String) {
        guard let i = verdicts.firstIndex(where: { $0.id == id }) else { return }
        verdicts[i].stale = stale
        persist()
    }

    func setArchived(_ archived: Bool, id: String) {
        guard let i = verdicts.firstIndex(where: { $0.id == id }) else { return }
        verdicts[i].archived = archived
        persist()
    }

    /// Record the user's reading of a monitored item.
    func setReading(_ reading: ResearchReading?, item: String, in verdictID: String, day: String) {
        guard let i = verdicts.firstIndex(where: { $0.id == verdictID }),
              let j = verdicts[i].monitoring.firstIndex(where: { $0.id == item }) else { return }
        verdicts[i].monitoring[j].reading = reading
        verdicts[i].monitoring[j].readingAsOf = reading == nil ? nil : (ResearchDay.isValid(day) ? day : nil)
        persist()
    }

    @discardableResult
    func save(_ edited: ResearchIndicator, replacing oldID: String?) -> ResearchIndicator? {
        guard var i = ResearchCodec.normalized(edited) else { return nil }
        let others = indicators.filter { $0.id != oldID }
        let base = i.id
        var n = 2
        while others.contains(where: { $0.id == i.id }) { i.id = "\(base)-\(n)"; n += 1 }
        indicators = (others + [i]).sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        persist()
        return i
    }

    func deleteIndicator(id: String) {
        indicators.removeAll { $0.id == id }
        persist()
    }

    /// Add or replace one observation (one value per day).
    @discardableResult
    func addObservation(_ o: ResearchObservation, to id: String) -> Bool {
        guard o.value.isFinite, ResearchDay.isValid(o.day), let i = indicators.firstIndex(where: { $0.id == id }) else { return false }
        indicators[i].observations.removeAll { $0.day == o.day }
        indicators[i].observations.append(o)
        indicators[i].observations.sort { $0.day < $1.day }
        if indicators[i].observations.count > ResearchCodec.maxObservations { indicators[i].observations.removeFirst() }
        persist()
        return true
    }

    func removeObservation(day: String, from id: String) {
        guard let i = indicators.firstIndex(where: { $0.id == id }) else { return }
        indicators[i].observations.removeAll { $0.day == day }
        persist()
    }

    func setBenchmark(_ raw: String) {
        benchmark = ResearchCodec.cleanSymbol(raw) ?? ""
        persist()
    }

    /// Import replaces entries that have the same id and adds the rest. Nothing else is removed.
    @discardableResult
    func merge(_ incoming: ResearchImport) -> ResearchMergeSummary {
        var s = ResearchMergeSummary()
        var vs = Dictionary(verdicts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for var v in incoming.verdicts {
            if v.sample, vs[v.id]?.sample == false { continue }
            if v.stale == nil { v.stale = vs[v.id]?.stale }
            if vs.updateValue(v, forKey: v.id) == nil { s.verdictsAdded += 1 } else { s.verdictsUpdated += 1 }
        }
        var inds = Dictionary(indicators.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for i in incoming.indicators {
            if var old = inds[i.id] {
                if i.sample && !old.sample { continue }
                // Keep days the file does not mention; the file wins on shared days.
                var byDay = Dictionary(old.observations.map { ($0.day, $0.value) }, uniquingKeysWith: { a, _ in a })
                for o in i.observations { byDay[o.day] = o.value }
                old = i
                old.observations = byDay.map { ResearchObservation(day: $0.key, value: $0.value) }.sorted { $0.day < $1.day }
                inds[i.id] = old
                s.indicatorsUpdated += 1
            } else { inds[i.id] = i; s.indicatorsAdded += 1 }
        }
        let nextBenchmark = benchmark.isEmpty ? incoming.benchmark ?? "" : benchmark
        guard (try? ResearchCodec.encode(verdicts: Array(vs.values), indicators: Array(inds.values), benchmark: nextBenchmark, now: .now)) != nil else {
            capacityExceeded = true
            return ResearchMergeSummary()
        }
        verdicts = ResearchMath.sorted(Array(vs.values))
        indicators = inds.values.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        if let b = incoming.benchmark, benchmark.isEmpty { benchmark = b }
        persist()
        return s
    }

    func apply(_ snapshot: ResearchSnapshot, reviewed: ResearchSnapshot.Plan, selectedStatuses: Set<String> = [],
               selectedMonitors: Set<ResearchSnapshot.MonitorKey> = []) throws {
        guard loaded, !writeBlocked, !storageFailed else { throw ResearchSnapshot.Failure.storage }
        guard reviewed.hasChanges || !selectedStatuses.isEmpty || !selectedMonitors.isEmpty,
              selectedStatuses.isSubset(of: Set(reviewed.statusChanges.map(\.id))),
              snapshot.plan(for: self) == reviewed else { throw ResearchSnapshot.Failure.changed }
        let before = (verdicts, indicators)
        var accepted = reviewed.additions
        var updates: [String: ResearchVerdict] = [:]
        for change in reviewed.statusChanges where selectedStatuses.contains(change.id) {
            var row = change.local
            row.stale = change.stale
            updates[row.id] = row
        }
        var pending = selectedMonitors
        for group in reviewed.monitorGroups {
            var row = updates[group.id] ?? group.local
            for var item in group.missing where pending.remove(group.key(item)) != nil {
                guard row.monitoring.count < ResearchCodec.maxMonitoring else { throw ResearchSnapshot.Failure.changed }
                // Source assessments are preview-only. Personal readings must be entered locally.
                item.reading = nil
                item.readingAsOf = nil
                item.sourceReading = nil
                row.monitoring.append(item)
            }
            for update in group.revisions where pending.remove(group.key(update.local)) != nil {
                guard let index = row.monitoring.firstIndex(of: update.local) else { throw ResearchSnapshot.Failure.changed }
                row.monitoring[index].sourceReading = update.source
            }
            if row != group.local { updates[group.id] = row }
        }
        guard pending.isEmpty else { throw ResearchSnapshot.Failure.changed }
        accepted.verdicts.append(contentsOf: updates.values)
        _ = merge(accepted)
        if storageFailed || capacityExceeded {
            (verdicts, indicators) = before
            throw ResearchSnapshot.Failure.storage
        }
    }

    func removeSamples() {
        verdicts.removeAll { $0.sample }
        indicators.removeAll { $0.sample }
        persist()
    }

    func removeAll() {
        verdicts = []
        indicators = []
        benchmark = ""
        writeBlocked = false
        persist()
    }

    var hasSamples: Bool { verdicts.contains { $0.sample } || indicators.contains { $0.sample } }

    func exportData(now: Date) throws -> Data {
        try ResearchCodec.encode(verdicts: verdicts, indicators: indicators, benchmark: benchmark, now: now)
    }

    private func persist() {
        capacityExceeded = false
        guard !writeBlocked else { storageFailed = true; return }
        do {
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try exportData(now: Date()).write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            storageFailed = false
        } catch {
            storageFailed = true
        }
    }
}
