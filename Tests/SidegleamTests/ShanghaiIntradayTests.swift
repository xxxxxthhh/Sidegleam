import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only. Asia/Shanghai is UTC+8 all year: 09:30 = 01:30Z, 10:00 = 02:00Z, 15:00 = 07:00Z.
// 2026 SSE equity closures: 1/1-3, 2/15-23, 4/4-6, 5/1-5, 6/19-21, 9/25-27, 10/1-7; weekends stay closed.
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private func shanghai(_ bars: [DailyPrice] = [], fetched: String = "2026-01-01T00:00:00Z") -> QuoteHistory {
    QuoteHistory(symbol: "600000", currency: "CNY", timezone: "Asia/Shanghai", bars: bars, fetchedAt: at(fetched))
}
private func market(_ zone: String, currency: String, _ bars: [DailyPrice], fetched: Date) -> QuoteHistory {
    QuoteHistory(symbol: "SYNTH", currency: currency, timezone: zone, bars: bars, fetchedAt: fetched)
}
private func minuteBar(_ symbol: String, _ currency: String, _ datetime: String, _ close: String = "13.5") -> Data {
    Data(#"{"status":"ok","meta":{"symbol":"\#(symbol)","currency":"\#(currency)"},"values":[{"datetime":"\#(datetime)","close":"\#(close)"}]}"#.utf8)
}
private func ok() -> HTTPURLResponse {
    HTTPURLResponse(url: URL(string: "https://example.invalid")!, statusCode: 200, httpVersion: nil, headerFields: nil)!
}
/// Every calendar day in an inclusive yyyy-MM-dd range.
private func days(_ from: String, _ through: String) -> [String] {
    guard let start = DayStamp.ordinal(from), let end = DayStamp.ordinal(through) else { return [] }
    return (start...end).map { DayStamp.string(ordinal: $0) }
}
private func isWeekend(_ day: String) -> Bool {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return [1, 7].contains(calendar.component(.weekday, from: at(day + "T00:00:00Z")))
}

struct ShanghaiIntradayTests {
    private static let closures = [("2026-01-01", "2026-01-03"), ("2026-02-15", "2026-02-23"), ("2026-04-04", "2026-04-06"),
                                   ("2026-05-01", "2026-05-05"), ("2026-06-19", "2026-06-21"), ("2026-09-25", "2026-09-27"),
                                   ("2026-10-01", "2026-10-07")]

    @Test func everyListedClosureHasNoRegularSession() throws {
        let history = shanghai()
        let holidays = Self.closures.flatMap { days($0.0, $0.1) }
        #expect(holidays.count == 3 + 9 + 3 + 5 + 3 + 3 + 7)
        for day in holidays {
            for time in ["01:30:00", "02:00:00", "06:59:59"] {
                let schedule = TradingSchedule.current(history, at: at(day + "T" + time + "Z"))
                #expect(schedule.phase == .closed, "\(day) \(time)")
                #expect(schedule.interval == nil, "\(day) \(time)")
            }
            #expect(TradingSchedule.regularClose(history, on: at(day + "T04:00:00Z")) == nil, "\(day)")
            #expect(RefreshOptions(regular: true).source(history, at: at(day + "T02:00:00Z")) == nil, "\(day)")
        }
        // Weekend make-up workdays in the civil calendar remain exchange closures.
        for day in ["2026-01-04", "2026-02-14", "2026-02-28", "2026-05-09", "2026-09-20", "2026-10-10"] {
            #expect(isWeekend(day))
            #expect(TradingSchedule.current(history, at: at(day + "T02:00:00Z")).phase == .closed, "\(day)")
            #expect(TradingSchedule.regularClose(history, on: at(day + "T04:00:00Z")) == nil, "\(day)")
        }
    }

    @Test func tradingDaysBesideClosuresKeepOrdinaryHours() throws {
        let history = shanghai()
        for day in ["2026-01-05", "2026-02-13", "2026-02-24", "2026-04-03", "2026-04-07", "2026-04-30", "2026-05-06",
                    "2026-06-18", "2026-06-22", "2026-09-24", "2026-09-28", "2026-09-30", "2026-10-08", "2026-10-09"] {
            #expect(!isWeekend(day), "\(day)")
            let morning = TradingSchedule.current(history, at: at(day + "T02:00:00Z"))
            #expect(morning.phase == .regular, "\(day)")
            #expect(morning.interval == DateInterval(start: at(day + "T01:30:00Z"), end: at(day + "T03:30:00Z")), "\(day)")
            #expect(TradingSchedule.current(history, at: at(day + "T04:00:00Z")).phase == .lunch, "\(day)")
            #expect(TradingSchedule.current(history, at: at(day + "T06:59:59Z")).phase == .regular, "\(day)")
            #expect(TradingSchedule.current(history, at: at(day + "T07:00:00Z")).phase == .closed, "\(day)")
            #expect(TradingSchedule.regularClose(history, on: at(day + "T04:00:00Z")) == at(day + "T07:00:00Z"), "\(day)")
            #expect(RefreshOptions(regular: true).source(history, at: at(day + "T02:00:00Z")) == .minute, "\(day)")
        }
    }

    @Test func nextOpenSkipsWholeClosures() {
        let history = shanghai()
        for (after, open) in [("2025-12-31T16:00:00Z", "2026-01-05T01:30:00Z"), ("2026-02-13T07:00:00Z", "2026-02-24T01:30:00Z"),
                              ("2026-04-03T07:00:00Z", "2026-04-07T01:30:00Z"), ("2026-04-30T07:00:00Z", "2026-05-06T01:30:00Z"),
                              ("2026-06-18T07:00:00Z", "2026-06-22T01:30:00Z"), ("2026-09-24T07:00:00Z", "2026-09-28T01:30:00Z"),
                              ("2026-09-30T07:00:00Z", "2026-10-08T01:30:00Z")] {
            #expect(TradingSchedule.nextOpen(history, after: at(after)) == at(open), "\(after)")
        }
    }

    @Test func nationalDayReopeningUsesSeptemberThirtiethClose() throws {
        let now = at("2026-10-08T02:00:00Z")
        let history = shanghai([bar("2026-09-28", 10), bar("2026-09-29", 11), bar("2026-09-30", 12)],
                               fetched: "2026-10-07T12:00:00Z")
        let reference = try #require(TickSource.referenceBar(history, at: now, phase: .regular))
        #expect(reference.day == "2026-09-30" && reference.close == 12)
        let tick = try TickSource.minute.decode(minuteBar("600000", "CNY", "2026-10-08 01:59:00"), response: ok(),
                                                history: history, now: now)
        #expect(tick.base == 12 && tick.price == 13.5 && tick.phase == .regular)
        #expect(tick.timestamp == at("2026-10-08T01:59:00Z"))
        #expect(tick.valid(for: history, at: now))
        // The afternoon session of the same reopening day keeps the same reference close.
        let afternoon = at("2026-10-08T05:30:00Z")
        #expect(TickSource.referenceBar(history, at: afternoon, phase: .regular)?.day == "2026-09-30")
    }

    @Test func springFestivalReopeningUsesFebruaryThirteenthClose() throws {
        let now = at("2026-02-24T02:00:00Z")
        let history = shanghai([bar("2026-02-12", 20), bar("2026-02-13", 21)], fetched: "2026-02-23T12:00:00Z")
        let reference = try #require(TickSource.referenceBar(history, at: now, phase: .regular))
        #expect(reference.day == "2026-02-13" && reference.close == 21)
        let tick = try TickSource.minute.decode(minuteBar("600000", "CNY", "2026-02-24 01:59:00", "22"), response: ok(),
                                                history: history, now: now)
        #expect(tick.base == 21 && tick.price == 22)
        #expect(tick.valid(for: history, at: now))
    }

    @Test func holidayPlaceholdersAreSkipped() throws {
        let national = shanghai([bar("2026-09-29", 11), bar("2026-09-30", 12), bar("2026-10-02", 99), bar("2026-10-05", 98)],
                                fetched: "2026-10-07T12:00:00Z")
        let now = at("2026-10-08T02:00:00Z")
        let reference = try #require(TickSource.referenceBar(national, at: now, phase: .regular))
        #expect(reference.day == "2026-09-30" && reference.close == 12)
        let tick = try TickSource.minute.decode(minuteBar("600000", "CNY", "2026-10-08 01:59:00"), response: ok(),
                                                history: national, now: now)
        #expect(tick.base == 12)
        let spring = shanghai([bar("2026-02-13", 21), bar("2026-02-16", 97), bar("2026-02-21", 96)], fetched: "2026-02-23T12:00:00Z")
        let festival = try #require(TickSource.referenceBar(spring, at: at("2026-02-24T02:00:00Z"), phase: .regular))
        #expect(festival.day == "2026-02-13" && festival.close == 21)
    }

    @Test func newYearReopeningFallsBackAcrossTheYearToDecemberThirtyFirst() throws {
        // 2026-01-05 (Mon) follows the 1/1-3 closure and the 1/4 weekend; the prior session is 2025-12-31 (Wed).
        let now = at("2026-01-05T02:00:00Z")
        let placeholders = [bar("2026-01-01", 99), bar("2026-01-02", 98), bar("2026-01-03", 97), bar("2026-01-04", 96)]
        let history = shanghai([bar("2025-12-30", 29), bar("2025-12-31", 30)] + placeholders, fetched: "2026-01-04T12:00:00Z")
        let reference = try #require(TickSource.referenceBar(history, at: now, phase: .regular))
        #expect(reference.day == "2025-12-31" && reference.close == 30)
        let data = minuteBar("600000", "CNY", "2026-01-05 01:59:00", "31.5")
        let tick = try TickSource.minute.decode(data, response: ok(), history: history, now: now)
        #expect(tick.base == 30 && tick.price == 31.5)
        #expect(tick.valid(for: history, at: now))
        // Only closure and weekend placeholders: no real prior session, so no reference and no tick.
        let onlyPlaceholders = shanghai(placeholders, fetched: "2026-01-04T12:00:00Z")
        #expect(TickSource.referenceBar(onlyPlaceholders, at: now, phase: .regular) == nil)
        #expect(throws: MarketFailure.invalidData) {
            try TickSource.minute.decode(data, response: ok(), history: onlyPlaceholders, now: now)
        }
        #expect(!tick.valid(for: onlyPlaceholders, at: now))
    }

    @Test func missingTradingDayInsideTheGapIsRejected() {
        // 2026-09-30 traded, so a reference from 09-29 would silently skip a session.
        let skipped = shanghai([bar("2026-09-28", 10), bar("2026-09-29", 11)], fetched: "2026-10-07T12:00:00Z")
        let reopen = at("2026-10-08T02:00:00Z")
        #expect(TickSource.referenceBar(skipped, at: reopen, phase: .regular) == nil)
        #expect(throws: MarketFailure.invalidData) {
            try TickSource.minute.decode(minuteBar("600000", "CNY", "2026-10-08 01:59:00"), response: ok(), history: skipped, now: reopen)
        }
        // A placeholder on a closure cannot stand in for the missing session either.
        let disguised = shanghai([bar("2026-09-29", 11), bar("2026-10-06", 12)], fetched: "2026-10-07T12:00:00Z")
        #expect(TickSource.referenceBar(disguised, at: reopen, phase: .regular) == nil)
        // The day after the reopening must reference 10-08, not the pre-holiday close.
        let stale = shanghai([bar("2026-09-30", 12)], fetched: "2026-10-08T12:00:00Z")
        let friday = at("2026-10-09T02:00:00Z")
        #expect(TickSource.referenceBar(stale, at: friday, phase: .regular) == nil)
        let current = shanghai([bar("2026-09-30", 12), bar("2026-10-08", 13)], fetched: "2026-10-08T12:00:00Z")
        #expect(TickSource.referenceBar(current, at: friday, phase: .regular)?.close == 13)
        // Spring Festival: 02-13 traded.
        let beforeFestival = shanghai([bar("2026-02-11", 19), bar("2026-02-12", 20)], fetched: "2026-02-23T12:00:00Z")
        #expect(TickSource.referenceBar(beforeFestival, at: at("2026-02-24T02:00:00Z"), phase: .regular) == nil)
        // An ordinary ten-day gap with no closure inside it is not a holiday gap.
        let ordinary = shanghai([bar("2026-12-04", 30)], fetched: "2026-12-12T00:00:00Z")
        #expect(TickSource.referenceBar(ordinary, at: at("2026-12-14T02:00:00Z"), phase: .regular) == nil)
    }

    @Test func closureHasNoDecodableRegularTick() {
        let history = shanghai([bar("2026-09-30", 12)], fetched: "2026-09-30T12:00:00Z")
        for day in ["2026-10-01", "2026-10-05", "2026-10-07"] {
            let now = at(day + "T02:00:00Z")
            #expect(throws: MarketFailure.invalidData) {
                try TickSource.minute.decode(minuteBar("600000", "CNY", day + " 01:59:00"), response: ok(), history: history, now: now)
            }
        }
        let spring = shanghai([bar("2026-02-13", 21)], fetched: "2026-02-14T00:00:00Z")
        #expect(throws: MarketFailure.invalidData) {
            try TickSource.minute.decode(minuteBar("600000", "CNY", "2026-02-18 01:59:00"), response: ok(), history: spring,
                                         now: at("2026-02-18T02:00:00Z"))
        }
    }

    @Test func hongKongPreviousCloseWaitsForTheLatestClosingAuctionEnd() throws {
        // Tuesday 2026-12-15 10:00 HKT; Monday's continuous trading ended at 16:00 HKT = 08:00Z. In the HKEX years the
        // closing auction may end as late as 16:10, so the close is confirmed from 16:11 (HongKongScheduleTests).
        let now = at("2026-12-15T02:00:00Z")
        let close = at("2026-12-14T08:00:00Z")
        let bars = [bar("2026-12-11", 49), bar("2026-12-14", 50)]
        let early = market("Asia/Hong_Kong", currency: "HKD", bars, fetched: close + 659)
        let settled = market("Asia/Hong_Kong", currency: "HKD", bars, fetched: close + 660)
        #expect(TickSource.referenceBar(early, at: now, phase: .regular) == nil)
        let reference = try #require(TickSource.referenceBar(settled, at: now, phase: .regular))
        #expect(reference.day == "2026-12-14" && reference.close == 50)
        let data = minuteBar("SYNTH", "HKD", "2026-12-15 01:59:00", "51")
        #expect(throws: MarketFailure.invalidData) {
            try TickSource.minute.decode(data, response: ok(), history: early, now: now)
        }
        let tick = try TickSource.minute.decode(data, response: ok(), history: settled, now: now)
        #expect(tick.base == 50 && tick.price == 51)
        #expect(tick.valid(for: settled, at: now))
        #expect(!tick.valid(for: early, at: now))
    }

    @Test func otherAsianMarketsKeepTheirShortReferenceWindow() throws {
        // Monday 2026-12-14, 10:00 local in each market; fetched after every Friday close.
        let fetched = at("2026-12-12T00:00:00Z")
        for (zone, currency, now) in [("Asia/Hong_Kong", "HKD", "2026-12-14T02:00:00Z"), ("Asia/Tokyo", "JPY", "2026-12-14T01:00:00Z"),
                                      ("Asia/Seoul", "KRW", "2026-12-14T01:00:00Z"), ("Asia/Taipei", "TWD", "2026-12-14T02:00:00Z")] {
            let moment = at(now)
            #expect(TradingSchedule.current(market(zone, currency: currency, [], fetched: fetched), at: moment).phase == .regular, "\(zone)")
            let friday = market(zone, currency: currency, [bar("2026-12-10", 40), bar("2026-12-11", 41)], fetched: fetched)
            #expect(TickSource.referenceBar(friday, at: moment, phase: .regular)?.close == 41, "\(zone)")
            // Ten- and eleven-day gaps (as long as the Shanghai Spring Festival gap) are not accepted elsewhere.
            for day in ["2026-12-04", "2026-12-03"] {
                let old = market(zone, currency: currency, [bar(day, 40)], fetched: fetched)
                #expect(TickSource.referenceBar(old, at: moment, phase: .regular) == nil, "\(zone) \(day)")
            }
        }
        // An eleven-day gap is rejected in Hong Kong even across a date that Shanghai treats as a closure.
        let hk = market("Asia/Hong_Kong", currency: "HKD", [bar("2026-02-13", 21)], fetched: at("2026-02-23T12:00:00Z"))
        #expect(TickSource.referenceBar(hk, at: at("2026-02-24T02:00:00Z"), phase: .regular) == nil)
    }
}

/// Intraday move alerts gate on `TradingSchedule.current` (PriceAlertsStore.checkIntraday). A provider placeholder
/// quote on a Shanghai closure must never fire, and the reopening session must be checked again.
struct ShanghaiIntradayAlertTests {
    private static let symbol = "600000"

    @MainActor private func store() -> PriceAlertStore {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let store = PriceAlertStore(persistence: .memory, notifier: .none, calendar: utc)
        store.setIntraday(enabled: true, threshold: 5)
        return store
    }

    @MainActor private func check(_ store: PriceAlertStore, history: QuoteHistory, tick: IntradayQuote, now: Date) {
        store.checkIntraday(positions: [Position(symbol: Self.symbol, shares: 100)], quotes: [Self.symbol: history],
                            ticks: [Self.symbol: tick], receipts: [Self.symbol: now], now: now)
    }

    /// A provider placeholder: a fresh, regular-looking trade with a large move during a closure.
    private func placeholder(at now: Date, base: Double) -> IntradayQuote {
        IntradayQuote(symbol: Self.symbol, currency: "CNY", price: base * 1.2, timestamp: now - 60, phase: .regular, base: base,
                      minutes: [MinutePoint(time: now - 60, price: base * 1.2, run: 0)])
    }

    @MainActor @Test func closurePlaceholderQuotesAreOutsideSessionAndNeverFire() throws {
        let store = store()
        #expect(store.state.trackIntraday)
        for (day, bars, fetched) in [
            ("2026-10-05", [bar("2026-09-29", 11), bar("2026-09-30", 12), bar("2026-10-02", 12), bar("2026-10-05", 12)], "2026-10-05T01:00:00Z"),
            ("2026-10-07", [bar("2026-09-30", 12), bar("2026-10-06", 12), bar("2026-10-07", 12)], "2026-10-07T01:00:00Z"),
            ("2026-02-18", [bar("2026-02-13", 21), bar("2026-02-16", 21), bar("2026-02-18", 21)], "2026-02-18T01:00:00Z"),
            ("2026-01-02", [bar("2025-12-31", 30), bar("2026-01-02", 30)], "2026-01-02T01:00:00Z"),
        ] {
            let history = shanghai(bars, fetched: fetched)
            for time in ["T01:31:00Z", "T02:00:00Z", "T06:30:00Z"] {
                let now = at(day + time)
                #expect(TradingSchedule.current(history, at: now).phase == .closed, "\(day)\(time)")
                check(store, history: history, tick: placeholder(at: now, base: bars.last!.close), now: now)
                let coverage = try #require(store.intradayCoverage, "\(day)\(time)")
                #expect(coverage.skipped[Self.symbol] == .outsideSession, "\(day)\(time)")
                #expect(coverage.total == 1 && coverage.moves == 0, "\(day)\(time)")
            }
        }
        #expect(store.log.isEmpty)
        #expect(store.state.fired.isEmpty)
    }

    @MainActor @Test func reopeningSessionIsCheckedAgainAndFiresOnTheRealPreviousClose() throws {
        let store = store()
        let bars = [bar("2026-09-29", 11), bar("2026-09-30", 12), bar("2026-10-02", 12), bar("2026-10-05", 12)]
        let holiday = at("2026-10-05T02:00:00Z")
        let closed = shanghai(bars, fetched: "2026-10-05T01:00:00Z")
        let stray = placeholder(at: holiday, base: 12)
        check(store, history: closed, tick: stray, now: holiday)
        #expect(store.intradayCoverage?.skipped[Self.symbol] == .outsideSession)
        #expect(store.log.isEmpty)

        let reopen = at("2026-10-08T02:00:00Z")
        let history = shanghai(bars, fetched: "2026-10-07T12:00:00Z")
        // The leftover holiday quote is now judged as a stale trade, not as outside the session.
        check(store, history: history, tick: stray, now: reopen)
        let stale = try #require(store.intradayCoverage)
        #expect(stale.skipped[Self.symbol] != nil && stale.skipped[Self.symbol] != .outsideSession)
        #expect(store.log.isEmpty)

        let tick = try TickSource.minute.decode(minuteBar(Self.symbol, "CNY", "2026-10-08 01:59:00", "13.5"), response: ok(),
                                                history: history, now: reopen)
        check(store, history: history, tick: tick, now: reopen)
        let coverage = try #require(store.intradayCoverage)
        #expect(coverage.skipped[Self.symbol] == nil)
        #expect(coverage.moves == 1)
        let event = try #require(store.log.first)
        #expect(store.log.count == 1)
        #expect(event.symbol == Self.symbol && event.kind == .dailyGain && event.day == "2026-10-08")
        #expect(event.previousClose == 12 && event.close == 13.5 && event.currency == "CNY")

        // The midday break on the reopening day is outside the regular session again.
        let lunch = at("2026-10-08T04:00:00Z")
        check(store, history: history, tick: tick, now: lunch)
        #expect(store.intradayCoverage?.skipped[Self.symbol] == .outsideSession)
        #expect(store.log.count == 1)
    }
}
