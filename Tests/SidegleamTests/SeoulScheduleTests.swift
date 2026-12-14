import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only: invented symbol and closes, no network, no persistence.
// Asia/Seoul is UTC+9 all year: 09:00 = 00:00Z, 10:00 = 01:00Z, close 15:30 = 06:30Z, 15:31 = 06:31Z,
// exam-day close 16:30 = 07:30Z and its confirmation 16:31 = 07:31Z. Closures and special hours come from SeoulClosures
// (KRX 2026 holiday calendar and notices); 2027 keeps the weekday estimate.
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private let stock = "SYNTHKR"
private func listing(_ bars: [DailyPrice] = [], fetched: String = "2026-01-01T00:00:00Z", zone: String = "Asia/Seoul",
                     symbol: String = stock, currency: String = "KRW") -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: bars, fetchedAt: at(fetched))
}
private func ok() -> HTTPURLResponse {
    HTTPURLResponse(url: URL(string: "https://example.invalid")!, statusCode: 200, httpVersion: nil, headerFields: nil)!
}
/// Twelve Data style minute payload, newest first. `rows` are UTC `HH:mm` and close.
private func payload(_ day: String, _ rows: [(String, String)]) -> Data {
    let values = rows.map { #"{"datetime":"\#(day) \#($0.0):00","close":"\#($0.1)"}"# }.joined(separator: ",")
    return Data(#"{"status":"ok","meta":{"symbol":"SYNTHKR","currency":"KRW"},"values":[\#(values)]}"#.utf8)
}
/// A finished regular-session tick whose last minute starts at `last` (UTC), with one earlier continuous minute.
private func recorded(_ last: String, base: Double, price: Double = 51_000) -> IntradayQuote {
    let stamp = at(last)
    return IntradayQuote(symbol: stock, currency: "KRW", price: price, timestamp: stamp, phase: .regular, base: base,
                         minutes: [MinutePoint(time: stamp - 60, price: price - 1, run: 0), MinutePoint(time: stamp, price: price, run: 0)])
}

struct SeoulScheduleTests {
    private let seoul = listing()

    @Test func everyListedClosureSessionTotalAndSources() {
        let expected: Set<String> = ["2026-01-01", "2026-02-16", "2026-02-17", "2026-02-18", "2026-03-02", "2026-05-01",
                                     "2026-05-05", "2026-05-25", "2026-06-03", "2026-07-17", "2026-08-17", "2026-09-24",
                                     "2026-09-25", "2026-10-05", "2026-10-09", "2026-12-25", "2026-12-31"]
        #expect(SeoulClosures.days == expected && SeoulClosures.days.count == 17)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        var open: [String] = []
        var closedWeekdays = Set<String>()
        let start = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        for offset in 0..<366 {
            let day = calendar.date(byAdding: .day, value: offset, to: start)!
            guard calendar.component(.year, from: day) == 2026 else { break }
            let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: day)
            let text = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
            if TradingSchedule.regularClose(seoul, onMarketDay: text) != nil { open.append(text) }
            else if (2...6).contains(parts.weekday!) { closedWeekdays.insert(text) }
        }
        #expect(open.count == 244)
        #expect(closedWeekdays == expected)
        #expect(open.first == "2026-01-02" && open.last == "2026-12-30")
        for day in expected {
            let schedule = TradingSchedule.current(seoul, at: at(day + "T02:00:00Z"))
            #expect(schedule.phase == .closed && schedule.interval == nil, "\(day)")
            #expect(TradingSchedule.regularOpen(seoul, onMarketDay: day) == nil, "\(day)")
            #expect(TradingSchedule.closeConfirmation(seoul, onMarketDay: day) == nil, "\(day)")
        }
        // Ordinary sessions keep 09:00–15:30 and confirm at 15:31.
        #expect(TradingSchedule.regularOpen(seoul, onMarketDay: "2026-01-05") == at("2026-01-05T00:00:00Z"))
        #expect(TradingSchedule.closeConfirmation(seoul, onMarketDay: "2026-02-13") == at("2026-02-13T06:31:00Z"))
        #expect(SeoulClosures.source == "https://global.krx.co.kr/contents/GLB/05/0501/0501110000/GLB0501110000.jsp")
        #expect(SeoulClosures.specialSources.count == 3 && SeoulClosures.specialSources.allSatisfy { $0.hasPrefix("https://kind.krx.co.kr/external/") })
        #expect(SeoulClosures.priorYearSource.contains("20251217000864") && SeoulClosures.yearEndSessions == [2026: "2025-12-30"])
        // The same days back the KRX daily table (SeoulDailyTests); no SSE-only labels, no Hong Kong rules.
        #expect(SessionTable.of(seoul)?.ordered == open && SessionTable.of(seoul)?.yearEnd == "2025-12-30")
        #expect(MarketData.coversSessionDaily(seoul, at: at("2026-03-03T02:00:00Z")))
        #expect(!TradingSchedule.hasClosureCalendar(seoul) && !TradingSchedule.coversHongKongSessions(seoul, year: 2026))
        #expect(TradingSchedule.coversSessionCalendar(seoul, year: 2026))
        #expect(!TradingSchedule.coversSessionCalendar(seoul, year: 2025) && !TradingSchedule.coversSessionCalendar(seoul, year: 2027))
    }

    @Test func newYearOpensAt10AgainstTheFixed2025_12_30Close() throws {
        #expect(TradingSchedule.regularOpen(seoul, onMarketDay: "2026-01-02") == at("2026-01-02T01:00:00Z"))
        #expect(TradingSchedule.regularClose(seoul, onMarketDay: "2026-01-02") == at("2026-01-02T06:30:00Z"))
        #expect(TradingSchedule.current(seoul, at: at("2026-01-02T00:30:00Z")).phase == .closed)
        #expect(TradingSchedule.current(seoul, at: at("2026-01-02T01:00:00Z")).interval
                == DateInterval(start: at("2026-01-02T01:00:00Z"), end: at("2026-01-02T06:30:00Z")))
        #expect(TradingSchedule.nextOpen(seoul, after: at("2026-01-01T02:00:00Z")) == at("2026-01-02T01:00:00Z"))
        let holiday = MarketSessionStatus(seoul, at: at("2026-01-01T02:00:00Z"))
        #expect(holiday.kind == .closed && !holiday.estimated && holiday.nextOpen == at("2026-01-02T01:00:00Z"))
        #expect(holiday.text(at: at("2026-01-01T02:00:00Z"), chinese: false) == "Closed · opens Fri Jan 2 10:00 exchange time")
        let early = MarketSessionStatus(seoul, at: at("2026-01-02T00:30:00Z"))
        #expect(early.kind == .closed && early.nextOpen == at("2026-01-02T01:00:00Z") && !early.estimated)
        // Refresh: a receipt on 1/1 waits for the 10:00 open; a fetch just before the close retries at 15:31.
        let receipt = at("2026-01-01T02:00:00Z")
        #expect(TradingSchedule.deadline(seoul, fetchedAt: receipt, visible: false, base: 20 * 86400, extended: true, at: receipt)
                == at("2026-01-02T01:00:00Z"))
        let late = at("2026-01-02T06:29:30Z")
        #expect(TradingSchedule.deadline(seoul, fetchedAt: late, visible: false, base: 20 * 86400, extended: true, at: late)
                == at("2026-01-02T06:31:00Z"))
        // Prior close: exactly 2025-12-30, confirmed from 15:31; a 12-31 placeholder never counts.
        for now in ["2026-01-02T02:00:00Z", "2026-01-01T02:00:00Z"] {
            #expect(TradingSchedule.previousTradingDay(seoul, before: at(now)) == .day("2025-12-30"), "\(now)")
        }
        #expect(TradingSchedule.previousTradingDay(seoul, before: at("2026-01-05T02:00:00Z")) == .day("2026-01-02"))
        let newYear = at("2026-01-02T01:30:00Z")
        let bars = [bar("2025-12-29", 49_000), bar("2025-12-30", 50_000), bar("2025-12-31", 99_999)]
        #expect(TickSource.referenceBar(listing(bars, fetched: "2025-12-30T06:31:00Z"), at: newYear, phase: .regular)?.close == 50_000)
        #expect(TickSource.referenceBar(listing(bars, fetched: "2025-12-30T06:30:59Z"), at: newYear, phase: .regular) == nil)
        let gap = listing([bar("2025-12-29", 49_000), bar("2025-12-31", 99_999)], fetched: "2026-01-01T00:00:00Z")
        #expect(TickSource.referenceBar(gap, at: newYear, phase: .regular) == nil)
        // Minute bars: none before 10:00; from the open the latest bar prices against 2025-12-30.
        let history = listing(bars, fetched: "2026-01-01T00:00:00Z")
        #expect(RefreshOptions(regular: true).source(history, at: at("2026-01-02T00:30:00Z")) == nil)
        #expect(throws: MarketFailure.invalidData) {
            try TickSource.minute.decode(payload("2026-01-02", [("00:30", "50100")]), response: ok(), history: history,
                                         now: at("2026-01-02T00:31:00Z"))
        }
        let now = at("2026-01-02T01:02:00Z")
        #expect(RefreshOptions(regular: true).source(history, at: now) == .minute)
        let tick = try TickSource.minute.decode(payload("2026-01-02", [("01:01", "50600"), ("01:00", "50500"), ("00:59", "50400")]),
                                                response: ok(), history: history, now: now)
        #expect(tick.base == 50_000 && tick.minutes.map(\.price) == [50_500, 50_600])
    }

    @Test func examDayStillTradesAt1530ClosesAt1630AndConfirmsTheNextPriorCloseAt1631() throws {
        #expect(TradingSchedule.regularOpen(seoul, onMarketDay: "2026-11-19") == at("2026-11-19T01:00:00Z"))
        #expect(TradingSchedule.regularClose(seoul, onMarketDay: "2026-11-19") == at("2026-11-19T07:30:00Z"))
        #expect(TradingSchedule.closeConfirmation(seoul, onMarketDay: "2026-11-19") == at("2026-11-19T07:31:00Z"))
        #expect(TradingSchedule.nextOpen(seoul, after: at("2026-11-18T06:30:00Z")) == at("2026-11-19T01:00:00Z"))
        #expect(TradingSchedule.current(seoul, at: at("2026-11-19T00:30:00Z")).phase == .closed)
        for time in ["2026-11-19T06:30:00Z", "2026-11-19T06:31:00Z", "2026-11-19T07:29:59Z"] {
            let schedule = TradingSchedule.current(seoul, at: at(time))
            #expect(schedule.phase == .regular, "\(time)")
            #expect(schedule.interval == DateInterval(start: at("2026-11-19T01:00:00Z"), end: at("2026-11-19T07:30:00Z")), "\(time)")
        }
        #expect(TradingSchedule.current(seoul, at: at("2026-11-19T07:30:00Z")).phase == .closed)
        let status = MarketSessionStatus(seoul, at: at("2026-11-19T06:30:00Z"))
        #expect(status.kind == .regular && !status.estimated)
        #expect(status.text(at: at("2026-11-19T06:30:00Z"), chinese: false) == "Open · closes in 1:00:00")
        // Refresh retries after the late close, not at the ordinary 15:31.
        let fetch = at("2026-11-19T06:29:30Z")
        #expect(TradingSchedule.deadline(seoul, fetchedAt: fetch, visible: false, base: 20 * 86400, extended: true, at: fetch)
                == at("2026-11-19T07:31:00Z"))
        // Minute bars at 16:00 are still regular trading.
        let session = listing([bar("2026-11-17", 60_000), bar("2026-11-18", 61_000)], fetched: "2026-11-18T06:31:00Z")
        let four = at("2026-11-19T07:01:00Z")
        #expect(RefreshOptions(regular: true).source(session, at: four) == .minute)
        let tick = try TickSource.minute.decode(payload("2026-11-19", [("07:00", "61500"), ("06:59", "61400")]),
                                                response: ok(), history: session, now: four)
        #expect(tick.base == 61_000 && tick.minutes.count == 2)
        // The next day prices against the 11-19 close only when fetched from 16:31.
        let friday = at("2026-11-20T01:00:00Z")
        let bars = [bar("2026-11-18", 61_000), bar("2026-11-19", 62_000)]
        #expect(TradingSchedule.previousTradingDay(seoul, before: friday) == .day("2026-11-19"))
        #expect(TickSource.referenceBar(listing(bars, fetched: "2026-11-19T07:31:00Z"), at: friday, phase: .regular)?.close == 62_000)
        for fetched in ["2026-11-19T07:30:59Z", "2026-11-19T06:31:00Z"] {
            #expect(TickSource.referenceBar(listing(bars, fetched: fetched), at: friday, phase: .regular) == nil, "\(fetched)")
        }
        // Replay of the exam day becomes reviewable at 16:30, not 15:30, and lasts until the next open.
        let recording = listing([bar("2026-11-17", 60_000), bar("2026-11-18", 61_000)], fetched: "2026-11-19T07:00:00Z")
        let last = recorded("2026-11-19T07:29:00Z", base: 61_000, price: 62_000)
        for (time, day) in [("2026-11-19T06:31:00Z", nil), ("2026-11-19T07:29:30Z", nil), ("2026-11-19T07:30:00Z", "2026-11-18"),
                            ("2026-11-19T23:59:59Z", "2026-11-18"), ("2026-11-20T00:00:00Z", nil)] as [(String, String?)] {
            #expect(last.replayBaseDay(for: recording, at: at(time)) == day, "\(time)")
        }
        // Tokyo keeps its own 09:00–15:30 (lunch included) on 11-19; the exam-day hours are Seoul only.
        let tokyo = listing(zone: "Asia/Tokyo", currency: "JPY")
        #expect(TradingSchedule.regularOpen(tokyo, onMarketDay: "2026-11-19") == at("2026-11-19T00:00:00Z"))
        #expect(TradingSchedule.regularClose(tokyo, onMarketDay: "2026-11-19") == at("2026-11-19T06:30:00Z"))
        #expect(TradingSchedule.current(tokyo, at: at("2026-11-19T07:00:00Z")).phase == .closed)
        #expect(TradingSchedule.closeConfirmation(tokyo, onMarketDay: "2026-11-19") == at("2026-11-19T06:31:00Z"))
        #expect(TradingSchedule.regularOpen(listing(zone: "Asia/Taipei", currency: "TWD"), onMarketDay: "2026-01-02") == at("2026-01-02T01:00:00Z"))
    }

    @Test func lunarNewYearReopensOnTheNextSessionWithTheExactPriorCloseAndCrossDayReplay() {
        for (closeText, reopenText) in [("2026-02-13T06:30:00Z", "2026-02-19T00:00:00Z"),
                                        ("2026-04-30T06:30:00Z", "2026-05-04T00:00:00Z"),
                                        ("2026-05-22T06:30:00Z", "2026-05-26T00:00:00Z"),
                                        ("2026-09-23T06:30:00Z", "2026-09-28T00:00:00Z"),
                                        ("2026-12-24T06:30:00Z", "2026-12-28T00:00:00Z")] {
            let close = at(closeText), reopen = at(reopenText)
            #expect(TradingSchedule.current(seoul, at: close - 1).phase == .regular, "\(closeText)")
            #expect(TradingSchedule.current(seoul, at: close).phase == .closed, "\(closeText)")
            #expect(TradingSchedule.nextOpen(seoul, after: close) == reopen, "\(closeText)")
            let receipt = close + 120
            #expect(TradingSchedule.deadline(seoul, fetchedAt: receipt, visible: false, base: 20 * 86400, extended: true, at: receipt)
                    == reopen, "\(closeText)")
            let status = MarketSessionStatus(seoul, at: close + 3600)
            #expect(status.kind == .closed && !status.estimated && status.nextOpen == reopen, "\(closeText)")
        }
        #expect(MarketSessionStatus(seoul, at: at("2026-02-13T07:30:00Z")).text(at: at("2026-02-13T07:30:00Z"), chinese: true)
                == "已收市 · 当地 02-19 周四 09:00 开盘")
        #expect(TradingSchedule.previousTradingDay(seoul, before: at("2026-02-19T01:00:00Z")) == .day("2026-02-13"))
        // Closure: no minute source, closed cadence only.
        let holiday = at("2026-02-17T01:00:00Z")
        #expect(TradingSchedule.current(seoul, at: holiday).phase == .closed)
        #expect(RefreshOptions(regular: true).source(seoul, at: holiday) == nil)
        #expect(TradingSchedule.deadline(seoul, fetchedAt: holiday, visible: true, base: 15, extended: true, at: holiday) == holiday + 1800)
        // Reopening prior close: exactly 02-13, never a closure placeholder or 02-12.
        let reopening = at("2026-02-19T01:00:00Z")
        let bars = [bar("2026-02-12", 30_000), bar("2026-02-13", 31_000), bar("2026-02-16", 99_999), bar("2026-02-18", 99_998)]
        #expect(TickSource.referenceBar(listing(bars, fetched: "2026-02-13T06:31:00Z"), at: reopening, phase: .regular)?.close == 31_000)
        #expect(TickSource.referenceBar(listing(bars, fetched: "2026-02-13T06:30:59Z"), at: reopening, phase: .regular) == nil)
        let gap = listing([bar("2026-02-12", 30_000), bar("2026-02-16", 99_999)], fetched: "2026-02-18T00:00:00Z")
        #expect(TickSource.referenceBar(gap, at: reopening, phase: .regular) == nil)
        // Replay of 02-13 (base 02-12) runs across the closure until the 02-19 09:00 open.
        let history = listing([bar("2026-02-11", 29_000), bar("2026-02-12", 30_000)], fetched: "2026-02-13T06:00:00Z")
        let tick = recorded("2026-02-13T06:29:00Z", base: 30_000)
        for (time, day) in [("2026-02-13T06:29:30Z", nil), ("2026-02-13T06:30:00Z", "2026-02-12"), ("2026-02-17T02:00:00Z", "2026-02-12"),
                            ("2026-02-18T23:59:59Z", "2026-02-12"), ("2026-02-19T00:00:00Z", nil)] as [(String, String?)] {
            #expect(tick.replayBaseDay(for: history, at: at(time)) == day, "\(time)")
        }
        #expect(recorded("2026-02-13T06:29:00Z", base: 31_000).replayBaseDay(for: history, at: at("2026-02-17T02:00:00Z")) == nil)
    }

    @Test func yearEndNamesNoGuessed2027OpenAndBriefingWindowsFollowTheCalendar() {
        for time in ["2026-12-30T07:00:00Z", "2026-12-31T02:00:00Z"] {
            let status = MarketSessionStatus(seoul, at: at(time))
            #expect(status.kind == .calendarEnded && status.nextOpen == nil && !status.estimated, "\(time)")
            #expect(status.text(at: at(time), chinese: true).hasSuffix("下一年日历待核实"), "\(time)")
        }
        #expect(TradingSchedule.current(seoul, at: at("2026-12-31T02:00:00Z")).phase == .closed)
        #expect(TradingSchedule.previousTradingDay(seoul, before: at("2026-12-31T02:00:00Z")) == .day("2026-12-30"))
        // 2027 and 2025 are uncovered: the caller keeps its weekday fallback and the clock is an estimate.
        for now in ["2027-01-04T02:00:00Z", "2025-12-31T02:00:00Z"] {
            #expect(TradingSchedule.previousTradingDay(seoul, before: at(now)) == .uncovered, "\(now)")
        }
        #expect(TradingSchedule.current(seoul, at: at("2027-01-04T00:30:00Z")).phase == .regular)
        #expect(MarketSessionStatus(seoul, at: at("2027-01-04T00:30:00Z")).estimated)
        // 12-30 opens next in unverified 2027: replay only for the rest of the recording day.
        let final = listing([bar("2026-12-29", 70_000)], fetched: "2026-12-30T06:00:00Z")
        let closing = recorded("2026-12-30T06:29:00Z", base: 70_000)
        #expect(closing.replayBaseDay(for: final, at: at("2026-12-30T08:00:00Z")) == "2026-12-29")
        #expect(closing.replayBaseDay(for: final, at: at("2026-12-31T02:00:00Z")) == nil)
        // Briefing sessions read the same schedule: special hours, closures and the exact previous session.
        let positions = [Position(symbol: stock, shares: 1)]
        let market = BriefingMarket.markets(positions: positions, quotes: [stock: seoul], includeAsian: true).first
        #expect(market?.id == "KR")
        #expect(market?.session(on: at("2026-01-02T03:00:00Z")) == BriefingSession(open: at("2026-01-02T01:00:00Z"), close: at("2026-01-02T06:30:00Z")))
        #expect(market?.session(on: at("2026-11-19T03:00:00Z")) == BriefingSession(open: at("2026-11-19T01:00:00Z"), close: at("2026-11-19T07:30:00Z")))
        #expect(market?.session(on: at("2026-12-30T03:00:00Z")) == BriefingSession(open: at("2026-12-30T00:00:00Z"), close: at("2026-12-30T06:30:00Z")))
        for day in ["2026-01-01", "2026-02-17", "2026-06-03", "2026-12-31"] {
            #expect(market?.session(on: at(day + "T03:00:00Z")) == nil, "\(day)")
        }
        #expect(market?.previousTradingDay(before: at("2026-02-19T02:00:00Z")) == "2026-02-13")
        #expect(market?.previousTradingDay(before: at("2026-11-20T02:00:00Z")) == "2026-11-19")
    }
}
