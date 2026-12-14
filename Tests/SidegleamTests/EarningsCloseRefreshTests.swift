import Foundation
import Testing
@testable import Sidegleam

@MainActor struct EarningsCloseRefreshTests {
    let sample = EarningsHistoryArchiveTests()
    @MainActor final class State {
        var now: Date
        var history: QuoteHistory?
        var allowed = true
        var calls = [String]()
        var result = Watchlist.Status.saved
        init(_ date: Date) { now = date }
        func session() -> EarningsCloseRefresh {
            EarningsCloseRefresh(allowed: { _ in self.allowed }, history: { _ in self.history }, clock: { self.now }) {
                self.calls.append($0)
                return self.result
            }
        }
    }
    func setup(_ body: (State, EarningsStore, EarningsEvent) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = EarningsStore(fileURL: folder.appending(path: "calendar.json"))
        store.load()
        #expect(store.save(edited: sample.row, replacing: nil, now: sample.now))
        try await body(State(sample.now), store, try #require(store.events.first))
    }
    @Test func oneRequestPerListingAcrossPeriodsAndWake() async throws {
        try await setup { state, store, event in
            var older = event
            older.day = "2026-07-15"
            older.reportedTime = EarningsMoment(day: older.day, time: "16:07", zone: sample.moment.zone)
            older.fiscalPeriod = "Q2"
            var second = event
            second.symbol = "DEF"
            store.merge([second, older], now: state.now)
            let confirmed = store.events
            #expect(confirmed.count == 3)
            let session = state.session()
            await session.start(confirmed, store: store)?.value
            #expect(state.calls == ["ABC", "DEF"] && session.budget == 8)
            var unselected = event
            unselected.symbol = "GHI"
            store.merge([unselected], now: state.now)
            state.now += 3 * 86400
            await session.tick(state.now)?.value
            #expect(state.calls == ["ABC", "DEF", "ABC", "DEF"])
            #expect(session.next == state.now + 3600 && session.counts["ABC"] == 2)
            #expect(session.tick(state.now) == nil)
            session.stop()
        }
    }
    @Test(arguments: ["stop", "remove", "throttle", "stale", "duplicate", "oversize"])
    func batchScope(_ action: String) async throws {
        try await setup { state, store, event in
            var other = event
            other.symbol = "DEF"
            store.merge([other], now: state.now)
            weak var target: EarningsCloseRefresh?
            let session = EarningsCloseRefresh(allowed: { _ in true }, history: { _ in nil }, clock: { state.now }) { symbol in
                state.calls.append(symbol)
                if action == "stop" { target?.stop() }
                if action == "remove" { store.delete(id: other.id) }
                return action == "throttle" ? .rateLimited : .saved
            }
            target = session
            var selection = store.events
            if action == "duplicate" { selection.append(event) }
            if action == "stale" { store.delete(id: other.id) }
            if action == "oversize" {
                let more = (0..<7).map { i in var row = event; row.symbol = "D" + String(i); return row }
                store.merge(more, now: state.now)
                selection = store.events
                #expect(selection.count == 9)
            }
            await session.start(selection, store: store)?.value
            #expect(state.calls == (["oversize", "stale", "duplicate"].contains(action) ? [] : ["ABC"]))
            #expect(session.calendar == nil)
        }
    }
    @Test func firstCloseRequiresMatchingListingAndReceiptBeforeCompletion() async throws {
        try await setup { state, store, event in
            state.now += 7200
            let session = state.session()
            func series(_ symbol: String, _ stamp: Date) -> QuoteHistory {
                QuoteHistory(symbol: symbol, currency: "USD", timezone: sample.moment.zone,
                             bars: [DailyPrice(day: event.day, close: 100), DailyPrice(day: "2026-10-16", close: 105)], fetchedAt: stamp)
            }
            state.history = series("ABC:TSX", state.now)
            #expect(EarningsImpact.reaction(event, history: state.history, now: state.now).reason == .awaitingPrices)
            await session.start(event, store: store)?.value
            #expect(state.calls == [event.symbol] && session.completed.isEmpty)
            state.history = series(event.symbol, state.now + 60)
            let display = EarningsPriceDisplay.resolve(event, history: state.history, quote: nil, archive: nil, retry: nil, now: state.now)
            #expect(display.headline.change == nil && display.reaction.reason == .awaitingPrices)
            #expect(session.tick(state.now) == nil && session.completed.isEmpty)
            state.now += 60
            #expect(session.tick(state.now) == nil)
            #expect(session.end == .complete && state.calls.count == 1)
        }
    }

    @Test func waitingThenSettlementAndExternalCompletion() async throws {
        try await setup { state, store, event in
            let session = state.session()
            state.history = sample.prices()
            #expect(session.start(event, store: store) == nil)
            #expect(session.waiting && state.calls.isEmpty)
            state.now += 8 * 60
            await session.tick(state.now)?.value
            #expect(state.calls == [event.symbol] && session.next == state.now + 3600)
            state.history = QuoteHistory(symbol: event.symbol, currency: "USD", timezone: sample.moment.zone,
                                        bars: [DailyPrice(day: event.day, close: 100), DailyPrice(day: "2026-10-16", close: 105)], fetchedAt: state.now)
            #expect(session.tick(state.now) == nil)
            #expect(session.end == .complete && state.calls.count == 1)
        }
    }
    @Test func missingBarUsesSixHoursAndThirtyDayLimit() async throws {
        try await setup { state, store, event in
            state.history = QuoteHistory(symbol: event.symbol, currency: "USD", timezone: sample.moment.zone,
                                        bars: [DailyPrice(day: "2026-10-16", close: 105)], fetchedAt: state.now)
            let session = state.session()
            #expect(session.start(event, store: store) == nil)
            #expect(session.next == state.now + 21600)
            #expect(session.tick(state.now + 21599) == nil)
            state.now += 21600
            await session.tick(state.now)?.value
            #expect(state.calls.count == 1 && session.next == state.now + 21600)
            let published = try #require(event.reportedTime?.instant)
            #expect(!EarningsCloseRefresh.eligible(event, history: state.history, now: published + 30 * 86400))
            #expect(!EarningsCloseRefresh.eligible(event, history: nil, now: published + 365 * 86400))
        }
    }
    @Test func oneWakeAndFourRequestCeiling() async throws {
        try await setup { state, store, event in
            let session = state.session()
            state.result = .partial
            await session.start(event, store: store)?.value
            for delta in [3 * 86400, 3600, 3600] {
                #expect(session.tick(state.now + 3599) == nil)
                state.now += Double(delta)
                await session.tick(state.now)?.value
            }
            #expect(state.calls == Array(repeating: event.symbol, count: 4))
            #expect(session.end == .exhausted && session.calendar == nil)
        }
    }
    @Test(arguments: ["revoke", "delete", "stop", "limit", "expire", "late"])
    func stopConditions(_ action: String) async throws {
        try await setup { state, store, event in
            let session = state.session()
            if action == "limit" { state.result = .rateLimited }
            let task = session.start(event, store: store)
            if action == "late" { session.stop() }
            await task?.value
            if action == "revoke" { state.allowed = false }
            if action == "delete" { store.delete(id: event.id) }
            if action == "stop" { session.stop() }
            state.now += action == "expire" ? 7 * 86400 : 3600
            #expect(session.tick(state.now) == nil)
            #expect(session.calendar == nil && state.calls.count == (action == "late" ? 0 : 1))
            if action == "limit" { #expect(session.end == .failed) }
            let issues = WorkspaceHealthIssues(closeRefresh: session, at: state.now)
            #expect(issues.earningsTasks == (action == "limit" ? [.close(peers: false)] : []))
        }
    }
}
