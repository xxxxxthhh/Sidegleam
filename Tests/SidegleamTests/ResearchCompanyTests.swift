import Foundation
import Testing
@testable import Sidegleam

/// Research → company drawer: synthetic same-name listings only; no file, network or watchlist change.
@MainActor
struct ResearchCompanyTests {
    private let today = "2026-10-23"
    private func rows() throws -> (current: ResearchVerdict, stale: ResearchVerdict, archived: ResearchVerdict, us: ResearchVerdict) {
        var current = try #require(ResearchSample.verdicts(today: today).first { !$0.monitoring.isEmpty })
        current.sample = false
        current.archived = false
        current.stale = nil
        current.id = "north-tsx"
        current.symbol = "NORTH:TSX"
        current.company = "North Demo Co."
        current.stance = .constructive
        current.stanceDay = "2026-10-01"
        var stale = current; stale.id = "north-tsx-stale"; stale.stale = true; stale.stanceDay = "2026-10-15"; stale.stance = .cautious
        var archived = current; archived.id = "north-tsx-archived"; archived.archived = true; archived.stanceDay = "2026-10-20"
        var us = current; us.id = "north-us"; us.symbol = "NORTH"; us.stance = .bearishAvoid; us.stanceDay = "2026-10-22"
        return (current, stale, archived, us)
    }

    @Test func companyEntryOpensTheExactListingOfEveryRealVerdictButNeverASample() throws {
        let (current, stale, archived, us) = try rows()
        // Stale, archived and outside-watchlist rows keep the entry; each namesake opens only its own code.
        #expect([current, stale, archived, us].map(ResearchView.companyListing) == ["NORTH:TSX", "NORTH:TSX", "NORTH:TSX", "NORTH"])
        var sample = current
        sample.sample = true
        #expect(ResearchView.companyListing(sample) == nil)
    }

    @Test func drawerShowsTheListingsCurrentVerdictNotTheSelectedRowOrItsNamesake() throws {
        let (current, stale, archived, us) = try rows()
        let context = CompanyContext(verdicts: [stale, archived, us, current], today: today)
        // Only the US namesake is watched; opening Toronto from Research neither needs nor adds a watchlist entry.
        let watched = [Position(symbol: "NORTH", shares: 0)]
        let toronto = CompanySnapshot(symbol: "NORTH:TSX", positions: watched, quotes: [:], context: context, news: [], now: .now)
        #expect(toronto.verdict?.id == current.id && toronto.staleVerdict?.id == stale.id)
        #expect(toronto.prices.status(false) == "Outside watchlist" && toronto.history == nil)
        #expect(toronto.displayName(in: nil) == current.company)
        let american = CompanySnapshot(symbol: "NORTH", positions: watched, quotes: [:], context: context, news: [], now: .now)
        #expect(american.verdict?.id == us.id && american.staleVerdict == nil && american.prices.status(false) == "Watching")
    }

    @Test func researchDrawerGoesBackToResearchAndOnlyItsCalendarListingGoesBackToTheCalendar() {
        // Research opened from the Earnings calendar for Toronto: Back to calendar dismisses onto that calendar.
        let fromCalendar = CompanyOrigin.research(calendarSymbol: ResearchView.calendarSource(page: .earnings, symbol: "NORTH:TSX"))
        #expect(fromCalendar.fromResearch && fromCalendar.linksDates)
        #expect(fromCalendar.backToCalendar("NORTH:TSX") && fromCalendar.earningsTarget("NORTH:TSX", report: nil) == nil)
        // A clicked date still opens its exact entry, and the namesake opens Earnings explicitly.
        #expect(fromCalendar.earningsTarget("NORTH:TSX", report: "report-q3")?.report == "report-q3")
        let namesake = fromCalendar.earningsTarget("NORTH", report: nil)
        #expect(!fromCalendar.backToCalendar("NORTH") && namesake?.symbol == "NORTH" && namesake?.report == nil)
        // Research reached from any other page never claims a calendar underneath.
        let fromMarkets = CompanyOrigin.research(calendarSymbol: ResearchView.calendarSource(page: .markets, symbol: "NORTH:TSX"))
        #expect(!fromMarkets.backToCalendar("NORTH:TSX") && fromMarkets.earningsTarget("NORTH:TSX", report: nil)?.symbol == "NORTH:TSX")
        // Existing drawers keep their behavior: Markets/News open both pages, the calendar's own drawer closes in place.
        #expect(!CompanyOrigin.page.fromResearch && CompanyOrigin.page.linksDates && !CompanyOrigin.page.backToCalendar("NORTH"))
        #expect(!CompanyOrigin.calendar.linksDates && CompanyOrigin.calendar.backToCalendar("NORTH"))
        #expect(CompanyOrigin.calendar.earningsTarget("NORTH", report: nil) == nil)
    }

    /// The research-company preview builds from its own temporary fixture in both locales.
    @Test func previewFixtureHolds() throws {
        #expect(PreviewPages.names.contains("research-company"))
        for chinese in [false, true] {
            let dir = FileManager.default.temporaryDirectory.appending(path: "sidegleam-research-company-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: dir) }
            _ = try PreviewPages(folder: dir, chinese: chinese).view("research-company")
        }
    }
}
