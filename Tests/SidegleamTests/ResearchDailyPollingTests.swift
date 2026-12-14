import XCTest
@testable import Sidegleam

/// Optional 24-hour checks. Injected clock and synthetic fetch closures only; no network.
@MainActor
final class ResearchDailyPollingTests: XCTestCase {
    private let url = "https://example.org/notes.json"
    private let other = "https://b.example.org/research.json"
    private let now = Date(timeIntervalSince1970: 1_780_000_000)
    private let day: TimeInterval = 86400

    private func sample(_ age: Double, _ benchmark: String = "ABC") -> ResearchSnapshot {
        let content = ResearchImport(verdicts: [], indicators: ResearchSample.indicators(today: "2026-04-10"), benchmark: benchmark, skipped: 0)
        return ResearchSnapshot(exportedAt: now.addingTimeInterval(age), content: content)
    }

    func testDailyWaitsFullDayFromApprovalNotCalendarDay() async {
        var calls: [String] = []
        let first = sample(0), newer = sample(5000)
        let session = ResearchPolling(authorized: { true }, fetch: { calls.append($0); return newer })
        session.start(address: url, reviewed: first, now: now, cadence: .daily)
        XCTAssertEqual(session.cadence, .daily)
        XCTAssertEqual(session.next, now.addingTimeInterval(day))
        for offset in [3600.0, 7200, 43200, day - 1] {
            session.tick(now.addingTimeInterval(offset))
            XCTAssertFalse(session.busy)
        }
        XCTAssertTrue(calls.isEmpty)
        session.tick(now.addingTimeInterval(day))
        XCTAssertEqual(session.next, now.addingTimeInterval(2 * day))
        await session.currentCheck?.value
        XCTAssertEqual(calls, [url])
        XCTAssertTrue(session.updated)
        XCTAssertEqual(session.latest?.exportedAt, newer.exportedAt)
        XCTAssertEqual(session.latest?.content, newer.content)
        XCTAssertNil(session.paused)
        session.tick(now.addingTimeInterval(2 * day - 1))
        XCTAssertFalse(session.busy)
        XCTAssertEqual(calls, [url])
    }

    func testDailyWakeChecksOnceAndReschedulesFromActualCheck() async {
        var count = 0
        let first = sample(0)
        let session = ResearchPolling(authorized: { true }, fetch: { _ in count += 1; return first })
        session.start(address: url, reviewed: first, now: now, cadence: .daily)
        let wake = now.addingTimeInterval(3 * day + 777)
        session.tick(wake)
        session.tick(wake.addingTimeInterval(1))
        session.tick(wake.addingTimeInterval(3600))
        await session.currentCheck?.value
        session.tick(wake.addingTimeInterval(3601))
        session.tick(wake.addingTimeInterval(day - 1))
        XCTAssertEqual(count, 1)
        XCTAssertEqual(session.next, wake.addingTimeInterval(day))
        XCTAssertNil(session.paused)
        XCTAssertFalse(session.updated)
        session.tick(wake.addingTimeInterval(day))
        await session.currentCheck?.value
        XCTAssertEqual(count, 2)
        XCTAssertEqual(session.next, wake.addingTimeInterval(2 * day))
        XCTAssertEqual(session.cadence, .daily)
    }

    func testDailyFailureRollbackAndSameTimeConflictPauseWithoutRetry() async {
        let first = sample(0)
        let outcomes: [Result<ResearchSnapshot, Error>] = [
            .failure(URLError(.badServerResponse)), .success(sample(-1)), .success(sample(0, "XYZ")),
        ]
        for (index, outcome) in outcomes.enumerated() {
            var count = 0
            let session = ResearchPolling(authorized: { true }, fetch: { _ in count += 1; return try outcome.get() })
            session.start(address: url, reviewed: first, now: now, cadence: .daily)
            session.tick(now.addingTimeInterval(day))
            await session.currentCheck?.value
            XCTAssertEqual(session.paused, index == 0 ? .failed : .inconsistent)
            XCTAssertNil(session.next)
            XCTAssertFalse(session.updated)
            XCTAssertEqual(session.latest?.exportedAt, first.exportedAt)
            XCTAssertEqual(session.latest?.content, first.content)
            for offset in [day + 3600, 2 * day, 10 * day] { session.tick(now.addingTimeInterval(offset)) }
            await session.currentCheck?.value
            XCTAssertEqual(count, 1)
            XCTAssertNil(session.next)
        }
    }

    func testRevokedAccessStopsDailyBeforeAndDuringCheck() async {
        var allowed = false
        var count = 0
        let session = ResearchPolling(authorized: { allowed }, fetch: { _ in count += 1; allowed = false; return self.sample(9000) })
        session.start(address: url, reviewed: sample(0), now: now, cadence: .daily)
        XCTAssertNil(session.address)
        allowed = true
        session.start(address: url, reviewed: sample(0), now: now, cadence: .daily)
        XCTAssertNotNil(session.address)
        session.tick(now.addingTimeInterval(day))
        await session.currentCheck?.value
        XCTAssertEqual(count, 1)
        XCTAssertNil(session.address)
        XCTAssertNil(session.latest)
        XCTAssertNil(session.next)
        XCTAssertFalse(session.updated)
        allowed = true
        session.start(address: url, reviewed: sample(0), now: now, cadence: .daily)
        allowed = false
        session.tick(now.addingTimeInterval(day))
        await session.currentCheck?.value
        XCTAssertEqual(count, 1)
        XCTAssertNil(session.address)
        XCTAssertNil(session.latest)
    }

    func testSameTimestampDifferentContentIsNeitherReviewedNorCurrent() async {
        let first = sample(0), newer = sample(5000)
        let lookalike = ResearchSnapshot(exportedAt: newer.exportedAt, content: sample(5000, "XYZ").content)
        let session = ResearchPolling(authorized: { true }, fetch: { _ in newer })
        session.start(address: url, reviewed: first, now: now, cadence: .daily)
        let id = session.reviewID
        session.tick(now.addingTimeInterval(day))
        await session.currentCheck?.value
        XCTAssertTrue(session.updated)
        session.reviewed(lookalike)
        XCTAssertTrue(session.updated)
        XCTAssertFalse(session.isCurrent(lookalike, address: url, reviewID: id))
        let sameContentOtherTime = ResearchSnapshot(exportedAt: first.exportedAt, content: newer.content)
        session.reviewed(sameContentOtherTime)
        XCTAssertTrue(session.updated)
        XCTAssertFalse(session.isCurrent(sameContentOtherTime, address: url, reviewID: id))
        session.reviewed(first)
        XCTAssertTrue(session.updated)
        XCTAssertFalse(session.isCurrent(first, address: url, reviewID: id))
        XCTAssertTrue(session.isCurrent(newer, address: url, reviewID: id))
        session.reviewed(newer)
        XCTAssertFalse(session.updated)
    }

    func testPreviewBindsToAddressAndSessionGeneration() {
        let first = sample(0)
        let session = ResearchPolling(authorized: { true }, fetch: { _ in first })
        session.start(address: url, reviewed: first, now: now, cadence: .daily)
        let id = session.reviewID
        XCTAssertEqual(session.address, url)
        XCTAssertTrue(session.isCurrent(first, address: url, reviewID: id))
        XCTAssertFalse(session.isCurrent(first, address: other, reviewID: id))
        XCTAssertFalse(session.isCurrent(first, address: url, reviewID: UUID()))
        session.stop()
        XCTAssertFalse(session.isCurrent(first, address: url, reviewID: id))
        session.start(address: url, reviewed: first, now: now, cadence: .daily)
        let restarted = session.reviewID
        XCTAssertNotEqual(restarted, id)
        XCTAssertFalse(session.isCurrent(first, address: url, reviewID: id))
        XCTAssertTrue(session.isCurrent(first, address: url, reviewID: restarted))
        session.stop()
        session.start(address: other, reviewed: first, now: now, cadence: .daily)
        XCTAssertFalse(session.isCurrent(first, address: url, reviewID: session.reviewID))
        XCTAssertFalse(session.isCurrent(first, address: other, reviewID: restarted))
        XCTAssertTrue(session.isCurrent(first, address: other, reviewID: session.reviewID))
        let separate = ResearchPolling(authorized: { true }, fetch: { _ in first })
        separate.start(address: other, reviewed: first, now: now, cadence: .daily)
        XCTAssertNotEqual(separate.reviewID, session.reviewID)
        XCTAssertFalse(separate.isCurrent(first, address: other, reviewID: session.reviewID))
    }

    func testLateDailyResponseAfterSameAddressRestartIsIgnored() async {
        await checkLateDailyResponse(retrying: false)
        await checkLateDailyResponse(retrying: true)
    }

    private func checkLateDailyResponse(retrying: Bool) async {
        var resume: CheckedContinuation<ResearchSnapshot, Never>?
        var failFirst = retrying
        let first = sample(0)
        let session = ResearchPolling(authorized: { true }, fetch: { _ in
            if failFirst { failFirst = false; throw URLError(.timedOut) }
            return await withCheckedContinuation { resume = $0 }
        })
        session.start(address: url, reviewed: first, now: now, cadence: .daily)
        let old = session.reviewID
        session.tick(now.addingTimeInterval(day))
        if retrying {
            await session.currentCheck?.value
            XCTAssertEqual(session.paused, .failed)
            session.retry(at: now + day)
        }
        for _ in 0..<1000 where resume == nil { await Task.yield() }
        guard let resume else { session.stop(); XCTFail("Missing request"); return }
        let prior = session.currentCheck
        session.stop()
        session.start(address: url, reviewed: first, now: now.addingTimeInterval(day), cadence: .daily)
        let late = sample(9000)
        resume.resume(returning: late)
        await prior?.value
        XCTAssertEqual(session.latest?.exportedAt, first.exportedAt)
        XCTAssertEqual(session.latest?.content, first.content)
        XCTAssertFalse(session.updated)
        XCTAssertFalse(session.busy)
        XCTAssertNil(session.paused)
        XCTAssertEqual(session.next, now.addingTimeInterval(2 * day))
        XCTAssertFalse(session.isCurrent(first, address: url, reviewID: old))
        XCTAssertFalse(session.isCurrent(late, address: url, reviewID: session.reviewID))
    }

    func testManualStartDefaultsToHourlyAndRestartAfterDailyIsHourly() async {
        var count = 0
        let first = sample(0)
        let session = ResearchPolling(authorized: { true }, fetch: { _ in count += 1; return first })
        session.start(address: url, reviewed: first, now: now)
        XCTAssertEqual(session.cadence, .hourly)
        XCTAssertEqual(session.next, now.addingTimeInterval(3600))
        session.stop()
        session.start(address: url, reviewed: first, now: now, cadence: .daily)
        XCTAssertEqual(session.cadence, .daily)
        session.start(address: other, reviewed: first, now: now)
        XCTAssertEqual(session.address, url)
        XCTAssertEqual(session.cadence, .daily)
        session.stop()
        let later = now.addingTimeInterval(500)
        session.start(address: url, reviewed: first, now: later)
        XCTAssertEqual(session.cadence, .hourly)
        XCTAssertEqual(session.next, later.addingTimeInterval(3600))
        session.tick(later.addingTimeInterval(3600))
        await session.currentCheck?.value
        XCTAssertEqual(count, 1)
        XCTAssertEqual(session.next, later.addingTimeInterval(7200))
    }

    func testDailyChecksNeverChangeLocalResearch() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = ResearchStore(fileURL: file)
        store.load()
        var local = try XCTUnwrap(ResearchSample.verdicts(today: "2026-04-10").first { !$0.monitoring.isEmpty })
        local.sample = false
        local.archived = false
        local.stale = false
        _ = store.merge(ResearchImport(verdicts: [local], indicators: [], benchmark: "XYZ", skipped: 0))
        let before = (store.verdicts, store.indicators, store.benchmark)
        let bytes = try Data(contentsOf: file)
        var remote = local
        remote.stale = true
        remote.thesis = "Changed outside"
        remote.monitoring = []
        var extra = local
        extra.id = "additional"
        let reviewed = ResearchSnapshot(exportedAt: now, content: ResearchImport(verdicts: [local], indicators: [], benchmark: "XYZ", skipped: 0))
        let incoming = ResearchSnapshot(exportedAt: now.addingTimeInterval(4000),
                                        content: ResearchImport(verdicts: [remote, extra], indicators: ResearchSample.indicators(today: "2026-04-10"), benchmark: "OTHER", skipped: 0))
        var requests: [String] = []
        let session = ResearchPolling(authorized: { true }, fetch: { address in
            requests.append(address)
            if requests.count == 1 { throw URLError(.timedOut) }
            return incoming
        })
        session.start(address: url, reviewed: reviewed, now: now, cadence: .daily)
        let reviewID = session.reviewID
        session.tick(now + day)
        await session.currentCheck?.value
        let retryTime = now + day + 300
        session.retry(at: retryTime)
        XCTAssertTrue(session.busy)
        XCTAssertEqual(WorkspaceHealthIssues(research: session, at: retryTime).research, 1)
        session.retry(at: retryTime)
        session.tick(retryTime + 1)
        await session.currentCheck?.value
        XCTAssertEqual(requests, [url, url])
        XCTAssertEqual(session.next, retryTime + day)
        XCTAssertEqual(WorkspaceHealthIssues(research: session, at: retryTime).research, 0)
        XCTAssertEqual(session.reviewID, reviewID)
        XCTAssertFalse(session.isCurrent(reviewed, address: url, reviewID: reviewID))
        XCTAssertTrue(session.updated)
        XCTAssertTrue(session.isCurrent(incoming, address: url, reviewID: session.reviewID))
        session.reviewed(incoming)
        session.stop()
        XCTAssertEqual(store.verdicts, before.0)
        XCTAssertEqual(store.indicators, before.1)
        XCTAssertEqual(store.benchmark, before.2)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        let copy = ResearchStore(fileURL: file)
        copy.load()
        XCTAssertEqual(copy.verdict(id: local.id), local)
        XCTAssertNil(copy.verdict(id: extra.id))
        XCTAssertEqual(copy.benchmark, "XYZ")
    }
}
