import XCTest
@testable import Sidegleam

@MainActor
final class ResearchSnapshotTests: XCTestCase {
    private let day = "2026-04-10"
    private func sample() throws -> Data {
        try ResearchCodec.encode(verdicts: ResearchSample.verdicts(today: day), indicators: ResearchSample.indicators(today: day), benchmark: "ABC", now: Date())
    }

    func testReviewedFlagsKeepLocalEvidenceAndRequireSelection() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ResearchStore(fileURL: url)
        store.load()
        var a = try XCTUnwrap(ResearchSample.verdicts(today: day).first { !$0.monitoring.isEmpty })
        a.sample = false
        a.archived = false
        a.stale = false
        var b = a
        b.id = "second"
        b.stale = true
        _ = store.merge(ResearchImport(verdicts: [a, b], indicators: [], benchmark: "XYZ", skipped: 0))
        var remote = a
        remote.stale = true
        remote.thesis = "Changed outside"
        remote.monitoring = []
        var active = b
        active.stale = false
        let snapshot = try ResearchSnapshot.decode(ResearchCodec.encode(verdicts: [remote, active], indicators: [], benchmark: "OTHER", now: .now))
        var extra = a
        extra.id = "additional"
        let mixed = ResearchSnapshot(exportedAt: snapshot.exportedAt, content: ResearchImport(verdicts: [remote, active, extra], indicators: [], benchmark: nil, skipped: 0))
        try store.apply(mixed, reviewed: mixed.plan(for: store))
        XCTAssertEqual(store.verdict(id: extra.id), extra)
        XCTAssertEqual(store.verdict(id: a.id), a)
        XCTAssertEqual(store.verdict(id: b.id), b)
        let plan = snapshot.plan(for: store)
        XCTAssertEqual(plan.statusChanges.count, 2)
        XCTAssertThrowsError(try store.apply(snapshot, reviewed: plan))
        XCTAssertThrowsError(try store.apply(snapshot, reviewed: plan, selectedStatuses: ["unknown"]))
        let newer = ResearchSnapshot(exportedAt: snapshot.exportedAt + 60, content: snapshot.content)
        XCTAssertThrowsError(try store.apply(newer, reviewed: plan, selectedStatuses: [a.id]))
        try store.apply(snapshot, reviewed: plan, selectedStatuses: [a.id])
        let copy = ResearchStore(fileURL: url)
        copy.load()
        a.stale = true
        XCTAssertEqual(copy.verdict(id: a.id), a)
        XCTAssertEqual(copy.verdict(id: b.id), b)
        XCTAssertEqual(copy.benchmark, "XYZ")
        let next = snapshot.plan(for: copy)
        XCTAssertEqual(next.statusChanges.map(\.id), [b.id])
        try copy.apply(snapshot, reviewed: next, selectedStatuses: [b.id])
        XCTAssertEqual(copy.verdict(id: b.id), active)
        XCTAssertTrue(snapshot.plan(for: copy).statusChanges.isEmpty)
    }

    func testFlagsRejectChangedRecordsAndWrongIdentity() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ResearchStore(fileURL: url)
        store.load()
        var local = try XCTUnwrap(ResearchSample.verdicts(today: day).first)
        local.sample = false
        local.archived = false
        local.stale = true
        _ = store.save(local, replacing: nil)
        func snapshot(_ row: ResearchVerdict) -> ResearchSnapshot {
            ResearchSnapshot(exportedAt: .now, content: ResearchImport(verdicts: [row], indicators: [], benchmark: nil, skipped: 0))
        }
        var incoming = local
        incoming.stale = false
        for field in ["missing", "sample", "archive", "symbol", "date", "stance"] {
            var wrong = incoming
            switch field {
            case "missing": wrong.stale = nil
            case "sample": wrong.sample = true
            case "archive": wrong.archived = true
            case "symbol": wrong.symbol += ":TSX"
            case "date": wrong.stanceDay = "2020-01-01"
            default: wrong.stance = local.stance == .constructive ? .cautious : .constructive
            }
            XCTAssertTrue(snapshot(wrong).plan(for: store).statusChanges.isEmpty)
        }
        let version = snapshot(incoming)
        let plan = version.plan(for: store)
        XCTAssertEqual(plan.statusChanges.count, 1)
        local.thesis = "Edited after preview"
        _ = store.save(local, replacing: local.id)
        XCTAssertThrowsError(try store.apply(version, reviewed: plan, selectedStatuses: [local.id]))
        XCTAssertEqual(store.verdict(id: local.id)?.stale, true)
    }

    func testMissingMonitoringIsOptInAndScopedToOneVerdict() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ResearchStore(fileURL: url)
        store.load()
        var local = try XCTUnwrap(ResearchSample.verdicts(today: day).first { !$0.monitoring.isEmpty })
        local.sample = false
        local.archived = false
        local.monitoring[0].reading = .within
        local.monitoring[0].readingAsOf = day
        var other = local
        other.id = "other"
        _ = store.merge(ResearchImport(verdicts: [local, other], indicators: [], benchmark: nil, skipped: 0))
        var item = local.monitoring[0]
        item.id = "new"
        item.metric = "Demand"
        item.reading = .breached
        var incoming = local
        incoming.stale = true
        incoming.monitoring[0].reading = .breached
        incoming.monitoring.append(item)
        var second = incoming
        second.id = other.id
        let snapshot = try ResearchSnapshot.decode(ResearchCodec.encode(verdicts: [incoming, second], indicators: [], benchmark: "", now: .now))
        let plan = snapshot.plan(for: store)
        XCTAssertEqual(plan.monitorGroups.count, 2)
        XCTAssertTrue(plan.monitorGroups.allSatisfy { $0.missing == [item] })
        XCTAssertThrowsError(try store.apply(snapshot, reviewed: plan))
        XCTAssertThrowsError(try store.apply(snapshot, reviewed: plan, selectedMonitors: [.init(verdict: local.id, item: "unknown")]))
        let key = ResearchSnapshot.MonitorKey(verdict: local.id, item: item.id)
        try store.apply(snapshot, reviewed: plan, selectedStatuses: [local.id], selectedMonitors: [key])
        let copy = ResearchStore(fileURL: url)
        copy.load()
        local.stale = true
        item.reading = nil
        item.readingAsOf = nil
        local.monitoring.append(item)
        XCTAssertEqual(copy.verdict(id: local.id), local)
        XCTAssertEqual(copy.verdict(id: other.id), other)
        let next = snapshot.plan(for: copy)
        XCTAssertEqual(next.monitorGroups.map(\.id), [other.id])
        copy.setReading(.unclear, item: other.monitoring[0].id, in: other.id, day: day)
        XCTAssertThrowsError(try copy.apply(snapshot, reviewed: next, selectedMonitors: [.init(verdict: other.id, item: item.id)]))
    }

    func testMonitorCapacityRejectsEntireSelection() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ResearchStore(fileURL: url)
        store.load()
        var local = try XCTUnwrap(ResearchSample.verdicts(today: day).first { !$0.monitoring.isEmpty })
        local.sample = false
        local.archived = false
        let seed = local.monitoring[0]
        local.monitoring = (0..<(ResearchCodec.maxMonitoring - 1)).map { i in
            var item = seed
            item.id = "local-\(i)"
            return item
        }
        _ = store.save(local, replacing: nil)
        var incoming = local
        incoming.monitoring = [seed, seed]
        incoming.monitoring[1].id = "extra"
        let snapshot = ResearchSnapshot(exportedAt: .now, content: ResearchImport(verdicts: [incoming], indicators: [], benchmark: nil, skipped: 0))
        let plan = snapshot.plan(for: store)
        let group = try XCTUnwrap(plan.monitorGroups.first)
        XCTAssertEqual(group.remaining, 1)
        let before = try Data(contentsOf: url)
        XCTAssertThrowsError(try store.apply(snapshot, reviewed: plan, selectedMonitors: Set(group.missing.map(group.key))))
        XCTAssertEqual(try Data(contentsOf: url), before)
        try store.apply(snapshot, reviewed: plan, selectedMonitors: [group.key(seed)])
        XCTAssertEqual(store.verdict(id: local.id)?.monitoring.count, ResearchCodec.maxMonitoring)
    }

    func testSourceRevisionNeverBorrowsPersonalCoverage() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ResearchStore(fileURL: url)
        store.load()
        var local = try XCTUnwrap(ResearchSample.verdicts(today: day).first { !$0.monitoring.isEmpty })
        local.sample = false
        local.archived = false
        local.monitoring[0].reading = .within
        local.monitoring[0].readingAsOf = day
        local.monitoring[0].latest = "Prior period"
        _ = store.save(local, replacing: nil)
        var row = local
        row.monitoring[0].latest = "Q1 FY2026 estimate"
        row.monitoring[0].reading = .breached
        row.monitoring[0].nextCheck = "2028-01"
        func snapshot(_ row: ResearchVerdict) throws -> ResearchSnapshot {
            try ResearchSnapshot.decode(ResearchCodec.encode(verdicts: [row], indicators: [], benchmark: "", now: .now))
        }
        let remote = try snapshot(row)
        let plan = remote.plan(for: store)
        let group = try XCTUnwrap(plan.monitorGroups.first)
        XCTAssertTrue(group.missing.isEmpty)
        let key = group.key(local.monitoring[0])
        XCTAssertThrowsError(try store.apply(remote, reviewed: plan))
        try store.apply(remote, reviewed: plan, selectedMonitors: [key])
        let copy = ResearchStore(fileURL: url)
        copy.load()
        let saved = try XCTUnwrap(copy.verdict(id: local.id)?.monitoring.first)
        var expected = local.monitoring[0]
        expected.sourceReading = ResearchSourceReading(latest: "Q1 FY2026 estimate", reading: .breached, day: day)
        XCTAssertEqual(saved, expected)
        var event = EarningsSample.events(today: day)[0]
        event.source = .manual
        event.day = day
        event.epsActual = 1
        event.fiscalPeriod = "Q1 FY2026"
        XCTAssertEqual(ResearchCoverage.assess(saved, report: event, today: day), .unverified)
        XCTAssertTrue(remote.plan(for: copy).monitorGroups.isEmpty)
        var draft = ResearchMonitorDraft(editing: saved)
        draft.latest = "Another note"
        XCTAssertEqual(try draft.build(newID: "unused").sourceReading, expected.sourceReading)
        draft.trigger += " changed"
        XCTAssertNil(try draft.build(newID: "unused").sourceReading)
        for date in [nil, "2026-04-09", day, "2099-01-01"] {
            row.monitoring[0].readingAsOf = date
            row.monitoring[0].latest = "Conflicting update"
            XCTAssertTrue(try snapshot(row).plan(for: copy).monitorGroups.isEmpty)
        }
        let future = ResearchSnapshot(exportedAt: try XCTUnwrap(ResearchDay.date("2099-01-02")), content: try snapshot(row).content)
        XCTAssertTrue(future.plan(for: copy).monitorGroups.isEmpty)
        row.monitoring[0].readingAsOf = "2026-04-11"
        XCTAssertEqual(try snapshot(row).plan(for: copy).monitorGroups.first?.revisions.count, 1)
        row.monitoring[0].metric = "Other definition"
        XCTAssertTrue(try snapshot(row).plan(for: copy).monitorGroups.isEmpty)
    }

    func testExportFetchSendsNoPrivateFields() async throws {
        let data = try sample()
        let address = "https://example.org/sidegleam.json"
        let client = WebClient { request in
            XCTAssertEqual(request.url?.absoluteString, "https://example.org/sidegleam.json")
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.httpBody)
            XCTAssertEqual(request.allHTTPHeaderFields, ["Accept": "application/json"])
            return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        let snapshot = try await ResearchSnapshot.fetch(address, client: client)
        XCTAssertFalse(snapshot.content.indicators.isEmpty)
        XCTAssertFalse(snapshot.content.verdicts.isEmpty)
    }

    func testUnexpectedResponseCannotBecomeAPreview() async throws {
        let data = try sample()
        for status in [200, 302, 503] {
            let client = WebClient { request in
                let url = status == 200 ? URL(string: "https://other.example/archive")! : request.url!
                return (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }
            do {
                _ = try await ResearchSnapshot.fetch("https://example.org/export", client: client)
                XCTFail("Unexpected response accepted")
            } catch ResearchSnapshot.Failure.invalid {}
        }
    }

    func testInvalidSourcesAndPartialDocumentsFailClosed() async throws {
        for raw in ["http://example.org/data", "https://u:p@example.org/data", "https://localhost/data", "https://127.0.0.1/", "https://example.org/data?key=hidden", "https://example.org/data#x", "https://example.org:3030/data"] {
            XCTAssertThrowsError(try ResearchSnapshot.request(raw))
        }
        XCTAssertThrowsError(try ResearchSnapshot.decode(Data("<html>Sign in</html>".utf8)))
        XCTAssertThrowsError(try ResearchSnapshot.decode(Data(count: ResearchCodec.maxBytes + 1)))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: sample()) as? [String: Any])
        var rows = try XCTUnwrap(json["verdicts"] as? [[String: Any]])
        json["verdicts"] = rows + [rows[0]]
        XCTAssertThrowsError(try ResearchSnapshot.decode(JSONSerialization.data(withJSONObject: json)))
        rows[0]["symbol"] = ""
        json["verdicts"] = rows
        XCTAssertThrowsError(try ResearchSnapshot.decode(JSONSerialization.data(withJSONObject: json)))
    }

    func testPreviewAndRepeatPreserveLocalJudgmentAndConflicts() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ResearchStore(fileURL: url)
        store.load()
        let snapshot = try ResearchSnapshot.decode(sample())
        let first = snapshot.plan(for: store)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        var local = try XCTUnwrap(snapshot.content.verdicts.first)
        local.thesis = "Keep my thesis"
        var indicator = snapshot.content.indicators[0]
        indicator.note = "Keep my note"
        indicator.observations = [ResearchObservation(day: indicator.observations[0].day, value: 999)]
        var incompatible = snapshot.content.indicators[1]
        incompatible.name = "Other measure"
        _ = store.merge(ResearchImport(verdicts: [local], indicators: [indicator, incompatible], benchmark: "XYZ", skipped: 0))
        XCTAssertThrowsError(try store.apply(snapshot, reviewed: first))
        let reviewed = snapshot.plan(for: store)
        XCTAssertEqual(reviewed.keptVerdicts, 1)
        XCTAssertEqual(reviewed.incompatible, 1)
        XCTAssertEqual(reviewed.conflictingDays, 1)
        try store.apply(snapshot, reviewed: reviewed)
        let copy = ResearchStore(fileURL: url)
        copy.load()
        XCTAssertEqual(copy.benchmark, "XYZ")
        XCTAssertEqual(copy.verdict(id: local.id)?.thesis, local.thesis)
        XCTAssertEqual(copy.indicator(id: indicator.id)?.note, indicator.note)
        XCTAssertEqual(copy.indicator(id: indicator.id)?.observations.first?.value, 999)
        XCTAssertEqual(copy.indicator(id: indicator.id)?.observations.count, snapshot.content.indicators[0].observations.count)
        XCTAssertFalse(snapshot.plan(for: copy).hasChanges)
    }
}
