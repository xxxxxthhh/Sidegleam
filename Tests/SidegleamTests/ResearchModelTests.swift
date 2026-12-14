import XCTest
@testable import Sidegleam

final class ResearchModelTests: XCTestCase {
    private let today = "2026-03-10"

    private func bars(_ symbol: String, _ pairs: [(String, Double)], currency: String = "USD") -> QuoteHistory {
        QuoteHistory(symbol: symbol, currency: currency, timezone: "America/New_York",
                     bars: pairs.map { DailyPrice(day: $0.0, close: $0.1) }, fetchedAt: Date(timeIntervalSince1970: 0))
    }

    private func verdict(_ symbol: String = "SMPL.A", stance: ResearchStance = .constructive, day: String = "2026-01-10",
                         base: Double? = 100, last: Double? = nil, monitoring: [ResearchMonitorItem] = []) -> ResearchVerdict {
        ResearchVerdict(id: "", symbol: symbol, company: "", stance: stance, conviction: .medium, stanceDay: day,
                        priceAtStance: base, lastPrice: last, currency: "USD", thesis: "", archived: false, sample: false,
                        evidence: [], monitoring: monitoring)
    }

    private func item(_ id: String, next: String?, reading: ResearchReading? = nil, asOf: String? = nil) -> ResearchMonitorItem {
        ResearchMonitorItem(id: id, thesis: .either, theme: "", metric: "Metric", trigger: "", latest: "", nextCheck: next, reading: reading, readingAsOf: asOf)
    }

    // MARK: Days

    func testDayValidationAndDistance() {
        XCTAssertTrue(ResearchDay.isValid("2028-02-29"))
        XCTAssertFalse(ResearchDay.isValid("2027-02-29"))
        XCTAssertFalse(ResearchDay.isValid("2026-3-1"))
        XCTAssertEqual(ResearchDay.shifted("2026-03-01", by: -1), "2026-02-28")
        XCTAssertEqual(ResearchDay.distance(from: "2026-01-10", to: "2026-03-10"), 59)
        XCTAssertEqual(ResearchDay.due("2026-02"), "2026-02-28")
        XCTAssertEqual(ResearchDay.due("2026-12-05"), "2026-12-05")
        XCTAssertNil(ResearchDay.due("2026-13"))
    }

    // MARK: Performance

    func testPerformanceFromQuoteAndBenchmark() throws {
        let quotes = [
            "SMPL.A": bars("SMPL.A", [("2026-03-09", 108), ("2026-03-10", 110)]),
            "BENCH": bars("BENCH", [("2026-01-09", 200), ("2026-03-10", 210)]),
        ]
        let p = ResearchMath.performance(of: verdict(last: 90), quotes: quotes, benchmark: "bench", today: today)
        XCTAssertEqual(p.source, .quote) // the quote wins over the manual price
        XCTAssertEqual(p.last, 110)
        XCTAssertEqual(try XCTUnwrap(p.changePct), 10, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(p.benchmarkChangePct), 5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(p.relativePct), 5, accuracy: 1e-9)
        XCTAssertEqual(p.daysHeld, 59)
    }

    func testManualPriceCurrencyMismatchAndMissingData() throws {
        let manual = ResearchMath.performance(of: verdict(last: 95), quotes: [:], benchmark: "", today: today)
        XCTAssertEqual(manual.source, .manual)
        XCTAssertEqual(try XCTUnwrap(manual.changePct), -5, accuracy: 1e-9)
        XCTAssertNil(manual.relativePct)

        let other = ["SMPL.A": bars("SMPL.A", [("2026-03-10", 500)], currency: "JPY")]
        let mismatch = ResearchMath.performance(of: verdict(last: 120), quotes: other, benchmark: "", today: today)
        XCTAssertTrue(mismatch.currencyMismatch)
        XCTAssertEqual(mismatch.source, .manual) // never mixes currencies

        let none = ResearchMath.performance(of: verdict(base: nil), quotes: [:], benchmark: "", today: today)
        XCTAssertNil(none.changePct)
        XCTAssertNil(none.last)

        // A benchmark whose history starts after the stance gives no relative figure.
        let late = ["B": bars("B", [("2026-02-01", 10), ("2026-03-10", 11)]), "SMPL.A": bars("SMPL.A", [("2026-03-10", 110)])]
        XCTAssertNil(ResearchMath.performance(of: verdict(), quotes: late, benchmark: "B", today: today).relativePct)
    }

    func testMatchedBenchmarkDayAndCoverage() throws {
        var a = verdict("A")
        a.id = "a"
        var b = verdict("B", last: 200)
        b.id = "b"
        let quotes = ["A": bars("A", [("2026-03-09", 102), ("2026-03-11", 130)]),
                      "IDX": bars("IDX", [("2026-01-09", 100), ("2026-03-09", 105), (today, 110)])]
        let p = ResearchMath.performance(of: a, quotes: quotes, benchmark: "IDX", today: today)
        XCTAssertEqual(p.lastDay, "2026-03-09")
        XCTAssertEqual(p.benchmarkStart, "2026-01-09")
        XCTAssertEqual(p.benchmarkLatest, today)
        XCTAssertEqual(try XCTUnwrap(p.relativePct), -3, accuracy: 1e-9)
        let ranked = ResearchMath.rankedByExcess([b, a], quotes: quotes, benchmark: "IDX", today: today)
        XCTAssertEqual(ranked.map(\.id), ["a", "b"])
        let summary = ResearchMath.summary(ranked, quotes: quotes, positions: [], benchmark: "IDX", today: today)
        XCTAssertEqual(summary.comparable, 1)
        XCTAssertEqual(try XCTUnwrap(summary.averageRelativePct), -3, accuracy: 1e-9)
    }

    func testMissingDayAndUnusableQuotes() {
        let quotes = ["A": bars("A", [(today, 120)]), "IDX": bars("IDX", [("2026-01-09", 100), ("2026-03-09", 108)])]
        let p = ResearchMath.performance(of: verdict("A"), quotes: quotes, benchmark: "IDX", today: today)
        XCTAssertNil(p.relativePct)
        XCTAssertNil(p.benchmarkChangePct)
        XCTAssertEqual(p.benchmarkLatest, "2026-03-09")
        for bad in [bars("A:TSX", [(today, 109)]), bars("A", [("2026-01-09", 99)]), bars("A", [(today, 110)], currency: "")] {
            XCTAssertNil(ResearchMath.performance(of: verdict("A"), quotes: ["A": bad], benchmark: "", today: today).last)
        }
        XCTAssertNil(ResearchMath.performance(of: verdict("A", day: "2026-03-11", last: 105), quotes: quotes, benchmark: "IDX", today: today).changePct)
    }

    // MARK: Monitoring

    func testMonitorStatus() {
        XCTAssertEqual(ResearchMath.status(of: item("a", next: nil, reading: .breached), today: today), .breached)
        XCTAssertEqual(ResearchMath.status(of: item("a", next: "2026-03-01"), today: today), .overdue)
        // A reading recorded on or after the due day clears the overdue state.
        XCTAssertEqual(ResearchMath.status(of: item("a", next: "2026-03-01", reading: .within, asOf: "2026-03-02"), today: today), .ok)
        XCTAssertEqual(ResearchMath.status(of: item("a", next: "2026-03-01", reading: .within, asOf: "2026-02-20"), today: today), .overdue)
        XCTAssertEqual(ResearchMath.status(of: item("a", next: "2026-03-17", reading: .within, asOf: "2026-03-01"), today: today), .dueSoon)
        // A month is due at the end of that month.
        XCTAssertEqual(ResearchMath.status(of: item("a", next: "2026-03"), today: today), .unread)
        XCTAssertEqual(ResearchMath.status(of: item("a", next: "2026-03"), today: "2026-03-28"), .dueSoon)
        XCTAssertEqual(ResearchMath.status(of: item("a", next: "2026-02"), today: today), .overdue)
        XCTAssertEqual(ResearchMath.status(of: item("a", next: nil), today: today), .unread)
        XCTAssertEqual(ResearchMath.status(of: item("a", next: "2026-09-01", reading: .unclear, asOf: today), today: today), .ok)
    }

    func testSummaryAndRows() {
        var a = verdict("SMPL.A", monitoring: [item("m1", next: "2026-03-01"), item("m2", next: nil, reading: .breached, asOf: today)])
        a.id = "a"
        var b = verdict("SMPL.B", stance: .bearishAvoid, last: 80, monitoring: [item("m1", next: "2026-09-01", reading: .within, asOf: today)])
        b.id = "b"
        var c = verdict("SMPL.C", monitoring: [item("m1", next: "2026-01-01")])
        c.id = "c"; c.archived = true
        let s = ResearchMath.summary([a, b, c], quotes: [:], positions: [Position(symbol: "smpl.b", shares: 10, cost: nil)], benchmark: "", today: today)
        XCTAssertEqual(s.open, 2)
        XCTAssertEqual(s.archived, 1)
        XCTAssertEqual(s.overdue, 1)
        XCTAssertEqual(s.breached, 1)
        XCTAssertEqual(s.heldAgainstStance, 1)
        XCTAssertEqual(s.byStance[.bearishAvoid], 1)
        XCTAssertEqual(s.averageChangePct ?? .nan, -20, accuracy: 1e-9)
        let rows = ResearchMath.monitoringRows([a, b, c], today: today)
        XCTAssertEqual(rows.map(\.status), [.breached, .overdue, .ok])
        XCTAssertFalse(rows.contains { $0.verdictID == "c" })
    }

    // MARK: Macro

    func testChangeByUnit() {
        XCTAssertEqual(ResearchMath.change(from: 4.00, to: 4.25, unit: .bp) ?? .nan, 25, accuracy: 1e-9)
        XCTAssertEqual(ResearchMath.change(from: 20, to: 18, unit: .pt) ?? .nan, -2, accuracy: 1e-9)
        XCTAssertEqual(ResearchMath.change(from: 1.0, to: 1.05, unit: .pct) ?? .nan, 5, accuracy: 1e-9)
        XCTAssertNil(ResearchMath.change(from: 0, to: 1, unit: .pct))
        XCTAssertEqual(ResearchFormat.change(25, unit: .bp, decimals: 2), "+25 bp")
        XCTAssertEqual(ResearchFormat.change(-1.234, unit: .pct, decimals: 2), "-1.23%")
        XCTAssertEqual(ResearchFormat.change(nil, unit: .pt, decimals: 2), "—")
    }

    func testTrendWindowDirectionAndStale() throws {
        let obs = [("2026-01-30", 4.00), ("2026-02-08", 4.10), ("2026-03-05", 4.30), ("2026-03-08", 4.40)]
            .map { ResearchObservation(day: $0.0, value: $0.1) }
        let t = try XCTUnwrap(ResearchMath.trend(of: obs, unit: .bp, decimals: 2, today: today))
        XCTAssertEqual(t.latest.value, 4.40)
        XCTAssertEqual(t.sinceLast ?? .nan, 10, accuracy: 1e-9)
        // The 30-day window starts at the last observation on or before 2026-02-06.
        XCTAssertEqual(t.windowStart?.day, "2026-01-30")
        XCTAssertEqual(t.windowChange ?? .nan, 40, accuracy: 1e-9)
        XCTAssertEqual(t.direction, .up)
        XCTAssertEqual(t.staleDays, 2)
        XCTAssertEqual(t.high, 4.40)
        XCTAssertEqual(t.low, 4.00)

        let flat = [("2026-03-01", 18.001), ("2026-03-08", 18.002)].map { ResearchObservation(day: $0.0, value: $0.1) }
        XCTAssertEqual(ResearchMath.trend(of: flat, unit: .pt, decimals: 1, today: today)?.direction, .flat)
        XCTAssertNil(ResearchMath.trend(of: [], unit: .pt, decimals: 1, today: today))
        let single = ResearchMath.trend(of: [ResearchObservation(day: "2026-03-08", value: 1)], unit: .pt, decimals: 1, today: today)
        XCTAssertEqual(single?.direction, .unknown)
    }

    func testSeriesMergesQuoteBarsWithManualWinning() {
        let ind = ResearchIndicator(id: "x", name: "X", symbol: "^X", unit: .pt, decimals: 2, note: "", sample: false,
                                    observations: [ResearchObservation(day: "2026-03-02", value: 99), ResearchObservation(day: "bad", value: 1),
                                                   ResearchObservation(day: "2026-03-03", value: .nan)])
        let q = ["^X": bars("^X", [("2026-03-01", 10), ("2026-03-02", 11)])]
        XCTAssertEqual(ResearchMath.series(of: ind, quotes: q), [ResearchObservation(day: "2026-03-01", value: 10), ResearchObservation(day: "2026-03-02", value: 99)])
        XCTAssertEqual(ResearchMath.series(of: ind, quotes: [:]).count, 1)
    }

    // MARK: Sample

    func testSampleIsDeterministicAndValid() throws {
        let a = ResearchSample.verdicts(today: today), b = ResearchSample.verdicts(today: today)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.compactMap(ResearchCodec.normalized).count, a.count)
        XCTAssertTrue(a.allSatisfy(\.sample))
        let inds = ResearchSample.indicators(today: today)
        XCTAssertEqual(inds, ResearchSample.indicators(today: today))
        XCTAssertEqual(inds.compactMap(ResearchCodec.normalized).count, inds.count)
        let sum = ResearchMath.summary(a, quotes: [:], positions: [], benchmark: "", today: today)
        XCTAssertEqual(sum.open, 2)
        XCTAssertEqual(sum.overdue, 1)
        XCTAssertEqual(sum.breached, 1)
        for i in inds { XCTAssertNotNil(ResearchMath.trend(of: ResearchMath.series(of: i, quotes: [:]), unit: i.unit, decimals: i.decimals, today: today)) }
    }

    // MARK: Codec

    func testCodecRoundTripAndLossyRows() throws {
        let data = try ResearchCodec.encode(verdicts: ResearchSample.verdicts(today: today), indicators: ResearchSample.indicators(today: today),
                                            benchmark: "SMH", now: Date(timeIntervalSince1970: 1_772_000_000))
        let back = try ResearchCodec.decode(data)
        XCTAssertEqual(back.verdicts, ResearchSample.verdicts(today: today))
        XCTAssertEqual(back.indicators.count, 3)
        XCTAssertEqual(back.benchmark, "SMH")
        XCTAssertEqual(back.skipped, 0)

        let json = """
        {"format":"sidegleam.research","version":1,
         "verdicts":[
           {"symbol":"ok.a","stance":"cautious","stanceDay":"2026-02-01","priceAtStance":-5,
            "evidence":[{"day":"2026-02-02","title":"Good"},{"day":"nope","title":"Bad day"},{"day":"2026-02-03","title":""}],
            "monitoring":[{"metric":"M","nextCheck":"2026-13"},{"metric":""},{"metric":"M2","nextCheck":"2026-05","reading":"within","readingAsOf":"2026-04-01"}]},
           {"symbol":"bad symbol!","stance":"cautious","stanceDay":"2026-02-01"},
           {"symbol":"X","stance":"mystery","stanceDay":"2026-02-01"},
           {"symbol":"Y","stance":"bearish-avoid","stanceDay":"2026-02-30"},
           "garbage"],
         "indicators":[{"name":"Rate","unit":"bp","decimals":99,"observations":[{"day":"2026-02-01","value":1},{"day":"2026-02-01","value":2},{"day":"x","value":3}]},{"unit":"pt"}]}
        """
        let r = try ResearchCodec.decode(Data(json.utf8))
        XCTAssertEqual(r.skipped, 5)
        XCTAssertEqual(r.verdicts.count, 1)
        let v = try XCTUnwrap(r.verdicts.first)
        XCTAssertEqual(v.id, "ok.a-2026-02-01")
        XCTAssertEqual(v.symbol, "OK.A")
        XCTAssertEqual(v.company, "OK.A")
        XCTAssertNil(v.priceAtStance) // non-positive prices are dropped, not kept
        XCTAssertEqual(v.evidence.count, 1)
        XCTAssertEqual(v.evidence[0].id, "e1")
        XCTAssertEqual(v.monitoring.count, 2)
        XCTAssertNil(v.monitoring[0].nextCheck)
        XCTAssertEqual(v.monitoring[1].reading, .within)
        let i = try XCTUnwrap(r.indicators.first)
        XCTAssertEqual(i.id, "rate")
        XCTAssertEqual(i.decimals, 6)
        XCTAssertEqual(i.observations, [ResearchObservation(day: "2026-02-01", value: 2)])
    }

    func testCodecRejectsForeignAndOversizedFiles() {
        func fails(_ text: String, _ expected: ResearchCodecError) {
            XCTAssertThrowsError(try ResearchCodec.decode(Data(text.utf8))) { XCTAssertEqual($0 as? ResearchCodecError, expected) }
        }
        fails("not json", .notResearchDocument)
        fails("{\"format\":\"sidegleam.earnings\",\"version\":1,\"events\":[]}", .notResearchDocument)
        fails("{\"verdicts\":[]}", .notResearchDocument)
        fails("{\"format\":\"sidegleam.research\",\"version\":9}", .unsupportedVersion(9))
        XCTAssertThrowsError(try ResearchCodec.decode(Data(count: ResearchCodec.maxBytes + 1))) { XCTAssertEqual($0 as? ResearchCodecError, .tooLarge) }
        let many = "{\"format\":\"sidegleam.research\",\"verdicts\":[" + Array(repeating: "1", count: ResearchCodec.maxVerdicts + 1).joined(separator: ",") + "]}"
        fails(many, .tooManyRows)
        XCTAssertFalse(ResearchCodecError.tooLarge.message(chinese: true).isEmpty)
    }
}
