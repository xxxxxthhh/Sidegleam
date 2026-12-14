import Foundation
import Testing
@testable import Sidegleam

struct EarningsScheduleCoverageTests {
    let release = EarningsMoment(day: "2026-10-16", time: "16:05", zone: "America/New_York")
    @Test func entireCalendarPreservesStaleEntriesAndIndependentMonths() throws {
        let now = try #require(release.instant)
        let old = EarningsEvent(symbol: "ABC", day: "2026-06-01", dateStatus: .stale, updatedAt: now)
        var recent = old
        recent.day = "2026-10-01"
        var reported = old
        reported.epsActual = 0
        var sample = old
        sample.source = .sample
        var call = old
        call.callOnly = true
        let next = EarningsEvent(symbol: "ABC", day: "2026-12-15", updatedAt: now)
        let review = EarningsDateReview(events: [sample, old, next, call, reported, recent],
            months: ["ABC:TSX": "2026-10", "ABC": "2026-11", "AAA": "2026-10"])
        #expect(review.stale == [recent, old])
        #expect(review.months.map(\.symbol) == ["AAA", "ABC:TSX", "ABC"])
        #expect(review.months.last?.month == "2026-11")
    }

    @Test func exactListingSamplesAndNextRelease() throws {
        let now = try #require(release.instant)
        let entries = [EarningsEvent(symbol: "ABC", day: "2026-07-15", epsActual: 0, updatedAt: now),
                       EarningsEvent(symbol: "ABC:TSX", day: "2026-10-16", updatedAt: now),
                       EarningsEvent(symbol: "DEF", day: "2026-12-15", source: .sample, updatedAt: now),
                       EarningsEvent(symbol: "GHI", day: "2026-11-15", updatedAt: now),
                       EarningsEvent(symbol: "GHI", day: "2026-10-17", updatedAt: now),
                       EarningsEvent(symbol: "GHI", day: "2026-10-10", updatedAt: now),
                       EarningsEvent(symbol: "OTHER", day: "2026-10-10", updatedAt: now)]
        let fund = QuoteHistory(symbol: "FUND", currency: "USD", timezone: release.zone, bars: [], fetchedAt: now, instrumentType: "ETF")
        let coverage = EarningsScheduleCoverage(symbols: ["abc", "ABC", "ABC:TSX", "DEF", "GHI", "^IDX", "XAU/USD", "FUND"],
                                                events: entries, quotes: ["FUND": fund], today: "2026-10-17", now: now)
        #expect(coverage.rows.map(\.id) == ["ABC:TSX", "ABC", "DEF", "GHI"])
        #expect(coverage.rows.map(\.state) == [.awaiting, .previous, .empty, .upcoming])
        #expect(coverage.rows.last?.event?.day == "2026-10-17" && coverage.missing == 3)
        #expect(coverage.rows[2].event == nil)
    }
    @Test func standaloneCallsRemainSeparateFromScheduleCoverage() throws {
        let now = try #require(release.instant)
        func call(_ symbol: String, _ day: String) -> EarningsEvent {
            var row = EarningsEvent(symbol: symbol, day: day, callTime: EarningsMoment(day: day, time: "17:00", zone: release.zone), updatedAt: now)
            row.callOnly = true
            return row
        }
        let first = call("ABC", "2026-10-18")
        let later = call("ABC", "2026-10-19")
        var stale = call("ABC", "2026-10-17")
        stale.callStatus = .stale
        var sample = call("ABC:TSX", "2026-10-20")
        sample.source = .sample
        let scheduled = EarningsEvent(symbol: "NEXT", day: "2026-11-10", updatedAt: now)
        let invalid = EarningsEvent(symbol: "OLD", day: release.day, dateStatus: .stale, updatedAt: now)
        func coverage(_ at: Date) -> EarningsScheduleCoverage {
            EarningsScheduleCoverage(symbols: ["ABC", "ABC:TSX", "MTH", "NEXT", "OLD"],
                events: [later, stale, first, sample, scheduled, invalid, call("MTH", later.day), call("NEXT", later.day)],
                quotes: [:], today: release.day, now: at, months: ["MTH": "2026-11"])
        }
        let list = coverage(now)
        typealias Filter = EarningsScheduleCoverage.Filter
        #expect(list.missing == 4 && list.rows.filter(Filter.gaps.includes).count == 4)
        #expect(list.rows.filter(Filter.calls.includes).map(\.id) == ["MTH", "ABC", "NEXT"])
        #expect(list.rows.filter(Filter.stale.includes).map(\.id) == ["OLD"])
        #expect(list.rows.filter(Filter.month.includes).map(\.id) == ["MTH"])
        #expect(list.rows.first { $0.state == .empty }?.id == "ABC:TSX")
        #expect(list.rows.first { $0.state == .callOnly }?.call == first)
        let start = try #require(first.scheduledCall?.instant)
        #expect(coverage(start).rows.first { $0.state == .callOnly }?.call == later)
    }

    @Test func scheduledInstantControlsBoundaryAndCallsDoNotSupplyDates() throws {
        let now = try #require(release.instant)
        let events = [EarningsEvent(symbol: "ABC", day: release.day, releaseTime: release, updatedAt: now),
                      EarningsEvent(symbol: "XYZ", day: release.day, callTime: EarningsMoment(day: "2026-10-18", time: "09:30", zone: release.zone), updatedAt: now)]
        func coverage(_ time: Date) -> EarningsScheduleCoverage {
            EarningsScheduleCoverage(symbols: ["ABC", "XYZ"], events: events, quotes: [:], today: "2026-10-17", now: time)
        }
        #expect(coverage(now - 1).missing == 1)
        #expect(coverage(now).missing == 2)
        #expect(coverage(now - 1).rows.first?.id == "XYZ")
    }
}
