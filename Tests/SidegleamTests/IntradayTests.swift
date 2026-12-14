import Foundation
import Testing
@testable import Sidegleam

private func instant(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func stock(_ symbol: String = "AAPL", zone: String = "America/New_York",
                   receipt: String = "2026-12-11T21:01:00Z") -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: "USD", timezone: zone,
                 bars: [.init(day: "2026-12-10", close: 98), .init(day: "2026-12-11", close: 100)],
                 fetchedAt: instant(receipt))
}
private func minute(_ at: String, _ price: String = "103") -> Data {
    Data("""
    {"status":"ok","meta":{"symbol":"AAPL","currency":"USD"},"values":[{"datetime":"\(at)","close":"\(price)"}]}
    """.utf8)
}
private func response(_ code: Int = 200) -> HTTPURLResponse {
    HTTPURLResponse(url: URL(string: "https://example.invalid")!, statusCode: code, httpVersion: nil, headerFields: nil)!
}

struct IntradayTests {
    private func sequence(_ rows: [(String, String)]) -> Data {
        let content = rows.map { time, close in
            #"{"datetime":"2026-12-11 \#(time):00","close":"\#(close)"}"#
        }.joined(separator: ",")
        return Data(#"{"status":"ok","meta":{"symbol":"AAPL","currency":"USD"},"values":[\#(content)]}"#.utf8)
    }

    @Test func inspectionMovesOnlyBetweenObservedPointsAndStaysInsidePlot() {
        let start = instant("2026-12-11T03:58:00Z")
        let points = [0, 60, 3720].map { MinutePoint(time: start + Double($0), price: 100, run: $0 > 60 ? 1 : 0) }
        #expect(MinuteInspection.step([], from: nil, forward: true) == nil)
        #expect(MinuteInspection.step(points, from: nil, forward: false) == start + 3720)
        #expect(MinuteInspection.step(points, from: nil, forward: true) == start)
        #expect(MinuteInspection.step(points, from: start, forward: false) == start)
        #expect(MinuteInspection.step(points, from: start + 60, forward: true) == start + 3720)
        #expect(MinuteInspection.step(points, from: start + 1800, forward: false) == start + 60)
        #expect(MinuteInspection.step(points, from: start + 3720, forward: true) == start + 3720)
        let plot = CGRect(x: 28, y: 0, width: 500, height: 180)
        #expect(MinuteInspection.leading(at: 28, in: plot, width: 184) == 40)
        #expect(MinuteInspection.leading(at: 528, in: plot, width: 184) == 332)
        #expect(MinuteInspection.leading(at: 270, in: plot, width: 500) == 28)
    }

    @Test func minutesDoNotBridgeGapsOrEarlierSegments() throws {
        let now = instant("2026-12-11T21:05:00Z")
        let data = sequence([("21:05","104"), ("21:04","103"), ("21:03","nan"), ("21:01","101"), ("21:00","100"), ("20:59","97")])
        let live = try TickSource.extended.decode(data, response: response(), history: stock(), now: now)
        #expect(live.minutes.map(\.price) == [100, 101, 103, 104])
        #expect(live.minutes.map(\.run) == [0, 0, 1, 1])
        #expect(live.nearestMinute(to: now - 120) == nil)
        #expect(live.nearestMinute(to: now - 50)?.price == 103)
        #expect(live.price == live.minutes.last?.price)
        #expect(!live.valid(for: stock(), at: now + 1201))
        #expect(!live.valid(for: stock("MSFT"), at: now))
    }

    @Test func shorterResponseRetainsPrefixAndOwnsCorrectionsAndGaps() throws {
        let now = instant("2026-12-11T21:06:00Z")
        let old = try TickSource.extended.decode(sequence([("21:04","104"), ("21:03","103"), ("21:02","102"),
            ("21:01","101"), ("21:00","100")]), response: response(), history: stock(), now: now - 120)
        let latest = try TickSource.extended.decode(sequence([("21:06","107"), ("21:05","106"), ("21:03","105")]),
            response: response(), history: stock(), now: now)
        let joined = latest.retainingEarlierMinutes(from: old, history: stock(), at: now)
        #expect(joined.minutes.map(\.price) == [100, 101, 102, 105, 106, 107])
        #expect(joined.minutes.map(\.run) == [0, 0, 0, 0, 1, 1])
        #expect(joined.nearestMinute(to: now - 120) == nil)
        #expect(joined.price == 107 && joined.timestamp == now && joined.base == 100)
        let corrected = try TickSource.extended.decode(sequence([("21:06","108")]), response: response(), history: stock(), now: now)
        let revised = corrected.retainingEarlierMinutes(from: joined, history: stock(), at: now)
        #expect(revised.minutes.map(\.price) == [100, 101, 102, 105, 106, 108])
        #expect(!revised.valid(for: stock(), at: now + 1201))
    }

    @Test func retainedMorningIsSeparateAndReferenceChangesResetHistory() throws {
        let history = stock(zone: "Asia/Hong_Kong", receipt: "2026-12-10T10:00:00Z")
        let now = instant("2026-12-11T05:02:00Z")
        let latest = try TickSource.minute.decode(sequence([("05:02","105")]), response: response(), history: history, now: now)
        func joined(_ time: Date, symbol: String = "AAPL", currency: String = "USD", base: Double = 98) -> IntradayQuote {
            let old = IntradayQuote(symbol: symbol, currency: currency, price: 101, timestamp: time, phase: .regular,
                                    base: base, minutes: [MinutePoint(time: time, price: 101, run: 0)])
            return latest.retainingEarlierMinutes(from: old, history: history, at: now)
        }
        #expect(joined(now - 120).minutes.map(\.run) == [0, 1])
        let both = joined(instant("2026-12-11T03:59:00Z"))
        #expect(both.minutes.map(\.run) == [0, 1])
        #expect(both.lunchBreak?.duration == 3600)
        #expect(both.timestamp == now && both.price == 105)
        #expect(joined(instant("2026-12-11T04:15:00Z")).minutes.count == 1)
        #expect(joined(instant("2026-12-10T03:59:00Z")).minutes.count == 1)
        #expect(joined(now - 60, symbol: "OTHER").minutes.count == 1)
        #expect(joined(now - 60, currency: "HKD").minutes.count == 1)
        #expect(joined(now - 60, base: 99).minutes.count == 1)
    }

    @Test func earlyCloseReviewUsesExchangeDateAndPreviousClose() throws {
        let close = instant("2026-11-27T18:00:00Z")
        let history = QuoteHistory(symbol: "AAPL", currency: "USD", timezone: "America/New_York",
                                   bars: [.init(day: "2026-11-25", close: 100)], fetchedAt: close - 60)
        let tick = try TickSource.minute.decode(minute("2026-11-27 17:59:00"), response: response(), history: history, now: close - 1)
        let other = IntradayQuote(symbol: "MSFT", currency: tick.currency, price: tick.price, timestamp: tick.timestamp,
                                  phase: .regular, base: tick.base)
        #expect(tick.replayID != other.replayID)
        #expect(!tick.canReviewClose(for: history, at: close - 1))
        #expect(tick.canReviewClose(for: history, at: close))
        #expect(tick.canReviewClose(for: history, at: instant("2026-11-28T04:59:59Z")))
        #expect(tick.canReviewClose(for: history, at: instant("2026-11-28T05:00:00Z")))
        let open = instant("2026-11-30T14:30:00Z")
        #expect(tick.canReviewClose(for: history, at: open - 1))
        #expect(!tick.canReviewClose(for: history, at: open))
        #expect(!tick.canReviewClose(for: history, at: open + 86400))
        #expect(!tick.valid(for: history, at: open - 1))
        let updated = QuoteHistory(symbol: "AAPL", currency: "USD", timezone: history.timezone,
                                   bars: history.bars + [.init(day: "2026-11-27", close: 112)], fetchedAt: close + 120)
        #expect(tick.canReviewClose(for: updated, at: open - 1))
        #expect(tick.replayBaseDay(for: updated, at: open - 1) == "2026-11-25")
        let live = try #require(TickSource.referenceBar(updated, at: open - 1, phase: .preMarket))
        #expect(live.day == "2026-11-27" && live.close == 112)
        #expect(tick.replayBaseDay(for: updated, at: open) == nil)
        let mark = try #require(MarketMark(updated, tick: tick, now: open - 1))
        #expect(mark.phase == nil && mark.price == 112)
        let corrected = QuoteHistory(symbol: "AAPL", currency: "USD", timezone: history.timezone,
                                     bars: [.init(day: "2026-11-25", close: 99)], fetchedAt: close + 120)
        #expect(!tick.canReviewClose(for: corrected, at: open - 1))
    }

    @Test func replayUsesNextLocalOpenAcrossDSTAndLimitsWeekdayOnlyMarkets() {
        let ny = QuoteHistory(symbol: "TEST", currency: "USD", timezone: "America/New_York",
                              bars: [.init(day: "2026-10-29", close: 100)], fetchedAt: instant("2026-10-30T19:59:00Z"))
        // Hong Kong 2028 lies outside the HKEX calendar years, so it keeps the same-day weekday rule.
        let hk = QuoteHistory(symbol: "TEST", currency: "HKD", timezone: "Asia/Hong_Kong",
                              bars: [.init(day: "2028-10-26", close: 100)], fetchedAt: instant("2028-10-27T07:59:00Z"))
        func tick(_ q: QuoteHistory) -> IntradayQuote {
            IntradayQuote(symbol: q.symbol, currency: q.currency, price: 101, timestamp: q.fetchedAt, phase: .regular, base: 100,
                          minutes: [MinutePoint(time: q.fetchedAt, price: 101, run: 0)])
        }
        let open = instant("2026-11-02T14:30:00Z")
        #expect(tick(ny).canReviewClose(for: ny, at: open - 1))
        #expect(!tick(ny).canReviewClose(for: ny, at: open))
        let midnight = instant("2028-10-27T16:00:00Z")
        #expect(tick(hk).canReviewClose(for: hk, at: midnight - 1))
        #expect(!tick(hk).canReviewClose(for: hk, at: midnight))
    }

    @Test func morningReviewExpiresAtReopeningAndNeverBecomesLive() throws {
        for (zone, before, lunch, reopen) in [
            ("Asia/Hong_Kong", "03:59", "04:00", "05:00"),
            ("Asia/Shanghai", "03:29", "03:30", "05:00"),
            ("Asia/Tokyo", "02:29", "02:30", "03:30")
        ] {
            let history = stock(zone: zone, receipt: "2026-12-10T10:00:00Z")
            let start = instant("2026-12-11T" + lunch + ":00Z")
            let end = instant("2026-12-11T" + reopen + ":00Z")
            let tick = try TickSource.minute.decode(sequence([(before,"103"), ("01:34","101")]),
                                                    response: response(), history: history, now: start - 1)
            #expect(tick.valid(for: history, at: start - 1))
            #expect(!tick.canReviewMorning(for: history, at: start - 1))
            for time in [start, end - 1] {
                #expect(tick.canReviewMorning(for: history, at: time))
                #expect(!tick.valid(for: history, at: time))
            }
            #expect(!tick.canReviewMorning(for: history, at: end))
            #expect(!tick.valid(for: history, at: end))
            #expect(!tick.canReviewMorning(for: history, at: start + 3 * 86400))
            #expect(!tick.canReviewMorning(for: stock("OTHER", zone: zone, receipt: "2026-12-10T10:00:00Z"), at: start))
            var missing = tick
            missing.minutes = []
            #expect(!missing.canReviewMorning(for: history, at: start))
        }
    }

    @Test func asianLunchIsChartHistoryOnly() throws {
        for (zone, before, lunch, reopen, duration) in [
            ("Asia/Hong_Kong", "03:59", "04:00", "05:00", 3600),
            ("Asia/Shanghai", "03:29", "03:30", "05:00", 5400),
            ("Asia/Tokyo", "02:29", "02:30", "03:30", 3600)
        ] {
            let history = stock(zone: zone, receipt: "2026-12-10T10:00:00Z")
            let now = instant("2026-12-11T" + reopen + ":00Z")
            let rows = sequence([(reopen,"105"), (lunch,"999"), (before,"102"), ("01:32","100")])
            let tick = try TickSource.minute.decode(rows, response: response(), history: history, now: now)
            #expect(tick.minutes.map(\.price) == [100, 102, 105])
            #expect(tick.minutes.map(\.run) == [0, 1, 2])
            #expect(tick.dataGapCount == 1)
            #expect(tick.lunchBreak?.duration == Double(duration))
            #expect(tick.nearestMinute(to: now - 1) == nil)
            #expect(tick.nearestMinute(to: now)?.price == 105)
            #expect(throws: MarketFailure.invalidData) {
                try TickSource.minute.decode(sequence([(before,"102")]), response: response(), history: history, now: now)
            }
        }
    }

    @Test func rejectAmbiguousAndOversizedBatches() throws {
        let now = instant("2026-12-11T21:05:00Z")
        for rows in [[("21:04", "103"), ("21:05", "104")], [("21:04", "103"), ("21:04", "101")],
                     [("21:05", "0"), ("21:04", "100")], Array(repeating: ("21:04", "100"), count: 481)] {
            #expect(throws: MarketFailure.invalidData) {
                try TickSource.extended.decode(sequence(rows), response: response(), history: stock(), now: now)
            }
        }
    }

    @Test func attentionCountsWatchOnlyRowsOnceAndRespectsGroupScope() throws {
        let now = instant("2026-12-14T21:05:00Z")
        let rows = [Position(symbol: "WATCH", shares: 0), Position(symbol: "AAPL", shares: 2),
                    Position(symbol: "OUT", shares: 0)]
        let board = MarketBoard(rows, quotes: ["AAPL": stock()], ticks: [:], basis: .day, now: now)
        let group = [rows[0], rows[1], rows[0]]
        let issues = board.attention(in: group) { $0 == "AAPL" ? now - 180 : nil }
        #expect(issues.map(\.id) == ["WATCH", "AAPL"])
        #expect(issues[0].missing && !issues[0].stale)
        #expect(issues[1].stale && issues[1].overdue == now - 180)
        #expect(issues[1].label(chinese: true, now: now).contains("3 分钟前"))
        #expect(board.missing == 0)
        let friday = instant("2026-12-11T21:05:00Z")
        let current = MarketBoard(rows, quotes: ["AAPL": stock()], ticks: [:], basis: .year, now: friday)
        #expect(current.attention(in: [rows[1]]) { _ in nil }.isEmpty)
        let late = current.attention(in: [rows[1]]) { _ in friday - 121 }
        #expect(late.count == 1 && !late[0].stale && !late[0].missing)
    }

    @Test func retrievalAgeAndMarketCoverageAreIndependent() throws {
        let now = instant("2026-12-14T21:05:00Z")
        let old = stock(receipt: "2026-12-14T21:04:00Z")
        #expect(MarketData.dailyIssue(old, at: now) == .missing("2026-12-14"))
        let mark = try #require(MarketMark(old, tick: nil, now: now))
        #expect(mark.stale && mark.timing.contains("1m ago"))
        #expect(mark.timing.contains("2026-12-14 16:04 America/New_York"))
        #expect(mark.timing.contains("Missing expected bar 2026-12-14"))
        #expect(MarketAge.stamp(now, zone: "Asia/Shanghai") == "2026-12-15 05:05 Asia/Shanghai")
        #expect(MarketAge.label(now - 59, at: now, chinese: true) == "不足 1 分钟")
        #expect(MarketAge.label(now - 3600, at: now, chinese: false) == "1h ago")
        #expect(MarketAge.label(now - 86400, at: now, chinese: true) == "1 天前")
        #expect(MarketAge.label(now + 1, at: now, chinese: true) == "时间异常")
        #expect(MarketData.dailyIssue(old, at: now - 61) == .future)
        let friday = instant("2026-12-11T21:05:00Z")
        #expect(MarketData.dailyIssue(stock(receipt: "2026-12-11T21:00:59Z"), at: friday) == .unsettled)
        #expect(MarketData.dailyIssue(stock(), at: friday + 86400) == nil)
        let tick = IntradayQuote(symbol: "AAPL", currency: "USD", price: 103, timestamp: friday - 120, phase: .afterHours, base: 100)
        let live = try #require(MarketMark(stock(), tick: tick, now: friday))
        #expect(live.timing.contains("Intraday quote") && live.timing.contains("2m ago"))
    }

    @MainActor @Test func watchlistDetailsFollowBasisAndQuoteValidity() throws {
        let list = try Watchlist.syntheticBoardMinutes()
        let symbol = try #require(list.positions.first?.symbol)
        let q = try #require(list.quotes[symbol])
        let tick = try #require(list.ticks[symbol])
        let mark = try #require(MarketMark(q, tick: tick, now: tick.timestamp))
        guard case .line(let points) = mark.detail(.day) else { Issue.record("expected minute chart"); return }
        #expect(points.count == 54 && points.last?.run == 1)
        guard case .badge(nil, let percent) = mark.detail(.year) else { Issue.record("expected day badge"); return }
        #expect(percent == mark.percent(.day))
        let expired = try #require(MarketMark(q, tick: tick, now: tick.timestamp + 1201))
        #expect(expired.detail(.day) == nil)
        let post = try Watchlist.syntheticMinutes()
        let after = try #require(post.ticks["NVDA"])
        let quote = try #require(post.quotes["NVDA"])
        let extended = try #require(MarketMark(quote, tick: after, now: after.timestamp))
        for basis in [MarketBasis.day, .year] {
            guard case .badge(.afterHours, _) = extended.detail(basis) else { Issue.record("expected extended badge"); return }
        }
    }

    @MainActor @Test func simulatedAfterHoursHasOneGap() throws {
        let list = try Watchlist.syntheticMinutes()
        let quote = try #require(list.quotes["NVDA"])
        let tick = try #require(list.ticks["NVDA"])
        #expect(tick.valid(for: quote, at: quote.fetchedAt))
        let zone = try #require(TimeZone(identifier: quote.timezone))
        #expect(MinuteClock.label(tick.timestamp, zone: zone) == "16:30")
        #expect(tick.minutes.count == 27)
        #expect(tick.minutes.last?.run == 1)
        #expect(tick.nearestMinute(to: quote.fetchedAt - 18 * 60) == nil)
    }

    @Test func minuteAndOvernightCredentialsNeverCross() throws {
        let pair = OvernightKeys(id: "demo-id", secret: "demo-secret")
        let regular = try TickSource.minute.request("AAPL:NASDAQ", key: "fixture", credentials: pair)
        #expect(regular.url?.host == "api.twelvedata.com")
        #expect(regular.url?.query?.contains("prepost") == false)
        #expect(regular.url?.query?.contains("outputsize=480") == true)
        #expect(regular.value(forHTTPHeaderField: "APCA-API-SECRET-KEY") == nil)
        #expect(regular.value(forHTTPHeaderField: "Authorization") == "apikey fixture")
        let overnight = try TickSource.alpaca(.overnight).request("AAPL", key: "fixture", credentials: pair)
        #expect(overnight.url?.host == "data.alpaca.markets")
        #expect(overnight.url?.query == "symbols=AAPL&feed=overnight")
        #expect(overnight.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(overnight.value(forHTTPHeaderField: "APCA-API-SECRET-KEY") == pair.secret)
        #expect(throws: MarketFailure.unauthorized) { try TickSource.alpaca(.boats).request("AAPL", key: "", credentials: nil) }
        #expect(throws: MarketFailure.unauthorized) { try TickSource.minute.request("AAPL", key: "bad\nvalue", credentials: nil) }
    }

    @Test func rejectsEarlierSessionFutureAndNonpositiveValues() throws {
        let now = instant("2026-12-11T21:05:00Z")
        let valid = try TickSource.extended.decode(minute("2026-12-11 21:04:00"), response: response(), history: stock(), now: now)
        #expect(valid.base == 100)
        #expect(valid.changePercent == 3)
        #expect(valid.phase == .afterHours)
        #expect(!valid.valid(for: stock(), at: instant("2026-12-12T01:00:00Z")))
        for bad in [minute("2026-12-11 20:59:00"), minute("2026-12-11 21:06:00"), minute("2026-12-11 21:04:00", "0")] {
            #expect(throws: MarketFailure.invalidData) { try TickSource.extended.decode(bad, response: response(), history: stock(), now: now) }
        }
        #expect(throws: MarketFailure.invalidData) {
            try TickSource.extended.decode(minute("2026-12-11 21:04:00"), response: response(), history: stock(receipt: "2026-12-11T20:59:59Z"), now: now)
        }
    }

    @Test func premarketGraceAndPriorCloseAcrossWeekend() throws {
        let bar = minute("2026-12-14 09:00:00")
        let start = instant("2026-12-14T09:00:00Z")
        #expect(throws: MarketFailure.invalidData) { try TickSource.extended.decode(bar, response: response(), history: stock(), now: start + 29) }
        let quote = try TickSource.extended.decode(bar, response: response(), history: stock(), now: start + 30)
        #expect(quote.phase == .preMarket)
        #expect(quote.base == 100)
        #expect(!quote.valid(for: stock(), at: start + 1201))
    }

    @Test func firstMinuteIsValidAtOpenAndIndexNeverEntersOvernight() throws {
        let now = instant("2026-12-14T14:30:00Z")
        let q = try TickSource.minute.decode(minute("2026-12-14 14:30:00"), response: response(), history: stock(), now: now)
        #expect(q.phase == .regular)
        var index = stock("SPX")
        index.instrumentType = "Index"
        let night = instant("2026-12-14T02:30:00Z")
        #expect(RefreshOptions(night: .overnight).source(index, at: night) == nil)
        #expect(TradingSchedule.current(index, at: night).phase == .closed)
    }

    @Test func laborDayDelayedTradeKeepsFridayBaseIntoTuesday() throws {
        let history = QuoteHistory(symbol: "AAPL", currency: "USD", timezone: "America/New_York",
                                   bars: [.init(day: "2026-09-04", close: 100), .init(day: "2026-09-07", close: 999)],
                                   fetchedAt: instant("2026-09-07T21:01:00Z"))
        let data = Data(#"{"trades":{"AAPL":{"p":102,"t":"2026-09-08T03:55:00Z"}}}"#.utf8)
        let now = instant("2026-09-08T04:10:00Z") // Tuesday 00:10 EDT, print from Monday 23:55.
        let tick = try TickSource.alpaca(.overnight).decode(data, response: response(), history: history, now: now)
        #expect(tick.valid(for: history, at: now))
        #expect(tick.base == 100)
        #expect(tick.changePercent == 2)
        let dates = try #require(OvernightDates.resolve(tick, history: history, at: now))
        #expect(dates.traded == "2026-09-07 23:55")
        #expect(dates.session == "2026-09-08")
        #expect(dates.baseClose == "2026-09-04")
        #expect(OvernightDates.resolve(tick, history: history, at: now + 1200) == dates)
        #expect(OvernightDates.resolve(tick, history: history, at: now + 1201) == nil)
        #expect(TradingSchedule.current(history, at: instant("2026-09-07T03:55:00Z")).phase == .closed)
    }

    @Test func overnightUsesLastCompletedTradingDay() throws {
        let data = Data(#"{"trades":{"AAPL":{"p":95.5,"t":"2026-12-14T02:15:00.123456789Z"}}}"#.utf8)
        let now = instant("2026-12-14T02:30:00Z")
        let q = try TickSource.alpaca(.overnight).decode(data, response: response(), history: stock(), now: now)
        #expect(q.phase == .overnight)
        #expect(q.base == 100)
        #expect(q.changePercent == -4.5)
        #expect(q.valid(for: stock(), at: now + 600))
        #expect(!q.valid(for: stock(), at: now + 1201))
        #expect(RefreshOptions().source(stock(), at: now) == nil)
        #expect(RefreshOptions(night: .overnight).source(stock(), at: now) == .alpaca(.overnight))
        #expect(throws: MarketFailure.invalidData) { try TickSource.alpaca(.boats).decode(data, response: response(), history: stock("MSFT"), now: now) }
    }

    @Test func intradayEstimateChangesValuationButNeverHistoricalNAV() throws {
        let now = instant("2026-12-14T15:31:00Z")
        let quote = try TickSource.minute.decode(minute("2026-12-14 15:30:00"), response: response(), history: stock(), now: now)
        func segment(at time: Date) throws -> PortfolioAnalysis.Segment {
            try #require(PortfolioAnalysis(positions: [Position(symbol: "AAPL", shares: 2, cost: 99)], quotes: ["AAPL": stock()],
                                            period: .all, benchmarkSymbol: nil, ticks: ["AAPL": quote], now: time).segments.first)
        }
        let current = try segment(at: now)
        let expired = try segment(at: now + 1201)
        #expect(current.netValue == 206)
        #expect(current.gain == 8)
        #expect(expired.netValue == 200)
        guard case .available(let a) = current.history, case .available(let b) = expired.history else {
            Issue.record("expected daily simulation"); return
        }
        #expect(a.returnPercent == b.returnPercent)
    }

    @Test func manualSelectionExpiresAfterThirtyMinutesUnlessExtended() {
        var mode = MarketSelection()
        let markets = [stock(), stock("HK", zone: "Asia/Hong_Kong")]
        let now = instant("2026-12-14T15:30:00Z")
        mode.select(.city(.hongKong), markets: markets, now: now)
        mode.update(markets, now: now + 1799)
        #expect(mode.manual)
        mode.update(markets, now: now + 1800)
        #expect(!mode.manual)
        #expect(mode.current == .city(.newYork))
        let morning = instant("2026-12-15T02:30:00Z")
        mode.select(.city(.newYork), markets: markets, now: morning)
        mode.update(markets, now: morning + 1900)
        #expect(mode.manual)
        mode.select(.city(.hongKong), markets: markets, now: morning + 1900)
        #expect(!mode.manual)
    }

    @Test func prefersOpenMarketsThenVerifiedExtendedPrices() {
        let positions = [Position(symbol: "AAPL", shares: 2), Position(symbol: "HK", shares: 0)]
        let quotes = ["AAPL": stock(), "HK": stock("HK", zone: "Asia/Hong_Kong")]
        let now = instant("2026-12-14T02:30:00Z")
        let tick = IntradayQuote(symbol: "AAPL", currency: "USD", price: 103, timestamp: now, phase: .overnight, base: 100)
        #expect(MarketSelection.rotation(positions, quotes: quotes, ticks: ["AAPL": tick], now: now) == ["HK"])
        #expect(MarketSelection.rotation([positions[0]], quotes: quotes, ticks: ["AAPL": tick], now: now) == ["AAPL"])
        #expect(MarketSelection.rotation([positions[0]], quotes: quotes, ticks: [:], now: now).isEmpty)
    }
}
