import XCTest
@testable import Sidegleam

/// News refresh pacing reads the shared HKEX and SSE calendars through `TradingSchedule`. Times are Asia/Shanghai,
/// the same wall clock as Hong Kong. Synthetic dates only.
final class NewsMarketHoursTests: XCTestCase {
    private let cal = NewsRankFixtures.shanghai
    private func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int, _ min: Int) -> Date { NewsRankFixtures.shanghaiDate(y, m, day, h, min) }
    private func next(_ date: Date) -> Date { NewsMarketHours.nextRun(after: date, settings: NewsScheduleSettings(), calendar: cal) }
    private func hk(_ date: Date) -> Bool { NewsMarketHours.isOpen(NewsMarketHours.hongKong, at: date) }
    private func sse(_ date: Date) -> Bool { NewsMarketHours.isOpen(NewsMarketHours.shanghai, at: date) }

    func testTracksExactlyThreeFixedMarkets() {
        XCTAssertEqual(NewsMarketHours.markets.map(\.timezone), ["America/New_York", "Asia/Hong_Kong", "Asia/Shanghai"])
    }

    func testLunarNewYearWithBothAsianMarketsClosed() {
        let morning = d(2026, 2, 18, 10, 0)
        XCTAssertFalse(hk(morning))
        XCTAssertFalse(sse(morning))
        XCTAssertFalse(NewsMarketHours.isOpen(morning), "New York is closed at 21:00 ET")
        XCTAssertEqual(next(morning), d(2026, 2, 18, 12, 0), "closed cadence on a weekday holiday")
        // Quiet period and next run: New York keeps the night open until 16:00 ET (05:00 here).
        XCTAssertEqual(next(d(2026, 2, 18, 3, 0)), d(2026, 2, 18, 4, 0))
        XCTAssertTrue(NewsMarketHours.isQuiet(d(2026, 2, 18, 5, 0), calendar: cal))
        XCTAssertEqual(next(d(2026, 2, 18, 4, 30)), d(2026, 2, 18, 7, 0))
        XCTAssertEqual(next(d(2026, 2, 18, 7, 0)), d(2026, 2, 18, 9, 0))
        XCTAssertEqual(next(d(2026, 2, 19, 9, 30)), d(2026, 2, 19, 11, 30))
    }

    func testOnlyOneAsianMarketOpenKeepsOpenCadence() {
        let hongKongOnly = d(2026, 2, 20, 10, 0)
        XCTAssertTrue(hk(hongKongOnly))
        XCTAssertFalse(sse(hongKongOnly), "SSE Spring Festival closure")
        XCTAssertEqual(next(hongKongOnly), d(2026, 2, 20, 10, 30))

        let shanghaiOnly = d(2026, 4, 7, 10, 0)
        XCTAssertFalse(hk(shanghaiOnly), "HKEX Easter closure")
        XCTAssertTrue(sse(shanghaiOnly))
        XCTAssertEqual(next(shanghaiOnly), d(2026, 4, 7, 10, 30))
        XCTAssertTrue(NewsMarketHours.isOpen(d(2026, 4, 7, 14, 59)))
        XCTAssertFalse(NewsMarketHours.isOpen(d(2026, 4, 7, 15, 0)))
        XCTAssertEqual(next(d(2026, 4, 7, 15, 0)), d(2026, 4, 7, 17, 0))
    }

    func testHongKongHalfDayEndsAtNoonWhileShanghaiTradesToThree() {
        XCTAssertTrue(hk(d(2026, 12, 24, 11, 59)))
        XCTAssertFalse(hk(d(2026, 12, 24, 12, 0)), "no lunch or afternoon on a half day")
        XCTAssertFalse(hk(d(2026, 12, 24, 12, 11)), "pacing never waits for the auction confirmation")
        XCTAssertTrue(sse(d(2026, 12, 24, 12, 0)))
        XCTAssertTrue(sse(d(2026, 12, 24, 14, 59)))
        XCTAssertFalse(sse(d(2026, 12, 24, 15, 0)))
        XCTAssertEqual(next(d(2026, 12, 24, 12, 0)), d(2026, 12, 24, 12, 30))
        XCTAssertEqual(next(d(2026, 12, 24, 14, 40)), d(2026, 12, 24, 15, 10))
        XCTAssertEqual(next(d(2026, 12, 24, 15, 0)), d(2026, 12, 24, 17, 0))
    }

    func testHongKongOwnNoonSwitchWithShanghaiClosed() {
        XCTAssertFalse(sse(d(2026, 2, 16, 11, 0)))
        XCTAssertEqual(next(d(2026, 2, 16, 11, 30)), d(2026, 2, 16, 12, 0))
        XCTAssertFalse(NewsMarketHours.isOpen(d(2026, 2, 16, 12, 0)))
        XCTAssertEqual(next(d(2026, 2, 16, 12, 0)), d(2026, 2, 16, 14, 0))
        // Ordinary day: the lunch break and the afternoon until 16:00 stay open.
        XCTAssertTrue(hk(d(2026, 12, 23, 12, 0)))
        XCTAssertTrue(hk(d(2026, 12, 23, 15, 59)))
        XCTAssertFalse(hk(d(2026, 12, 23, 16, 0)))
    }

    func testLunchBreaksCountAsOpen() {
        let lunch = d(2026, 12, 23, 12, 30)
        XCTAssertEqual(TradingSchedule.current(NewsMarketHours.shanghai, at: lunch).phase, .lunch)
        XCTAssertEqual(TradingSchedule.current(NewsMarketHours.hongKong, at: lunch).phase, .lunch)
        XCTAssertTrue(sse(d(2026, 12, 23, 11, 45)))
        XCTAssertTrue(NewsMarketHours.isOpen(lunch))
        XCTAssertEqual(next(lunch), d(2026, 12, 23, 13, 0))
    }

    func testUncoveredYearsKeepWeekdayEstimate() {
        let weekday = d(2028, 2, 1, 10, 0)
        XCTAssertTrue(hk(weekday))
        XCTAssertTrue(sse(weekday))
        XCTAssertTrue(hk(d(2028, 2, 1, 15, 30)))
        XCTAssertFalse(sse(d(2028, 2, 1, 15, 30)))
        XCTAssertFalse(NewsMarketHours.isOpen(d(2028, 2, 1, 16, 0)))
        XCTAssertFalse(NewsMarketHours.isOpen(d(2028, 2, 5, 10, 0)), "weekend")
        // HKEX 2027 is listed; SSE 2027 is not, so Shanghai keeps the weekday estimate.
        XCTAssertFalse(hk(d(2027, 2, 8, 10, 0)))
        XCTAssertTrue(sse(d(2027, 2, 8, 10, 0)))
    }
}
