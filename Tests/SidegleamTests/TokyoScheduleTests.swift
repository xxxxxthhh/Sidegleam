import Foundation
import Testing
@testable import Sidegleam

// Asia/Tokyo is UTC+9 all year: 09:00 = 00:00Z, lunch 11:30-12:30 = 02:30Z-03:30Z, close 15:30 = 06:30Z.
// Synthetic histories only. Closures come from TokyoClosures (JPX calendar, 2026-2027 weekdays).
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func listing(_ zone: String, currency: String = "JPY", bars: [DailyPrice] = [], fetched: Date = .distantPast) -> QuoteHistory {
    QuoteHistory(symbol: "SYNTHJP", currency: currency, timezone: zone, bars: bars, fetchedAt: fetched)
}
private func ok() -> HTTPURLResponse {
    HTTPURLResponse(url: URL(string: "https://example.invalid")!, statusCode: 200, httpVersion: nil, headerFields: nil)!
}

struct TokyoScheduleTests {
    private let tokyo = listing("Asia/Tokyo")

    @Test func everyListedWeekdayClosureAndSessionTotalForBothYears() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        for (year, closures, sessions) in [(2026, 19, 242), (2027, 17, 244)] {
            let listed = TokyoClosures.days.filter { $0.hasPrefix("\(year)-") }
            #expect(listed.count == closures, "\(year)")
            var open = 0
            var closedWeekdays = Set<String>()
            let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1))!
            for offset in 0..<366 {
                let day = calendar.date(byAdding: .day, value: offset, to: start)!
                guard calendar.component(.year, from: day) == year else { break }
                let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: day)
                let text = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
                if TradingSchedule.regularClose(tokyo, onMarketDay: text) != nil { open += 1 }
                else if (2...6).contains(parts.weekday!) { closedWeekdays.insert(text) }
            }
            #expect(open == sessions, "\(year)")
            #expect(closedWeekdays == listed, "\(year)")
        }
        for day in TokyoClosures.days {
            let morning = at(day + "T01:00:00Z")
            let schedule = TradingSchedule.current(tokyo, at: morning)
            #expect(schedule.phase == .closed && schedule.interval == nil, "\(day)")
            #expect(TradingSchedule.regularOpen(tokyo, onMarketDay: day) == nil, "\(day)")
            #expect(TradingSchedule.regularClose(tokyo, on: morning) == nil, "\(day)")
        }
    }

    @Test func goldenWeekSilverWeekAndYearEndReopenAtTheNextListedSession() {
        for (closeText, reopenText) in [("2026-05-01T06:30:00Z", "2026-05-07T00:00:00Z"),
                                        ("2026-09-18T06:30:00Z", "2026-09-24T00:00:00Z"),
                                        ("2026-12-30T06:30:00Z", "2027-01-04T00:00:00Z")] {
            let close = at(closeText)
            let reopen = at(reopenText)
            #expect(TradingSchedule.regularClose(tokyo, on: close - 3600) == close, "\(closeText)")
            #expect(TradingSchedule.current(tokyo, at: close - 1).phase == .regular, "\(closeText)")
            #expect(TradingSchedule.current(tokyo, at: close).phase == .closed, "\(closeText)")
            #expect(TradingSchedule.nextOpen(tokyo, after: close) == reopen, "\(closeText)")
            #expect(TradingSchedule.regularOpen(tokyo, onMarketDay: String(reopenText.prefix(10))) == reopen, "\(reopenText)")
            // A long background cadence after the close is capped by the real reopening, not a holiday weekday.
            let receipt = close + 120
            #expect(TradingSchedule.deadline(tokyo, fetchedAt: receipt, visible: false, base: 10 * 86400, extended: true, at: receipt)
                    == reopen, "\(closeText)")
            // A fetch just before the bell still gets the close + 60 s boundary first.
            #expect(TradingSchedule.deadline(tokyo, fetchedAt: close - 30, visible: false, base: 10 * 86400, extended: true, at: close - 30)
                    == close + 60, "\(closeText)")
        }
        for day in ["2026-05-04", "2026-05-06", "2026-09-21", "2026-09-23", "2026-12-31", "2027-01-01"] {
            #expect(TradingSchedule.current(tokyo, at: at(day + "T01:00:00Z")).phase == .closed, "\(day)")
        }
        #expect(TradingSchedule.current(tokyo, at: at("2026-05-06T01:00:00Z")).phase.label(chinese: true) == "休市")
    }

    @Test func lunchBoundariesAndRefreshOnAReopeningDay() {
        let open = at("2026-05-07T00:00:00Z"), lunch = at("2026-05-07T02:30:00Z")
        let resume = at("2026-05-07T03:30:00Z"), close = at("2026-05-07T06:30:00Z")
        for (start, end, phase) in [(open, lunch, TradingPhase.regular), (lunch, resume, .lunch), (resume, close, .regular)] {
            let schedule = TradingSchedule.current(tokyo, at: start)
            #expect(schedule.phase == phase, "\(start)")
            #expect(schedule.interval == DateInterval(start: start, end: end), "\(start)")
            #expect(TradingSchedule.current(tokyo, at: end - 1).phase == phase, "\(end)")
        }
        #expect(TradingSchedule.current(tokyo, at: resume).morning == DateInterval(start: open, end: lunch))
        #expect(TradingSchedule.current(tokyo, at: open - 1).phase == .closed)
        #expect(TradingSchedule.current(tokyo, at: close).phase == .closed)
        #expect(TradingSchedule.nextOpen(tokyo, after: open) == resume)
        #expect(TradingSchedule.nextOpen(tokyo, after: resume) == at("2026-05-08T00:00:00Z"))
        #expect(TradingSchedule.regularClose(tokyo, onMarketDay: "2026-05-07") == close)
        #expect(TradingSchedule.deadline(tokyo, fetchedAt: lunch, visible: true, base: 15, extended: true, at: lunch) == lunch + 300)
        #expect(TradingSchedule.deadline(tokyo, fetchedAt: resume - 30, visible: true, base: 60, extended: true, at: resume - 30) == resume)
    }

    @Test func minuteBarsAreRefusedOnHolidaysAndUseTheLastRealSessionAfterwards() throws {
        let history = listing("Asia/Tokyo", bars: [DailyPrice(day: "2026-05-01", close: 100), DailyPrice(day: "2026-05-06", close: 999)],
                              fetched: at("2026-05-06T12:00:00Z"))
        func payload(_ day: String, _ rows: [(String, String)]) -> Data {
            let values = rows.map { #"{"datetime":"\#(day) \#($0.0):00","close":"\#($0.1)"}"# }.joined(separator: ",")
            return Data(#"{"status":"ok","meta":{"symbol":"SYNTHJP","currency":"JPY"},"values":[\#(values)]}"#.utf8)
        }
        let holiday = at("2026-05-06T01:00:00Z")
        #expect(RefreshOptions(regular: true).source(history, at: holiday) == nil)
        #expect(throws: MarketFailure.invalidData) {
            try TickSource.minute.decode(payload("2026-05-06", [("01:00", "101")]), response: ok(), history: history, now: holiday)
        }
        let now = at("2026-05-07T03:31:00Z")
        #expect(RefreshOptions(regular: true).source(history, at: now) == .minute)
        let tick = try TickSource.minute.decode(payload("2026-05-07", [("03:31", "105"), ("03:00", "999"), ("02:29", "102"), ("00:01", "100")]),
                                                response: ok(), history: history, now: now)
        #expect(tick.minutes.map(\.price) == [100, 102, 105])
        #expect(tick.lunchBreak == DateInterval(start: at("2026-05-07T02:30:00Z"), end: at("2026-05-07T03:30:00Z")))
        // The exact JPX previous session is 5/1: the 5/6 holiday placeholder is never the base.
        #expect(tick.base == 100)
        #expect(tick.valid(for: history, at: now))
    }

    @Test func otherMarketsAndUncoveredYearsAreUnchangedAndTokyoStaysOffShanghaiPaths() {
        let midmorning = at("2026-05-06T02:00:00Z")
        #expect(TradingSchedule.current(tokyo, at: midmorning).phase == .closed)
        for zone in ["Asia/Shanghai", "Asia/Hong_Kong", "Asia/Seoul", "Asia/Taipei"] {
            #expect(TradingSchedule.current(listing(zone), at: midmorning).phase == .regular, "\(zone)")
        }
        let newYork = QuoteHistory(symbol: "AAPL", currency: "USD", timezone: "America/New_York", bars: [], fetchedAt: .distantPast)
        #expect(TradingSchedule.current(newYork, at: at("2026-11-23T15:00:00Z")).phase == .regular)
        let shanghai = listing("Asia/Shanghai", currency: "CNY")
        #expect(TradingSchedule.regularClose(shanghai, onMarketDay: "2026-05-06") == at("2026-05-06T07:00:00Z"))
        #expect(TradingSchedule.regularClose(shanghai, onMarketDay: "2026-02-18") == nil)
        #expect(TradingSchedule.regularClose(tokyo, onMarketDay: "2026-02-18") == at("2026-02-18T06:30:00Z"))
        #expect(SessionTable.of(shanghai)?.isSession("2026-05-06") == true)
        // Unlisted years keep the weekday fallback, even on real Japanese holidays.
        for day in ["2025-05-06", "2028-05-03"] {
            #expect(TradingSchedule.current(tokyo, at: at(day + "T01:00:00Z")).phase == .regular, "\(day)")
        }
        #expect(!TokyoClosures.covers(year: 2025) && !TokyoClosures.covers(year: 2028))
        // The Shanghai-only flag stays off; the shared daily and alert rules use the JPX table (TokyoDailyTests, TokyoAlertTests).
        let reopening = at("2026-05-07T01:00:00Z")
        #expect(!TradingSchedule.hasClosureCalendar(tokyo))
        #expect(TradingSchedule.previousTradingDay(tokyo, before: reopening) == .day("2026-05-01"))
        #expect(SessionTable.of(tokyo)?.yearSessions(before: "2026-05-07")?.suffix(2) == ["2026-04-30", "2026-05-01"])
        #expect(SessionDaily(tokyo, at: reopening)?.previousSession(before: "2026-05-07") == "2026-05-01")
    }
}
