import Foundation
import Testing
@testable import Sidegleam

@MainActor struct EarningsHistoryDailyTests {
    let sample = EarningsHistoryBatchTests()
    typealias Window = EarningsAfterHoursHistory
    @Test func priceMismatchIsSkippedWhileEmptySessionsRetry() async throws {
        try await sample.setup { store, quotes, rows in
            let clock = EarningsHistoryRetryTests.Clock(sample.fixture.now)
            var calls: [String] = []
            let daily = EarningsHistoryDaily(quotes: { quotes }, allowed: { true }, clock: { clock.now }, readKey: { "test" }) { item, _ in
                calls.append(item.eventID)
                if item == rows[0] { throw Window.TrackingError.basisMismatch }
                if calls.count == 2 { throw Window.TrackingError.noBars }
                return sample.reading(item)
            }
            daily.start(Array(rows.prefix(2)), store: store)
            await daily.tick(clock.now)?.value
            #expect(daily.mismatches == 1 && daily.pending == [rows[1]])
            clock.now += 86400
            await daily.tick(clock.now)?.value
            #expect(calls == [rows[0].eventID, rows[1].eventID, rows[1].eventID])
            #expect(daily.saved == 1 && daily.mismatches == 1 && !daily.active)
            #expect(!store.historyArchive.contains(rows[0].eventID))
            #expect(daily.conflicts == [.init(symbol: rows[0].symbol, day: rows[0].day)])
            daily.stop()
            #expect(daily.conflicts.isEmpty)
        }
    }

    @Test func mismatchesAccumulateInAttemptOrderUntilANewRun() async throws {
        try await sample.setup { store, quotes, rows in
            let clock = EarningsHistoryRetryTests.Clock(sample.fixture.now)
            let daily = EarningsHistoryDaily(quotes: { quotes }, allowed: { true }, clock: { clock.now }, readKey: { "test" }) { item, _ in
                if item == rows[0] && clock.now == sample.fixture.now { throw Window.TrackingError.noBars }
                throw Window.TrackingError.basisMismatch
            }
            daily.start(Array(rows.prefix(2)), store: store)
            await daily.tick(clock.now)?.value
            #expect(daily.conflicts.map(\.symbol) == [rows[1].symbol])
            #expect(WorkspaceHealthIssues(historyDaily: daily, at: clock.now).earningsTasks == [.daily(failed: false, conflicts: true, running: true)])
            clock.now += 86400
            await daily.tick(clock.now)?.value
            #expect(daily.conflicts == [rows[1], rows[0]].map { .init(symbol: $0.symbol, day: $0.day) })
            let ended = WorkspaceHealthIssues(historyDaily: daily, at: clock.now)
            #expect(ended.total == 1 && ended.earningsTasks.first?.running == false)
            daily.start([rows[0]], store: store)
            #expect(daily.conflicts.isEmpty && daily.active)
            #expect(WorkspaceHealthIssues(historyDaily: daily, at: clock.now).total == 0)
            daily.stop()
        }
    }

    @Test func onlyEmptyConfirmedSessionsRepeatAfterWake() async throws {
        try await sample.setup { store, quotes, rows in
            let clock = EarningsHistoryRetryTests.Clock(sample.fixture.now)
            var calls: [String] = []
            let daily = EarningsHistoryDaily(quotes: { quotes }, allowed: { true }, clock: { clock.now }, readKey: { "fake" }) { item, _ in
                calls.append(item.symbol)
                if item == rows[1] { throw Window.TrackingError.noBars }
                return sample.reading(item)
            }
            daily.start([rows[0], rows[1]], store: store)
            await daily.tick(clock.now)?.value
            #expect(daily.saved == 1 && daily.pending == [rows[1]])
            #expect(daily.tick(clock.now + 86399) == nil)
            clock.now += 3 * 86400
            await daily.tick(clock.now)?.value
            #expect(daily.round == 2 && daily.next == clock.now + 86400)
            #expect(daily.tick(clock.now) == nil)
            clock.now += 86400
            await daily.tick(clock.now)?.value
            #expect(daily.reason == .exhausted && !daily.active)
            #expect(WorkspaceHealthIssues(historyDaily: daily, at: clock.now).total == 0)
            #expect(calls == [rows[0].symbol, rows[1].symbol, rows[1].symbol, rows[1].symbol])
            #expect(store.historyArchive.count == 1)
        }
    }
    @Test(arguments: ["cancel", "revoke", "change", "expire", "throttle", "saved"])
    func protections(_ action: String) async throws {
        try await sample.setup { store, quotes, rows in
            let clock = EarningsHistoryRetryTests.Clock(sample.fixture.now)
            weak var target: EarningsHistoryDaily?
            let daily = EarningsHistoryDaily(quotes: { quotes }, allowed: { clock.allowed }, clock: { clock.now }, readKey: { "fake" }) { item, _ in
                clock.calls += 1
                if action == "cancel" { target?.stop() }
                if action == "revoke" { clock.allowed = false }
                if action == "throttle" { throw MarketFailure.rateLimited(600) }
                return sample.reading(item)
            }
            target = daily
            daily.start([rows[0]], store: store)
            if action == "change" { store.delete(id: rows[0].eventID) }
            if action == "expire" { clock.now += 58 * 86400 }
            if action == "saved" { store.historyArchive.save(sample.reading(rows[0]), for: rows[0]) }
            await daily.tick(clock.now)?.value
            #expect(!daily.active && daily.saved == 0)
            #expect(store.historyArchive.count == (action == "saved" ? 1 : 0))
            #expect(clock.calls == (["change", "expire", "saved"].contains(action) ? 0 : 1))
        }
    }
    @Test func onlyValidatedEmptyEnvelopeIsRetryable() async throws {
        let fixture = EarningsAfterHoursHistoryTests()
        let w = try #require(fixture.window())
        for code in [200, 503] {
            let bytes = try fixture.data([])
            let client = WebClient { request in
                (bytes, HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
            }
            do {
                _ = try await w.fetch(key: "fake", client: client, distinguishEmpty: true)
                Issue.record("Unexpected price")
            } catch Window.TrackingError.noBars { #expect(code == 200) }
            catch MarketFailure.unavailable { #expect(code == 503) }
        }
    }
}
