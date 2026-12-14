import Foundation
import Testing
@testable import Sidegleam

@MainActor struct EarningsHistoryRetryTests {
    let sample = EarningsHistoryBatchTests()
    @MainActor final class Clock {
        var now: Date
        var calls = 0
        var allowed = true
        init(_ now: Date) { self.now = now }
    }
    @Test func mismatchStopsRetriesAndPreservesThePriorReading() async throws {
        try await sample.setup { store, quotes, rows in
            let item = rows[0]
            let clock = Clock(sample.fixture.now)
            store.historyArchive.save(sample.reading(item), for: item)
            let original = store.historyArchive.reading(item)
            let retry = EarningsHistoryRetry(current: { quotes[$0] }, allowed: { true }, readKey: { "test" }, clock: { clock.now }) { _, _ in
                throw EarningsAfterHoursHistory.TrackingError.basisMismatch
            }
            retry.start(item, store: store)
            clock.now += 3600
            await retry.tick(clock.now)?.value
            #expect(retry.reason == .basisMismatch && retry.tick(clock.now + 3600) == nil)
            #expect(WorkspaceHealthIssues(historyRetry: retry, at: clock.now).total == 1)
            #expect(store.historyArchive.reading(item) == original)
        }
    }

    @Test func waitsAnHourAndNeverRewinds() async throws {
        try await sample.setup { store, quotes, rows in
            let item = rows[0]
            let clock = Clock(sample.fixture.now)
            store.historyArchive.save(sample.reading(item), for: item)
            let retry = EarningsHistoryRetry(current: { quotes[$0] }, allowed: { true }, readKey: { "test" }, clock: { clock.now }) { window, _ in
                #expect(window == item)
                clock.calls += 1
                return .init(price: 104, ended: item.end - 2100, complete: false, change: 0.04)
            }
            retry.start(item, store: store)
            retry.start(rows[1], store: store)
            #expect(retry.window == item && retry.attempts == 0)
            clock.now += 3599
            #expect(retry.tick(clock.now) == nil)
            clock.now += 1
            for _ in 1...3 {
                await retry.tick(clock.now)?.value
                #expect(retry.tick(clock.now) == nil)
                clock.now += 3600
            }
            #expect(clock.calls == 3 && retry.reason == .limit)
            #expect(store.historyArchive.reading(item)?.price == 105)
        }
    }
    @Test func wakePerformsOneCheckAndFreezesCompleteReading() async throws {
        try await sample.setup { store, quotes, rows in
            let item = rows[0]
            let clock = Clock(sample.fixture.now)
            store.historyArchive.save(sample.reading(item), for: item)
            let retry = EarningsHistoryRetry(current: { quotes[$0] }, allowed: { true }, readKey: { "test" }, clock: { clock.now }) { _, _ in
                clock.calls += 1
                return .init(price: 109, ended: item.end - 300, complete: true, change: 0.09)
            }
            retry.start(item, store: store)
            clock.now += 10200
            await retry.tick(clock.now)?.value
            #expect(retry.reason == .complete && clock.calls == 1)
            #expect(store.historyArchive.reading(item)?.price == 109)
            retry.start(item, store: store)
            #expect(retry.window == nil)
        }
    }
    @Test func wakeSharesLoopGuardsAndSkipsUnauthorizedOrIdleWork() async throws {
        try await sample.setup { store, quotes, rows in
            let clock = Clock(sample.fixture.now)
            var keys = 0, retryCalls = 0, dailyCalls = 0
            store.historyArchive.save(sample.reading(rows[0]), for: rows[0])
            let retry = EarningsHistoryRetry(current: { quotes[$0] }, allowed: { clock.allowed }, readKey: { keys += 1; return "test" }, clock: { clock.now }) { _, _ in
                retryCalls += 1
                return .init(price: 106, ended: rows[0].end - 2100, complete: false, change: 0.06)
            }
            let daily = EarningsHistoryDaily(quotes: { quotes }, allowed: { clock.allowed }, clock: { clock.now }, readKey: { keys += 1; return "test" }) { item, _ in
                dailyCalls += 1
                return sample.reading(item)
            }
            // Nothing explicitly started: wake reads no key.
            #expect(EarningsWakeCheck.run(retry: retry, daily: daily, authorized: true, now: clock.now).isEmpty)
            retry.start(rows[0], store: store)
            daily.start([rows[1]], store: store)
            clock.now += 3600
            // Revoked or preview: no tick, no key, state kept for the authorized loop.
            #expect(EarningsWakeCheck.run(retry: retry, daily: daily, authorized: false, now: clock.now).isEmpty)
            #expect(keys == 0 && retry.window == rows[0] && daily.active)
            // Wake and the 30 s loop at the same instant: one request each.
            let tasks = EarningsWakeCheck.run(retry: retry, daily: daily, authorized: true, now: clock.now)
            #expect(tasks.count == 2 && retry.tick(clock.now) == nil && daily.tick(clock.now) == nil)
            for task in tasks { await task.value }
            #expect(retryCalls == 1 && dailyCalls == 1 && keys == 2)
            #expect(retry.next == clock.now + 3600 && daily.reason == .finished)
            // A later wake before the next hour sends nothing.
            #expect(EarningsWakeCheck.run(retry: retry, daily: daily, authorized: true, now: clock.now + 3599).isEmpty)
            #expect(keys == 2)
        }
    }

    @Test(arguments: ["cancel", "changed", "expired", "throttled", "revoked"])
    func stopProtectsSavedReading(_ mode: String) async throws {
        try await sample.setup { store, quotes, rows in
            let item = rows[0]
            let clock = Clock(sample.fixture.now)
            store.historyArchive.save(sample.reading(item), for: item)
            weak var controller: EarningsHistoryRetry?
            let retry = EarningsHistoryRetry(current: { quotes[$0] }, allowed: { clock.allowed }, readKey: { "test" }, clock: { clock.now }) { _, _ in
                clock.calls += 1
                if mode == "cancel" { controller?.stop() }
                if mode == "revoked" { clock.allowed = false }
                if mode == "throttled" { throw MarketFailure.rateLimited(3600) }
                if mode == "changed" { store.historyArchive.save(.init(price: 101, ended: item.end - 1200, complete: false, change: 0.01), for: item) }
                return .init(price: 110, ended: item.end, complete: true, change: 0.1)
            }
            controller = retry
            retry.start(item, store: store)
            clock.now = mode == "expired" ? item.end + 86401 : clock.now + 3600
            await retry.tick(clock.now)?.value
            #expect(retry.window == nil && !retry.busy)
            #expect(clock.calls == (mode == "expired" ? 0 : 1))
            #expect(store.historyArchive.reading(item)?.price == (mode == "changed" ? 101 : 105))
        }
    }
}
