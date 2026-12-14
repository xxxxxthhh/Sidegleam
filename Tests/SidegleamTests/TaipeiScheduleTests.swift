import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only: invented symbol and closes, no network, no persistence.
// Asia/Taipei is UTC+8 all year: 09:00 = 01:00Z, 12:00 = 04:00Z, close 13:30 = 05:30Z, close confirmation 13:31 = 05:31Z.
// Closures come from TaipeiClosures (TWSE holiday schedules 2026 and 2027, weekdays without trading only).
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private let stock = "SYNTHTW"
private func listing(_ bars: [DailyPrice] = [], fetched: String = "2026-01-01T00:00:00Z", zone: String = "Asia/Taipei",
                     symbol: String = stock, currency: String = "TWD") -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: bars, fetchedAt: at(fetched))
}
private func ok() -> HTTPURLResponse {
    HTTPURLResponse(url: URL(string: "https://example.invalid")!, statusCode: 200, httpVersion: nil, headerFields: nil)!
}
/// Twelve Data style minute payload, newest first. `rows` are UTC `HH:mm` and close.
private func payload(_ day: String, _ rows: [(String, String)]) -> Data {
    let values = rows.map { #"{"datetime":"\#(day) \#($0.0):00","close":"\#($0.1)"}"# }.joined(separator: ",")
    return Data(#"{"status":"ok","meta":{"symbol":"SYNTHTW","currency":"TWD"},"values":[\#(values)]}"#.utf8)
}
/// A finished regular-session tick whose last minute starts at `last` (UTC), with one earlier continuous minute.
private func recorded(_ last: String, base: Double, price: Double = 612) -> IntradayQuote {
    let stamp = at(last)
    return IntradayQuote(symbol: stock, currency: "TWD", price: price, timestamp: stamp, phase: .regular, base: base,
                         minutes: [MinutePoint(time: stamp - 60, price: price - 1, run: 0), MinutePoint(time: stamp, price: price, run: 0)])
}

struct TaipeiScheduleTests {
    private let taipei = listing()

    @Test func everyListedWeekdayClosureSessionTotalsAndFirstAndLastSessions() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        for (year, closures, sessions, first, last) in [(2026, 18, 243, "2026-01-02", "2026-12-31"),
                                                        (2027, 19, 242, "2027-01-04", "2027-12-30")] {
            let listed = TaipeiClosures.days.filter { $0.hasPrefix("\(year)-") }
            #expect(listed.count == closures, "\(year)")
            var open: [String] = []
            var closedWeekdays = Set<String>()
            let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1))!
            for offset in 0..<366 {
                let day = calendar.date(byAdding: .day, value: offset, to: start)!
                guard calendar.component(.year, from: day) == year else { break }
                let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: day)
                let text = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
                if TradingSchedule.regularClose(taipei, onMarketDay: text) != nil { open.append(text) }
                else if (2...6).contains(parts.weekday!) { closedWeekdays.insert(text) }
            }
            #expect(open.count == sessions, "\(year)")
            #expect(closedWeekdays == listed, "\(year)")
            #expect(open.first == first && open.last == last, "\(year)")
        }
        for day in TaipeiClosures.days {
            let morning = at(day + "T02:00:00Z")
            let schedule = TradingSchedule.current(taipei, at: morning)
            #expect(schedule.phase == .closed && schedule.interval == nil, "\(day)")
            #expect(TradingSchedule.regularOpen(taipei, onMarketDay: day) == nil, "\(day)")
            #expect(TradingSchedule.closeConfirmation(taipei, onMarketDay: day) == nil, "\(day)")
        }
        #expect(TradingSchedule.regularOpen(taipei, onMarketDay: "2026-01-02") == at("2026-01-02T01:00:00Z"))
        #expect(TradingSchedule.regularClose(taipei, onMarketDay: "2027-12-30") == at("2027-12-30T05:30:00Z"))
        #expect(TradingSchedule.closeConfirmation(taipei, onMarketDay: "2026-02-11") == at("2026-02-11T05:31:00Z"))
        #expect(TaipeiClosures.sources.allSatisfy { $0.hasPrefix("https://www.twse.com.tw/holidaySchedule/") })
        #expect(TaipeiClosures.priorYearSource.contains("date=20251231"))
    }

    @Test func clockReopensAtTheNextListedSessionAndRefreshSkipsClosures() {
        // Lunar New Year (two settlement-only weekdays before each holiday), Peace Memorial Day bridge, Christmas and
        // the covered year end.
        for (closeText, reopenText) in [("2026-02-11T05:30:00Z", "2026-02-23T01:00:00Z"),
                                        ("2027-02-01T05:30:00Z", "2027-02-11T01:00:00Z"),
                                        ("2026-02-26T05:30:00Z", "2026-03-02T01:00:00Z"),
                                        ("2026-12-24T05:30:00Z", "2026-12-28T01:00:00Z"),
                                        ("2026-12-31T05:30:00Z", "2027-01-04T01:00:00Z")] {
            let close = at(closeText), reopen = at(reopenText)
            #expect(TradingSchedule.current(taipei, at: close - 1).phase == .regular, "\(closeText)")
            #expect(TradingSchedule.current(taipei, at: close).phase == .closed, "\(closeText)")
            #expect(TradingSchedule.nextOpen(taipei, after: close) == reopen, "\(closeText)")
            let receipt = close + 120
            #expect(TradingSchedule.deadline(taipei, fetchedAt: receipt, visible: false, base: 20 * 86400, extended: true, at: receipt)
                    == reopen, "\(closeText)")
            #expect(TradingSchedule.deadline(taipei, fetchedAt: close - 30, visible: false, base: 20 * 86400, extended: true, at: close - 30)
                    == close + 60, "\(closeText)")
            let status = MarketSessionStatus(taipei, at: close + 3600)
            #expect(status.kind == .closed && !status.estimated && status.nextOpen == reopen, "\(closeText)")
        }
        #expect(MarketSessionStatus(taipei, at: at("2026-02-11T06:30:00Z")).text(at: at("2026-02-11T06:30:00Z"), chinese: true)
                == "已收市 · 当地 02-23 周一 09:00 开盘")
        #expect(MarketSessionStatus(taipei, at: at("2026-01-01T02:00:00Z")).text(at: at("2026-01-01T02:00:00Z"), chinese: false)
                == "Closed · opens Fri Jan 2 09:00 exchange time")
        // The last 2027 session is 12-30 (12-31 is a substitute holiday); 2028 is unverified, so no reopening date.
        let end = MarketSessionStatus(taipei, at: at("2027-12-30T06:00:00Z"))
        #expect(end.kind == .calendarEnded && end.nextOpen == nil)
        #expect(TradingSchedule.current(taipei, at: at("2027-12-31T02:00:00Z")).phase == .closed)
        // A closure is not a session: no minute source, closed cadence only, and no boundary inside the closure.
        let holiday = at("2026-02-18T02:00:00Z")
        #expect(TradingSchedule.current(taipei, at: holiday).phase == .closed)
        #expect(RefreshOptions(regular: true).source(taipei, at: holiday) == nil)
        #expect(TradingSchedule.deadline(taipei, fetchedAt: holiday, visible: true, base: 15, extended: true, at: holiday) == holiday + 1800)
    }

    @Test func middayIsContinuousTradingWithoutALunchBreak() {
        let noon = at("2026-02-23T04:00:00Z")
        let schedule = TradingSchedule.current(taipei, at: noon)
        #expect(schedule.phase == .regular && schedule.morning == nil)
        #expect(schedule.interval == DateInterval(start: at("2026-02-23T01:00:00Z"), end: at("2026-02-23T05:30:00Z")))
        #expect(TradingSchedule.nextOpen(taipei, after: at("2026-02-23T01:00:00Z")) == at("2026-02-24T01:00:00Z"))
        let status = MarketSessionStatus(taipei, at: noon)
        #expect(status.kind == .regular && !status.estimated)
        #expect(status.text(at: noon, chinese: true) == "交易中 · 距收市 1:30:00")
        #expect(TradingSchedule.deadline(taipei, fetchedAt: noon, visible: true, base: 15, extended: true, at: noon) == noon + 15)
    }

    @Test func exactPreviousSessionsCoverBothYearsAndTheFixedYearEnd() {
        for (now, expected) in [("2026-01-02T02:00:00Z", "2025-12-31"), ("2026-02-23T02:00:00Z", "2026-02-11"),
                                ("2026-03-02T02:00:00Z", "2026-02-26"), ("2026-04-07T02:00:00Z", "2026-04-02"),
                                ("2026-09-29T02:00:00Z", "2026-09-24"), ("2026-12-28T02:00:00Z", "2026-12-24"),
                                ("2027-01-04T02:00:00Z", "2026-12-31"), ("2027-02-11T02:00:00Z", "2027-02-01"),
                                ("2027-12-31T02:00:00Z", "2027-12-30")] {
            #expect(TradingSchedule.previousTradingDay(taipei, before: at(now)) == .day(expected), "\(now)")
        }
        // Before and after the verified years the caller keeps its own weekday fallback.
        for now in ["2025-12-31T02:00:00Z", "2028-01-03T02:00:00Z"] {
            #expect(TradingSchedule.previousTradingDay(taipei, before: at(now)) == .uncovered, "\(now)")
        }
        #expect(TradingSchedule.coversSessionCalendar(taipei, year: 2026) && TradingSchedule.coversSessionCalendar(taipei, year: 2027))
        #expect(!TradingSchedule.coversSessionCalendar(taipei, year: 2025) && !TradingSchedule.coversSessionCalendar(taipei, year: 2028))
        // Briefing sessions read the same schedule: a settlement-only day has none.
        let positions = [Position(symbol: stock, shares: 1)]
        let market = BriefingMarket.markets(positions: positions, quotes: [stock: taipei], includeAsian: true).first
        #expect(market?.id == "TW")
        #expect(market?.session(on: at("2026-02-12T02:00:00Z")) == nil)
        #expect(market?.previousTradingDay(before: at("2026-02-23T02:00:00Z")) == "2026-02-11")
    }

    @Test func referenceCloseIsTheExactConfirmedPriorSessionAndPlaceholdersNeverCount() throws {
        let reopening = at("2026-02-23T01:30:00Z")
        let bars = [bar("2026-02-10", 590), bar("2026-02-11", 600), bar("2026-02-12", 999), bar("2026-02-20", 998)]
        #expect(TickSource.referenceBar(listing(bars, fetched: "2026-02-11T05:31:00Z"), at: reopening, phase: .regular)?.close == 600)
        #expect(TickSource.referenceBar(listing(bars, fetched: "2026-02-11T05:30:59Z"), at: reopening, phase: .regular) == nil)
        // A missing 02-11 close is never replaced by a closure placeholder or an older session.
        let gap = listing([bar("2026-02-10", 590), bar("2026-02-12", 999), bar("2026-02-20", 998)], fetched: "2026-02-22T00:00:00Z")
        #expect(TickSource.referenceBar(gap, at: reopening, phase: .regular) == nil)
        // First session of 2026: the fixed 2025-12-31 close, never 12-30.
        let newYear = at("2026-01-02T02:00:00Z")
        #expect(TickSource.referenceBar(listing([bar("2025-12-30", 50), bar("2025-12-31", 51)], fetched: "2025-12-31T05:31:00Z"),
                                        at: newYear, phase: .regular)?.close == 51)
        #expect(TickSource.referenceBar(listing([bar("2025-12-30", 50)], fetched: "2026-01-01T00:00:00Z"), at: newYear, phase: .regular) == nil)
        // Minute bars: refused on a closure, accepted through midday on the reopening day against the exact base.
        let history = listing([bar("2026-02-11", 600), bar("2026-02-20", 998)], fetched: "2026-02-20T12:00:00Z")
        #expect(throws: MarketFailure.invalidData) {
            try TickSource.minute.decode(payload("2026-02-20", [("02:00", "601")]), response: ok(), history: history, now: at("2026-02-20T02:01:00Z"))
        }
        let noon = at("2026-02-23T04:01:00Z")
        #expect(RefreshOptions(regular: true).source(history, at: noon) == .minute)
        let tick = try TickSource.minute.decode(payload("2026-02-23", [("04:00", "612"), ("03:59", "611"), ("01:00", "605")]),
                                                response: ok(), history: history, now: noon)
        #expect(tick.base == 600 && tick.minutes.map(\.price) == [605, 611, 612] && tick.lunchBreak == nil)
        #expect(tick.valid(for: history, at: noon))
    }

    @Test func crossDayReplayRunsUntilTheNextOpenAndStopsAtTheUnverifiedYear() {
        // Recorded 2026-02-11 (last session before Lunar New Year), base 02-10; daily bars fetched during that session.
        let history = listing([bar("2026-02-09", 580), bar("2026-02-10", 590)], fetched: "2026-02-11T05:00:00Z")
        let tick = recorded("2026-02-11T05:29:00Z", base: 590)
        for (time, day) in [("2026-02-11T05:29:30Z", nil), ("2026-02-11T05:30:00Z", "2026-02-10"), ("2026-02-18T02:00:00Z", "2026-02-10"),
                            ("2026-02-23T00:59:59Z", "2026-02-10"), ("2026-02-23T01:00:00Z", nil)] as [(String, String?)] {
            #expect(tick.replayBaseDay(for: history, at: at(time)) == day, "\(time)")
        }
        #expect(recorded("2026-02-11T05:29:00Z", base: 600).replayBaseDay(for: history, at: at("2026-02-18T02:00:00Z")) == nil)
        // Covered year end: 2026-12-31 replays over New Year until 2027-01-04 09:00.
        let yearEnd = listing([bar("2026-12-30", 700), bar("2026-12-31", 705)], fetched: "2026-12-31T06:00:00Z")
        let last = recorded("2026-12-31T05:29:00Z", base: 700)
        #expect(last.replayBaseDay(for: yearEnd, at: at("2027-01-02T02:00:00Z")) == "2026-12-30")
        #expect(last.replayBaseDay(for: yearEnd, at: at("2027-01-04T01:00:00Z")) == nil)
        // 2027-12-30 opens next in unverified 2028: only the rest of the recording day qualifies.
        let final = listing([bar("2027-12-29", 800), bar("2027-12-30", 805)], fetched: "2027-12-30T06:00:00Z")
        let closing = recorded("2027-12-30T05:29:00Z", base: 800)
        #expect(closing.replayBaseDay(for: final, at: at("2027-12-30T08:00:00Z")) == "2027-12-29")
        #expect(closing.replayBaseDay(for: final, at: at("2027-12-31T02:00:00Z")) == nil)
    }

    @Test func dailyRulesUseTheTWSETableWhileOtherMarketsAndUncoveredYearsAreUnchanged() {
        let reopening = at("2026-02-23T02:00:00Z")
        // Equities read the same TWSE years through the shared daily rules (TaipeiDailyTests); indices only follow sessions.
        #expect(SessionTable.of(taipei)?.years == 2026...2027 && SessionDaily(taipei, at: reopening) != nil)
        #expect(MarketData.coversSessionDaily(taipei, at: reopening))
        #expect(!MarketData.coversSessionDaily(listing(symbol: "^TWII"), at: reopening))
        #expect(!TradingSchedule.hasClosureCalendar(taipei) && !TradingSchedule.coversHongKongSessions(taipei, year: 2026))
        #expect(MarketCity(taipei)?.name(chinese: true) == "台北")
        // Seoul follows its own KRX sessions on a TWSE closure (02-12 is a TWSE settlement-only day, a KRX session; 02-18
        // is a KRX Seollal closure, SeoulScheduleTests); Taipei 2025 and 2028 keep the weekday fallback.
        #expect(TradingSchedule.current(listing(zone: "Asia/Seoul", currency: "KRW"), at: at("2026-02-12T01:00:00Z")).phase == .regular)
        #expect(TradingSchedule.current(listing(zone: "Asia/Seoul", currency: "KRW"), at: at("2026-02-18T01:00:00Z")).phase == .closed)
        for time in ["2025-02-27T02:00:00Z", "2028-01-03T02:00:00Z"] {
            #expect(TradingSchedule.current(taipei, at: at(time)).phase == .regular, "\(time)")
            #expect(MarketSessionStatus(taipei, at: at(time)).estimated, "\(time)")
        }
        // 2028-01-03 falls back to the 7-day weekday window, still skipping the listed 2027-12-31 closure placeholder.
        let fallback = listing([bar("2027-12-30", 805), bar("2027-12-31", 999)], fetched: "2027-12-31T00:00:00Z")
        #expect(TickSource.referenceBar(fallback, at: at("2028-01-03T02:00:00Z"), phase: .regular)?.close == 805)
    }
}
