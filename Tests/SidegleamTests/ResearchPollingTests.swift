import XCTest
@testable import Sidegleam

@MainActor
final class ResearchPollingTests: XCTestCase {
    private let url = "https://example.org/notes.json"
    private let now = Date(timeIntervalSince1970: 1_780_000_000)

    private func sample(_ age: Double, _ benchmark: String = "ABC") -> ResearchSnapshot {
        let content = ResearchImport(verdicts: [], indicators: ResearchSample.indicators(today: "2026-04-10"), benchmark: benchmark, skipped: 0)
        return ResearchSnapshot(exportedAt: now.addingTimeInterval(age), content: content)
    }

    func testOnlyConfirmedAddressAndNoBurstAfterSleep() async {
        var calls: [String] = []
        var allowed = false
        let first = sample(0), latest = sample(3000)
        let session = ResearchPolling(authorized: { allowed }, fetch: { address in
            calls.append(address)
            return latest
        })
        session.start(address: url, reviewed: first, now: now)
        allowed = true
        session.start(address: "https://example.org/?token=private", reviewed: first, now: now)
        XCTAssertNil(session.address)
        session.start(address: url, reviewed: first, now: now)
        session.start(address: "https://other.example.org/", reviewed: first, now: now)
        session.tick(now.addingTimeInterval(3599))
        XCTAssertFalse(session.busy)
        XCTAssertTrue(calls.isEmpty)
        session.tick(now.addingTimeInterval(3600))
        session.tick(now.addingTimeInterval(3601))
        await session.currentCheck?.value
        XCTAssertEqual(calls, [url])
        XCTAssertTrue(session.updated)
        session.reviewed(first)
        XCTAssertTrue(session.updated)
        session.reviewed(latest)
        XCTAssertFalse(session.updated)
        session.tick(now.addingTimeInterval(36000))
        await session.currentCheck?.value
        XCTAssertEqual(calls, [url, url])
        XCTAssertEqual(session.next, now.addingTimeInterval(39600))
        XCTAssertNil(session.paused)
        XCTAssertFalse(session.updated)
        allowed = false
        session.tick(now.addingTimeInterval(36001))
        XCTAssertNil(session.latest)
        XCTAssertNil(session.address)
    }

    func testRollbackAndSameTimestampChangePreserveLastGoodPreview() async {
        let first = sample(0)
        for wrong in [sample(-1), sample(0, "XYZ")] {
            var count = 0
            let session = ResearchPolling(authorized: { true }, fetch: { _ in count += 1; return wrong })
            session.start(address: url, reviewed: first, now: now)
            session.tick(now.addingTimeInterval(3600))
            await session.currentCheck?.value
            XCTAssertEqual(session.paused, .inconsistent)
            XCTAssertEqual(WorkspaceHealthIssues(research: session, at: now).total, 1)
            XCTAssertEqual(session.latest?.content, first.content)
            XCTAssertEqual(session.latest?.exportedAt, first.exportedAt)
            session.tick(now.addingTimeInterval(9000))
            XCTAssertNil(session.next)
            XCTAssertEqual(count, 1)
        }
    }

    func testFailurePausesAndStopForgetsAddress() async {
        let session = ResearchPolling(authorized: { true }, fetch: { _ in throw URLError(.badServerResponse) })
        session.start(address: url, reviewed: sample(0), now: now)
        session.tick(now.addingTimeInterval(3600))
        await session.currentCheck?.value
        XCTAssertEqual(session.paused, .failed)
        XCTAssertEqual(WorkspaceHealthIssues(research: session, at: now).total, 1)
        XCTAssertNotNil(session.latest)
        session.stop()
        XCTAssertEqual(WorkspaceHealthIssues(research: session, at: now).total, 0)
        XCTAssertNil(session.latest)
        XCTAssertNil(session.paused)
        XCTAssertNil(session.next)
        XCTAssertNil(session.address)
    }

    func testLateResponseAfterSourceChangeIsIgnored() async {
        var resume: CheckedContinuation<ResearchSnapshot, Never>?
        let session = ResearchPolling(authorized: { true }, fetch: { _ in
            await withCheckedContinuation { resume = $0 }
        })
        session.start(address: url, reviewed: sample(0), now: now)
        session.tick(now.addingTimeInterval(3600))
        for _ in 0..<1000 where resume == nil { await Task.yield() }
        guard let resume else { session.stop(); XCTFail("Missing request"); return }
        let prior = session.currentCheck
        session.stop()
        let new = sample(2, "NEW")
        session.start(address: "https://b.example.org/research.json", reviewed: new, now: now)
        resume.resume(returning: sample(5000))
        await prior?.value
        XCTAssertEqual(session.latest?.content, new.content)
        XCTAssertEqual(session.latest?.exportedAt, new.exportedAt)
        XCTAssertFalse(session.busy)
        XCTAssertFalse(session.updated)
    }

    /// Pauses an hourly session with a failed check, so retry starts from a known paused state.
    private func paused(_ result: @escaping () throws -> ResearchSnapshot) async -> ResearchPolling {
        var failing = true
        let session = ResearchPolling(authorized: { true }, fetch: { _ in
            if failing { failing = false; throw URLError(.notConnectedToInternet) }
            return try result()
        })
        session.start(address: url, reviewed: sample(0), now: now)
        session.tick(now.addingTimeInterval(3600))
        await session.currentCheck?.value
        XCTAssertEqual(session.paused, .failed)
        XCTAssertNil(session.next)
        return session
    }

    func testRetryResumesFromRetryOnlyAfterSameOrNewerExport() async {
        let retryAt = now.addingTimeInterval(7000)
        // Identical version: resumes, nothing unread.
        let same = await paused({ self.sample(0) })
        let id = same.reviewID
        same.retry(at: retryAt)
        XCTAssertTrue(same.busy)
        XCTAssertEqual(same.paused, .failed)
        await same.currentCheck?.value
        XCTAssertNil(same.paused)
        XCTAssertEqual(same.next, retryAt.addingTimeInterval(3600))
        XCTAssertFalse(same.updated)
        XCTAssertEqual(same.reviewID, id)
        // Newer version: kept in memory as unread for Review latest, same session, never imported.
        let newer = await paused({ self.sample(500, "NEW") })
        let newerID = newer.reviewID
        newer.retry(at: retryAt)
        await newer.currentCheck?.value
        XCTAssertNil(newer.paused)
        XCTAssertEqual(newer.next, retryAt.addingTimeInterval(3600))
        XCTAssertTrue(newer.updated)
        XCTAssertEqual(newer.latest?.content.benchmark, "NEW")
        XCTAssertEqual(newer.reviewID, newerID)
        XCTAssertFalse(newer.isCurrent(sample(0), address: url, reviewID: newerID))
    }

    func testRetryKeepsPauseAndLastGoodVersionOnConflictOrFailure() async {
        let cases: [(() throws -> ResearchSnapshot, ResearchPolling.Pause)] = [
            ({ self.sample(-1) }, .inconsistent),
            ({ self.sample(0, "XYZ") }, .inconsistent),
            ({ throw URLError(.timedOut) }, .failed)
        ]
        for (result, reason) in cases {
            let session = await paused(result)
            let id = session.reviewID
            session.retry(at: now.addingTimeInterval(7000))
            await session.currentCheck?.value
            XCTAssertEqual(session.paused, reason)
            XCTAssertNil(session.next)
            XCTAssertEqual(session.latest?.content, sample(0).content)
            XCTAssertEqual(session.latest?.exportedAt, sample(0).exportedAt)
            XCTAssertFalse(session.updated)
            XCTAssertEqual(session.reviewID, id)
            XCTAssertEqual(session.address, url)
            XCTAssertEqual(WorkspaceHealthIssues(research: session, at: now).total, 1)
        }
    }

    func testRetryIsSingleAndIgnoredUnlessPaused() async {
        var count = 0
        var resume: CheckedContinuation<ResearchSnapshot, Never>?
        var gated = false
        let session = ResearchPolling(authorized: { true }, fetch: { _ in
            count += 1
            if !gated { gated = true; throw URLError(.notConnectedToInternet) }
            return await withCheckedContinuation { resume = $0 }
        })
        session.start(address: url, reviewed: sample(0), now: now)
        session.retry(at: now)
        XCTAssertFalse(session.busy)
        XCTAssertEqual(count, 0)
        session.tick(now.addingTimeInterval(3600))
        await session.currentCheck?.value
        XCTAssertEqual(session.paused, .failed)
        session.retry(at: now.addingTimeInterval(7000))
        session.retry(at: now.addingTimeInterval(7001))
        session.tick(now.addingTimeInterval(90000))
        for _ in 0..<1000 where resume == nil { await Task.yield() }
        session.retry(at: now.addingTimeInterval(7002))
        XCTAssertEqual(count, 2)
        XCTAssertEqual(session.paused, .failed)
        XCTAssertNil(session.next)
        guard let resume else { session.stop(); XCTFail("Missing retry request"); return }
        resume.resume(returning: sample(0))
        await session.currentCheck?.value
        XCTAssertEqual(count, 2)
        XCTAssertNil(session.paused)
        XCTAssertEqual(session.next, now.addingTimeInterval(10600))
    }

    func testStoppedRetryIgnoresLateResultAndUnauthorizedRetryStops() async {
        var resume: CheckedContinuation<ResearchSnapshot, Never>?
        var gated = false
        let session = ResearchPolling(authorized: { true }, fetch: { _ in
            if !gated { gated = true; throw URLError(.notConnectedToInternet) }
            return await withCheckedContinuation { resume = $0 }
        })
        session.start(address: url, reviewed: sample(0), now: now)
        session.tick(now.addingTimeInterval(3600))
        await session.currentCheck?.value
        session.retry(at: now.addingTimeInterval(7000))
        for _ in 0..<1000 where resume == nil { await Task.yield() }
        guard let resume else { session.stop(); XCTFail("Missing retry request"); return }
        let prior = session.currentCheck
        session.stop()
        let restarted = sample(2, "RESTART")
        session.start(address: url, reviewed: restarted, now: now)
        resume.resume(returning: sample(5000, "LATE"))
        await prior?.value
        XCTAssertEqual(session.latest?.content, restarted.content)
        XCTAssertNil(session.paused)
        XCTAssertFalse(session.updated)
        XCTAssertFalse(session.busy)
        XCTAssertEqual(session.next, now.addingTimeInterval(3600))

        var permitted = true
        let gatedSession = ResearchPolling(authorized: { permitted }, fetch: { _ in throw URLError(.timedOut) })
        gatedSession.start(address: url, reviewed: sample(0), now: now)
        gatedSession.tick(now.addingTimeInterval(3600))
        await gatedSession.currentCheck?.value
        XCTAssertEqual(gatedSession.paused, .failed)
        permitted = false
        gatedSession.retry(at: now.addingTimeInterval(7000))
        XCTAssertNil(gatedSession.address)
        XCTAssertNil(gatedSession.latest)
        XCTAssertFalse(gatedSession.busy)
    }
}
