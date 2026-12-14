import Foundation
import Testing
@testable import Sidegleam

/// Unread filtering and scoped read marking for price, research, earnings and feed history.
/// News interface filtering and persistence integration live in NewsAlertTests.
@MainActor struct AlertUnreadTests {
    typealias Entry = AlertsView.Entry
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    final class Saves: @unchecked Sendable { var states: [AlertState] = [] }

    func price(_ id: String, age: Double, unread: Bool?) -> AlertEvent {
        AlertEvent(id: id, ruleID: UUID(), symbol: "DEMO", kind: .crossesAbove, threshold: 100, previousClose: 99, close: 101,
                   percent: 2, day: "2027-01-15", currency: "USD", firedAt: now - age, quiet: false, notified: false, unread: unread)
    }

    func stance(_ id: String, age: Double, unread: Bool) -> StanceChange {
        StanceChange(id: id, symbol: "SMPL.A", day: "2027-01-15", previous: .neutralWatch, current: .constructive, time: now - age, unread: unread)
    }

    func earnings(_ id: String, age: Double, unread: Bool) -> EarningsAlert {
        EarningsAlert(id: id, symbol: "DEMO.A", day: "2027-01-15", time: now - age, estimate: nil, unread: unread)
    }

    func feed(_ id: String, age: Double, unread: Bool) -> FeedWarning {
        FeedWarning(id: id, host: "example.invalid", count: 3, time: now - age, unread: unread)
    }

    /// One unread and one read entry per non-news category, plus 100 newer read feed rows that fill the default page.
    func state() -> AlertState {
        var state = AlertState()
        state.log = [price("p1", age: 500, unread: true), price("p0", age: 501, unread: nil)]
        state.research.log = [stance("r1", age: 510, unread: true), stance("r0", age: 511, unread: false)]
        state.earnings.log = [earnings("e1", age: 520, unread: true), earnings("e0", age: 521, unread: false)]
        state.feeds.log = (0..<100).map { feed("f\($0)", age: Double($0), unread: false) } + [feed("x", age: 530, unread: true)]
        state.headlines.log = [NewsAlert(id: "x", symbol: "ABC", headline: "Report", time: now - 540)]
        return state
    }

    func records(_ state: AlertState) -> [Entry] {
        state.log.map(Entry.price) + state.research.log.map(Entry.research) + state.feeds.log.map(Entry.feed)
            + state.headlines.log.map(Entry.news) + state.earnings.log.map(Entry.earnings)
    }

    func store(_ state: AlertState, saves: Saves) -> PriceAlertStore {
        let store = PriceAlertStore(persistence: AlertPersistence(load: { .loaded(state) }, save: { saves.states.append($0) }),
                                    notifier: .none, calendar: .current)
        store.loadIfNeeded()
        return store
    }

    @Test func unreadFilterRunsBeforeTheCapForEveryCategory() {
        let all = records(state())
        #expect(all.filter(\.unread).map(\.id).sorted() == ["earnings:e1", "feed:x", "news:x", "price:p1", "research:r1"])
        #expect(!Entry.price(price("legacy", age: 0, unread: nil)).unread)
        #expect(!Entry.price(price("read", age: 0, unread: false)).unread)
        let page = Entry.visible(all, category: .all, allDates: false, now: now)
        let pageUnread = page.filter(\.unread)
        #expect(page.count == 100 && pageUnread.isEmpty)
        let unread = Entry.visible(all, category: .all, allDates: false, now: now, unreadOnly: true)
        #expect(unread.map(\.id) == ["price:p1", "research:r1", "earnings:e1", "feed:x", "news:x"])
        for (category, id) in [(AlertsView.HistoryCategory.price, "price:p1"), (.research, "research:r1"),
                               (.earnings, "earnings:e1"), (.feed, "feed:x")] {
            #expect(Entry.visible(all, category: category, allDates: false, now: now, unreadOnly: true).map(\.id) == [id])
            #expect(Entry.visible(all, category: category, allDates: true, now: now, unreadOnly: true).map(\.id) == [id])
        }
        let stale = [Entry.research(stance("old", age: 7 * 86400, unread: true))]
        #expect(Entry.visible(stale, category: .all, allDates: false, now: now, unreadOnly: true).isEmpty)
        #expect(Entry.visible(stale, category: .all, allDates: true, now: now, unreadOnly: true).count == 1)
    }

    @Test func scopedMarkReadChangesOnlyListedIDsAndPersistsOnce() throws {
        let saves = Saves()
        let store = store(state(), saves: saves)
        store.markRead(only: [])
        store.markRead(only: ["price:missing", "feed:f0", "x"])
        #expect(saves.states.isEmpty)
        #expect(records(store.state).filter(\.unread).count == 5)

        store.markRead(only: ["price:p1", "research:r1", "feed:x"])
        #expect(saves.states.count == 1)
        let saved = try #require(saves.states.last)
        #expect(saved == store.state)
        #expect(saved.log.map(\.unread) == [nil, nil])
        #expect(saved.research.log.map(\.unread) == [false, false])
        #expect(saved.feeds.log.last?.unread == false)
        #expect(saved.headlines.log.first?.unread == true)
        #expect(saved.earnings.log.map(\.unread) == [true, false])
        #expect(store.hasUnread)

        store.markRead(only: ["earnings:e1"])
        #expect(saves.states.count == 2 && saves.states.last?.earnings.log.first?.unread == false)
        store.markRead()
        #expect(saves.states.count == 3 && !store.hasUnread)
        store.markRead()
        store.markRead(only: ["news:x"])
        #expect(saves.states.count == 3)
    }

    @Test func globalMarkReadCoversHiddenDatesAndCategories() {
        let saves = Saves()
        var fixture = state()
        fixture.research.log.append(stance("old", age: 30 * 86400, unread: true))
        let store = store(fixture, saves: saves)
        let shown = Entry.visible(records(store.state), category: .price, allDates: false, now: now, unreadOnly: true)
        store.markRead(only: Set(shown.map(\.id)))
        #expect(records(store.state).filter(\.unread).map(\.id).sorted() == ["earnings:e1", "feed:x", "news:x", "research:old", "research:r1"])
        store.markRead()
        let remaining = records(store.state).filter(\.unread)
        let priceRead = store.state.log.allSatisfy { $0.unread == nil }
        #expect(remaining.isEmpty && priceRead)
        #expect(saves.states.count == 2)
    }
}
