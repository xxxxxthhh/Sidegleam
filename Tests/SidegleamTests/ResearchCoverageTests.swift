import Testing
@testable import Sidegleam

struct ResearchCoverageTests {
    private func assess(_ text: String, period: String? = "Q1 FY2027", asOf: String? = "2026-10-22") -> ResearchCoverage {
        let today = "2026-11-01"
        var item = ResearchSample.verdicts(today: today).flatMap(\.monitoring)[0]
        item.latest = text
        item.reading = .within
        item.readingAsOf = asOf
        item.trigger = "Q1 FY2027"
        var report = EarningsSample.events(today: today)[0]
        report.source = .manual
        report.day = "2026-10-22"
        report.fiscalPeriod = period
        report.epsActual = 0
        return ResearchCoverage.assess(item, report: report, today: today)
    }

    @Test func fiscalYearDoesNotFollowReleaseYear() {
        for evidence in ["Q1 FY27", "FY2027 Q1", "1QFY27", "2027 财年 Q1 收入", "q1 fy’27", "FY-27-Q1"] {
            #expect(assess(evidence) == .matched)
        }
        #expect(assess("Q1 FY27", period: "2027 财年 Q1") == .matched)
        for evidence in ["Q1", "Q3 2026", "Q1 2027", "Q2 FY27", "Q1 FY20271", "11QFY27", "Q1 FY27%", ""] {
            #expect(assess(evidence) == .unverified)
        }
    }

    @Test func calendarNotationAndNumericBoundaries() {
        for evidence in ["Q3 2026 10% growth", "2026-Q3", "2026Q3", "3Q26", "Q3'26", "Q3 2026年收入"] {
            #expect(assess(evidence, period: "3Q2026") == .matched)
        }
        for evidence in ["Q3 26%", "13Q26", "3Q26％", "Q3 20261", "FY  2026 Q3", "Q2 2026"] {
            #expect(assess(evidence, period: "Q3 2026") == .unverified)
        }
    }

    @Test func sourceUsesOnlyItsOwnTextAndDate() {
        let today = "2026-11-01"
        var item = ResearchSample.verdicts(today: today).flatMap(\.monitoring)[0]
        item.latest = "Q1 FY2027"
        item.readingAsOf = "2026-10-24"
        var report = EarningsSample.events(today: today)[0]
        report.source = .manual
        report.day = "2026-10-22"
        report.fiscalPeriod = "Q1 FY2027 / 2026-10-02"
        report.epsActual = 0
        #expect(ResearchCoverage.assessSource(item, report: report, today: today) == nil)
        for (day, text, expected) in [("2026-10-21", "Q1 FY2027", ResearchCoverage.predates),
                                      ("2026-10-22", "2026-10-02", .matched),
                                      ("2026-10-23", "Q1", .unverified),
                                      ("2026-10-23", "Q1 FY27", .matched),
                                      ("2026-11-02", "Q1 FY27", .unverified)] {
            item.sourceReading = ResearchSourceReading(latest: text, reading: .breached, day: day)
            #expect(ResearchCoverage.assessSource(item, report: report, today: today) == expected)
            #expect(ResearchCoverage.assess(item, report: report, today: today) == .matched)
        }
    }

    @Test func linkedSourceCannotIncreasePersonalCount() throws {
        let today = "2026-11-01"
        var verdict = try #require(ResearchSample.verdicts(today: today).first { !$0.monitoring.isEmpty })
        verdict.sample = false
        verdict.archived = false
        var item = verdict.monitoring[0]
        item.latest = "Q1"
        item.reading = nil
        item.readingAsOf = nil
        item.sourceReading = ResearchSourceReading(latest: "Q1 FY2027", reading: .within, day: "2026-10-24")
        verdict.monitoring = [item]
        var report = EarningsEvent(symbol: verdict.symbol, day: "2026-10-22", researchID: verdict.id, updatedAt: .now)
        report.fiscalPeriod = "Q1 FY2027"
        let pending = CompanyContext(verdicts: [verdict], today: today)
        #expect(pending.monitoring(for: report, today: today)?.rows.first?.sourceCoverage == nil)
        report.epsActual = 0
        let context = CompanyContext(verdicts: [verdict], events: [report], today: today)
        let row = try #require(context.monitoring(for: report, today: today)?.rows.first)
        #expect(row.sourceCoverage == .matched && row.coverage == .unverified)
        #expect(context.readingsSinceReport(verdict, today: today) == 0)
        report.researchID = "missing"
        #expect(context.monitoring(for: report, today: today) == nil)
    }

    @Test func personalReviewUsesTheSelectedReportAndExactListing() throws {
        let today = "2026-11-01"
        var verdict = try #require(ResearchSample.verdicts(today: today).first { !$0.monitoring.isEmpty })
        verdict.sample = false
        verdict.archived = false
        verdict.symbol = "ABC:TSX"
        verdict.stanceDay = "2026-06-01"
        func item(_ id: String, _ text: String, _ day: String) -> ResearchMonitorItem {
            var row = verdict.monitoring[0]
            row.id = id
            row.latest = text
            row.reading = .within
            row.readingAsOf = day
            row.sourceReading = ResearchSourceReading(latest: "Q3 2026", reading: .within, day: "2026-10-23")
            return row
        }
        let rows = [item("a", "Q3 2026", "2026-10-22"), item("b", "2026 Q3", "2026-10-23"),
                    item("c", "Q2 2026", "2026-07-25"), item("d", "Q3", "2026-10-24")]
        verdict.monitoring = rows
        var report = EarningsEvent(symbol: verdict.symbol, day: "2026-10-22", researchID: verdict.id, updatedAt: .now)
        report.fiscalPeriod = "Q3 2026"
        report.epsActual = 0
        let context = CompanyContext(verdicts: [verdict], events: [report], today: today)
        let current = try #require(context.monitoring(for: report, today: today))
        #expect(current.rows.map(\.coverage) == [.matched, .matched, .predates, .unverified])
        #expect(current.rows.allSatisfy { $0.sourceCoverage == .matched })
        #expect(current.unmatchedPersonal.map(\.id) == ["c", "d"])
        report.day = "2026-07-22"
        report.fiscalPeriod = "Q2 2026"
        let older = try #require(context.monitoring(for: report, today: today))
        #expect(older.rows[2].coverage == .matched)
        #expect(older.unmatchedPersonal.map(\.id) == ["a", "b", "d"])
        report.epsActual = nil
        let pending = try #require(context.monitoring(for: report, today: today))
        #expect(pending.rows.allSatisfy { $0.coverage == nil })
        #expect(pending.unmatchedPersonal.isEmpty)
        report.symbol = "ABC"
        #expect(context.monitoring(for: report, today: today) == nil)
    }

    @Test func datesBelongToEachReading() {
        #expect(assess("Q1 FY27", asOf: "2026-10-21") == .predates)
        for date: String? in [nil, "2026-10", "2026-10-32", "2026-11-02"] {
            #expect(assess("Q1 FY27", asOf: date) == .unverified)
        }
        #expect(assess("Q1 FY27", period: nil) == .unverified)
        #expect(assess("2026-10-02", period: "Q1 FY2027 / 2026-10-02") == .matched)
        #expect(assess("2026-10-02", period: "2026-10-02") == .matched)
        #expect(assess("2026-10-021", period: "2026-10-02") == .unverified)
        #expect(assess("2026-10-23", period: "2026-10-23") == .unverified)
    }
}
