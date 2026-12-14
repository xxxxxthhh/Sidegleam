import Foundation
import Testing
@testable import Sidegleam

// Synthetic only: invented symbol and headline, in-memory archive, a client that fails the test if contacted, and
// no real sleep, NSWorkspace wake or network. `RefreshWake.wake(refreshing:briefing:)` stands in for the personal
// workspace's wake observer, `answered` for its briefing tick after the owed due check, and `timer` for its 30-second
// loop, which skips the briefing while automatic refresh is on and a wake is owed. US recap of Monday 2026-12-14:
// window 21:10–01:00 UTC, fallback from 00:45. Preview of 2026-12-15: 13:30–14:30 UTC, fallback from 14:15.

private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

private let held = [Position(symbol: "ZNTH", shares: 10)]

private func history(_ bars: [(String, Double)], fetched: String) -> QuoteHistory {
    QuoteHistory(symbol: "ZNTH", currency: "USD", timezone: "America/New_York",
                 bars: bars.map { DailyPrice(day: $0.0, close: $0.1) }, fetchedAt: at(fetched))
}

/// Before the close: no confirmed close, so only the near-end fallback would publish it (without prices).
private let stale = ["ZNTH": history([("2026-12-11", 95), ("2026-12-14", 100)], fetched: "2026-12-14T20:00:00Z")]
/// What the wake's due check brings: the confirmed Monday close.
private let settled = ["ZNTH": history([("2026-12-11", 95), ("2026-12-14", 110)], fetched: "2026-12-15T00:50:00Z")]

/// The workspace side of one session: quotes the Markets loop leaves behind, scripted replies and a gate that keeps
/// a check in flight.
@MainActor private final class Desk {
    var quotes: [String: QuoteHistory]
    var replies: [[String: QuoteHistory]] = []
    var blocked = false
    var checks: [Bool] = []
    var answered = 0
    var access = true
    var saves = 0
    var now: Date
    var store: BriefingStore!

    init(_ stamp: String, quotes: [String: QuoteHistory]) {
        now = at(stamp)
        self.quotes = quotes
        let story = NewsItem(id: "n", sourceID: "s", sourceTitle: "Example Wire", title: "ZNTH opens a plant",
                             link: "https://example.com/n", published: at("2026-12-14T20:30:00Z"), snippet: "")
        store = BriefingStore(persistence: BriefingPersistence(load: { nil }, save: { [weak self] _ in
            MainActor.assumeIsolated { self?.saves += 1 }
        }), news: { [story] }, client: WebClient { _ in
            Issue.record("network request")
            throw URLError(.cancelled)
        }, readKey: { _ in Issue.record("key read"); return nil }, access: { [weak self] in self?.access == true })
        store.setAutomatic(true)
    }

    /// One Markets check: waits while blocked, then leaves the next scripted reply (if any) as the current quotes.
    func check(_ dueOnly: Bool) async -> Bool {
        checks.append(dueOnly)
        while blocked, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(1)) }
        if !replies.isEmpty { quotes = replies.removeFirst() }
        return true
    }

    func tick() { store.tick(now: now, positions: held, quotes: quotes, chinese: false) }
    func answer() { answered += 1; tick() }
    /// The 30-second loop with automatic refresh on.
    func timer(_ wake: RefreshWake) { if !wake.briefingPending { tick() } }

    func loop(_ wake: RefreshWake) -> Task<Void, Never> {
        Task { await wake.repeatChecks(interval: .seconds(600), check: { await self.check($0) }, answered: { self.answer() }) }
    }
}

/// Polls `condition` on the main actor for up to five seconds of real time.
@MainActor private func until(_ label: String, _ condition: () -> Bool) async {
    var rounds = 0
    while !condition(), rounds < 5000 {
        rounds += 1
        try? await Task.sleep(for: .milliseconds(1))
    }
    #expect(condition(), "\(label)")
}

@MainActor struct BriefingWakeTests {
    @Test func heldUntilTheWakesDueCheckThenBriefsWithItsClose() async throws {
        let desk = Desk("2026-12-15T00:50:00Z", quotes: stale)
        let wake = RefreshWake()
        let loop = desk.loop(wake)
        await until("first full check, then waiting") { desk.checks == [false] && wake.waiting }

        desk.blocked = true
        desk.replies = [settled]
        #expect(!wake.wake(refreshing: true, briefing: true))
        #expect(wake.briefingPending)
        desk.timer(wake)
        await until("woken due check in flight") { desk.checks == [false, true] }
        desk.timer(wake)
        // Past the fallback lead, the 30-second loop would otherwise publish the stale, price-less recap now.
        #expect(desk.store.entries.isEmpty)

        desk.blocked = false
        await until("answered once, then waiting") { desk.answered == 1 && wake.waiting }
        #expect(!wake.briefingPending)
        let entry = try #require(desk.store.entries.first)
        #expect(entry.id == .init(market: "US", tradingDay: "2026-12-14", kind: .afterHours))
        #expect(entry.digest.contains("ZNTH · close 110.00 USD on 2026-12-14, +15.79% vs prior close"))
        desk.timer(wake)
        #expect(desk.store.entries.count == 1 && desk.store.entries.first?.revision == 1)
        loop.cancel()
        await loop.value
    }

    @Test func busyWakesWaitForOneCoalescedFollowUpAndDedupeWithTheTimer() async throws {
        let desk = Desk("2026-12-15T00:50:00Z", quotes: stale)
        desk.blocked = true
        // The running full round started before the wake and only brings the pre-close series.
        desk.replies = [stale, settled]
        let wake = RefreshWake()
        let loop = desk.loop(wake)
        await until("full round in flight") { desk.checks == [false] }
        for _ in 0..<3 { wake.wake(refreshing: true, briefing: true) }
        desk.timer(wake)
        desk.blocked = false
        await until("one follow-up, one answer") { desk.answered == 1 && wake.waiting }
        #expect(desk.checks == [false, true])
        let entry = try #require(desk.store.entries.first)
        #expect(entry.digest.contains("close 110.00 USD on 2026-12-14"))

        // The timer and a later idle wake after the slot is done change nothing.
        desk.timer(wake)
        wake.wake(refreshing: true, briefing: true)
        await until("second answer") { desk.answered == 2 && wake.waiting }
        #expect(desk.checks == [false, true, true])
        #expect(desk.store.entries.count == 1 && desk.store.entries.first?.revision == 1)
        loop.cancel()
        await loop.value
    }

    @Test func missedWindowsAreNotReplayedAndAQuietAnswerNeverHoldsTheTimer() async throws {
        // Asleep through the whole recap window: the wake's answer finds no open slot.
        let desk = Desk("2026-12-15T01:05:00Z", quotes: stale)
        let wake = RefreshWake()
        let loop = desk.loop(wake)
        await until("waiting") { wake.waiting }
        desk.replies = [settled]
        wake.wake(refreshing: true, briefing: true)
        await until("answered") { desk.answered == 1 && wake.waiting }
        #expect(desk.store.entries.isEmpty)

        // Inside the preview window the woken check still has no confirmed close: nothing yet, and no hold remains.
        desk.now = at("2026-12-15T13:45:00Z")
        desk.replies = [["ZNTH": history([("2026-12-11", 95), ("2026-12-14", 110)], fetched: "2026-12-14T20:59:00Z")]]
        wake.wake(refreshing: true, briefing: true)
        await until("second answer") { desk.answered == 2 && wake.waiting }
        #expect(desk.store.entries.isEmpty && !wake.briefingPending)
        // A later refresh confirms the close; the next timer pass briefs on its own.
        desk.quotes = ["ZNTH": history([("2026-12-11", 95), ("2026-12-14", 110)], fetched: "2026-12-14T21:00:00Z")]
        desk.now = at("2026-12-15T13:45:30Z")
        desk.timer(wake)
        let entry = try #require(desk.store.entries.first)
        #expect(entry.id == .init(market: "US", tradingDay: "2026-12-15", kind: .preMarket))
        #expect(desk.store.entries.count == 1)
        loop.cancel()
        await loop.value
    }

    @Test func withoutAutomaticRefreshTheWakeBriefsFromCacheAndRequestsNothing() throws {
        let disabled = RefreshWake()
        #expect(!disabled.wake(refreshing: false, briefing: false))
        #expect(!disabled.wake(refreshing: true, briefing: false))
        #expect(!disabled.briefingPending)
        let confirmed = ["ZNTH": history([("2026-12-11", 95), ("2026-12-14", 110)], fetched: "2026-12-14T21:00:00Z")]
        let desk = Desk("2026-12-15T13:40:00Z", quotes: confirmed)
        let wake = RefreshWake()
        // An owed check left from an earlier automatic session is dropped, not carried into manual mode.
        wake.wake(refreshing: true, briefing: true)
        #expect(wake.briefingPending)
        #expect(wake.wake(refreshing: false, briefing: true))
        #expect(!wake.briefingPending && !wake.waiting)
        desk.tick()
        let entry = try #require(desk.store.entries.first)
        #expect(entry.digest.contains("ZNTH · close 110.00 USD on 2026-12-14"))
        #expect(desk.checks.isEmpty)
    }

    @Test func stoppingOrLosingAccessLeavesNoLateBriefing() async {
        let desk = Desk("2026-12-15T00:50:00Z", quotes: stale)
        let wake = RefreshWake()
        let first = desk.loop(wake)
        await until("waiting") { wake.waiting }
        desk.blocked = true
        desk.replies = [settled]
        wake.wake(refreshing: true, briefing: true)
        await until("due check in flight") { desk.checks.count == 2 }
        // Stop: the loop is cancelled mid-check and the workspace forgets the owed check.
        first.cancel()
        desk.blocked = false
        await first.value
        #expect(desk.answered == 0 && wake.briefingPending)
        wake.cancelBriefing()
        #expect(!wake.briefingPending)

        // Access is lost while a restarted loop's woken check is in flight: the answer arrives but writes nothing.
        desk.quotes = stale
        let second = desk.loop(wake)
        await until("restarted and waiting") { desk.checks.count == 3 && wake.waiting }
        desk.blocked = true
        desk.replies = [settled]
        wake.wake(refreshing: true, briefing: true)
        await until("restarted due check in flight") { desk.checks.count == 4 }
        let saves = desk.saves
        desk.access = false
        desk.store.stopSession()
        desk.blocked = false
        await until("late answer") { desk.answered == 1 && wake.waiting }
        #expect(desk.store.entries.isEmpty && desk.saves == saves)
        second.cancel()
        await second.value
    }
}
