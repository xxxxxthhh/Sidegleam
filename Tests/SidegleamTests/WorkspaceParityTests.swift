import Foundation
import Testing
@testable import Sidegleam

struct BoardLayoutTests {
    @Test func prefersReadingOnBuiltInDisplays() {
        #expect(BoardLayout.reading(width: 2200, builtIn: true))
        #expect(BoardLayout.reading(width: 1699, builtIn: false))
        #expect(!BoardLayout.reading(width: 1700, builtIn: false))
        for width: CGFloat in [1044, 1224, 1456, 1672] {
            let tasks = BoardLayout.taskWidth(width, gap: 20)
            #expect((420...560).contains(tasks))
            #expect(width - tasks - 20 >= 600)
        }
    }

    @Test func dailyGainCoverageDistinguishesMissingCostFromBreakEven() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let quotes = ["AAA", "BBB"].map {
            QuoteHistory(symbol: $0, currency: "USD", timezone: "America/New_York",
                         bars: [DailyPrice(day: "2023-11-13", close: 10)], fetchedAt: now)
        }
        for cost in [nil, 10.0] {
            let positions = [Position(symbol: "AAA", shares: 1, cost: 10), Position(symbol: "BBB", shares: 1, cost: cost),
                             Position(symbol: "OTHER", shares: 1)]
            let prices = Dictionary(uniqueKeysWithValues: quotes.map { ($0.symbol, $0) })
            let summary = PortfolioAnalysis.snapshot(positions: positions, quotes: prices, now: now)
            let usd = try #require(summary.segments.first)
            #expect(usd.netValue == 20 && usd.gain == 0 && summary.unassigned.count == 1)
            let net = Overview.coverageLabel("Net value", included: usd.pricedCount, total: usd.holdings.count, chinese: false)
            #expect(net == "Net value")
            let gain = Overview.coverageLabel("浮动盈亏", included: usd.gainCount, total: usd.holdings.count, chinese: true)
            #expect(gain == (cost == nil ? "浮动盈亏 · 计入 1/2 笔" : "浮动盈亏"))
        }
    }

    @Test func valuationCoverageCountsUnassignedAndUnpricedLots() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let watched = Position(symbol: "WATCH", shares: 0, cost: nil)
        let held = Position(symbol: "HELD", shares: -2, cost: nil)
        let missing = Position(symbol: "OTHER", shares: 1, cost: nil)
        let empty = PortfolioAnalysis.snapshot(positions: [watched], quotes: [:], now: now)
        #expect(empty.valuationCoverage.total == 0)
        let quotes = ["HELD": QuoteHistory(symbol: "HELD", currency: "USD", timezone: "America/New_York",
                                           bars: [], fetchedAt: now)]
        let none = PortfolioAnalysis.snapshot(positions: [held, missing], quotes: quotes, now: now)
        #expect(none.valuationCoverage.priced == 0 && none.valuationCoverage.total == 2)
        let bar = DailyPrice(day: "2023-11-13", close: 10)
        let priced = QuoteHistory(symbol: "HELD", currency: "USD", timezone: "America/New_York", bars: [bar], fetchedAt: now)
        let some = PortfolioAnalysis.snapshot(positions: [held, missing, watched], quotes: ["HELD": priced], now: now)
        #expect(some.valuationCoverage.priced == 1 && some.valuationCoverage.total == 2)
    }

    @Test func fullWatchlistSnapshotMatchesDailyValuation() throws {
        let positions = (0..<100).map { Position(symbol: "F" + String($0), shares: Double($0 + 1), cost: 80) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let bars = (0..<500).map { offset in
            DailyPrice(day: DayStamp.string(from: Date(timeIntervalSince1970: Double(1700000000 + offset * 86400)), calendar: calendar), close: 100 + Double(offset))
        }
        let quotes = Dictionary(uniqueKeysWithValues: positions.map { p in
            (p.symbol, QuoteHistory(symbol: p.symbol, currency: "USD", timezone: "America/New_York", bars: bars, fetchedAt: .now))
        })
        let clock = ContinuousClock()
        let start = clock.now
        let full = try #require(PortfolioAnalysis(positions: positions, quotes: quotes).segments.first)
        let then = clock.now
        let compact = try #require(PortfolioAnalysis.snapshot(positions: positions, quotes: quotes).segments.first)
        print("Portfolio fixture 100 x 500, full \(start.duration(to: then)), snapshot \(then.duration(to: clock.now))")
        #expect(full.netValue == compact.netValue)
        #expect(full.gain == compact.gain)
        #expect(compact.pricedCount == 100)
    }

    @Test func preservesLegacyTileAndDrawerBounds() {
        #expect((1...10).map(BoardLayout.columns) == [4,4,4,4,3,3,4,4,3,4])
        #expect(BoardLayout.drawer(20) == 0)
        #expect(BoardLayout.drawer(400) == 368)
        #expect(BoardLayout.drawer(1100) == 420)
        #expect(BoardLayout.drawer(1920) == 620)
    }

    @MainActor @Test func dailyAgeIsIndependentOfCloseConfirmationAndTickExpiry() throws {
        let morning = try Date("2026-12-14T14:35:00Z", strategy: .iso8601)
        let now = morning + 355 * 60
        let history = QuoteHistory(symbol: "EXMPL", currency: "USD", timezone: "America/New_York",
                                   bars: [DailyPrice(day: "2026-12-11", close: 99), DailyPrice(day: "2026-12-14", close: 100)],
                                   fetchedAt: morning)
        let daily = Overview.quoteTiming(history, day: "2026-12-14", tick: nil, at: now, chinese: false)
        #expect(daily.basis == "Daily 2026-12-14" && daily.age == "Fetched 5h ago")
        #expect(Overview.quoteStatus([history], at: now).stale == 0)
        #expect(Overview.quoteStatus([history], at: now + 32 * 60).stale == 1)
        let tick = IntradayQuote(symbol: "EXMPL", currency: "USD", price: 102, timestamp: now - 60, phase: .regular, base: 99)
        #expect(tick.valid(for: history, at: now))
        #expect(!tick.valid(for: history, at: now + 21 * 60))
        let live = Overview.quoteTiming(history, day: nil, tick: tick, at: now, chinese: true)
        #expect(live.basis == "交易中 · 15:29" && live.age == "分时 1 分钟前")
    }

    @Test func quoteSummaryShowsWarningsOnlyWhenPresent() {
        #expect(Overview.quoteSummary((0, 0, 0), chinese: false) == "0 priced")
        #expect(Overview.quoteSummary((0, 0, 0), chinese: true) == "已报价 0")
        #expect(Overview.quoteSummary((3, 1, 0), chinese: false) == "3 priced · 1 may be stale")
        #expect(Overview.quoteSummary((3, 0, 2), chinese: true) == "已报价 3 · 日历有限 2")
        #expect(Overview.quoteSummary((3, 1, 2), chinese: false) == "3 priced · 1 may be stale · 2 lack holiday calendars")
        #expect(Overview.quoteSummary((3, 1, 2), chinese: true) == "已报价 3 · 日线可能过期 1 · 日历有限 2")
    }
}

private actor MarketRecorder {
    private var nextDay = false
    func advanceDay() { nextDay = true }
    private var rangeRows: String?
    func restoreRange(_ rows: String) { rangeRows = rows }
    var symbols: [String] = []
    var minutes = 0
    var nights = 0
    var serveNight = false
    func enableNight() { serveNight = true }
    var failNextMinute = false
    var limitNextMinute = false
    func limitMinute() { limitNextMinute = true }
    var failNextDaily = false
    func failDaily() { failNextDaily = true }
    var limitNextDaily = false
    func limitDaily() { limitNextDaily = true }
    var postClose = false
    func closeSession() { postClose = true }
    func fail() { failNextMinute = true }
    func handle(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ key: String) -> String? { fields.first(where: { $0.name == key })?.value }
        let symbol = value("symbol") ?? "AAPL"
        func reply(_ text: String, code: Int = 200) -> (Data, HTTPURLResponse) {
            (Data(text.utf8), HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: ["Retry-After":"300"])!)
        }
        if url.host == "data.alpaca.markets" {
            nights += 1
            if serveNight { return reply(#"{"trades":{"AAPL":{"p":102,"t":"2026-12-14T02:15:00Z"}}}"#) }
            return reply("", code: 429)
        }
        if value("interval") == "1min" {
            minutes += 1
            if limitNextMinute { limitNextMinute = false; return reply("", code: 429) }
            if failNextMinute { failNextMinute = false; return reply("", code: 503) }
            if nextDay { return reply(#"{"status":"ok","meta":{"symbol":"AAPL","currency":"USD"},"values":[{"datetime":"2026-12-15 15:30:00","close":"115"}]}"#) }
            if postClose { return reply(#"{"status":"ok","meta":{"symbol":"AAPL","currency":"USD"},"values":[{"datetime":"2026-12-14 21:20:00","close":"112"}]}"#) }
            return reply("""
            {"status":"ok","meta":{"symbol":"\(symbol)","currency":"USD"},"values":[{"datetime":"2026-12-14 15:30:00","close":"115"}]}
            """)
        }
        symbols.append(symbol)
        if limitNextDaily { limitNextDaily = false; return reply("", code: 429) }
        if failNextDaily { failNextDaily = false; return reply("", code: 503) }
        if postClose { return reply(#"{"status":"ok","meta":{"symbol":"AAPL","currency":"USD","exchange_timezone":"America/New_York"},"values":[{"datetime":"2026-12-14","close":"110"},{"datetime":"2026-12-11","close":"100"}]}"#) }
        if nextDay { return reply(#"{"status":"ok","meta":{"symbol":"AAPL","currency":"USD","exchange_timezone":"America/New_York"},"values":[{"datetime":"2026-12-14","close":"100"},{"datetime":"2026-12-11","close":"95"}]}"#) }
        if let rangeRows {
            return reply(#"{"status":"ok","meta":{"symbol":"\#(symbol)","currency":"USD","exchange_timezone":"America/New_York"},"values":[\#(rangeRows)]}"#)
        }
        if symbol == "DENIED" { return reply(#"{"status":"error","code":403}"#) }
        return reply("""
        {"status":"ok","meta":{"symbol":"\(symbol)","currency":"USD","exchange_timezone":"America/New_York"},"values":[{"datetime":"2026-12-11","close":"100"},{"datetime":"2026-12-10","close":"95"}]}
        """)
    }
}

@MainActor private final class MarketClockFixture {
    var now: Date
    init(_ stamp: String) { now = ISO8601DateFormatter().date(from: stamp)! }
}

/// Holds the next daily request until released, to stop listings while an automatic refresh is in flight.
private actor DailyGate {
    private var armed = false
    private(set) var held = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    func arm() { armed = true }
    func pass(_ request: URLRequest) async {
        guard armed, request.url?.query?.contains("interval=1min") == false else { return }
        armed = false
        held += 1
        await withCheckedContinuation { waiting.append($0) }
    }
    func release() { waiting.forEach { $0.resume() }; waiting = [] }
}

@MainActor struct RefreshIntegrationTests {
    @Test func retryCrossingCloseStillHonorsProviderLimit() async throws {
        let recorder = MarketRecorder()
        let clock = MarketClockFixture("2026-12-14T20:58:30Z")
        let client = WebClient { request in
            if await recorder.minutes == 1 {
                await MainActor.run { clock.now.addTimeInterval(40) }
                return (Data(), HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil,
                                                headerFields: ["Retry-After": "300"])!)
            }
            return try await recorder.handle(request)
        }
        let model = Watchlist(file: nil, client: client, clock: { clock.now }, key: { "fixture" })
        try model.replace([Position(symbol: "AAPL", shares: 1)])
        model.configure(RefreshOptions(minutes: 1, regular: true, extended: true))
        await recorder.fail()
        await model.refresh(authorized: true)
        clock.now.addTimeInterval(60)
        await model.retryFailedTick("AAPL", authorized: true)
        #expect(model.retryAfter == clock.now + 300)
        #expect(model.currentTickFailure("AAPL", at: clock.now) == nil)
        #expect(model.ticks.isEmpty)
    }

    @Test func singleTickRetrySkipsDailyAndRejectsExpiredScope() async throws {
        let recorder = MarketRecorder()
        let clock = MarketClockFixture("2026-12-14T15:30:45Z")
        let model = Watchlist(file: nil, client: WebClient { try await recorder.handle($0) }, clock: { clock.now },
                              overnightKeys: { Issue.record("unexpected night credentials"); return nil }, key: { "fixture" })
        try model.replace([Position(symbol: "AAPL", shares: 0), Position(symbol: "MSFT", shares: 1)])
        model.configure(RefreshOptions(minutes: 1, regular: true, extended: true))
        await recorder.fail()
        await model.refresh(authorized: true)
        #expect(model.tickRetryAfter("AAPL", at: clock.now) == clock.now + 60)
        await model.retryFailedTick("AAPL", authorized: true)
        clock.now.addTimeInterval(60)
        await model.retryFailedTick("AAPL", authorized: false)
        await model.retryFailedTick("MSFT", authorized: true)
        #expect(await recorder.minutes == 2)
        await model.retryFailedTick("AAPL", authorized: true)
        #expect(model.activeTicks(at: clock.now)["AAPL"]?.price == 115)
        #expect(model.tickFailures.isEmpty)
        await model.retryFailedTick("AAPL", authorized: true)
        #expect(await recorder.minutes == 3)
        #expect(await recorder.symbols == ["AAPL", "MSFT"])
        await recorder.fail()
        await model.refresh(authorized: true)
        #expect(model.tickFailures["AAPL"] == .unavailable)
        clock.now.addTimeInterval(6 * 3600)
        await model.retryFailedTick("AAPL", authorized: true)
        #expect(await recorder.minutes == 5)
    }

    @Test func singleDailyRetryIsScopedAndRespectsBothCooldowns() async throws {
        let recorder = MarketRecorder()
        let clock = MarketClockFixture("2026-12-14T15:30:45Z")
        let model = Watchlist(file: nil, client: WebClient { try await recorder.handle($0) }, clock: { clock.now }, key: { "fixture" })
        try model.replace([Position(symbol: "AAPL", shares: 0), Position(symbol: "MSFT", shares: 1)])
        model.configure(RefreshOptions(minutes: 1, regular: true))
        await recorder.failDaily()
        await model.refresh(authorized: true)
        #expect(model.dailyRetryAfter("AAPL", at: clock.now) == clock.now + 60)
        #expect(await model.retryFailedDaily("AAPL", authorized: true) == false)
        clock.now.addTimeInterval(60)
        #expect(await model.retryFailedDaily("AAPL", authorized: false) == false)
        #expect(await model.retryFailedDaily("MSFT", authorized: true) == false)
        #expect(await recorder.symbols == ["AAPL", "MSFT"])
        await recorder.limitDaily()
        #expect(await model.retryFailedDaily("AAPL", authorized: true) == false)
        #expect(model.dailyRetryAfter("AAPL", at: clock.now) == clock.now + 300)
        clock.now.addTimeInterval(299)
        #expect(await model.retryFailedDaily("AAPL", authorized: true) == false)
        clock.now.addTimeInterval(1)
        #expect(await model.retryFailedDaily("AAPL", authorized: true) == true)
        #expect(await model.retryFailedDaily("AAPL", authorized: true) == false)
        #expect(model.dailyFailures.isEmpty)
        #expect(await recorder.symbols == ["AAPL", "MSFT", "AAPL", "AAPL"])
        #expect(await recorder.minutes == 1)
    }

    @Test func automaticRangeUsesExchangeDayBudgetAndStopsOnPause() async throws {
        let recorder = MarketRecorder()
        let clock = MarketClockFixture("2026-12-14T15:30:45Z")
        let model = Watchlist(file: nil, client: WebClient { try await recorder.handle($0) }, clock: { clock.now }, key: { "fixture" })
        let alerts = PriceAlertStore(persistence: .memory, notifier: .none, calendar: .current)
        alerts.setIntradayExtremes(true)
        try model.replace([Position(symbol: "AAPL", shares: 1)])
        model.configure(RefreshOptions(minutes: 1, regular: true))
        await model.refresh(authorized: true)
        func tick() -> Task<Void, Never>? {
            model.checkIntradayAlerts(alerts, at: clock.now)
            return alerts.tickRanges(model, now: clock.now) { true }
        }
        #expect(tick() == nil)
        alerts.enableRange("AAPL", issue: .incomplete)
        #expect(alerts.automaticRanges.isEmpty)
        alerts.enableRange("AAPL", issue: .anchor)
        #expect(tick() == nil)
        clock.now.addTimeInterval(61)
        await recorder.limitDaily()
        let first = try #require(tick())
        #expect(tick() == nil)
        await first.value
        #expect(alerts.rangeResults["AAPL"] == .wait(clock.now + 300))
        clock.now.addTimeInterval(301)
        alerts.stopRanges()
        alerts.enableRange("AAPL", issue: .anchor)
        #expect(tick() == nil)
        #expect(await recorder.symbols == ["AAPL", "AAPL"])
        await recorder.advanceDay()
        clock.now = try #require(ISO8601DateFormatter().date(from: "2026-12-15T15:30:45Z"))
        await model.refresh(authorized: true)
        clock.now.addTimeInterval(61)
        let second = try #require(tick())
        await second.value
        #expect(alerts.rangeResults["AAPL"] == .remaining(.anchor))
        #expect(await recorder.symbols.count == 4)
        #expect(await recorder.minutes == 2)
        alerts.setPaused(true)
        #expect(alerts.automaticRanges.isEmpty && alerts.rangeResults.isEmpty)
        alerts.setPaused(false)
        #expect(tick() == nil)
        alerts.enableRange("AAPL", issue: .anchor)
        alerts.retainRanges([])
        #expect(alerts.automaticRanges.isEmpty)
    }

    @Test func stoppingOneAutomaticRangeKeepsOthersAndDropsItsLateResult() async throws {
        let recorder = MarketRecorder()
        let gate = DailyGate()
        let clock = MarketClockFixture("2026-12-14T15:30:45Z")
        let model = Watchlist(file: nil, client: WebClient { request in
            await gate.pass(request)
            return try await recorder.handle(request)
        }, clock: { clock.now }, key: { "fixture" })
        let alerts = PriceAlertStore(persistence: .memory, notifier: .none, calendar: .current)
        alerts.setIntradayExtremes(true)
        try model.replace([Position(symbol: "AAPL", shares: 1), Position(symbol: "MSFT", shares: 1)])
        model.configure(RefreshOptions(minutes: 1, regular: true))
        await model.refresh(authorized: true)
        func tick() -> Task<Void, Never>? {
            model.checkIntradayAlerts(alerts, at: clock.now)
            return alerts.tickRanges(model, now: clock.now) { true }
        }
        func held(_ count: Int) async { while await gate.held < count { await Task.yield() } }
        model.checkIntradayAlerts(alerts, at: clock.now)
        #expect(alerts.intradayCoverage?.rangeSkipped == ["AAPL": .anchor, "MSFT": .anchor])
        alerts.enableRange("AAPL", issue: .anchor)
        alerts.enableRange("MSFT", issue: .anchor)
        clock.now.addTimeInterval(61)
        // Removing MSFT while AAPL is in flight leaves AAPL's request and result alone.
        await gate.arm()
        let aapl = try #require(tick())
        await held(1)
        alerts.stopRange("MSFT")
        #expect(alerts.automaticRanges == ["AAPL"])
        await gate.release()
        await aapl.value
        #expect(alerts.rangeResults["AAPL"] == .remaining(.anchor))
        // Stopping MSFT during its own request discards the late response and keeps today's attempt.
        alerts.enableRange("MSFT", issue: .anchor)
        await gate.arm()
        let msft = try #require(tick())
        await held(2)
        let cachedAt = try #require(model.quotes["MSFT"]?.fetchedAt)
        alerts.stopRange("MSFT")
        await gate.release()
        await msft.value
        #expect(model.quotes["MSFT"]?.fetchedAt == cachedAt)
        clock.now.addTimeInterval(61) // Both symbols are past the request interval but still have fresh trades.
        #expect(alerts.rangeResults["MSFT"] == nil && alerts.automaticRanges == ["AAPL"])
        #expect(alerts.rangeResults["AAPL"] == .remaining(.anchor))
        alerts.enableRange("MSFT", issue: .anchor)
        #expect(tick() == nil)
        #expect(await recorder.symbols == ["AAPL", "MSFT", "AAPL", "MSFT"])
        // Scope changes remove only listings that left it; the global stop still clears everything.
        alerts.retainRanges([Position(symbol: "AAPL", shares: 1)])
        #expect(alerts.automaticRanges == ["AAPL"] && alerts.rangeResults["AAPL"] == .remaining(.anchor))
        alerts.stopRanges()
        #expect(alerts.automaticRanges.isEmpty && alerts.rangeResults.isEmpty)
    }

    @Test func automaticRangesAreBoundedAndNeverPersisted() throws {
        let clock = MarketClockFixture("2026-12-14T15:30:45Z")
        let alerts = PriceAlertStore(persistence: .memory, notifier: .none, calendar: .current)
        alerts.setIntradayExtremes(true)
        let positions = (1...9).map { Position(symbol: "SYM" + String($0), shares: 1) }
        let quotes = Dictionary(uniqueKeysWithValues: positions.map { p in
            (p.symbol, QuoteHistory(symbol: p.symbol, currency: "USD", timezone: "America/New_York",
                                    bars: [DailyPrice(day: "2026-12-11", close: 100)], fetchedAt: clock.now))
        })
        let ticks = quotes.mapValues { IntradayQuote(symbol: $0.symbol, currency: "USD", price: 101, timestamp: clock.now, phase: .regular, base: 100) }
        alerts.checkIntraday(positions: positions, quotes: quotes, ticks: ticks, receipts: ticks.mapValues { _ in clock.now }, now: clock.now)
        for p in positions { alerts.enableRange(p.symbol, issue: .anchor) }
        #expect(alerts.automaticRanges.count == 8)
        #expect(!alerts.automaticRanges.contains("SYM9"))
        alerts.stopRange("SYM1")
        alerts.enableRange("SYM9", issue: .anchor)
        #expect(alerts.automaticRanges.count == 8 && alerts.automaticRanges.contains("SYM9") && !alerts.automaticRanges.contains("SYM1"))
        let data = try JSONEncoder().encode(alerts.state)
        #expect(!String(decoding: data, as: UTF8.self).contains("SYM9"))
        alerts.setIntradayExtremes(false)
        #expect(alerts.automaticRanges.isEmpty)
    }

    @Test func refreshAlertRangeOnlyRequestsReviewedHistoryAndRechecksTrade() async throws {
        let recorder = MarketRecorder()
        let clock = MarketClockFixture("2026-12-14T15:30:45Z")
        let model = Watchlist(file: nil, client: WebClient { try await recorder.handle($0) }, clock: { clock.now }, key: { "fixture" })
        let alerts = PriceAlertStore(persistence: .memory, notifier: .none, calendar: .current)
        alerts.setIntradayExtremes(true)
        try model.replace([Position(symbol: "AAPL", shares: 1)])
        model.configure(RefreshOptions(minutes: 1, regular: true))
        await model.refresh(authorized: true)
        model.checkIntradayAlerts(alerts, at: clock.now)
        #expect(alerts.intradayCoverage?.rangeSkipped["AAPL"] == .anchor)
        func load(_ issue: IntradayAlertCoverage.Issue = .anchor, allowed: Bool = true) async -> Watchlist.RangeRefresh {
            await model.refreshAlertRange("AAPL", issue: issue, alerts: alerts) { allowed }
        }
        #expect(await load() == .wait(clock.now + 60))
        clock.now.addTimeInterval(61)
        #expect(await load(.incomplete) == .changed)
        #expect(await load(allowed: false) == .changed)
        #expect(await recorder.symbols == ["AAPL"])
        await recorder.limitDaily()
        #expect(await load() == .wait(clock.now + 300))
        #expect(await load() == .wait(clock.now + 300))
        #expect(await recorder.symbols == ["AAPL", "AAPL"])
        clock.now.addTimeInterval(300)
        #expect(await load() == .remaining(.anchor))
        clock.now.addTimeInterval(60)
        let q = try #require(model.quotes["AAPL"])
        let market = try #require(MarketCalendar(q))
        var cursor = clock.now
        var rows: [String] = []
        while let day = market.previousTradingDay(before: cursor), day >= "2025-12-31" {
            rows.append(#"{"datetime":"\#(day)","close":"100","high":"110","low":"90"}"#)
            cursor = try #require(AlertEvaluator.exchangeDate(day, calendar: market.calendar))
        }
        await recorder.restoreRange(rows.joined(separator: ","))
        #expect(await load() == .restored)
        #expect(alerts.log.map(\.kind) == [.yearHigh])
        #expect(alerts.intradayCoverage?.extremes == 1)
        #expect(await load() == .changed)
        #expect(await recorder.symbols == ["AAPL", "AAPL", "AAPL", "AAPL"])
        #expect(await recorder.minutes == 1)
    }

    @Test func expiredTradeAndDisabledMonitoringPreventRangeRefresh() async throws {
        let recorder = MarketRecorder()
        let clock = MarketClockFixture("2026-12-14T15:30:45Z")
        let model = Watchlist(file: nil, client: WebClient { try await recorder.handle($0) }, clock: { clock.now }, key: { "fixture" })
        let alerts = PriceAlertStore(persistence: .memory, notifier: .none, calendar: .current)
        alerts.setIntradayExtremes(true)
        try model.replace([Position(symbol: "AAPL", shares: 1)])
        model.configure(RefreshOptions(minutes: 1, regular: true))
        await model.refresh(authorized: true)
        model.checkIntradayAlerts(alerts, at: clock.now)
        clock.now.addTimeInterval(601)
        let expired = await model.refreshAlertRange("AAPL", issue: .anchor, alerts: alerts) { true }
        #expect(expired == .changed)
        alerts.setIntradayExtremes(false)
        let disabled = await model.refreshAlertRange("AAPL", issue: .anchor, alerts: alerts) { true }
        #expect(disabled == .changed)
        #expect(await recorder.symbols == ["AAPL"])
    }

    @Test func failedDailyRefreshKeepsCachedPriceAndIndependentMinuteReason() async throws {
        let recorder = MarketRecorder()
        let clock = MarketClockFixture("2026-12-14T15:30:45Z")
        let model = Watchlist(file: nil, client: WebClient { try await recorder.handle($0) }, clock: { clock.now }, key: { "fixture" })
        try model.replace([Position(symbol: "AAPL", shares: 1)])
        model.configure(RefreshOptions(minutes: 1, regular: true))
        await recorder.fail()
        await model.refresh(authorized: true)
        clock.now.addTimeInterval(61)
        await recorder.failDaily()
        let failed = await model.refreshDaily("AAPL", authorized: true)
        #expect(failed == .partial)
        #expect(model.dailyFailures["AAPL"] == .unavailable)
        let board = MarketBoard(model.positions, quotes: model.quotes, ticks: model.ticks, basis: .day, now: clock.now)
        #expect(board.marks["AAPL"]?.price == 100)
        let issues = board.attention(in: model.positions, dailyFailures: model.dailyFailures,
                                     failure: { model.currentTickFailure($0, at: clock.now) }, overdue: { _ in nil })
        #expect(issues.count == 1)
        let item = try #require(issues.first)
        #expect(!item.stale && !item.missing)
        #expect(item.label(chinese: true, now: clock.now) == "AAPL · 日线服务不可用 · 分时服务不可用")
        #expect(WorkspaceHealthIssues(list: model, at: clock.now).symbols == 1)
        clock.now.addTimeInterval(61)
        let recovered = await model.refreshDaily("AAPL", authorized: true)
        #expect(recovered == .saved)
        #expect(model.failures.isEmpty)
        #expect(model.currentTickFailure("AAPL", at: clock.now) == .unavailable)
        await recorder.failDaily()
        clock.now.addTimeInterval(61)
        _ = await model.refreshDaily("AAPL", authorized: true)
        #expect(!model.dailyFailures.isEmpty)
        // The minute failure is eligible even while the second daily failure is backing off.
        func actions() -> [HealthRetry] {
            HealthRetry.rows("AAPL", list: model, busy: false, at: clock.now)
        }
        let rows = actions()
        #expect(rows.count == 2)
        #expect(rows.first { $0.kind == .daily }?.enabled == false)
        #expect(rows.first { $0.kind == .intraday }?.enabled == true)
        let dailyCount = await recorder.symbols.count
        await model.retryFailedTick("AAPL", authorized: true)
        #expect(await recorder.symbols.count == dailyCount)
        #expect(model.activeTicks(at: clock.now)["AAPL"]?.price == 115)
        #expect(model.dailyFailures["AAPL"] == .unavailable)
        #expect(WorkspaceHealthIssues(list: model, at: clock.now).symbols == 1)
        #expect(actions().map(\.kind) == [.daily])
        try model.replace([])
        #expect(model.dailyFailures.isEmpty)
    }

    @Test func firstMinuteFailureSurfacesEvenWithHealthyDailyData() async throws {
        let recorder = MarketRecorder()
        let clock = MarketClockFixture("2026-12-14T15:30:45Z")
        let model = Watchlist(file: nil, client: WebClient { try await recorder.handle($0) }, clock: { clock.now }, key: { "fixture" })
        try model.replace([Position(symbol: "AAPL", shares: 0)])
        model.configure(RefreshOptions(minutes: 1, regular: true, extended: true))
        await recorder.fail()
        await model.refresh(authorized: true)
        let board = MarketBoard(model.positions, quotes: model.quotes, ticks: model.ticks, basis: .day, now: clock.now)
        let issues = board.attention(in: model.positions, failure: { model.currentTickFailure($0, at: clock.now) },
                                     overdue: { model.overdueTick($0, automatic: true, visible: true, at: clock.now) })
        let issue = try #require(issues.first)
        #expect(!issue.missing && !issue.stale && issue.overdue == nil)
        #expect(issue.failure == .unavailable)
        #expect(issue.label(chinese: true, now: clock.now) == "AAPL · 分时服务不可用")
        #expect(model.currentTickFailure("AAPL", at: clock.now + 6 * 3600) == nil)
        #expect(model.currentTickFailure("AAPL", at: clock.now + 86400) == nil)
        #expect(WorkspaceHealthIssues(list: model, at: clock.now).symbols == 1)
        #expect(WorkspaceHealthIssues(list: model, at: clock.now + 6 * 3600).symbols == 0)
        #expect(WorkspaceHealthIssues(list: model, at: clock.now + 86400).symbols == 0)
        clock.now.addTimeInterval(61)
        await model.refresh(authorized: true)
        #expect(model.currentTickFailure("AAPL", at: clock.now) == nil)
        #expect(model.activeTicks(at: clock.now)["AAPL"]?.price == 115)
    }

    @Test func overdueRefreshUsesSuccessfulReceiptAndCurrentWindowOnly() async throws {
        let recorder = MarketRecorder()
        let clock = MarketClockFixture("2026-12-14T15:30:45Z")
        let model = Watchlist(file: nil, client: WebClient { try await recorder.handle($0) }, clock: { clock.now }, key: { "fixture" })
        try model.replace([Position(symbol: "AAPL", shares: 1)])
        model.configure(RefreshOptions(minutes: 1, regular: true, extended: true))
        let start = clock.now
        func overdue(_ elapsed: Double, auto: Bool = true, visible: Bool = true) -> Date? {
            model.overdueTick("AAPL", automatic: auto, visible: visible, at: start + elapsed)
        }
        #expect(overdue(121) == nil)
        await model.refresh(authorized: true, visible: ["AAPL"])
        await recorder.fail()
        clock.now = start + 61
        await model.refresh(authorized: true, visible: ["AAPL"])
        #expect(overdue(120) == nil)
        #expect(overdue(121) == start)
        #expect(overdue(121, auto: false) == nil)
        #expect(overdue(600, visible: false) == nil)
        #expect(overdue(601, visible: false) == start)
        #expect(overdue(6 * 3600) == nil)
        #expect(overdue(86400) == nil)
        #expect(model.activeTicks(at: start + 121)["AAPL"]?.price == 115)
        clock.now = start + 125
        await model.refresh(authorized: true, visible: ["AAPL"])
        #expect(overdue(126) == nil)
        #expect(overdue(246) == clock.now)
        model.configure(model.options)
        #expect(overdue(246) == nil)
    }

    @Test func regularReviewSurvivesAfterHoursAndClearsWithSettings() async throws {
        let recorder = MarketRecorder()
        let clock = MarketClockFixture("2026-12-14T15:30:45Z")
        let model = Watchlist(file: nil, client: WebClient { try await recorder.handle($0) }, clock: { clock.now }, key: { "fixture" })
        try model.replace([Position(symbol: "AAPL", shares: 1)])
        model.configure(RefreshOptions(minutes: 1, regular: true, extended: true))
        await model.refresh(authorized: true)
        await recorder.closeSession()
        clock.now = ISO8601DateFormatter().date(from: "2026-12-14T21:20:30Z")!
        await model.refresh(authorized: true)
        let history = try #require(model.quotes["AAPL"])
        let replay = try #require(model.regularMinutes["AAPL"])
        #expect(replay.canReviewClose(for: history, at: clock.now))
        #expect(!replay.valid(for: history, at: clock.now))
        #expect(replay.price == 115 && replay.base == 100)
        #expect(model.activeTicks(at: clock.now)["AAPL"]?.price == 112)
        #expect(model.afterHours["AAPL"]?.base == 110)
        let afterClose = try #require(model.ticks["AAPL"])
        #expect(HealthQuoteTimes.tick(afterClose, history: history, at: clock.now) == .current)
        let requests = await recorder.minutes
        clock.now = ISO8601DateFormatter().date(from: "2026-12-15T14:29:59Z")!
        #expect(replay.canReviewClose(for: history, at: clock.now))
        #expect(model.activeTicks(at: clock.now)["AAPL"] == nil)
        let cached = try #require(model.ticks["AAPL"])
        #expect(HealthQuoteTimes.tick(cached, history: history, at: clock.now) == .cached)
        #expect(HealthQuoteTimes.tick(replay, history: history, at: clock.now) == .closed)
        #expect(WorkspaceHealthIssues(list: model, at: clock.now).total == 0)
        #expect(!replay.canReviewClose(for: history, at: clock.now + 1))
        #expect(HealthQuoteTimes.tick(replay, history: history, at: clock.now + 1) == .cached)
        #expect(await recorder.minutes == requests)
        model.configure(RefreshOptions())
        #expect(model.regularMinutes.isEmpty)
    }

    @Test func listEditsKeepRetainedProgressAndForgetRemovedListings() async throws {
        let recorder = MarketRecorder()
        let gate = DailyGate()
        let clock = MarketClockFixture("2026-12-14T15:30:45Z")
        let model = Watchlist(file: nil, client: WebClient { request in
            await gate.pass(request)
            return try await recorder.handle(request)
        }, clock: { clock.now }, overnightKeys: { Issue.record("no overnight key access"); return nil }, key: { "fixture" })
        let (aapl, msft, tsla) = (Position(symbol: "AAPL", shares: 1), Position(symbol: "MSFT", shares: 0), Position(symbol: "TSLA", shares: 2))
        try model.replace([aapl, msft, tsla])
        model.configure(RefreshOptions(minutes: 1, regular: true, extended: true))
        await model.refresh(authorized: true)
        #expect(Set(model.ticks.keys) == ["AAPL", "MSFT", "TSLA"] && Set(model.regularMinutes.keys) == ["AAPL", "MSFT", "TSLA"])

        // MSFT's next minute request fails and backs off.
        clock.now.addTimeInterval(61)
        await recorder.fail()
        await model.refresh(authorized: true, visible: ["MSFT"])
        #expect(model.tickFailures["MSFT"] == .unavailable && model.tickFailures.count == 1)
        let tickRetry = try #require(model.tickRetryAfter("MSFT", at: clock.now))

        // Removing TSLA while its daily request is held drops the late response and stops the round.
        let due = model.deadline(for: "AAPL", visible: true, at: clock.now)
        await gate.arm()
        let round = Task { await model.refresh(authorized: true, visible: ["TSLA"]) }
        while await gate.held < 1 { await Task.yield() }
        try model.replace([tsla, aapl, msft])
        #expect(model.isRefreshing)
        try model.replace([aapl, msft])
        #expect(!model.isRefreshing && model.quotes["TSLA"] == nil)
        // Re-add before the old reply arrives. Matching the code alone cannot authorize that reply.
        try model.replace([aapl, msft, tsla])
        await gate.release()
        await round.value
        #expect(await recorder.symbols == ["AAPL", "MSFT", "TSLA", "MSFT", "AAPL", "TSLA", "TSLA"] && !model.isRefreshing)
        #expect(model.quotes["TSLA"] == nil && model.ticks["TSLA"] == nil && model.regularMinutes["TSLA"] == nil)
        #expect(model.ticks["AAPL"]?.price == 115 && model.regularMinutes["MSFT"] != nil)
        #expect(model.currentTickFailure("MSFT", at: clock.now) == .unavailable)
        #expect(model.tickRetryAfter("MSFT", at: clock.now) == tickRetry)
        #expect(model.overdueTick("AAPL", automatic: true, visible: true, at: clock.now + 600) != nil)
        #expect(model.deadline(for: "AAPL", visible: true, at: clock.now) == due)
        #expect(model.deadline(for: "TSLA", visible: true, at: clock.now) <= clock.now)

        // After the close AAPL has a regular replay and an after-hours quote; MSFT and TSLA daily requests fail.
        await recorder.closeSession()
        clock.now = try #require(ISO8601DateFormatter().date(from: "2026-12-14T21:20:30Z"))
        await model.refresh(authorized: true)
        let history = try #require(model.quotes["AAPL"])
        #expect(model.afterHours["AAPL"]?.price == 112)
        #expect(model.regularMinutes["AAPL"]?.canReviewClose(for: history, at: clock.now) == true)
        let msftFailure = try #require(model.dailyFailures["MSFT"])
        #expect(model.dailyFailures["TSLA"] != nil)
        let dailyRetry = try #require(model.dailyRetryAfter("MSFT", at: clock.now))
        let msftDue = model.deadline(for: "MSFT", visible: true, at: clock.now)
        let status = model.status

        // Pure reordering resets nothing, not even the round status.
        try model.replace([tsla, msft, aapl])
        #expect(model.status == status && model.dailyFailures["TSLA"] != nil)
        // Removing TSLA keeps AAPL's replay and after-hours quote and MSFT's failure, backoff and schedule.
        try model.replace([msft, aapl])
        #expect(model.afterHours["AAPL"]?.price == 112 && model.activeTicks(at: clock.now)["AAPL"]?.price == 112)
        #expect(model.regularMinutes["AAPL"]?.canReviewClose(for: history, at: clock.now) == true)
        #expect(model.dailyFailures["MSFT"] == msftFailure)
        #expect(model.dailyRetryAfter("MSFT", at: clock.now) == dailyRetry)
        #expect(model.deadline(for: "MSFT", visible: true, at: clock.now) == msftDue)
        // Removed then re-added, TSLA has no failure, backoff or quote to revive.
        try model.replace([msft, aapl, tsla])
        #expect(model.tickFailures["TSLA"] == nil && model.dailyFailures["TSLA"] == nil && model.afterHours["TSLA"] == nil)
        #expect(model.tickRetryAfter("TSLA", at: clock.now) == nil && model.dailyRetryAfter("TSLA", at: clock.now) == nil)
        #expect(model.deadline(for: "TSLA", visible: true, at: clock.now) <= clock.now)
        #expect(model.retryAfter == nil && model.options == RefreshOptions(minutes: 1, regular: true, extended: true))
    }

    @Test func visibleFirstDailyAndMinuteCadencesDoNotOverwriteEachOther() async throws {
        let recorder = MarketRecorder()
        let clock = MarketClockFixture("2026-12-14T15:30:45Z")
        let model = Watchlist(file: nil, client: WebClient { try await recorder.handle($0) }, clock: { clock.now },
                              overnightKeys: { Issue.record("no overnight key access"); return nil }, key: { "fixture" })
        try model.replace([Position(symbol: "MSFT", shares: 0), Position(symbol: "AAPL", shares: 3)])
        model.configure(RefreshOptions(minutes: 1, regular: true))
        await model.refresh(authorized: true, visible: ["AAPL"])
        #expect(await recorder.symbols == ["AAPL", "MSFT"])
        #expect(model.ticks["AAPL"]?.price == 115)
        #expect(model.quotes["AAPL"]?.bars.last?.close == 100)
        #expect(await recorder.minutes == 2)
        try model.replace([Position(symbol: "MSFT", shares: 0), Position(symbol: "AAPL", shares: 4, cost: 109)])
        #expect(model.activeTicks(at: clock.now)["AAPL"]?.price == 115)
        await recorder.fail()
        clock.now.addTimeInterval(61)
        await model.refresh(authorized: true, dueOnly: true, visible: ["AAPL"])
        #expect(await recorder.minutes == 3)
        #expect(await recorder.symbols.count == 2)
        #expect(model.tickFailures["AAPL"] == .unavailable)
        #expect(model.activeTicks(at: clock.now)["AAPL"]?.price == 115)
        #expect(model.activeTicks(at: clock.now + 1200).isEmpty)
        #expect(model.status == .partial)
        model.configure(RefreshOptions())
        #expect(model.ticks.isEmpty)
        #expect(model.tickFailures.isEmpty)
    }

    @Test func restrictedTickerCannotStarveTailAndClosedMarketDoesNotRedownload() async throws {
        let recorder = MarketRecorder()
        let clock = MarketClockFixture("2026-12-12T15:30:45Z")
        let model = Watchlist(file: nil, client: WebClient { try await recorder.handle($0) }, clock: { clock.now }, key: { "fixture" })
        try model.replace(["AAA", "DENIED", "CCC"].map { Position(symbol: $0, shares: 1) })
        await model.refresh(authorized: true)
        #expect(model.status == .partial)
        #expect(model.restricted == ["DENIED"])
        #expect(model.dailyFailures["DENIED"] == .restricted)
        #expect(model.quotes["CCC"] != nil)
        clock.now.addTimeInterval(1801)
        await model.refresh(authorized: true, dueOnly: true)
        #expect(await recorder.symbols == ["AAA", "DENIED", "CCC", "DENIED"])
    }

    @Test func partialBatchFlushesEvenWhenStoppedEarly() async throws {
        let recorder = MarketRecorder()
        let clock = MarketClockFixture("2026-12-14T15:30:45Z")
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = Watchlist(file: file, client: WebClient { try await recorder.handle($0) }, clock: { clock.now }, key: { "fixture" })
        try model.replace(["AAA", "BBB", "CCC"].map { Position(symbol: $0, shares: 1) })
        await model.refresh(authorized: true) { model.cancel() }
        let reopened = Watchlist(file: file, key: { nil })
        #expect(reopened.quotes.keys.sorted() == ["AAA"])
        #expect(await recorder.symbols == ["AAA"])
    }

    @Test func localNamesAreListingScopedAndOutsidePositionPayloads() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = Watchlist(file: file, key: { nil })
        let positions = [Position(symbol: "SHOP", shares: 0), Position(symbol: "SHOP:TSX", shares: 2)]
        try model.replace(positions)
        let reopened = Watchlist(file: file, key: { nil })
        #expect(reopened.localName("SHOP") == nil && !reopened.damaged)
        try reopened.replace(positions, nameEdit: ("SHOP:TSX", "  加拿大本机名称  "))
        let named = Watchlist(file: file, key: { nil })
        #expect(named.localName("SHOP") == nil)
        #expect(named.localName("SHOP:TSX") == "加拿大本机名称")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(try encoder.encode(named.positions) == encoder.encode(positions))
        let before = try Data(contentsOf: file)
        for bad in ["two\nlines", "abc\u{202E}def", String(repeating: "a", count: 65)] {
            #expect(throws: PositionFile.Issue.self) { try named.replace(positions, nameEdit: ("SHOP", bad)) }
        }
        #expect(try Data(contentsOf: file) == before)
        try named.replace(positions, nameEdit: ("SHOP:TSX", " "))
        #expect(named.localName("SHOP:TSX") == nil)
        try named.replace(positions, nameEdit: ("SHOP", "Example"))
        try named.replace([positions[1]])
        try named.replace(positions)
        #expect(named.localName("SHOP") == nil)
    }

    @Test func temporaryBenchmarkChecksConsentIdentityAndSharedLimit() async throws {
        let clock = MarketClockFixture("2026-12-14T15:30:45Z")
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = Watchlist(file: file, client: WebClient { request in
            let url = try #require(request.url)
            let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            #expect(query.map(\.name).sorted() == ["interval", "outputsize", "symbol"])
            #expect(request.value(forHTTPHeaderField: "Authorization") == "apikey fixture")
            let symbol = try #require(query.first { $0.name == "symbol" }?.value)
            #expect(["GSPC", "HSI", "N225"].contains(symbol))
            let json = """
            {"status":"ok","meta":{"symbol":"\(symbol)","currency":"USD","type":"Index","exchange_timezone":"America/New_York"},"values":[{"datetime":"2026-12-11","close":"110"},{"datetime":"2026-12-10","close":"100"}]}
            """
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: symbol == "N225" ? 429 : 200,
                                                    httpVersion: nil, headerFields: ["Retry-After": "300"])!)
        }, clock: { clock.now }, key: { "fixture" })
        try model.replace([Position(symbol: "AAA", shares: 5, cost: 90)])
        let initial = try Data(contentsOf: file)
        _ = try? await model.loadBenchmark(currency: "USD", reviewed: "^GSPC", allowed: { false })
        _ = try? await model.loadBenchmark(currency: "USD", reviewed: "^N225", allowed: { true })
        #expect(model.requestLog.isEmpty)
        let q = try await model.loadBenchmark(currency: "USD", reviewed: "^GSPC", allowed: { true })
        #expect(q.symbol == "^GSPC" && q.bars.count == 2)
        let wrong = try? await model.loadBenchmark(currency: "HKD", reviewed: "^HSI", allowed: { true })
        #expect(wrong == nil)
        var checks = 0
        let revoked = try? await model.loadBenchmark(currency: "USD", reviewed: "^GSPC", allowed: { checks += 1; return checks < 3 })
        #expect(revoked == nil)
        #expect(try Data(contentsOf: file) == initial)
        _ = try? await model.loadBenchmark(currency: "JPY", reviewed: "^N225", allowed: { true })
        #expect(model.retryAfter == clock.now + 300)
        _ = try? await model.loadBenchmark(currency: "USD", reviewed: "^GSPC", allowed: { true })
        #expect(model.requestLog.count == 4)
        #expect(model.quotes.isEmpty && model.positions.map(\.symbol) == ["AAA"])
        #expect(!model.isRefreshing && model.dailyFailures.isEmpty)
    }

    @Test func pendingMinuteRestoresOnlyInEnabledOriginalSegmentAndSurvivesDailySuccess() async throws {
        let recorder = MarketRecorder()
        let clock = MarketClockFixture("2026-12-14T15:30:45Z")
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        func open(_ enabled: Bool = true) -> Watchlist {
            let model = Watchlist(file: file, client: WebClient { try await recorder.handle($0) }, clock: { clock.now }, key: { "fixture" })
            model.configure(RefreshOptions(minutes: 1, regular: enabled, extended: true))
            return model
        }
        let first = open()
        try first.replace([Position(symbol: "AAPL", shares: 0)])
        await recorder.limitMinute()
        await first.refresh(authorized: true)
        let until = try #require(first.retryAfter)
        let disabled = open(false)
        #expect(disabled.currentTickFailure("AAPL", at: clock.now) == nil)
        #expect(disabled.retryAfter == until)
        let resumed = open()
        #expect(resumed.dailyFailures.isEmpty)
        #expect(resumed.currentTickFailure("AAPL", at: clock.now) == .rateLimited(300))
        await resumed.retryFailedTick("AAPL", authorized: true)
        #expect(await recorder.minutes == 1)
        clock.now = until + 6 * 3600
        #expect(open().tickFailures.isEmpty)
        clock.now = until
        let daily = await resumed.refreshDaily("AAPL", authorized: true)
        #expect(daily == .saved)
        let retry = open()
        #expect(retry.currentTickFailure("AAPL", at: clock.now) == .rateLimited(0))
        await retry.retryFailedTick("AAPL", authorized: true)
        #expect(retry.activeTicks(at: clock.now)["AAPL"]?.price == 115)
        #expect(await recorder.minutes == 2)
        #expect(await recorder.symbols.count == 2)
        #expect(open().tickFailures.isEmpty)
    }

    @Test func pendingDailySurvivesRestartAndNightUpdateWithoutGuessingLegacyScope() async throws {
        let recorder = MarketRecorder()
        let clock = MarketClockFixture("2026-12-11T21:30:00Z")
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        func open() -> Watchlist {
            let model = Watchlist(file: file, client: WebClient { try await recorder.handle($0) }, clock: { clock.now },
                                  overnightKeys: { OvernightKeys(id: "id", secret: "secret") }, key: { "fixture" })
            model.configure(RefreshOptions(minutes: 1, night: .overnight))
            return model
        }
        let original = open()
        let position = Position(symbol: "AAPL", shares: 0)
        try original.replace([position])
        await original.refresh(authorized: true)
        clock.now = ISO8601DateFormatter().date(from: "2026-12-14T02:30:45Z")!
        await recorder.enableNight()
        await recorder.limitDaily()
        await original.refresh(authorized: true)
        let until = try #require(original.retryAfter)
        let bytes = try Data(contentsOf: file)
        let resumed = open()
        #expect(resumed.dailyFailures["AAPL"] == .rateLimited(300))
        clock.now = until - 5
        #expect(resumed.automaticRefresh(for: "AAPL", visible: true, at: clock.now).overnight)
        await resumed.refresh(authorized: true, dueOnly: true)
        #expect(await recorder.nights == 1)
        #expect(await recorder.symbols.count == 2)
        #expect(resumed.automaticRefresh(for: "AAPL", visible: true, at: clock.now) == .init(at: until, overnight: false))
        clock.now = until
        await resumed.refresh(authorized: true, dueOnly: true)
        #expect(await recorder.symbols.count == 3)
        #expect(await recorder.nights == 1)
        #expect(open().dailyFailures.isEmpty)
        #expect(open().retryAfter == nil)

        clock.now = until - 30
        var legacy = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        legacy.removeValue(forKey: "pendingDaily")
        try JSONSerialization.data(withJSONObject: legacy).write(to: file)
        let old = open()
        #expect(!old.damaged && old.dailyFailures.isEmpty && old.retryAfter == until)
        try bytes.write(to: file)
        let edited = open()
        try edited.replace([])
        try edited.replace([position])
        let readded = open()
        #expect(readded.dailyFailures.isEmpty && readded.retryAfter == until)
    }

    @Test func scheduledNightUsesCachedCloseDuringDailyProviderCooldown() async throws {
        let recorder = MarketRecorder()
        let clock = MarketClockFixture("2026-12-11T21:30:00Z")
        var keyReads = 0
        let model = Watchlist(file: nil, client: WebClient { try await recorder.handle($0) }, clock: { clock.now },
                              overnightKeys: { OvernightKeys(id: "id", secret: "secret") },
                              key: { keyReads += 1; return "fixture" })
        try model.replace([Position(symbol: "AAPL", shares: 2)])
        model.configure(RefreshOptions(minutes: 1, night: .overnight))
        await model.refresh(authorized: true)
        try model.replace([Position(symbol: "AAPL", shares: 2), Position(symbol: "EMPTY", shares: 0)])
        clock.now = ISO8601DateFormatter().date(from: "2026-12-14T02:30:45Z")!
        await recorder.enableNight()
        await recorder.limitDaily()
        await model.refresh(authorized: true)
        let until = try #require(model.retryAfter)
        await model.refresh(authorized: true)
        #expect(await recorder.nights == 0)
        #expect(model.deadline(for: "AAPL", visible: true, at: clock.now) == until)
        func plan(_ symbol: String) -> Watchlist.AutomaticRefresh {
            model.automaticRefresh(for: symbol, visible: true, at: clock.now)
        }
        let night = plan("AAPL")
        #expect(night.overnight && night.at <= clock.now)
        #expect(plan("EMPTY") == .init(at: until, overnight: false))
        await model.refresh(authorized: true, dueOnly: true)
        #expect(model.activeTicks(at: clock.now)["AAPL"]?.price == 102)
        let overnight = try #require(model.ticks["AAPL"])
        let history = try #require(model.quotes["AAPL"])
        #expect(HealthQuoteTimes.tick(overnight, history: history, at: clock.now) == .current)
        let stamp = HealthQuoteTimes.stamp(overnight.timestamp, zone: history.timezone, chinese: false, local: TimeZone(identifier: "Asia/Shanghai")!)
        #expect(stamp.hasPrefix("2026-12-13 21:15:00"))
        #expect(model.retryAfter == until && model.status == .rateLimited)
        #expect(model.quotes["EMPTY"] == nil)
        #expect(plan("AAPL") == .init(at: clock.now + 120, overnight: true))
        clock.now.addTimeInterval(119)
        await model.refresh(authorized: true, dueOnly: true)
        #expect(await recorder.nights == 1)
        clock.now.addTimeInterval(1)
        await model.refresh(authorized: true, dueOnly: true)
        #expect(await recorder.nights == 2)
        #expect(await recorder.symbols == ["AAPL", "AAPL"])
        #expect(keyReads == 2)
        #expect(model.retryAfter == until)
        clock.now = until - 5
        await model.refresh(authorized: true, dueOnly: true)
        #expect(await recorder.nights == 3)
        #expect(plan("AAPL") == .init(at: until, overnight: false))
        clock.now = until
        #expect(model.deadline(for: "AAPL", visible: true, at: clock.now) > clock.now)
        #expect(plan("AAPL") == .init(at: clock.now, overnight: false))
        await model.refresh(authorized: true, dueOnly: true)
        #expect(await recorder.symbols == ["AAPL", "AAPL", "AAPL", "EMPTY"])
        #expect(model.dailyFailures["AAPL"] == nil && model.retryAfter == nil)
        #expect(await recorder.nights == 4)
    }

    @Test func nightLimitSurvivesRestartWithoutBlockingDailyPrices() async throws {
        let recorder = MarketRecorder()
        let clock = MarketClockFixture("2026-12-14T02:30:45Z")
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        func open() -> Watchlist {
            let model = Watchlist(file: file, client: WebClient { try await recorder.handle($0) }, clock: { clock.now },
                                  overnightKeys: { OvernightKeys(id: "id", secret: "secret") }, key: { "fixture" })
            model.configure(RefreshOptions(minutes: 1, night: .overnight))
            return model
        }
        let list = open()
        try list.replace([Position(symbol: "AAPL", shares: 3)])
        await list.refresh(authorized: true)
        #expect(list.overnightRetry == clock.now + 300)
        #expect(list.tickRetryAfter("AAPL", at: clock.now) == clock.now + 300)
        await list.retryFailedTick("AAPL", authorized: true)
        #expect(await recorder.nights == 1)
        let resumed = open()
        await resumed.refresh(authorized: true)
        #expect(await recorder.symbols.count == 2)
        #expect(await recorder.nights == 1)
        #expect(resumed.status == .partial)
        clock.now.addTimeInterval(301)
        await resumed.retryFailedTick("AAPL", authorized: true)
        #expect(await recorder.symbols.count == 2)
        #expect(await recorder.nights == 2)
        clock.now.addTimeInterval(301)
        await resumed.refresh(authorized: true)
        #expect(await recorder.nights == 3)
    }
}
