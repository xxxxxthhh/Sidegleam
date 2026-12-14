import Foundation
import Testing
@testable import Sidegleam

struct MarketHistoryTests {
    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    private func series(_ bars: [DailyPrice], zone: String = "America/New_York") -> QuoteHistory {
        QuoteHistory(symbol: "ABC", currency: "USD", timezone: zone, bars: bars, fetchedAt: date("2026-01-06T23:00:00Z"))
    }

    @Test func yearPeakExcludesPriorBaseAndValidatesRegularQuote() throws {
        let anchor = DailyPrice(day: "2025-12-31", close: 300)
        let first = DailyPrice(day: "2026-01-02", close: 95, high: 125, low: 90)
        let last = DailyPrice(day: "2026-01-06", close: 100, high: 110, low: 92)
        let q = series([anchor, first, last])
        let now = date("2026-01-07T15:35:00Z")
        func peak(_ price: Double, age: TimeInterval = 0, phase: TradingPhase = .regular) throws -> MarketHistory.YearPeak {
            let tick = IntradayQuote(symbol: "ABC", currency: "USD", price: price, timestamp: now - age, phase: phase, base: 100)
            return try #require(MarketHistory.YearPeak(q, now: now, tick: tick))
        }
        let decline = try peak(112.5)
        #expect(decline.regular && decline.high == 125 && abs(decline.fromHigh + 10) < 0.0001)
        let record = try peak(150)
        #expect(record.high == 150 && record.fromHigh == 0)
        let stale = try peak(150, age: 1201)
        #expect(!stale.regular && abs(stale.fromHigh + 20) < 0.0001)
        #expect(try peak(150, phase: .afterHours).high == 125)
        let partial = series([anchor, first, DailyPrice(day: last.day, close: 100)])
        let fallback = try #require(MarketHistory.YearPeak(partial, now: now, tick: nil))
        #expect(!fallback.usesRanges && fallback.high == 100)
        #expect(MarketHistory.YearPeak(series([anchor]), now: now, tick: nil) == nil)
        #expect(MarketHistory.YearPeak(series([first, last]), now: now, tick: nil) == nil)
    }

    @Test func inspectionUsesPreviousAvailableCloseOutsideVisibleDates() throws {
        let bars = [DailyPrice(day: "2025-12-31", close: 80), DailyPrice(day: "2026-01-02", close: 100),
                    DailyPrice(day: "2026-01-05", close: .nan), DailyPrice(day: "2026-01-06", close: 90)]
        let q = series(bars)
        let chart = MarketHistory(q, period: .ytd, now: q.fetchedAt)
        let first = try #require(chart.previousChange(at: 0))
        #expect(first.day == "2025-12-31" && first.percent == 25)
        let second = try #require(chart.previousChange(at: 1))
        #expect(second.day == "2026-01-02" && abs(second.percent + 10) < 0.001)
        #expect(chart.change(at: 1) == 12.5)
        #expect(chart.previousChange(at: -1) == nil)
        #expect(chart.previousChange(at: 2) == nil)
        #expect(chart.step(from: nil, forward: true) == "2026-01-02")
        #expect(chart.step(from: "2026-01-02", forward: true) == "2026-01-06")
        #expect(chart.step(from: "2026-01-06", forward: true) == "2026-01-06")
        #expect(chart.step(from: "2026-01-06", forward: false) == "2026-01-02")
        let full = MarketHistory(q, period: .month, now: q.fetchedAt)
        #expect(full.previousChange(at: 0) == nil)
        #expect(MarketHistory(series([]), period: .month, now: q.fetchedAt).step(from: nil, forward: false) == nil)
    }

    @MainActor @Test func syntheticEquitiesSkipExchangeHolidays() throws {
        let watch = try Watchlist.synthetic()
        let sample = try #require(watch.quotes["AAPL"])
        let calendar = try #require(MarketCalendar(sample))
        let chart = MarketHistory(sample, period: .ytd, now: sample.fetchedAt)
        #expect(chart.anchor?.day == "2025-12-31")
        #expect(chart.bars.first?.day == "2026-01-02")
        #expect(chart.bars.allSatisfy { bar in
            guard let day = ISO8601DateFormatter().date(from: bar.day + "T17:00:00Z") else { return false }
            return calendar.hours(on: day) != nil
        })
    }

    @Test func exchangeMidnightAndPriorCloseAreIndependent() throws {
        let bars = [DailyPrice(day: "2025-12-31", close: 80), DailyPrice(day: "2026-01-02", close: 100)]
        let q = series(bars)
        let midnight = date("2026-01-01T04:59:59Z")
        #expect(MarketHistory.window(q, period: .ytd, now: midnight) == [bars[0]])
        #expect(MarketHistory.window(q, period: .ytd, now: midnight + 1).isEmpty)
        let one = MarketHistory(q, period: .ytd, now: q.fetchedAt)
        #expect(one.bars == [bars[1]])
        #expect(one.anchor?.day == "2025-12-31")
        #expect(one.change(at: 0) == 25)
        #expect(one.change(at: 1) == nil)
        let missing = MarketHistory(series([bars[1]]), period: .ytd, now: q.fetchedAt)
        #expect(missing.change(at: 0) == nil)
        #expect(missing.high?.value == 100)
        #expect(!missing.usesRanges)
    }

    @Test func calendarMonthsIncludeLeapDayAndExcludeFutureRows() {
        let days = ["2023-08-30", "2023-08-31", "2024-02-28", "2024-02-29", "2024-08-31", "2024-09-01"]
        let q = series(days.map { DailyPrice(day: $0, close: 1) }, zone: "Asia/Tokyo")
        let now = date("2024-08-30T15:00:00Z")
        #expect(MarketHistory.window(q, period: .halfYear, now: now).map(\.day) == ["2024-02-29", "2024-08-31"])
        #expect(MarketHistory.window(q, period: .year, now: now).map(\.day) == Array(days[1...4]))
        #expect(MarketHistory.window(q, period: .sessions252, now: now).count == 5)
    }

    @Test func earliestRangeWinsAndMixedHistoryUsesOnlyCloses() throws {
        let a = DailyPrice(day: "2026-01-02", close: 98, high: 120, low: 80)
        let b = DailyPrice(day: "2026-01-05", close: 102, high: 120, low: 85)
        let q = series([a, b])
        let view = MarketHistory(q, period: .quarter, now: q.fetchedAt)
        #expect(view.usesRanges)
        #expect(view.high?.day == a.day)
        #expect(view.low?.value == 80)
        let gap = try #require(view.fromHigh)
        #expect(abs(gap + 15) < 0.00001)
        let old = try JSONDecoder().decode(DailyPrice.self, from: Data(#"{"day":"2026-01-06","close":99}"#.utf8))
        let mixed = MarketHistory(series([a,b,old]), period: .quarter, now: q.fetchedAt)
        #expect(!mixed.usesRanges)
        #expect(mixed.high?.value == 102)
        #expect(mixed.low?.value == 98)
    }

    @Test func openMustBeInsideRangeAndCloseOnlyCachesStillWork() throws {
        var bar = DailyPrice(day: "2026-01-05", close: 100, high: 110, low: 90)
        for bad: Double in [0, 89.99, 110.01, .nan, .infinity] {
            bar.open = bad
            #expect(bar.candleOpen == nil)
            #expect(bar.hasRange)
        }
        for value: Double in [90, 100, 110] {
            bar.open = value
            #expect(bar.candleOpen == value)
        }
        let old = try JSONDecoder().decode(DailyPrice.self, from: Data(#"{"day":"2025-12-31","close":95}"#.utf8))
        let q = series([old, bar])
        let short = MarketHistory(q, period: .ytd, now: q.fetchedAt)
        let long = MarketHistory(q, period: .year, now: q.fetchedAt)
        #expect(short.resolvedStyle(.candles) == .candles)
        #expect(short.anchor?.close == 95)
        #expect(long.missingCandles == 1)
        #expect(long.resolvedStyle(.candles) == .line)
        #expect(long.resolvedStyle(.step) == .step)
        #expect(long.bars.count == 2)
    }

    @MainActor @Test func sampleSupportsCandleAndStepLayouts() throws {
        let list = try Watchlist.synthetic()
        let quote = try #require(list.quotes["NVDA"])
        let chart = MarketHistory(quote, period: .halfYear, now: quote.fetchedAt)
        #expect(chart.resolvedStyle(.candles) == .candles)
        #expect(chart.bars.contains { ($0.open ?? 0) > $0.close })
        #expect(chart.bars.contains { ($0.open ?? .infinity) < $0.close })
    }

    @Test func dailyProviderAcceptsNumbersAndDropsContradictoryRanges() async throws {
        let api = WebClient { request in
            let data = Data("""
            {"status":"ok","meta":{"symbol":"ABC","currency":"USD","exchange_timezone":"America/New_York"},
             "values":[{"datetime":"2026-01-02","close":100,"high":"102.5","low":99,"open":"99.25"},
                       {"datetime":"2026-01-05","close":101,"high":100,"low":"90","open":95},
                       {"datetime":"2026-01-06","close":99,"high":"nan","low":91,"open":"nan"}]}
            """.utf8)
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            return (data, response)
        }
        let quote = try await MarketData.fetch(symbol: "ABC", apiKey: "fixture", client: api)
        #expect(quote.bars.first?.candleOpen == 99.25)
        #expect(quote.bars.dropFirst().allSatisfy { $0.open == nil })
        #expect(quote.bars.first?.high == 102.5)
        #expect(quote.bars.first?.low == 99)
        #expect(quote.bars.dropFirst().allSatisfy { $0.high == nil && $0.low == nil })
        #expect(try JSONDecoder().decode([DailyPrice].self, from: JSONEncoder().encode(quote.bars)) == quote.bars)
    }
}
