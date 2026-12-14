import XCTest
@testable import Sidegleam

/// Synthetic daily closes for briefings on the SSE 2026, JPX and HKEX 2026–2027 session tables.
final class BriefingCloseConfirmationTests: XCTestCase {
    private static func utc(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }

    private static func history(_ symbol: String, zone: String, currency: String, fetched: String,
                                _ bars: [(String, Double)]) -> QuoteHistory {
        QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: bars.map { DailyPrice(day: $0.0, close: $0.1) },
                     fetchedAt: utc(fetched))
    }

    @MainActor
    private func store() -> BriefingStore {
        BriefingStore(persistence: .disabled, news: { [] }, client: WebClient { _ in
            XCTFail("Unexpected request")
            throw URLError(.cancelled)
        }, readKey: { _ in nil })
    }

    /// Close lines of a manual briefing, or nil when no entry was produced.
    @MainActor
    private func closes(_ market: String, _ kind: BriefingKind, at now: String, _ history: QuoteHistory) -> [String]? {
        store().generate(market: market, kind: kind, now: Self.utc(now), positions: [Position(symbol: history.symbol, shares: 1)],
                         quotes: [history.symbol: history], chinese: false)?.lines
    }

    @MainActor
    func testHongKongRegularCloseRequiresConfirmedMatchingListing() {
        func history(_ time: String) -> QuoteHistory {
            Self.history("ABC:HK", zone: "Asia/Hong_Kong", currency: "HKD",
                         fetched: "2026-12-14T08:" + time + "Z", [("2026-12-14", 100)])
        }
        let now = "2026-12-14T08:15:00Z"
        for time in ["05:00", "10:59"] {
            XCTAssertEqual(closes("HK", .afterHours, at: now, history(time)), [])
        }
        let confirmed = history("11:00")
        XCTAssertEqual(closes("HK", .afterHours, at: now, confirmed)?.count, 1)
        XCTAssertNil(store().generate(market: "HK", kind: .afterHours, now: Self.utc(now),
                                      positions: [Position(symbol: "ABC", shares: 1)],
                                      quotes: ["ABC": confirmed], chinese: false))
    }

    @MainActor
    func testHongKongHalfDayAfterLunarNewYearWaitsForAuctionInPreviewAndRecap() throws {
        let bars: [(String, Double)] = [("2026-02-12", 90), ("2026-02-13", 100), ("2026-02-16", 110),
                                        ("2026-02-17", 999), ("2026-02-19", 999)]
        func hk(_ fetched: String, _ rows: [(String, Double)] = bars) -> QuoteHistory {
            Self.history("QZHK", zone: "Asia/Hong_Kong", currency: "HKD", fetched: fetched, rows)
        }
        // Preview of 2026-02-20 (08:45 HKT): the exact prior session is the 2026-02-16 half day, holiday rows skipped.
        let preview = "2026-02-20T00:45:00Z"
        XCTAssertEqual(closes("HK", .preMarket, at: preview, hk("2026-02-16T04:11:00Z")),
                       ["QZHK · close 110.00 HKD on 2026-02-16, +10.00% vs prior close (daily close · fetched 2026-02-16 04:11:00 UTC)"])
        XCTAssertEqual(closes("HK", .preMarket, at: preview, hk("2026-02-16T04:10:59Z")), [])
        // A missing 02-13 keeps the confirmed close but never compares against 02-12.
        let gap = try XCTUnwrap(closes("HK", .preMarket, at: preview,
                                       hk("2026-02-16T04:11:00Z", bars.filter { $0.0 != "2026-02-13" })))
        XCTAssertEqual(gap, ["QZHK · close 110.00 HKD on 2026-02-16 (daily close · fetched 2026-02-16 04:11:00 UTC)"])

        // Recap of the half day (12:15 HKT): 12:00 and 12:10:59 retrievals are not confirmed, 12:11 is.
        let rows = Array(bars.prefix(3))
        let recap = "2026-02-16T04:15:00Z"
        XCTAssertEqual(closes("HK", .afterHours, at: recap, hk("2026-02-16T04:05:00Z", rows)), [])
        XCTAssertEqual(closes("HK", .afterHours, at: recap, hk("2026-02-16T04:10:59Z", rows)), [])
        XCTAssertEqual(closes("HK", .afterHours, at: recap, hk("2026-02-16T04:11:00Z", rows))?.first?
            .contains("close 110.00 HKD on 2026-02-16, +10.00% vs prior close"), true)

        // Automatic recap waits inside its 12:10–16:00 window until a confirmed retrieval exists.
        let auto = store()
        auto.setAutomatic(true)
        let positions = [Position(symbol: "QZHK", shares: 1)]
        auto.tick(now: Self.utc("2026-02-16T04:10:30Z"), positions: positions,
                  quotes: ["QZHK": hk("2026-02-16T04:10:00Z", rows)], chinese: false)
        XCTAssertTrue(auto.entries.isEmpty)
        auto.tick(now: Self.utc("2026-02-16T04:11:30Z"), positions: positions,
                  quotes: ["QZHK": hk("2026-02-16T04:11:00Z", rows)], chinese: false)
        let entry = try XCTUnwrap(auto.entries.first)
        XCTAssertEqual(entry.id, .init(market: "HK", tradingDay: "2026-02-16", kind: .afterHours))
        XCTAssertTrue(entry.lines.first?.contains("+10.00% vs prior close") == true)
    }

    @MainActor
    func testHongKongYearBoundariesUseHalfDayConfirmation() {
        // 2027-01-04 preview: the 2026-12-31 half day, confirmed from 12:11 HKT.
        func late(_ fetched: String) -> QuoteHistory {
            Self.history("QZHK", zone: "Asia/Hong_Kong", currency: "HKD", fetched: fetched,
                         [("2026-12-30", 100), ("2026-12-31", 102)])
        }
        XCTAssertEqual(closes("HK", .preMarket, at: "2027-01-04T00:45:00Z", late("2026-12-31T04:11:00Z"))?.first?
            .contains("close 102.00 HKD on 2026-12-31, +2.00% vs prior close"), true)
        XCTAssertEqual(closes("HK", .preMarket, at: "2027-01-04T00:45:00Z", late("2026-12-31T04:10:59Z")), [])
        // 2026-01-02 preview: the fixed 2025-12-31 half day; 2025 has no listed prior session, so no change.
        let first = Self.history("QZHK", zone: "Asia/Hong_Kong", currency: "HKD", fetched: "2025-12-31T04:11:00Z",
                                 [("2025-12-30", 100), ("2025-12-31", 101)])
        XCTAssertEqual(closes("HK", .preMarket, at: "2026-01-02T00:45:00Z", first),
                       ["QZHK · close 101.00 HKD on 2025-12-31 (daily close · fetched 2025-12-31 04:11:00 UTC)"])
    }

    @MainActor
    func testShanghaiSkipsClosurePlaceholdersAndRejectsEarlyFutureAndInvalidCloses() {
        let bars: [(String, Double)] = [("2026-02-12", 90), ("2026-02-13", 100), ("2026-02-16", 555),
                                        ("2026-02-23", 555), ("2026-02-24", 105)]
        func cn(_ fetched: String, _ rows: [(String, Double)] = bars) -> QuoteHistory {
            Self.history("QZCN", zone: "Asia/Shanghai", currency: "CNY", fetched: fetched, rows)
        }
        let recap = "2026-02-24T07:15:00Z"
        XCTAssertEqual(closes("CN", .afterHours, at: recap, cn("2026-02-24T07:01:00Z")),
                       ["QZCN · close 105.00 CNY on 2026-02-24, +5.00% vs prior close (daily close · fetched 2026-02-24 07:01:00 UTC)"])
        XCTAssertEqual(closes("CN", .afterHours, at: recap, cn("2026-02-24T07:00:59Z")), [])
        XCTAssertEqual(closes("CN", .afterHours, at: recap, cn("2026-02-24T07:16:00Z")), [], "future retrieval")
        XCTAssertEqual(closes("CN", .afterHours, at: recap, cn("2026-02-24T07:01:00Z", bars + [("2026-02-25", 1)])), [],
                       "row after the local today")
        XCTAssertEqual(closes("CN", .afterHours, at: recap, cn("2026-02-24T07:01:00Z", Array(bars.dropLast()) + [("2026-02-24", 0)])), [])
        // A missing 02-13 never crosses the closure placeholders to 02-12.
        XCTAssertEqual(closes("CN", .afterHours, at: recap, cn("2026-02-24T07:01:00Z", bars.filter { $0.0 != "2026-02-13" })),
                       ["QZCN · close 105.00 CNY on 2026-02-24 (daily close · fetched 2026-02-24 07:01:00 UTC)"])
        let invalidBase = bars.map { $0.0 == "2026-02-13" ? ($0.0, Double.nan) : $0 }
        XCTAssertEqual(closes("CN", .afterHours, at: recap, cn("2026-02-24T07:01:00Z", invalidBase))?.first?
            .contains("vs prior close"), false)
    }

    @MainActor
    func testTokyoFirstSessionOf2026UsesFixedYearEndCloseNotPlaceholder() {
        func jp(_ fetched: String) -> QuoteHistory {
            Self.history("QZJP", zone: "Asia/Tokyo", currency: "JPY", fetched: fetched,
                         [("2025-12-29", 98), ("2025-12-30", 100), ("2025-12-31", 888)])
        }
        XCTAssertEqual(closes("JP", .preMarket, at: "2026-01-04T23:30:00Z", jp("2025-12-30T06:31:00Z")),
                       ["QZJP · close 100.00 JPY on 2025-12-30 (daily close · fetched 2025-12-30 06:31:00 UTC)"])
        XCTAssertEqual(closes("JP", .preMarket, at: "2026-01-04T23:30:00Z", jp("2025-12-30T06:30:59Z")), [])
    }
}
