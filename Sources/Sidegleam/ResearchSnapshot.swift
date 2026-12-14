import Foundation

struct ResearchSnapshot: Sendable {
    enum Failure: Error { case invalid, changed, storage }
    let exportedAt: Date
    let content: ResearchImport

    static func request(_ raw: String) throws -> URLRequest {
        let url = try NewsSource.validatedURL(raw)
        guard let host = url.host?.lowercased(), url.port == nil || url.port == 443,
              host.contains("."), !host.hasSuffix(".local"), !host.hasSuffix(".localhost"),
              host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty }),
              let suffix = host.split(separator: ".").last, suffix.allSatisfy({ $0.isLetter }),
              raw.utf8.count <= 2048 else { throw Failure.invalid }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    static func fetch(_ raw: String, client: WebClient) async throws -> Self {
        let request = try request(raw)
        let (data, response) = try await client.send(request)
        try Task.checkCancellation()
        guard response.statusCode == 200, response.url == request.url else { throw Failure.invalid }
        return try decode(data)
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= ResearchCodec.maxBytes,
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["version"] as? Int == ResearchCodec.version,
              let stamp = root["exportedAt"] as? String, let date = ISO8601DateFormatter().date(from: stamp)
        else { throw Failure.invalid }
        let content = try ResearchCodec.decode(data)
        guard content.skipped == 0, !content.verdicts.isEmpty || !content.indicators.isEmpty else { throw Failure.invalid }
        // The file importer is intentionally forgiving. Remote rows must survive normalization intact.
        let encoded = try ResearchCodec.encode(verdicts: content.verdicts, indicators: content.indicators,
                                               benchmark: "", now: date)
        let normalized = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        for key in ["verdicts", "indicators"] {
            guard let original = root[key] as? [NSDictionary], let rows = normalized?[key] as? [NSDictionary],
                  original.count == rows.count else { throw Failure.invalid }
            var byID: [String: NSDictionary] = [:]
            for row in rows {
                guard let id = row["id"] as? String else { throw Failure.invalid }
                byID[id] = row
            }
            for row in original {
                guard let id = row["id"] as? String, byID.removeValue(forKey: id) == row else { throw Failure.invalid }
            }
        }
        return Self(exportedAt: date, content: content)
    }

    struct StatusChange: Equatable, Identifiable {
        let local: ResearchVerdict
        let stale: Bool
        var id: String { local.id }
    }

    struct MonitorKey: Hashable {
        let verdict: String
        let item: String
    }

    struct Revision: Equatable, Identifiable {
        let local: ResearchMonitorItem
        let source: ResearchSourceReading
        var id: String { local.id }
    }

    struct MonitorGroup: Equatable, Identifiable {
        let revisions: [Revision]
        let local: ResearchVerdict
        let missing: [ResearchMonitorItem]
        var id: String { local.id }
        var remaining: Int { ResearchCodec.maxMonitoring - local.monitoring.count }
        func key(_ item: ResearchMonitorItem) -> MonitorKey { MonitorKey(verdict: id, item: item.id) }
    }

    struct Plan: Equatable {
        let monitorGroups: [MonitorGroup]
        let exportedAt: Date
        let statusChanges: [StatusChange]
        let additions: ResearchImport
        let newIndicators: Int
        let addedDays: Int
        let keptVerdicts: Int
        let incompatible: Int
        let conflictingDays: Int
        var hasChanges: Bool { !additions.verdicts.isEmpty || !additions.indicators.isEmpty }
    }

    @MainActor func plan(for store: ResearchStore) -> Plan {
        let known = Dictionary(uniqueKeysWithValues: store.verdicts.map { ($0.id, $0) })
        let verdicts = content.verdicts.filter { known[$0.id] == nil }
        let matches = content.verdicts.compactMap { incoming -> (ResearchVerdict, ResearchVerdict)? in
            guard let local = known[incoming.id],
                  !local.sample, !incoming.sample, !local.archived, !incoming.archived,
                  local.symbol == incoming.symbol, local.stanceDay == incoming.stanceDay,
                  local.stance == incoming.stance else { return nil }
            return (local, incoming)
        }
        let cutoff = ResearchDay.string(min(exportedAt, Date()))
        let groups = matches.compactMap { local, incoming -> MonitorGroup? in
            let items = Dictionary(uniqueKeysWithValues: local.monitoring.map { ($0.id, $0) })
            let missing = incoming.monitoring.filter { items[$0.id] == nil }
            let revisions = incoming.monitoring.compactMap { item -> Revision? in
                guard let prior = items[item.id], prior.sameDefinition(as: item),
                      let reading = item.reading, let day = item.readingAsOf, !item.latest.isEmpty,
                      day <= cutoff, day > (prior.sourceReading?.day ?? ""),
                      prior.sourceReading != nil || item.latest != prior.latest else { return nil }
                return Revision(local: prior, source: ResearchSourceReading(latest: item.latest, reading: reading, day: day))
            }
            return missing.isEmpty && revisions.isEmpty ? nil : MonitorGroup(revisions: revisions, local: local, missing: missing)
        }
        let changes = matches.compactMap { local, incoming -> StatusChange? in
            guard let stale = incoming.stale, stale != (local.stale ?? false) else { return nil }
            return StatusChange(local: local, stale: stale)
        }
        var indicators: [ResearchIndicator] = []
        var added = 0, days = 0, incompatible = 0, conflicts = 0
        for incoming in content.indicators {
            guard var local = store.indicator(id: incoming.id) else {
                indicators.append(incoming)
                added += 1
                days += incoming.observations.count
                continue
            }
            guard local.name == incoming.name, local.unit == incoming.unit, local.symbol == incoming.symbol,
                  local.sample == incoming.sample else { incompatible += 1; continue }
            let existing = Dictionary(uniqueKeysWithValues: local.observations.map { ($0.day, $0.value) })
            local.observations = incoming.observations.filter { point in
                guard let value = existing[point.day] else { return true }
                if value != point.value { conflicts += 1 }
                return false
            }
            if !local.observations.isEmpty {
                days += local.observations.count
                indicators.append(local)
            }
        }
        return Plan(monitorGroups: groups, exportedAt: exportedAt, statusChanges: changes, additions: ResearchImport(verdicts: verdicts, indicators: indicators, benchmark: nil, skipped: 0),
                    newIndicators: added, addedDays: days, keptVerdicts: content.verdicts.count - verdicts.count,
                    incompatible: incompatible, conflictingDays: conflicts)
    }
}
