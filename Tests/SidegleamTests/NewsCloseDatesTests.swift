import Foundation
import Testing
@testable import Sidegleam

// Synthetic offline fixtures only (reused from Watchlist.syntheticHongKongDaily / syntheticTokyoDaily); no network.
// News-layer contract: NewsMarket.move takes percent and both exchange-local close dates from the same
// MarketData.confirmedCloseDays pair, and NewsMarket.detail (ticker tooltip and VoiceOver hint) names them prior → latest,
// keeps a valid tick's session and delay, marks an expired-tick fallback and names no date without a change.
// Hong Kong is UTC+8 (16:11 = 08:11Z, half day 12:11 = 04:11Z); Tokyo is UTC+9 (09:00 = 00:00Z, lunch 11:30–12:30 =
// 02:30–03:30Z, close confirmed 15:31 = 06:31Z). The underlying calendars are covered by HongKongDailyTests and TokyoDailyTests.
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
private func near(_ value: Double?, _ expected: Double) -> Bool { value.map { abs($0 - expected) < 1e-9 } ?? false }
private func history(_ symbol: String, _ bars: [DailyPrice], fetched: String, zone: String, currency: String,
                     type: String? = "Common Stock") -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: bars, fetchedAt: at(fetched), instrumentType: type)
}
/// Asserts a daily move with both dates, the same-pair percent, and dated bilingual detail.
private func expectDaily(_ market: NewsMarket, _ symbol: String, _ now: Date, _ previous: String, _ latest: String, _ percent: Double,
                         sourceLocation: SourceLocation = #_sourceLocation) {
    let move = market.move(symbol, at: now)
    #expect(move?.phase == nil && move?.previousCloseDay == previous && move?.closeDay == latest, "\(symbol)", sourceLocation: sourceLocation)
    #expect(near(move?.percent, percent), "\(symbol): \(String(describing: move?.percent))", sourceLocation: sourceLocation)
    let warning = market.warning(symbol, move: move, at: now)
    let zh = NewsMarket.detail(move, warning: warning, chinese: true), en = NewsMarket.detail(move, warning: warning, chinese: false)
    #expect(zh.contains("前收日 \(previous)，最新确认收盘日 \(latest)（交易所当地日期）") && zh.contains("不能归因于该新闻"), "\(zh)",
            sourceLocation: sourceLocation)
    #expect(en.contains("Previous close \(previous), latest confirmed close \(latest) (exchange-local dates)") && en.contains("cannot be attributed to this news"), "\(en)",
            sourceLocation: sourceLocation)
}
/// Asserts no move, the unverified warning and undated detail.
private func expectUnverified(_ market: NewsMarket, _ symbol: String, _ now: Date, sourceLocation: SourceLocation = #_sourceLocation) {
    let move = market.move(symbol, at: now)
    let warning = market.warning(symbol, move: move, at: now)
    #expect(move == nil && warning == .unverified, "\(symbol)", sourceLocation: sourceLocation)
    #expect(NewsMarket.detail(move, warning: warning, chinese: true) == "行情未核实，不显示涨跌。", sourceLocation: sourceLocation)
    #expect(NewsMarket.detail(move, warning: warning, chinese: false) == "Quote unverified. No change shown.", sourceLocation: sourceLocation)
}

@MainActor struct NewsCloseDatesTests {
    @Test func hongKongNewsDatesFollowAuctionConfirmationHolidaysAndYearEnd() throws {
        let scenes = try Watchlist.syntheticHongKongDaily()
        func market(_ index: Int) -> NewsMarket { NewsMarket(quotes: scenes[index].list.quotes) }
        // Ordinary 16:11: 1/2 against the 2025-12-31 half day past the 1/1 placeholder; 16:10:59 and a missing 12/31 get none.
        expectDaily(market(0), "FULL.HK", scenes[0].now, "2025-12-31", "2026-01-02", 2)
        expectUnverified(market(0), "EARLY.HK", scenes[0].now)
        expectUnverified(market(0), "GAP.HK", scenes[0].now)
        // After Lunar New Year: 2/20 against the 2/16 half day past the 2/17–2/19 placeholders.
        expectDaily(market(1), "SPRING.HK", scenes[1].now, "2026-02-16", "2026-02-20", 2)
        // During the closure, trailing placeholders are skipped: 2/13 → 2/16 stays.
        let spring = try #require(scenes[1].list.quotes["SPRING.HK"])
        let held = history("SPRING.HK", Array(spring.bars.prefix(4)), fetched: "2026-02-18T03:00:00Z", zone: "Asia/Hong_Kong", currency: "HKD")
        expectDaily(NewsMarket(quotes: ["SPRING.HK": held]), "SPRING.HK", at("2026-02-18T04:00:00Z"), "2026-02-13", "2026-02-16",
                    (61.0 / 60 - 1) * 100)
        // Christmas Eve half day: confirmed from 12:11, not at 12:10:59.
        expectDaily(market(2), "HALF.HK", scenes[2].now, "2026-12-23", "2026-12-24", 1)
        let half = try #require(scenes[2].list.quotes["HALF.HK"])
        let early = history("HALF.HK", half.bars, fetched: "2026-12-24T04:10:59Z", zone: "Asia/Hong_Kong", currency: "HKD")
        expectUnverified(NewsMarket(quotes: ["HALF.HK": early]), "HALF.HK", scenes[2].now)
        // 2027 opens against the 2026-12-31 half day past the 2027-01-01 placeholder.
        expectDaily(market(3), "NEXT.HK", scenes[3].now, "2026-12-31", "2027-01-04", 2)
    }

    @Test func tokyoNewsAcrossYearsLunchAndTickStates() throws {
        let scenes = try Watchlist.syntheticTokyoDaily()
        let market = NewsMarket(quotes: scenes[0].list.quotes)
        expectDaily(market, "FULL.T", scenes[0].now, "2025-12-30", "2026-01-05", (2_490.0 / 2_430 - 1) * 100)
        expectUnverified(market, "EARLY.T", scenes[0].now)
        expectDaily(NewsMarket(quotes: scenes[1].list.quotes), "NEXT.T", scenes[1].now, "2026-12-30", "2027-01-04", 2)
        expectDaily(NewsMarket(quotes: scenes[2].list.quotes), "GOLD.T", scenes[2].now, "2026-05-01", "2026-05-07", 2)

        // 2026-01-06 against the confirmed 1/5 close of 2,490.
        let full = try #require(scenes[0].list.quotes["FULL.T"])
        func ticked(_ time: String, delay: TimeInterval = 0) -> NewsMarket {
            NewsMarket(quotes: ["FULL.T": full], ticks: ["FULL.T": IntradayQuote(symbol: "FULL.T", currency: "JPY", price: 2_540,
                timestamp: at(time), phase: .regular, base: 2_490, declaredDelay: delay)])
        }
        // Valid tick: session and delay, no close date.
        for (live, delay, zh, en) in [(ticked("2026-01-06T01:00:00Z"), 0.0, "分时行情（交易中），相对参考收盘价。", "Intraday quote (Market open) vs the reference close."),
                                      (ticked("2026-01-06T00:50:00Z", delay: 900), 900, "分时行情（交易中），相对参考收盘价，报价延迟 15 分钟。",
                                       "Intraday quote (Market open) vs the reference close, delayed 15 min.")] {
            let now = at("2026-01-06T01:05:00Z")
            let move = try #require(live.move("FULL.T", at: now), "\(delay)")
            #expect(move.phase == .regular && move.delay == delay && move.closeDay == nil && move.previousCloseDay == nil)
            #expect(near(move.percent, (2_540.0 / 2_490 - 1) * 100) && live.warning("FULL.T", move: move, at: now) == nil)
            let zhDetail = NewsMarket.detail(move, warning: nil, chinese: true), enDetail = NewsMarket.detail(move, warning: nil, chinese: false)
            #expect(zhDetail.hasPrefix(zh) && zhDetail.contains("不能归因于该新闻") && !zhDetail.contains("20"), "\(zhDetail)")
            #expect(enDetail.hasPrefix(en) && !enDetail.contains("20"), "\(enDetail)")
        }
        // Expired one second past 1,200 s: falls back only to the confirmed pair, labelled as such.
        let expired = ticked("2026-01-06T01:00:00Z")
        let staleNow = at("2026-01-06T01:20:01Z")
        expectDaily(expired, "FULL.T", staleNow, "2025-12-30", "2026-01-05", (2_490.0 / 2_430 - 1) * 100)
        let fallback = expired.move("FULL.T", at: staleNow)
        #expect(expired.warning("FULL.T", move: fallback, at: staleNow) == .expired)
        #expect(NewsMarket.detail(fallback, warning: .expired, chinese: true).hasPrefix("分时已过期，改用已确认日线收盘。"))
        #expect(NewsMarket.detail(fallback, warning: .expired, chinese: false).hasPrefix("Tick expired. Showing confirmed daily closes."))
        // Expired without a confirmed pair (1/5 retrieved at 15:30:59): no change and no date.
        let unsettled = history("FULL.T", full.bars, fetched: "2026-01-05T06:30:59Z", zone: "Asia/Tokyo", currency: "JPY")
        let bare = NewsMarket(quotes: ["FULL.T": unsettled], ticks: expired.ticks)
        #expect(bare.move("FULL.T", at: staleNow) == nil && bare.warning("FULL.T", move: nil, at: staleNow) == .expired)
        #expect(NewsMarket.detail(nil, warning: .expired, chinese: true) == "分时已过期，缺少可核实的两次收盘价。")
        // Lunch break: the morning tick no longer counts and the confirmed pair shows without an expiry warning.
        let lunchNow = at("2026-01-06T03:00:00Z")
        let morning = ticked("2026-01-06T02:20:00Z")
        expectDaily(morning, "FULL.T", lunchNow, "2025-12-30", "2026-01-05", (2_490.0 / 2_430 - 1) * 100)
        #expect(morning.warning("FULL.T", move: morning.move("FULL.T", at: lunchNow), at: lunchNow) == nil)
    }

    /// Raw headline → NewsCompany.symbols → NewsMarket for DeskBoard's numeric Tokyo defaults. Digit-code copies of the
    /// syntheticTokyoDaily NEXT.T (2026-12-30 → 2027-01-04) and GOLD.T (2026-05-01 → 2026-05-07) histories; the fixture is untouched.
    @Test func numericTokyoHeadlineCodesReachDatedCloses() throws {
        let scenes = try Watchlist.syntheticTokyoDaily()
        func copy(_ from: String, _ scene: Int, as symbol: String) throws -> QuoteHistory {
            let source = try #require(scenes[scene].list.quotes[from])
            return QuoteHistory(symbol: symbol, currency: source.currency, timezone: source.timezone, bars: source.bars,
                                fetchedAt: source.fetchedAt, instrumentType: source.instrumentType)
        }
        let market = NewsMarket(quotes: ["9984.T": try copy("NEXT.T", 1, as: "9984.T"), "8035.T": try copy("GOLD.T", 2, as: "8035.T")])
        func member(_ title: String) -> NewsRankedMember {
            NewsRankedMember(item: NewsItem(id: title, sourceID: "source", sourceTitle: "News", title: title, link: "https://example.org/a",
                                            published: scenes[2].now, snippet: "6857.T", discoveredAt: scenes[2].now))
        }
        let event = NewsRankedEvent(id: "tokyo#1", batchID: "tokyo", title: "$6146.T generated", importance: .high,
                                    members: [member("软银集团（9984.T）跨年后上涨。"), member("东京电子 $8035.T 黄金周后走高."),
                                              member("（TSE：9984） 9984 2330.TW")],
                                    rankedAt: scenes[2].now, model: "fixture", batchStartedAt: scenes[2].now)
        // Only original member titles count: the generated title and snippet add nothing; 9984:TSE and 2330.TW stay separate.
        #expect(NewsCompany.symbols(event) == ["2330.TW", "8035.T", "9984.T", "9984:TSE"])
        expectDaily(market, "9984.T", scenes[1].now, "2026-12-30", "2027-01-04", 2)
        expectDaily(market, "8035.T", scenes[2].now, "2026-05-01", "2026-05-07", 2)
        #expect(market.move("9984:TSE", at: scenes[1].now) == nil && market.warning("9984:TSE", move: nil, at: scenes[1].now) == nil)
        // Taiwan headline codes are recognized; with no cached 2330.TW history in this market there is no dated change.
        // Cached Taipei equities get dated closes from the TWSE table (TaipeiDailyTests).
        #expect(market.move("2330.TW", at: scenes[1].now) == nil && market.warning("2330.TW", move: nil, at: scenes[1].now) == nil)
        let links = NewsChartLinks(positions: [Position(symbol: "9984.T", shares: 0), Position(symbol: "8035.T", shares: 100)], open: { _ in })
        #expect(links.symbols(NewsCompany.symbols(event)) == ["8035.T", "9984.T"])
    }

    @Test func indicesAndUncoveredYearsShowNoDatedChange() {
        let hkIndex = history("^HSI", [bar("2026-12-22", 20_000), bar("2026-12-23", 20_100)], fetched: "2026-12-23T08:11:00Z",
                              zone: "Asia/Hong_Kong", currency: "HKD", type: "Index")
        let tokyoIndex = history("^N225", [bar("2026-04-30", 38_000), bar("2026-05-01", 38_100)], fetched: "2026-05-01T06:31:00Z",
                                 zone: "Asia/Tokyo", currency: "JPY", type: nil)
        let indices = NewsMarket(quotes: ["^HSI": hkIndex, "^N225": tokyoIndex])
        for (symbol, now) in [("^HSI", at("2026-12-23T09:00:00Z")), ("^N225", at("2026-05-01T07:00:00Z"))] {
            #expect(indices.move(symbol, at: now) == nil && indices.warning(symbol, move: nil, at: now) == nil, "\(symbol)")
            #expect(NewsMarket.detail(nil, warning: nil, chinese: true).isEmpty)
        }
        // Tokyo 2028 has no JPX table: no pair, unverified, undated.
        let later = history("7203", [bar("2028-01-05", 3_000), bar("2028-01-06", 3_030)], fetched: "2028-01-06T06:31:00Z",
                            zone: "Asia/Tokyo", currency: "JPY")
        expectUnverified(NewsMarket(quotes: ["7203": later]), "7203", at("2028-01-06T07:00:00Z"))
    }
}
