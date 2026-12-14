import Foundation
import Testing
@testable import Sidegleam

struct EarningsPlacementTests {
    let zone = TimeZone(identifier: "Asia/Singapore")!
    let release = EarningsMoment(day: "2026-12-31", time: "16:15", zone: "America/New_York")
    let call = EarningsMoment(day: "2027-01-02", time: "09:00", zone: "Asia/Tokyo")
    let quote = QuoteHistory(symbol: "ABC:NYSE", currency: "USD", timezone: "America/New_York", bars: [], fetchedAt: .now)

    @Test func explicitReleaseCrossesYearOnceAndKeepsOriginalIdentity() {
        let e = EarningsEvent(symbol: quote.symbol, day: release.day, session: .afterClose, releaseTime: release, callTime: call, updatedAt: .now)
        var week = EarningsWeek()
        let local = week.agenda([e], today: "2027-01-01", local: zone)
        #expect(local.earliest == "2027-01-01")
        #expect(local.days[0].events == [e])
        #expect(local.rows == [e])
        #expect(local.placements[e.id]?.source == .release)
        #expect(local.placements[e.id]?.clock == "05:15")
        let exchange = week.agenda([e], today: "2027-01-01")
        #expect(exchange.rows.isEmpty)
        week.move(-1, today: "2027-01-01", earliest: exchange.earliest)
        #expect(week.agenda([e], today: "2027-01-01").rows == [e])
        #expect(week.agenda([e], today: "2027-01-01", local: zone).rows.isEmpty)
    }

    @Test func onlyMatchingExchangeCanEstimateAndNoClockIsShown() {
        var e = EarningsEvent(symbol: quote.symbol, day: release.day, session: .afterClose, updatedAt: .now)
        let estimated = EarningsPlacement.resolve(e, quote: quote, local: zone)
        #expect(estimated.source == .estimated)
        #expect(estimated.day == "2027-01-01")
        #expect(estimated.clock == nil)
        #expect(EarningsPlacement.resolve(e, quote: nil, local: zone).source == .exchange)
        e.symbol = "ABC"
        #expect(EarningsPlacement.resolve(e, quote: quote, local: zone).source == .exchange)
        e.symbol = quote.symbol
        e.session = .beforeOpen
        #expect(EarningsPlacement.resolve(e, quote: quote, local: zone).day == release.day)
        e.callTime = call
        #expect(EarningsPlacement.resolve(e, quote: quote, local: zone).source == .call)
        e.callTime = EarningsMoment(day: release.day, time: "17:00", zone: release.zone)
        #expect(EarningsPlacement.resolve(e, quote: quote, local: zone).source == .estimated)
        e.session = .unknown
        #expect(EarningsPlacement.resolve(e, quote: quote, local: zone).source == .call)
    }

    @Test func localSortAndSelectionUseTheSamePlacement() {
        let a = EarningsEvent(symbol: "A", day: "2027-01-01", updatedAt: .now)
        let b = EarningsEvent(symbol: "B", day: release.day, releaseTime: release, updatedAt: .now)
        let c = EarningsEvent(symbol: "C", day: release.day, callTime: EarningsMoment(day: "2027-01-01", time: "04:45", zone: zone.identifier), updatedAt: .now)
        let d = EarningsEvent(symbol: "D", day: release.day, callTime: call, updatedAt: .now)
        var week = EarningsWeek()
        week.select("2027-01-01", today: release.day)
        let result = week.agenda([a,b,c,d], today: release.day, local: zone)
        #expect(result.rows == [c,b,a])
        #expect(result.days[1].events == result.rows)
        #expect(result.days[2].events == [d])
        #expect(result.days.flatMap(\.events).count == 4)
    }
}
