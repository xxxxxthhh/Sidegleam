import Foundation
import Testing
@testable import Sidegleam

@MainActor struct IndicatorTests {
    @Test func explicitFormatFollowsOnlyReviewedSymbolAndSurvivesReload() throws {
        let input = #"{"macros":[{"symbol":"TEST","name":"Sample yield","unit":"bp","decimals":3},{"symbol":"TEST","name":"Other","unit":"pt"}]}"#
        var review = try PositionImport(Data(input.utf8))
        review.select(0, enabled: true)
        #expect(review.plan(existing: []).formats.isEmpty)
        review.rows[0].useFormat = true
        let plan = review.plan(existing: [])
        let format = try #require(plan.formats["TEST"])
        #expect(format.name == "Sample yield")
        #expect(format.unit == .basisPoints)
        #expect(format.decimals == 3)
        #expect(review.plan(existing: plan.additions).formats.isEmpty)
        review.select(1, enabled: true)
        #expect(review.plan(existing: []).formats.isEmpty)
        review.rows[0].target = "OTHER"
        #expect(!review.rows[0].selected && !review.rows[0].useFormat)
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let list = Watchlist(file: file, key: { nil })
        try list.replace(plan.additions, pinning: plan.indicators, formats: plan.formats)
        let restored = Watchlist(file: file, key: { nil })
        #expect(restored.indicatorUnits["TEST"] == .basisPoints)
        #expect(restored.indicatorFormats["TEST"] == format)
        try restored.setIndicator("TEST", unit: nil)
        #expect(restored.indicatorFormats.isEmpty)
    }

    @Test func malformedFormatsDoNotBlockValidSymbolsOrEscapeMacroGroup() throws {
        let input = #"{"sessions":[{"stocks":[{"symbol":"A","name":"Private","unit":"bp"}]}],"macros":[{"symbol":"B","decimals":9},{"symbol":"C","unit":"unknown"},{"symbol":"D","unit":3},{"symbol":"E","name":"a\u202eb"},{"symbol":"F","unit":"pt","decimals":0}]}"#
        var review = try PositionImport(Data(input.utf8))
        for i in review.rows.indices {
            review.select(i, enabled: true)
            review.rows[i].useFormat = true
        }
        let plan = review.plan(existing: [])
        #expect(plan.additions.count == 6)
        #expect(plan.formats.count == 1)
        #expect(plan.formats["F"]?.unit == .points)
        #expect(plan.formats["F"]?.priceText(12.2) == "12")
        #expect(IndicatorUnit.points.text(1.234, decimals: 3) == "+1.234 pt")
        #expect(IndicatorUnit.basisPoints.text(15, decimals: 3) == "+15 bp")
    }

    @Test func manualFormatSurvivesReloadAndQuickUnitChanges() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let list = Watchlist(file: file, key: { nil })
        try list.replace([Position(symbol: "^SAMPLE", shares: 0)])
        let format = try #require(IndicatorFormat(name: "  Local yield  ", unit: .basisPoints, decimals: 3))
        try list.setIndicator("^SAMPLE", unit: .basisPoints, format: format)
        let restored = Watchlist(file: file, key: { nil })
        #expect(restored.indicatorFormats["^SAMPLE"] == format)
        #expect(restored.indicators == ["^SAMPLE"])
        try restored.setIndicator("^SAMPLE", unit: .points)
        let changed = try #require(restored.indicatorFormats["^SAMPLE"])
        #expect(changed.name == "Local yield" && changed.unit == .points && changed.decimals == 3)
        #expect(IndicatorFormat(name: "x\u{202e}", unit: .percent, decimals: 2) == nil)
        #expect(IndicatorFormat(name: "", unit: .points, decimals: 9) == nil)
        #expect(throws: PositionFile.Issue.invalid) { try restored.setIndicator("^SAMPLE", unit: .percent, format: format) }
        try restored.replace([])
        #expect(throws: PositionFile.Issue.invalid) { try restored.setIndicator("^SAMPLE", unit: .basisPoints, format: format) }
        #expect(restored.indicators.isEmpty && restored.indicatorFormats.isEmpty)
    }

    @Test func yearWaitFollowsExchangeOpenAndNeverMasksStaleBars() throws {
        let model = try Watchlist.syntheticYearOpening()
        let quote = try #require(model.quotes["UP"])
        let stale = try #require(model.quotes["STALE"])
        let open = try Date("2026-01-02T14:30:00Z", strategy: .iso8601)
        let before = try #require(MarketMark(quote, tick: nil, now: open - 1, chinese: true))
        #expect(before.waitingLabel(.year) == "待开市")
        #expect(before.waitingLabel(.day) == nil)
        let first = try #require(MarketMark(quote, tick: nil, now: open))
        #expect(first.waitingLabel(.year) == "Awaiting quote")
        let missing = try #require(MarketMark(stale, tick: nil, now: open))
        #expect(missing.stale && missing.waitingLabel(.year) == nil)
        let after = try #require(MarketMark(quote, tick: nil, now: open + 7 * 3600))
        #expect(after.stale && after.waitingLabel(.year) == nil)
    }

    @Test func firstQuoteOfExchangeYearAndCompactDeltas() throws {
        let fetched = try Date("2025-12-31T21:30:00Z", strategy: .iso8601)
        let history = QuoteHistory(symbol: "UP", currency: "USD", timezone: "America/New_York",
            bars: [DailyPrice(day: "2025-12-30", close: 98), DailyPrice(day: "2025-12-31", close: 100)], fetchedAt: fetched)
        let holiday = try Date("2026-01-01T15:30:00Z", strategy: .iso8601)
        let pending = try #require(MarketMark(history, tick: nil, now: holiday))
        #expect(pending.awaitingYearQuote && !pending.stale)
        #expect(pending.percent(.year) == nil && pending.base(.day) == 98)
        #expect(MarketData.yearBase(history, at: holiday) == 100)
        let now = try Date("2026-01-02T15:30:00Z", strategy: .iso8601)
        let tick = IntradayQuote(symbol: "UP", currency: "USD", price: 100, timestamp: now, phase: .regular, base: 100)
        let live = try #require(MarketMark(history, tick: tick, now: now))
        #expect(!live.awaitingYearQuote && live.percent(.year) == 0)
        #expect(IndicatorUnit.percent.text(10, compactYear: true) == "+10.0%")
        #expect(IndicatorUnit.percent.text(-12.34, compactYear: true) == "-12.3%")
        #expect(IndicatorUnit.percent.text(9.45, compactYear: true) == "+9.45%")
        #expect(IndicatorUnit.percent.text(10) == "+10.00%")
        #expect(IndicatorUnit.points.text(12.34, compactYear: true) == "+12.34 pt")
        #expect(IndicatorUnit.basisPoints.text(15, compactYear: true) == "+15 bp")
    }

    @Test func minuteLinesRequireContiguousRegularSamplesFromTheSameRun() throws {
        let list = try Watchlist.syntheticBoardMinutes()
        let quote = try #require(list.quotes["AAPL"])
        var tick = try #require(list.ticks["AAPL"])
        let now = tick.timestamp
        let first = MinutePoint(time: now - 60, price: tick.price, run: 0)
        let last = MinutePoint(time: now, price: tick.price, run: 1)
        let gap = MinutePoint(time: now - 120, price: tick.price, run: 1)
        let prior = MinutePoint(time: now - 60, price: tick.price, run: 1)
        for start in [first, gap] {
            tick.minutes = [start, last]
            let mark = try #require(MarketMark(quote, tick: tick, now: now))
            #expect(mark.detail(.day) == nil)
        }
        tick.minutes = [prior, last]
        let valid = try #require(MarketMark(quote, tick: tick, now: now))
        guard case .line(let points) = valid.detail(.day) else { Issue.record("Expected regular minute line"); return }
        #expect(points.count == 2)
        if case .line = valid.detail(.year) { Issue.record("Minute line shown for YTD") }
        let daily = try #require(MarketMark(quote, tick: nil, now: now))
        #expect(daily.detail(.day) == nil)
    }

    @Test func indicatorDetailUsesOnlyTheInspectedSymbolsFormat() throws {
        let list = try Watchlist.syntheticIndicators()
        func detail(_ selected: String?) -> IndicatorReadout {
            IndicatorReadout(list: list, symbol: "^SAMPLE", inspecting: selected)
        }
        let index = detail("^SAMPLE")
        #expect(index.format?.name == "Demo Index")
        #expect(index.change(price: 103.125, base: 100) == "+3.125 pt")
        #expect(index.change(price: 103.125, base: nil) == "—")
        #expect(detail(nil).change(price: 110, base: 100) == "+10.00%")
        #expect(detail("BTC/USD").format == nil)
        try list.setIndicator("^SAMPLE", unit: .basisPoints)
        #expect(detail("^SAMPLE").change(price: 4.35, base: 4.20) == "+15 bp")
        try list.setIndicator("^SAMPLE", unit: nil)
        #expect(detail("^SAMPLE").unit == .percent)
        #expect(detail("^SAMPLE").format == nil)
    }

    @Test func minuteReadoutFollowsInspectedUnitAgainstTheChartsOwnBase() throws {
        let list = try Watchlist.syntheticIndicators()
        let start = try Date("2026-12-11T14:30:00Z", strategy: .iso8601)
        let minutes = [4.30, 4.35, 4.31].enumerated().map { MinutePoint(time: start + Double($0.offset) * 60, price: $0.element, run: 0) }
        let tick = IntradayQuote(symbol: "BTC/USD", currency: "USD", price: 4.31, timestamp: minutes[2].time, phase: .regular, base: 4.2, minutes: minutes)
        let cursor = try #require(tick.nearestMinute(to: start + 70))
        func change(_ price: Double, _ selected: String?, _ symbol: String = "BTC/USD") -> String {
            MinuteInspection.change(price, base: tick.base, readout: IndicatorReadout(list: list, symbol: symbol, inspecting: selected))
        }
        // Unit pinned without a saved format: basis points at the earlier cursor, a different value at the last bar.
        try list.setIndicator("BTC/USD", unit: .basisPoints)
        #expect(list.indicatorFormats["BTC/USD"] == nil && cursor.price == 4.35)
        #expect(change(cursor.price, "BTC/USD") == "+15 bp")
        #expect(change(tick.price, "BTC/USD") == "+11 bp")
        #expect(MinuteInspection.delta(cursor.price, base: tick.base, readout: IndicatorReadout(list: list, symbol: "BTC/USD", inspecting: "BTC/USD")) == 15)
        try list.setIndicator("BTC/USD", unit: .points)
        #expect(change(cursor.price, "BTC/USD") == "+0.15 pt")
        #expect(change(tick.base + 3.125, "^SAMPLE", "^SAMPLE") == "+3.125 pt")
        // Ordinary watchlist and the company drawer (no readout) keep percentages.
        #expect(change(cursor.price, nil) == "+3.57%")
        #expect(MinuteInspection.change(cursor.price, base: tick.base, readout: nil) == "+3.57%")
        #expect(MinuteInspection.change(cursor.price, base: 0, readout: nil) == "—")
    }

    @MainActor @Test func dailyHistoryReadoutUsesRawComparisonCloses() throws {
        let list = try Watchlist.syntheticIndicators()
        let fetched = try Date("2026-01-06T23:00:00Z", strategy: .iso8601)
        let year = DailyPrice(day: "2025-12-31", close: 4.20)
        let bars = [year, DailyPrice(day: "2026-01-02", close: 4.35), DailyPrice(day: "2026-01-06", close: 4.31)]
        func chart(_ rows: [DailyPrice], _ period: MarketPeriod) -> MarketHistory {
            MarketHistory(QuoteHistory(symbol: "ABC", currency: "USD", timezone: "America/New_York", bars: rows, fetchedAt: fetched),
                          period: period, now: fetched)
        }
        func change(_ history: MarketHistory, _ index: Int, _ base: DailyPrice?, _ selected: String?) -> String? {
            base.map { MinuteInspection.change(history.bars[index].close, base: $0.close, readout: IndicatorReadout(list: list, symbol: "^SAMPLE", inspecting: selected)) }
        }
        let ytd = chart(bars, .ytd)
        #expect(ytd.previousBar(at: 0) == year && ytd.periodBase == year && ytd.previousBar(at: 2) == nil)
        // Pinned unit and saved 3-decimal precision; the ordinary watchlist keeps the existing percent text.
        #expect(change(ytd, 1, ytd.periodBase, "^SAMPLE") == "+0.110 pt")
        let percent = try #require(ytd.change(at: 1))
        #expect(change(ytd, 1, ytd.periodBase, nil) == PriceChartFormat.percent(percent))
        try list.setIndicator("^SAMPLE", unit: .basisPoints)
        #expect(change(ytd, 0, ytd.previousBar(at: 0), "^SAMPLE") == "+15 bp")
        #expect(change(ytd, 1, ytd.previousBar(at: 1), "^SAMPLE") == "-4 bp")
        #expect(change(ytd, 1, ytd.periodBase, "^SAMPLE") == "+11 bp")
        // Without the prior year-end close YTD has no base and the first bar no prior close; other periods use the first bar.
        let missing = chart(Array(bars.dropFirst()), .ytd)
        #expect(missing.periodBase == nil && missing.previousBar(at: 0) == nil && missing.change(at: 1) == nil)
        #expect(chart(bars, .month).periodBase == year && change(chart(bars, .month), 2, year, "^SAMPLE") == "+11 bp")
    }

    @Test func chartReadoutsKeepIndicatorPrecisionAndCurrency() throws {
        let explicit = try #require(IndicatorFormat(name: "", unit: .points, decimals: 4))
        let zero = try #require(IndicatorFormat(name: "", unit: .percent, decimals: 0))
        #expect(PriceChartFormat.readout(12.5, currency: "USD", format: explicit) == "$12.5000")
        #expect(PriceChartFormat.readout(12.5, currency: "pt", format: explicit) == explicit.priceText(12.5))
        #expect(PriceChartFormat.readout(12.1, currency: "USD", format: zero) == "$12")
        #expect(PriceChartFormat.readout(12.5, currency: "USD", format: nil) == "$12.50")
        #expect(PriceChartFormat.readout(0.125, currency: "USD", format: nil) == "$0.1250")
    }

    @Test func boardPrecisionRespectsCurrencyInstrumentAndPinnedOverride() throws {
        func quote(_ symbol: String, _ currency: String) -> QuoteHistory {
            QuoteHistory(symbol: symbol, currency: currency, timezone: "UTC", bars: [], fetchedAt: .now)
        }
        let stock = quote("ABC", "USD")
        let yen = quote("ABC", "JPY")
        let format = try #require(IndicatorFormat(name: "", unit: .points, decimals: 3))
        #expect(stock.boardPrice(12.5, format: nil) == "12.50")
        #expect(stock.boardPrice(0.125, format: nil) == "0.1250")
        #expect(quote("ABC", "KRW").boardPrice(123, format: nil) == "123")
        #expect(yen.boardPrice(150, format: nil) == "150")
        #expect(yen.boardPrice(150.25, format: format) == "150.250")
        #expect(quote("USD/JPY", "JPY").boardPrice(150.25, format: nil) == "150.25")
        #expect(stock.boardPrice(0.0000123, format: nil) == "0.0000123")
    }

    @Test func unitsAndWidths() {
        #expect(IndicatorUnit.basisPoints.delta(price: 4.35, base: 4.2) == 15)
        #expect(IndicatorUnit.basisPoints.delta(price: 4.09, base: 4.2) == -11)
        #expect(IndicatorUnit.points.delta(price: 5012, base: 5000) == 12)
        #expect(IndicatorUnit.percent.delta(price: 125, base: 100) == 25)
        for unit in IndicatorUnit.allCases {
            #expect(unit.delta(price: 4, base: nil) == nil)
            #expect(unit.delta(price: .infinity, base: 3) == nil)
            #expect(unit.text(nil) == "—")
        }
        #expect(IndicatorStrip.Layout.choose(189) == .stacked)
        #expect(IndicatorStrip.Layout.choose(190) == .row)
        #expect(IndicatorStrip.Layout.choose(240) == .sparkline)
    }

    @Test func importedIndicatorsKeepOnlyConfirmedNewSymbols() throws {
        let input = #"{"macros":[{"symbol":"JPY=X"},{"symbol":"GC=F"},{"symbol":"ABC"},{"symbol":"XYZ"}]}"#
        var review = try PositionImport(Data(input.utf8))
        for i in 0...2 { review.select(i, enabled: true) }
        review.select(3, enabled: false)
        let existing = [Position(symbol: "ABC", shares: 1)]
        let plan = review.plan(existing: existing)
        #expect(plan.indicators == ["USD/JPY"])
        let model = Watchlist(file: nil, key: { nil })
        try model.replace(existing + plan.additions, pinning: plan.indicators)
        #expect(model.indicatorUnits == ["USD/JPY": .percent])
        #expect(model.positions.last?.shares == 0)
    }

    @Test func indicatorMetadataSurvivesReloadAndDeletionPrunesIt() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = Watchlist(file: file, key: { nil })
        let items = [Position(symbol: "ABC", shares: -1, cost: 11), Position(symbol: "^SAMPLE", shares: 0)]
        try model.replace(items)
        try model.setIndicator("^SAMPLE", unit: .points)
        try model.setIndicator("ABC", unit: .percent)
        let restored = Watchlist(file: file, key: { nil })
        #expect(restored.indicators == ["ABC", "^SAMPLE"])
        #expect(restored.positions == items)
        #expect(restored.indicatorUnits["^SAMPLE"] == .points)
        #expect(throws: PositionFile.Issue.invalid) { try restored.setIndicator("OTHER", unit: .points) }
        try restored.replace([items[1]])
        #expect(restored.indicators == ["^SAMPLE"])
        try restored.setIndicator("^SAMPLE", unit: nil)
        #expect(Watchlist(file: file, key: { nil }).indicators.isEmpty)
    }

    @Test func temporaryInspectionPreservesGroupAndResumesRotation() throws {
        let model = try Watchlist.syntheticIndicators()
        var selection = MarketSelection()
        selection.show(.stocks)
        selection.focus("AAPL")
        selection.inspect("^SAMPLE")
        #expect(selection.selected == "AAPL")
        #expect(!selection.members(model.positions, quotes: model.quotes).contains { $0.symbol == "^SAMPLE" })
        selection.rotate(in: [], current: selection.indicator)
        #expect(selection.indicator == nil && selection.selected == "AAPL")
        selection.inspect("EUR/USD")
        selection.rotate(in: ["MSFT", "AAPL"], current: selection.indicator)
        #expect(selection.indicator == nil && selection.selected == "MSFT")
        selection.inspect("BTC/USD")
        selection.show(.indices)
        #expect(selection.indicator == nil)
    }
}
