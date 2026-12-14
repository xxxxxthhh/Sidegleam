import Foundation
import Testing
@testable import Sidegleam

struct CompanyContextTests {
    @Test func currentNotesAreEvaluatedAgainstEachSelectedRelease() throws {
        let today = "2026-12-12"
        var v = try #require(ResearchSample.verdicts(today: today).first { !$0.monitoring.isEmpty })
        v.sample = false
        v.archived = false
        v.symbol = "DEMO:NYSE"
        v.stanceDay = "2026-12-01"
        v.monitoring[0].latest = "Q1 FY27 revenue grew 3%"
        v.monitoring[0].readingAsOf = "2026-10-23"
        var older = v
        older.stanceDay = "2026-06-01"
        older.monitoring = []
        var report = try #require(EarningsSample.events(today: today).first)
        report.day = "2026-10-22"
        report.source = .manual
        report.epsActual = 1
        report.symbol = v.symbol
        report.fiscalPeriod = "Q1 FY2027"
        let model = CompanyContext(verdicts: [older, v], events: [report], today: today)
        let rows = try #require(model.monitoring(for: report, today: today))
        #expect(rows.rows.count == v.monitoring.count)
        #expect(rows.stanceDay == v.stanceDay)
        #expect(rows.rows[0].coverage == .matched)
        #expect(rows.rows[0].item == v.monitoring[0])
        report.day = "2026-07-23"
        report.fiscalPeriod = "Q4 FY2026"
        #expect(model.monitoring(for: report, today: today)?.rows.first?.coverage == .unverified)
        report.day = "2026-11-02"
        #expect(model.monitoring(for: report, today: today)?.rows.first?.coverage == .predates)
        report.epsActual = nil
        report.revenueActual = nil
        let pending = try #require(model.monitoring(for: report, today: today))
        #expect(pending.rows.allSatisfy { $0.coverage == nil })
        report.symbol = "DEMO"
        #expect(model.monitoring(for: report, today: today) == nil)
        report.symbol = v.symbol
        report.source = .sample
        #expect(model.monitoring(for: report, today: today) == nil)
    }

    @Test func currentResearchExcludesIneligibleVerdicts() throws {
        let today = "2026-12-12"
        var v = try #require(ResearchSample.verdicts(today: today).first { !$0.monitoring.isEmpty })
        var report = try #require(EarningsSample.events(today: today).first)
        report.source = .manual
        report.symbol = v.symbol
        v.sample = true
        #expect(CompanyContext(verdicts: [v], today: today).monitoring(for: report, today: today) == nil)
        v.sample = false
        v.archived = true
        #expect(CompanyContext(verdicts: [v], today: today).monitoring(for: report, today: today) == nil)
        v.archived = false
        v.stanceDay = "2026-12-13"
        #expect(CompanyContext(verdicts: [v], today: today).monitoring(for: report, today: today) == nil)
    }

    @Test func neverMatchesAnotherListingOrSyntheticVerdict() throws {
        let today = "2026-12-12"
        var row = try #require(ResearchSample.verdicts(today: today).first)
        row.symbol = "A:NYSE"
        #expect(CompanyContext(verdicts: [row], today: today).badges.isEmpty)
        row.sample = false
        row.archived = false
        row.stanceDay = "2026-11-01"
        var prior = row
        prior.stanceDay = "2026-10-01"
        prior.stance = .bearishAvoid
        row.stance = .constructive
        let model = CompanyContext(verdicts: [prior, row], today: today)
        #expect(model.badges["A"] == nil)
        #expect(model.badges["A:NYSE"]?.stance == .constructive)
    }

    @Test func countsOnlyDatedReadingsStrictlyAfterReportedResults() throws {
        let today = "2026-12-12"
        var row = try #require(ResearchSample.verdicts(today: today).first { !$0.monitoring.isEmpty })
        let item = try #require(row.monitoring.first)
        row.monitoring = ["2026-12-09", "2026-12-10", "2026-12-11", "2026-12-13"].map { date in
            var edited = item
            edited.reading = .within
            edited.readingAsOf = date
            return edited
        }
        var report = try #require(EarningsSample.events(today: today).first)
        report.symbol = row.symbol
        report.source = .manual
        report.day = "2026-12-10"
        report.epsActual = 0
        var upcoming = report
        upcoming.day = "2026-12-14"
        upcoming.epsActual = nil
        upcoming.revenueActual = nil
        let model = CompanyContext(events: [upcoming, report], today: today)
        #expect(model.readingsSinceReport(row, today: today) == 1)
        #expect(model.nextReport(row.symbol, today: today)?.day == upcoming.day)
        #expect(model.lastReport("UNRELATED", today: today) == nil)
    }

    @Test func missingResearchDoesNotMaskCalendarOrMoveCorruptData() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let other = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file); try? FileManager.default.removeItem(at: other) }
        let today = "2026-12-12"
        var event = try #require(EarningsSample.events(today: today).first)
        event.source = .manual
        try EarningsCodec.encode([event], now: .now).write(to: file)
        let bytes = Data("broken".utf8)
        try bytes.write(to: other)
        let model = CompanyContext.read(research: other, earnings: file, today: today)
        #expect(model.unavailable)
        #expect(model.reports[event.symbol]?.first?.id == event.id)
        #expect(try Data(contentsOf: other) == bytes)
    }
}
