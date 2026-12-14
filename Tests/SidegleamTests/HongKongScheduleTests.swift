import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only: invented symbols and closes, no network. Asia/Hong_Kong is UTC+8 all year: 09:30 = 01:30Z,
// lunch 12:00–13:00 = 04:00Z–05:00Z, close 16:00 = 08:00Z; latest closing auction end + 60 s: 16:11 = 08:11Z, 12:11 = 04:11Z.
// HKEX 2026 and 2027 holidays and half days from circulars CT/075/25 and CT/077/26; 2025-12-31 half day from CT/166/25.
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private func hk(_ bars: [DailyPrice] = [], fetched: String = "2026-01-01T00:00:00Z", symbol: String = "SYNTH") -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: "HKD", timezone: "Asia/Hong_Kong", bars: bars, fetchedAt: at(fetched))
}
private func minutes(_ rows: [(String, String)]) -> Data {
    let values = rows.map { #"{"datetime":"\#($0.0)","close":"\#($0.1)"}"# }.joined(separator: ",")
    return Data(#"{"status":"ok","meta":{"symbol":"SYNTH","currency":"HKD"},"values":[\#(values)]}"#.utf8)
}
private func ok() -> HTTPURLResponse {
    HTTPURLResponse(url: URL(string: "https://example.invalid")!, statusCode: 200, httpVersion: nil, headerFields: nil)!
}
private func days(_ year: Int) -> [String] {
    guard let start = DayStamp.ordinal(String(format: "%04d-01-01", year)),
          let end = DayStamp.ordinal(String(format: "%04d-12-31", year)) else { return [] }
    return (start...end).map { DayStamp.string(ordinal: $0) }
}
private func isWeekend(_ day: String) -> Bool {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return [1, 7].contains(calendar.component(.weekday, from: at(day + "T00:00:00Z")))
}

struct HongKongScheduleTests {
    private static let closures2026 = ["2026-01-01", "2026-02-17", "2026-02-18", "2026-02-19", "2026-04-03", "2026-04-06",
                                       "2026-04-07", "2026-05-01", "2026-05-25", "2026-06-19", "2026-07-01", "2026-10-01",
                                       "2026-10-19", "2026-12-25"]
    private static let closures2027 = ["2027-01-01", "2027-02-08", "2027-02-09", "2027-03-26", "2027-03-29", "2027-04-05",
                                       "2027-05-13", "2027-06-09", "2027-07-01", "2027-09-16", "2027-10-01", "2027-10-08",
                                       "2027-12-27"]
    private static let halfDays = ["2026-02-16", "2026-12-24", "2026-12-31", "2027-02-05", "2027-12-24", "2027-12-31"]

    @Test func listedHolidaysAndHalfDaysMatchTheHKEXCirculars() {
        #expect(HongKongClosures.days == Set(Self.closures2026 + Self.closures2027))
        #expect(HongKongClosures.halfDays == Set(Self.halfDays))
        #expect(HongKongClosures.days.isDisjoint(with: HongKongClosures.halfDays))
        #expect(HongKongClosures.coveredYears == 2026...2027 && HongKongClosures.yearEndHalfDays == ["2025-12-31"])
        #expect((HongKongClosures.days.union(HongKongClosures.halfDays)).allSatisfy { !isWeekend($0) })
        let quote = hk()
        for (year, sessions) in [(2026, 247), (2027, 248)] {
            let open = days(year).filter { TradingSchedule.regularOpen(quote, onMarketDay: $0) != nil }
            #expect(open.count == sessions, "\(year)")
            #expect(open.filter { HongKongClosures.halfDays.contains($0) }.count == 3, "\(year)")
            #expect(open.allSatisfy { !isWeekend($0) && !HongKongClosures.days.contains($0) }, "\(year)")
        }
        for day in Self.closures2026 + Self.closures2027 {
            #expect(TradingSchedule.regularOpen(quote, onMarketDay: day) == nil, "\(day)")
            #expect(TradingSchedule.regularClose(quote, onMarketDay: day) == nil, "\(day)")
            #expect(TradingSchedule.closeConfirmation(quote, onMarketDay: day) == nil, "\(day)")
            for time in ["01:30:00", "04:30:00", "05:00:00"] {
                #expect(TradingSchedule.current(quote, at: at(day + "T" + time + "Z")).phase == .closed, "\(day) \(time)")
            }
        }
        // 2025 and 2028 keep the weekday fallback: no listed day there closes a session.
        for day in ["2025-12-31", "2025-12-24", "2028-01-03", "2028-12-25"] where !isWeekend(day) {
            #expect(TradingSchedule.regularClose(quote, onMarketDay: day) == at(day + "T08:00:00Z"), "\(day)")
        }
    }

    @Test func ordinaryDaysAroundHolidaysKeepTheLunchBreak() {
        let quote = hk()
        for day in ["2026-02-13", "2026-02-20", "2026-04-02", "2026-04-08", "2026-12-23", "2026-12-28", "2027-02-10", "2027-12-30"] {
            let open = at(day + "T01:30:00Z"), lunch = at(day + "T04:00:00Z"), resume = at(day + "T05:00:00Z")
            let close = at(day + "T08:00:00Z")
            #expect(TradingSchedule.current(quote, at: open - 1).phase == .closed, "\(day)")
            for (start, end, phase) in [(open, lunch, TradingPhase.regular), (lunch, resume, .lunch), (resume, close, .regular)] {
                for time in [start, end - 1] {
                    let schedule = TradingSchedule.current(quote, at: time)
                    #expect(schedule.phase == phase && schedule.interval == DateInterval(start: start, end: end), "\(day) \(time)")
                }
            }
            #expect(TradingSchedule.current(quote, at: resume).morning == DateInterval(start: open, end: lunch), "\(day)")
            #expect(TradingSchedule.current(quote, at: close).phase == .closed, "\(day)")
            #expect(TradingSchedule.regularClose(quote, onMarketDay: day) == close, "\(day)")
        }
    }

    @Test func halfDaysEndContinuousTradingAtNoonWithoutAnAfternoon() {
        let quote = hk()
        for day in Self.halfDays {
            let open = at(day + "T01:30:00Z"), noon = at(day + "T04:00:00Z")
            for time in [open, noon - 1] {
                let schedule = TradingSchedule.current(quote, at: time)
                #expect(schedule.phase == .regular && schedule.interval == DateInterval(start: open, end: noon), "\(day)")
                #expect(schedule.morning == nil, "\(day)")
            }
            // 12:00 is not a lunch break: no afternoon session follows, so the market is closed.
            for time in ["04:00:00", "04:30:00", "05:00:00", "07:59:59"] {
                let schedule = TradingSchedule.current(quote, at: at(day + "T" + time + "Z"))
                #expect(schedule.phase == .closed && schedule.interval == nil, "\(day) \(time)")
            }
            #expect(TradingSchedule.regularOpen(quote, onMarketDay: day) == open, "\(day)")
            #expect(TradingSchedule.regularClose(quote, onMarketDay: day) == noon, "\(day)")
            #expect(TradingSchedule.closeConfirmation(quote, onMarketDay: day) == at(day + "T04:11:00Z"), "\(day)")
            #expect(RefreshOptions(regular: true).source(quote, at: at(day + "T05:30:00Z")) == nil, "\(day)")
            #expect(RefreshOptions(regular: true).source(quote, at: at(day + "T02:00:00Z")) == .minute, "\(day)")
        }
    }

    @Test func nextOpenIsTheNextRealSessionAroundHolidaysAndHalfDays() {
        let quote = hk()
        for (after, next) in [
            // Half days: no same-day reopening, and the next session skips the holidays that follow.
            ("2026-02-16T01:30:00Z", "2026-02-20T01:30:00Z"), ("2026-02-16T04:00:00Z", "2026-02-20T01:30:00Z"),
            ("2026-12-24T03:00:00Z", "2026-12-28T01:30:00Z"), ("2026-12-31T04:00:00Z", "2027-01-04T01:30:00Z"),
            ("2027-02-05T04:00:00Z", "2027-02-10T01:30:00Z"), ("2027-12-24T04:00:00Z", "2027-12-28T01:30:00Z"),
            ("2027-12-31T04:00:00Z", "2028-01-03T01:30:00Z"),
            // Ordinary days before and after holidays keep the lunch reopening.
            ("2026-02-13T04:30:00Z", "2026-02-13T05:00:00Z"), ("2026-02-13T05:00:00Z", "2026-02-16T01:30:00Z"),
            ("2026-04-02T08:00:00Z", "2026-04-08T01:30:00Z"), ("2026-04-08T01:30:00Z", "2026-04-08T05:00:00Z"),
            ("2026-10-16T08:00:00Z", "2026-10-20T01:30:00Z"), ("2027-03-25T08:00:00Z", "2027-03-30T01:30:00Z"),
            ("2027-10-07T08:00:00Z", "2027-10-11T01:30:00Z"), ("2025-12-31T08:00:00Z", "2026-01-02T01:30:00Z"),
        ] {
            #expect(TradingSchedule.nextOpen(quote, after: at(after)) == at(next), "\(after)")
        }
    }

    @Test func refreshBoundariesFollowHalfDaysAndTheAuctionConfirmation() {
        let quote = hk()
        func due(_ receipt: String, at now: String, base: TimeInterval = 60) -> Date {
            TradingSchedule.deadline(quote, fetchedAt: at(receipt), visible: true, base: base, extended: true, at: at(now))
        }
        // Half day: 12:01 after the close, then 12:11 once the closing auction has certainly ended; no 13:00 resume.
        #expect(due("2026-12-24T03:59:30Z", at: "2026-12-24T04:00:30Z") == at("2026-12-24T04:01:00Z"))
        #expect(due("2026-12-24T04:01:00Z", at: "2026-12-24T04:01:00Z") == at("2026-12-24T04:11:00Z"))
        #expect(due("2026-12-24T04:30:00Z", at: "2026-12-24T04:30:00Z", base: 3 * 3600) == at("2026-12-24T07:30:00Z"))
        // Ordinary day: the lunch resume, 16:01 and 16:11.
        #expect(due("2026-12-23T04:30:00Z", at: "2026-12-23T04:30:00Z", base: 3 * 3600) == at("2026-12-23T05:00:00Z"))
        #expect(due("2026-12-23T08:00:30Z", at: "2026-12-23T08:00:30Z") == at("2026-12-23T08:01:00Z"))
        #expect(due("2026-12-23T08:01:00Z", at: "2026-12-23T08:01:00Z") == at("2026-12-23T08:11:00Z"))
        // Across Easter the next boundary is the 04-08 open; a holiday adds none.
        #expect(due("2026-04-02T08:11:00Z", at: "2026-04-02T08:11:00Z", base: 7 * 86400) == at("2026-04-08T01:30:00Z"))
        // Uncovered years keep the 60-second boundary only.
        for day in ["2025-12-10", "2028-01-04"] {
            #expect(due(day + "T08:01:00Z", at: day + "T08:01:00Z") == at(day + "T08:31:00Z"), "\(day)")
        }
    }

    @Test func minuteBarsAreAcceptedOnlyDuringContinuousTrading() throws {
        let quote = hk([bar("2026-12-22", 49), bar("2026-12-23", 50)], fetched: "2026-12-23T08:11:00Z")
        // Half day morning: accepted until 12:00.
        let morning = try TickSource.minute.decode(minutes([("2026-12-24 03:59:00", "51"), ("2026-12-24 03:58:00", "50.5")]),
                                                   response: ok(), history: quote, now: at("2026-12-24T03:59:30Z"))
        #expect(morning.base == 50 && morning.price == 51 && morning.phase == .regular && morning.lunchBreak == nil)
        #expect(morning.valid(for: quote, at: at("2026-12-24T03:59:59Z")))
        #expect(!morning.valid(for: quote, at: at("2026-12-24T04:00:00Z")))
        for (row, now) in [("2026-12-24 03:59:00", "2026-12-24T04:00:30Z"), ("2026-12-24 05:00:00", "2026-12-24T05:00:30Z"),
                           ("2026-12-25 02:00:00", "2026-12-25T02:00:30Z"), ("2026-12-23 04:30:00", "2026-12-23T04:30:30Z")] {
            #expect(throws: MarketFailure.invalidData, "\(now)") {
                try TickSource.minute.decode(minutes([(row, "51")]), response: ok(), history: quote, now: at(now))
            }
        }
        // An ordinary afternoon is accepted, with the morning and lunch kept apart.
        let prior = hk([bar("2026-12-22", 49)], fetched: "2026-12-22T08:11:00Z")
        let afternoon = try TickSource.minute.decode(minutes([("2026-12-23 05:01:00", "52"), ("2026-12-23 03:59:00", "51")]),
                                                     response: ok(), history: prior, now: at("2026-12-23T05:01:30Z"))
        #expect(afternoon.base == 49 && afternoon.minutes.count == 2 && afternoon.lunchBreak?.duration == 3600)
    }

    @Test func previousCloseWaitsForTheLatestClosingAuctionEnd() throws {
        // (now, prior session, confirmation, bars with closure placeholders after the prior session).
        for (now, prior, confirmed, extra) in [
            ("2026-12-15T02:00:00Z", "2026-12-14", "2026-12-14T08:11:00Z", [String]()),
            ("2026-12-28T02:00:00Z", "2026-12-24", "2026-12-24T04:11:00Z", ["2026-12-25"]),
            ("2027-01-04T02:00:00Z", "2026-12-31", "2026-12-31T04:11:00Z", ["2027-01-01"]),
            ("2026-02-20T02:00:00Z", "2026-02-16", "2026-02-16T04:11:00Z", ["2026-02-17", "2026-02-18", "2026-02-19"]),
            ("2026-10-02T02:00:00Z", "2026-09-30", "2026-09-30T08:11:00Z", ["2026-10-01"]),
            ("2027-03-30T02:00:00Z", "2027-03-25", "2027-03-25T08:11:00Z", ["2027-03-26", "2027-03-29"]),
            // 2026-01-02 uses the fixed 2025-12-31 half day: 12:11, not the weekday fallback 16:01.
            ("2026-01-02T02:00:00Z", "2025-12-31", "2025-12-31T04:11:00Z", ["2026-01-01"]),
        ] {
            let moment = at(now), confirm = at(confirmed)
            #expect(TradingSchedule.closeConfirmation(hk(), onMarketDay: prior) == confirm, "\(prior)")
            let bars = [bar("2020-01-02", 1), bar(prior, 50)] + extra.map { bar($0, 99) }
            let early = hk(bars, fetched: ISO8601DateFormatter().string(from: confirm - 1))
            let settled = hk(bars, fetched: confirmed)
            #expect(TickSource.referenceBar(early, at: moment, phase: .regular) == nil, "\(now)")
            let reference = try #require(TickSource.referenceBar(settled, at: moment, phase: .regular), "\(now)")
            #expect(reference.day == prior && reference.close == 50, "\(now)")
            let tick = minutes([(ISO8601DateFormatter().string(from: moment - 60).replacingOccurrences(of: "T", with: " ")
                .replacingOccurrences(of: "Z", with: ""), "51")])
            #expect(throws: MarketFailure.invalidData, "\(now)") {
                try TickSource.minute.decode(tick, response: ok(), history: early, now: moment)
            }
            #expect(try TickSource.minute.decode(tick, response: ok(), history: settled, now: moment).base == 50, "\(now)")
        }
        // Other 2025 days, 2028 and other markets keep the regular close + 60 s.
        #expect(TradingSchedule.closeConfirmation(hk(), onMarketDay: "2025-12-30") == at("2025-12-30T08:01:00Z"))
        #expect(TradingSchedule.closeConfirmation(hk(), onMarketDay: "2028-01-04") == at("2028-01-04T08:01:00Z"))
        let shanghai = QuoteHistory(symbol: "600000", currency: "CNY", timezone: "Asia/Shanghai", bars: [], fetchedAt: .distantPast)
        let tokyo = QuoteHistory(symbol: "7203", currency: "JPY", timezone: "Asia/Tokyo", bars: [], fetchedAt: .distantPast)
        #expect(TradingSchedule.closeConfirmation(shanghai, onMarketDay: "2026-12-31") == at("2026-12-31T07:01:00Z"))
        #expect(TradingSchedule.closeConfirmation(tokyo, onMarketDay: "2026-12-30") == at("2026-12-30T06:31:00Z"))
        #expect(TradingSchedule.closeConfirmation(shanghai, onMarketDay: "2025-12-31") == at("2025-12-31T07:01:00Z"))
        let lastYear = hk([bar("2025-12-09", 50)], fetched: "2025-12-09T08:01:00Z")
        #expect(TickSource.referenceBar(lastYear, at: at("2025-12-10T02:00:00Z"), phase: .regular)?.close == 50)
    }

    @Test func lunchReviewAndHalfDayReplayUseTheConfirmedPriorClose() throws {
        let quote = hk([bar("2026-12-22", 49), bar("2026-12-23", 50)], fetched: "2026-12-23T08:11:00Z")
        // Ordinary day: the morning is reviewable during lunch only.
        let ordinary = hk([bar("2026-12-21", 48), bar("2026-12-22", 49)], fetched: "2026-12-22T08:11:00Z")
        let morning = try TickSource.minute.decode(minutes([("2026-12-23 03:59:00", "51"), ("2026-12-23 03:58:00", "50")]),
                                                   response: ok(), history: ordinary, now: at("2026-12-23T03:59:30Z"))
        #expect(morning.canReviewMorning(for: ordinary, at: at("2026-12-23T04:30:00Z")))
        #expect(!morning.canReviewMorning(for: ordinary, at: at("2026-12-23T05:00:00Z")))
        // Half day: 12:00 is the close, so there is no lunch review; replay runs until the next open (12/28 09:30, after
        // Christmas) on the HKEX calendar (HongKongReplayTests).
        let half = try TickSource.minute.decode(minutes([("2026-12-24 03:59:00", "51"), ("2026-12-24 03:58:00", "50.5")]),
                                                response: ok(), history: quote, now: at("2026-12-24T03:59:30Z"))
        #expect(!half.canReviewMorning(for: quote, at: at("2026-12-24T04:30:00Z")))
        #expect(half.replayBaseDay(for: quote, at: at("2026-12-24T03:59:59Z")) == nil)
        for time in ["2026-12-24T04:00:00Z", "2026-12-24T05:30:00Z", "2026-12-24T16:00:00Z", "2026-12-28T01:29:59Z"] {
            #expect(half.replayBaseDay(for: quote, at: at(time)) == "2026-12-23", "\(time)")
            #expect(!half.valid(for: quote, at: at(time)), "\(time)")
        }
        for time in ["2026-12-28T01:30:00Z", "2026-12-28T04:30:00Z"] {
            #expect(half.replayBaseDay(for: quote, at: at(time)) == nil, "\(time)")
        }
        // A prior close fetched before 16:11 never backs a replay.
        let early = hk([bar("2026-12-22", 49), bar("2026-12-23", 50)], fetched: "2026-12-23T08:10:59Z")
        #expect(half.replayBaseDay(for: early, at: at("2026-12-24T05:30:00Z")) == nil)
    }

    @Test func hongKongOpensTheExactCalendarAndDailyTableButNotTheShanghaiLabels() {
        let quote = hk([bar("2026-02-13", 20), bar("2026-02-16", 21)], fetched: "2026-02-16T04:11:00Z", symbol: "0700")
        for year in [2026, 2027] {
            #expect(TradingSchedule.coversHongKongSessions(quote, year: year))
            #expect(TradingSchedule.coversSessionCalendar(quote, year: year))
        }
        #expect(!TradingSchedule.coversHongKongSessions(quote, year: 2025) && !TradingSchedule.coversHongKongSessions(quote, year: 2028))
        #expect(!TradingSchedule.coversSessionCalendar(quote, year: 2025) && !TradingSchedule.coversSessionCalendar(quote, year: 2028))
        #expect(!TradingSchedule.hasClosureCalendar(quote))
        #expect(TradingSchedule.previousTradingDay(quote, before: at("2026-02-20T02:00:00Z")) == .day("2026-02-16"))
        // The HKEX session table backs the shared daily rules (HongKongDailyTests); 2028 stays uncovered.
        #expect(SessionTable.of(quote)?.years == 2026...2027 && SessionDaily(quote, at: at("2026-02-20T02:00:00Z")) != nil)
        #expect(SessionDaily(quote, at: at("2028-01-04T02:00:00Z")) == nil)
        let tokyo = QuoteHistory(symbol: "7203", currency: "JPY", timezone: "Asia/Tokyo", bars: [], fetchedAt: .distantPast)
        #expect(!TradingSchedule.coversHongKongSessions(tokyo, year: 2026))
        // Tokyo and Shanghai keep their own lunch on the Hong Kong half days.
        #expect(TradingSchedule.current(tokyo, at: at("2026-12-24T03:00:00Z")).phase == .lunch)
        // The exact lookup never falls back: without the 2/16 bar the older 2/09 close is refused.
        let gap = hk([bar("2026-02-09", 19)], fetched: "2026-02-16T04:11:00Z")
        #expect(TickSource.referenceBar(gap, at: at("2026-02-20T02:00:00Z"), phase: .regular) == nil)
    }
}
