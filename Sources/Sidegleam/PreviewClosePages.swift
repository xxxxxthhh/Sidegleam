import SwiftUI

@MainActor extension PreviewPages {
    /// Daily-close previews per exchange: portfolio, close pair, year views and daily bars; `nil` for other pages.
    func closePage(_ name: String) -> AnyView? {
        switch name {
        case "portfolio-overnight":
            // Real Holdings table (Intraday estimate on) on the synthetic overnight-across-midnight watchlist: QZNT trades on the
            // delayed overnight feed Sunday 2026-12-13 23:55 ET, viewed Monday 00:10 ET, beside a daily-only QZDL lot. The QZNT
            // row names trading day 2026-12-14 and the 15-minute delay; hover adds the trade time and zone and the Friday
            // 12-11 base close. Coverage reads 1/2, close dates stay 12-11 and NAV keeps daily bars. With the estimate off,
            // once the tick expires or with a changed base the model accepts no tick, so the row shows no overnight tag.
            let model = try! Watchlist.syntheticOvernightDates()
            guard let history = model.quotes["QZNT"], let tick = model.ticks["QZNT"] else {
                preconditionFailure("portfolio-overnight fixture lost QZNT")
            }
            let now = history.fetchedAt
            let daily = QuoteHistory(symbol: "QZDL", currency: "USD", timezone: "America/New_York",
                                     bars: [DailyPrice(day: "2026-12-10", close: 40), DailyPrice(day: "2026-12-11", close: 41.5)], fetchedAt: now)
            let rows = model.positions + [Position(symbol: "QZDL", shares: 20, cost: 38)]
            let quotes = model.quotes.merging(["QZDL": daily]) { current, _ in current }
            let active = model.activeTicks(at: now)
            func accepted(_ ticks: [String: IntradayQuote], at time: Date) -> IntradayQuote? {
                PortfolioAnalysis(positions: rows, quotes: quotes, period: .all, benchmarkSymbol: nil, ticks: ticks, now: time)
                    .segments.first?.instruments.first(where: { $0.symbol == "QZNT" })?.tick
            }
            let rebased = IntradayQuote(symbol: "QZNT", currency: "USD", price: tick.price, timestamp: tick.timestamp,
                                        phase: .overnight, base: 100, declaredDelay: tick.declaredDelay)
            let live = PortfolioAnalysis(positions: rows, quotes: quotes, period: .all, benchmarkSymbol: nil, ticks: active, now: now)
            guard Set(active.keys) == ["QZNT"], let segment = live.segments.first, segment.currency == "USD",
                  segment.instruments.map(\.symbol) == ["QZDL", "QZNT"],
                  segment.instruments.filter({ $0.tick != nil }).map(\.symbol) == ["QZNT"],
                  let priced = accepted(active, at: now), priced.phase == .overnight, priced.declaredDelay == 900,
                  OvernightDates.resolve(validated: priced, history: history, at: now)
                      == OvernightDates(traded: "2026-12-13 23:55", zone: "EST", session: "2026-12-14", baseClose: "2026-12-11"),
                  segment.latestDays == ["2026-12-11"],
                  accepted([:], at: now) == nil, accepted(model.ticks, at: tick.timestamp + 2101) == nil,
                  accepted(["QZNT": rebased], at: now) == nil else {
                preconditionFailure("portfolio-overnight fixture no longer prices QZNT from the 12-14 overnight tick against 12-11")
            }
            return AnyView(PortfolioView(chinese: chinese, positions: rows, quotes: quotes, intraday: active, now: now,
                                         initialEstimate: true, previewTable: true))
        case "portfolio-shanghai":
            // Synthetic Shanghai 2026 holdings after the Spring Festival closure, viewed 2026-02-24 15:30 local. Every listing
            // carries extreme weekend and closure placeholders (2/14, 2/16, 2/17, 2/20) and a 2/25 row after today. Valuation,
            // gain, NAV and the stock benchmark use only verified sessions; 2025 rows stay as supplied.
            let zone = "Asia/Shanghai"
            let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
            let now = instant("2026-02-24T07:30:00Z")
            let intradayNow = instant("2026-02-24T06:00:00Z")
            func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
            let placeholders = [bar("2026-02-14", 1_000_000), bar("2026-02-16", 0.01), bar("2026-02-17", 1_000_000), bar("2026-02-20", 0.01)]
            func listing(_ symbol: String, _ real: [(String, Double)], reopen: Double?, fetched: Date) -> QuoteHistory {
                var bars: [DailyPrice] = real.map { bar($0.0, $0.1) }
                bars += placeholders
                if let reopen { bars.append(bar("2026-02-24", reopen)) }
                bars.append(bar("2026-02-25", 88_888))
                return QuoteHistory(symbol: symbol, currency: "CNY", timezone: zone, bars: bars, fetchedAt: fetched)
            }
            func book(fetched: Date, intraday: Bool) -> [String: QuoteHistory] {
                let rows: [String: ([(String, Double)], Double?)] = [
                    "LONG.SH": ([("2025-12-31", 97), ("2026-02-11", 98.6), ("2026-02-12", 99.2), ("2026-02-13", 99.8)], intraday ? 101 : 101.5),
                    "SHORT.SH": ([("2025-12-31", 106), ("2026-02-11", 105.5), ("2026-02-12", 104.8), ("2026-02-13", 104)], 102),
                    "BENCH.SH": ([("2025-12-31", 50), ("2026-02-11", 51), ("2026-02-12", 51.5), ("2026-02-13", 52)], 53),
                    "ONLY.SH": ([], nil),
                    "BAD.SH": ([("2026-02-13", 20)], 0),
                ]
                return rows.reduce(into: [:]) { result, row in
                    result[row.key] = listing(row.key, row.value.0, reopen: row.value.1, fetched: fetched)
                }
            }
            let quotes = book(fetched: instant("2026-02-24T07:01:00Z"), intraday: false)
            let intradayQuotes = book(fetched: intradayNow - 30, intraday: true)
            // Two long lots of one symbol, a short lot and a zero-unit stock benchmark; ONLY.SH has placeholders only and
            // BAD.SH has an invalid real 2/24 close, so both stay in CNY without a valuation (never zero, never 2/13).
            let lots = [Position(symbol: "LONG.SH", shares: 200, cost: 95), Position(symbol: "LONG.SH", shares: 100, cost: 99),
                        Position(symbol: "SHORT.SH", shares: -100, cost: 105), Position(symbol: "BENCH.SH", shares: 0)]
            let all = lots + [Position(symbol: "ONLY.SH", shares: 50, cost: 10), Position(symbol: "BAD.SH", shares: 10, cost: 18)]
            let tick = IntradayQuote(symbol: "LONG.SH", currency: "CNY", price: 100.6, timestamp: intradayNow - 60, phase: .regular, base: 99.8)
            let near = { (value: Double?, expected: Double) in value.map { abs($0 - expected) < 1e-6 } ?? false }
            let full = PortfolioAnalysis(positions: lots, quotes: quotes, period: .all, benchmarkSymbol: "BENCH.SH", now: now)
            let overview = PortfolioAnalysis.snapshot(positions: all, quotes: quotes, now: now)
            let live = PortfolioAnalysis.snapshot(positions: lots, quotes: intradayQuotes, ticks: ["LONG.SH": tick], now: intradayNow)
            let liveNAV = PortfolioAnalysis(positions: lots, quotes: intradayQuotes, period: .all, benchmarkSymbol: nil,
                                            ticks: ["LONG.SH": tick], now: intradayNow)
            let dailyNAV = PortfolioAnalysis(positions: lots, quotes: intradayQuotes, period: .all, benchmarkSymbol: nil, now: intradayNow)
            // Overview markets card: an invalid latest real close and a placeholder-only series are neither priced nor stale,
            // with or without the daily-shanghai listings (FULL, GAP pass; LATE, EARLY, AHEAD are stale).
            let bookStatus = Overview.quoteStatus(quotes.values, at: now)
            let daily = try! Watchlist.syntheticShanghaiDaily()
            precondition(daily.now == now, "portfolio-shanghai and daily-shanghai must share the 2026-02-24 15:30 clock")
            let mixedStatus = Overview.quoteStatus(Array(daily.list.quotes.values) + [quotes["ONLY.SH"]!, quotes["BAD.SH"]!], at: now)
            let badTick = IntradayQuote(symbol: "BAD.SH", currency: "CNY", price: 20.4, timestamp: intradayNow - 60, phase: .regular, base: 20)
            let longCard = Overview.cardMark(quotes["LONG.SH"]!, tick: nil, count: 21, at: now)
            let badLive = Overview.cardMark(intradayQuotes["BAD.SH"]!, tick: badTick, count: 21, at: intradayNow)
            func points(_ analysis: PortfolioAnalysis) -> [Double] {
                guard let history = analysis.segments.first?.history, case .available(let simulation) = history else { return [] }
                return simulation.points.map(\.index)
            }
            guard full.segments.count == 1, let segment = full.segments.first, segment.currency == "CNY",
                  near(segment.netValue, 20_250), near(segment.gain, 1_850), near(segment.grossValue, 40_650),
                  segment.latestDays == ["2026-02-24"],
                  case .available(let nav) = segment.history, nav.benchmarkIssue == nil,
                  nav.points.map(\.day) == ["2025-12-31", "2026-02-11", "2026-02-12", "2026-02-13", "2026-02-24"],
                  near(nav.points.last?.index, 20_250 / 18_500 * 100), near(nav.points.last?.benchmarkIndex, 106),
                  overview.segments.count == 1, overview.unassigned.isEmpty, let card = overview.segments.first,
                  card.currency == "CNY", near(card.netValue, 20_250), near(card.gain, 1_850), card.holdings.count == 5,
                  card.holdings.filter({ $0.marketValue == nil }).map(\.position.symbol).sorted() == ["BAD.SH", "ONLY.SH"],
                  card.latestDays == ["2026-02-24"],
                  tick.valid(for: intradayQuotes["LONG.SH"]!, at: intradayNow), let liveCard = live.segments.first,
                  near(liveCard.netValue, 300 * 100.6 - 100 * 102), near(liveCard.gain, 200 * 5.6 + 100 * 1.6 + 300),
                  points(liveNAV).count == 5, points(liveNAV) == points(dailyNAV),
                  MarketData.displayHistory(quotes["LONG.SH"]!, at: now).bars.map(\.day)
                    == ["2025-12-31", "2026-02-11", "2026-02-12", "2026-02-13", "2026-02-24"],
                  bookStatus.priced == 3, bookStatus.stale == 3, bookStatus.unknown == 0,
                  mixedStatus.priced == 5, mixedStatus.stale == 3, mixedStatus.unknown == 0,
                  Overview.cardMark(quotes["BAD.SH"]!, tick: nil, count: 21, at: now) == nil,
                  Overview.cardMark(quotes["ONLY.SH"]!, tick: nil, count: 21, at: now) == nil,
                  longCard?.price == 101.5, longCard?.day == "2026-02-24", longCard?.bars.count == 5,
                  badTick.valid(for: intradayQuotes["BAD.SH"]!, at: intradayNow),
                  badLive?.price == 20.4, badLive?.day == nil, badLive?.bars.map(\.day) == ["2026-02-13"] else {
                preconditionFailure("portfolio-shanghai fixture no longer yields CNY 20,250 / +1,850, a 12/31 → 2/24 NAV, missing ONLY.SH and BAD.SH marks, a tick-only intraday mark, Overview counts 3/3/0 and 5/3/0, or no-quote cards for ONLY.SH and BAD.SH")
            }
            // NAV axis: five plotted dates, sparse labels by real date distance (first and last kept, 2/12 and 2/13 dropped).
            precondition(nav.points.count == 5 && PortfolioView.axisDates(nav.points.map(\.date)).map { String($0.ISO8601Format().prefix(10)) }
                            == ["2025-12-31", "2026-02-11", "2026-02-24"], "portfolio-shanghai NAV axis no longer labels 12/31, 2/11 and 2/24 only")
            let money = { (value: Double?) in value?.formatted(.number.precision(.fractionLength(2))) ?? "—" }
            let unpriced = card.holdings.filter { $0.marketValue == nil }.map(\.position.symbol).joined(separator: ", ")
            let summary: [(String, String)] = [
                (chinese ? "净市值" : "Net value", "CNY " + money(card.netValue)),
                (chinese ? "敞口" : "Gross exposure", "CNY " + money(card.grossValue)),
                (chinese ? "浮动盈亏" : "Unrealized gain", card.gain.map { String(format: "%+.2f", $0) } ?? "—"),
            ]
            return AnyView(HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(chinese ? "上海 2026 · 2026-02-24 15:30" : "Shanghai 2026 · 2026-02-24 15:30").font(.headline)
                    Text(chinese ? "周末、休市占位和未来日期行不计价" : "Weekend, closure placeholder and future rows never price")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    Text(chinese ? "概览 · 全部 5 笔持仓" : "Overview · all 5 lots").font(.subheadline.bold())
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                        ForEach(summary, id: \.0) { row in
                            GridRow {
                                Text(row.0).foregroundStyle(.secondary)
                                Text(row.1).monospacedDigit().bold()
                            }
                        }
                        GridRow {
                            Text(chinese ? "无价" : "Unpriced").foregroundStyle(.secondary)
                            Text(unpriced).foregroundStyle(.orange)
                        }
                    }.font(.callout)
                    Text(chinese ? "报价 5 只：已报价 \(bookStatus.priced) · 可能过期 \(bookStatus.stale) · 日历有限 \(bookStatus.unknown)"
                                 : "5 quotes: \(bookStatus.priced) priced · \(bookStatus.stale) may be stale · \(bookStatus.unknown) lack calendars")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    Text(chinese ? "右侧 · 贡献小图" : "Right · contribution chart").font(.subheadline.bold())
                    Text(chinese ? "3 笔已估值持仓（LONG.SH ×2、SHORT.SH）＋零股 BENCH.SH" : "3 valued lots (LONG.SH ×2, SHORT.SH) + zero-unit BENCH.SH")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(12).frame(width: 370, alignment: .leading)
                .background(.secondary.opacity(0.08), in: .rect(cornerRadius: 12))
                PortfolioView(chinese: chinese, positions: lots, quotes: quotes, now: now, contributionCurrency: "CNY")
                    .frame(width: 650)
            }.padding().frame(width: 1080, height: 680, alignment: .topLeading))
        case "close-pair-shanghai":
            // Synthetic Shanghai 2026 confirmed close pairs through the real NewsTickerLine and CompanyDrawer. Each line states
            // its exchange-local viewing time. Pairs read the displayed tail (weekend and closure placeholders skipped, also at
            // the tail) and need the exact previous session; an invalid tick only falls back to the confirmed pair.
            let zone = "Asia/Shanghai"
            let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
            func bar(_ day: String, _ close: Double) -> DailyPrice { DailyPrice(day: day, close: close) }
            func listing(_ symbol: String, _ bars: [DailyPrice], fetched: Date) -> QuoteHistory {
                QuoteHistory(symbol: symbol, currency: "CNY", timezone: zone, bars: bars, fetchedAt: fetched)
            }
            let placeholders = [bar("2026-02-16", 0.01), bar("2026-02-20", 1_000_000)]
            let closeNow = instant("2026-02-24T07:30:00Z")       // 2/24 15:30
            let morningNow = instant("2026-02-25T02:30:00Z")     // 2/25 10:30, no 2/25 row yet
            let settled = instant("2026-02-24T07:01:00Z")        // 15:01, exactly 60 s after the close
            let long = listing("LONG.SH", [bar("2026-02-12", 99.2), bar("2026-02-13", 100)] + placeholders + [bar("2026-02-24", 102)], fetched: settled)
            let short = listing("SHORT.SH", [bar("2026-02-12", 105), bar("2026-02-13", 104)] + placeholders + [bar("2026-02-24", 102)], fetched: settled)
            let gap = listing("GAP.SH", [bar("2026-02-12", 99)] + placeholders + [bar("2026-02-24", 101)], fetched: settled)
            let pairBars = [bar("2026-02-13", 50)] + placeholders + [bar("2026-02-24", 51)]
            let early = listing("S59.SH", pairBars, fetched: settled - 1)
            let onTime = listing("S60.SH", pairBars, fetched: settled)
            let january = listing("JAN.SH", [bar("2025-12-30", 23.9), bar("2025-12-31", 24.1), bar("2026-01-01", 99_999), bar("2026-01-05", 25)],
                                  fetched: instant("2026-01-05T07:01:00Z"))
            let januaryNow = instant("2026-01-05T07:30:00Z")
            let october = listing("OCT.SH", [bar("2026-09-29", 99), bar("2026-09-30", 100), bar("2026-10-02", 0.01), bar("2026-10-05", 1_000_000),
                                             bar("2026-10-08", 105)], fetched: instant("2026-10-08T07:01:00Z"))
            let octoberNow = instant("2026-10-08T07:30:00Z")
            // National Day closure, viewed 10/3 12:00: trailing placeholders (10/1, 10/2) are skipped and 9/29 → 9/30 stays.
            let holiday = listing("HOL.SH", [bar("2026-09-29", 98), bar("2026-09-30", 100), bar("2026-10-01", 0.01), bar("2026-10-02", 1_000_000)],
                                  fetched: instant("2026-09-30T07:01:00Z"))
            let holidayNow = instant("2026-10-03T04:00:00Z")
            let expiredLong = IntradayQuote(symbol: "LONG.SH", currency: "CNY", price: 103, timestamp: instant("2026-02-25T02:00:00Z"), phase: .regular, base: 102)
            let expiredShort = IntradayQuote(symbol: "SHORT.SH", currency: "CNY", price: 101, timestamp: instant("2026-02-25T02:00:00Z"), phase: .regular, base: 102)
            let liveLong = IntradayQuote(symbol: "LONG.SH", currency: "CNY", price: 103, timestamp: instant("2026-02-25T02:25:00Z"), phase: .regular, base: 102)
            let openRow = listing("LONG.SH", long.bars + [bar("2026-02-25", 103)], fetched: morningNow - 60)
            let futureRow = listing("LONG.SH", long.bars + [bar("2026-02-25", 103)], fetched: settled)
            let book = [long.symbol: long, short.symbol: short, gap.symbol: gap, early.symbol: early, onTime.symbol: onTime]
            let positions = [Position(symbol: "LONG.SH", shares: 300, cost: 95), Position(symbol: "SHORT.SH", shares: -100, cost: 105)]
            let near = { (value: Double?, expected: Double) in value.map { abs($0 - expected) < 1e-9 } ?? false }
            func market(_ quotes: [String: QuoteHistory], _ ticks: [String: IntradayQuote] = [:]) -> NewsMarket { NewsMarket(quotes: quotes, ticks: ticks) }
            let closeMarket = market(book)
            let expiredMarket = market([long.symbol: long, short.symbol: short], ["LONG.SH": expiredLong, "SHORT.SH": expiredShort])
            let liveMarket = market([long.symbol: long], ["LONG.SH": liveLong])
            let longMove = closeMarket.move("LONG.SH", at: closeNow), shortMove = closeMarket.move("SHORT.SH", at: closeNow)
            let fallback = expiredMarket.move("LONG.SH", at: morningNow)
            let longPrices = CompanyPrices(symbol: "LONG.SH", positions: positions, quotes: book, ticks: [:], now: closeNow)
            let shortPrices = CompanyPrices(symbol: "SHORT.SH", positions: positions, quotes: book, ticks: [:], now: closeNow)
            let shortFallback = CompanyPrices(symbol: "SHORT.SH", positions: positions, quotes: book, ticks: ["SHORT.SH": expiredShort], now: morningNow)
            let longLive = CompanyPrices(symbol: "LONG.SH", positions: positions, quotes: book, ticks: ["LONG.SH": liveLong], now: morningNow)
            guard near(longMove?.percent, 2), longMove?.closeDay == "2026-02-24", longMove?.phase == nil,
                  near(shortMove?.percent, (102.0 / 104 - 1) * 100), shortMove?.closeDay == "2026-02-24",
                  market([january.symbol: january]).move("JAN.SH", at: januaryNow)?.closeDay == "2026-01-05",
                  near(market([january.symbol: january]).move("JAN.SH", at: januaryNow)?.percent, (25 / 24.1 - 1) * 100),
                  market([october.symbol: october]).move("OCT.SH", at: octoberNow)?.closeDay == "2026-10-08",
                  near(market([october.symbol: october]).move("OCT.SH", at: octoberNow)?.percent, 5),
                  market([holiday.symbol: holiday]).move("HOL.SH", at: holidayNow)?.closeDay == "2026-09-30",
                  closeMarket.move("GAP.SH", at: closeNow) == nil, closeMarket.warning("GAP.SH", move: nil, at: closeNow) == .unverified,
                  MarketData.dailyIssue(gap, at: closeNow) == nil,
                  closeMarket.move("S59.SH", at: closeNow) == nil, MarketData.dailyIssue(early, at: closeNow) == .unsettled,
                  closeMarket.move("S60.SH", at: closeNow)?.closeDay == "2026-02-24",
                  fallback?.phase == nil, fallback?.closeDay == "2026-02-24", near(fallback?.percent, 2),
                  expiredMarket.warning("LONG.SH", move: fallback, at: morningNow) == .expired,
                  liveMarket.move("LONG.SH", at: morningNow)?.phase == .regular, liveLong.valid(for: long, at: morningNow),
                  MarketData.dailyIssue(openRow, at: morningNow) == nil, MarketData.confirmedCloses(openRow, at: morningNow) == nil,
                  MarketData.confirmedCloses(futureRow, at: closeNow) == nil, MarketData.confirmedCloses(long, at: settled - 1) == nil,
                  near(MarketData.positionChange(long, shares: 300, tick: nil, at: closeNow), 600),
                  near(MarketData.positionChange(short, shares: -100, tick: nil, at: closeNow), 200),
                  near(MarketData.positionChange(short, shares: -100, tick: expiredShort, at: morningNow), 200),
                  near(MarketData.positionChange(long, shares: 300, tick: liveLong, at: morningNow), 300),
                  MarketData.positionChange(gap, shares: 10, tick: nil, at: closeNow) == nil,
                  near(longPrices.regularMove?.contribution, 600), longPrices.regularMove?.closeDay == "2026-02-24",
                  near(shortPrices.regularMove?.contribution, 200), shortPrices.regularMove?.live == false,
                  near(shortFallback.regularMove?.contribution, 200), shortFallback.regularMove?.closeDay == "2026-02-24", shortFallback.tick == nil,
                  longLive.regularMove?.live == true, longLive.regularMove?.closeDay == nil, near(longLive.regularMove?.contribution, 300) else {
                preconditionFailure("close-pair-shanghai fixture no longer yields the confirmed Shanghai 2026 close pairs, warnings and long/short amounts")
            }
            func scenario(_ caption: String, _ symbol: String, _ market: NewsMarket, _ now: Date) -> some View {
                VStack(alignment: .leading, spacing: 3) {
                    Text(caption).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    NewsTickerLine(symbols: [symbol], market: market, now: now, chinese: chinese, open: nil)
                }
            }
            let money = { (value: Double?) in value.map { String(format: "%+.2f CNY", $0) } ?? "—" }
            let drawer = CompanySnapshot(symbol: "SHORT.SH", positions: positions, quotes: book, context: CompanyContext(), news: [],
                                         now: morningNow, ticks: ["SHORT.SH": expiredShort])
            return AnyView(HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 9) {
                    Text(chinese ? "上海 2026 股票 · 已确认相邻收盘" : "Shanghai 2026 equities · confirmed adjacent closes").font(.headline)
                    Text(chinese ? "仅适用于上海 2026 年非指数股票；其他市场与北美规则不变。周末、休市占位（含尾部）不计，前收必须是确切上一交易日。"
                                 : "Applies only to Shanghai 2026 non-index equities; other markets and North America are unchanged. Weekend and closure placeholders (also at the tail) never count; the prior close must be the exact previous session.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    scenario(chinese ? "正常 · 2/24 15:30 查看，15:01 获取：2/13 → 2/24" : "Normal · viewed 2/24 15:30, fetched 15:01: 2/13 → 2/24", "LONG.SH", closeMarket, closeNow)
                    scenario(chinese ? "正常（空头标的）· 同一时刻" : "Normal (short holding) · same time", "SHORT.SH", closeMarket, closeNow)
                    scenario(chinese ? "年初 · 1/5 15:30：1/1 占位跳过，配 2025-12-31" : "Year start · 1/5 15:30: 1/1 placeholder skipped, pairs with 2025-12-31", "JAN.SH", market([january.symbol: january]), januaryNow)
                    scenario(chinese ? "国庆后 · 10/8 15:30：配 9/30" : "After National Day · 10/8 15:30: pairs with 9/30", "OCT.SH", market([october.symbol: october]), octoberNow)
                    scenario(chinese ? "休市中 · 10/3 12:00：尾部占位跳过，保留 9/30 收盘" : "During closure · 10/3 12:00: trailing placeholders skipped, 9/30 close kept", "HOL.SH", market([holiday.symbol: holiday]), holidayNow)
                    scenario(chinese ? "缺真实前收 · 2/24 15:30：缺 2/13，不用 2/12 代替" : "Missing real prior close · 2/24 15:30: 2/13 absent, 2/12 never substitutes", "GAP.SH", closeMarket, closeNow)
                    scenario(chinese ? "收盘未确认 · 15:00:59 获取（59 秒）" : "Close not confirmed · fetched 15:00:59 (59 s)", "S59.SH", closeMarket, closeNow)
                    scenario(chinese ? "已确认 · 15:01:00 获取（60 秒）" : "Confirmed · fetched 15:01:00 (60 s)", "S60.SH", closeMarket, closeNow)
                    scenario(chinese ? "失效分时回退 · 2/25 10:30 查看，10:00 分时已过期：回退 2/24 已确认收盘" : "Expired tick fallback · viewed 2/25 10:30, 10:00 tick expired: falls back to the confirmed 2/24 close", "LONG.SH", expiredMarket, morningNow)
                    scenario(chinese ? "有效分时优先 · 2/25 10:30，10:25 分时" : "Valid tick first · 2/25 10:30, 10:25 tick", "LONG.SH", liveMarket, morningNow)
                    Divider()
                    Text(chinese ? "正盘贡献核对 · 股数 ×（价格 − 前收）" : "Regular contribution check · shares × (price − base)").font(.subheadline.bold())
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                        GridRow { Text("LONG.SH ×300"); Text(money(longPrices.regularMove?.contribution)).monospacedDigit(); Text(chinese ? "2/24 收盘" : "2/24 close").foregroundStyle(.secondary) }
                        GridRow { Text("SHORT.SH ×−100"); Text(money(shortPrices.regularMove?.contribution)).monospacedDigit(); Text(chinese ? "2/24 收盘" : "2/24 close").foregroundStyle(.secondary) }
                        GridRow { Text("LONG.SH ×300"); Text(money(longLive.regularMove?.contribution)).monospacedDigit(); Text(chinese ? "2/25 有效分时" : "2/25 valid tick").foregroundStyle(.secondary) }
                    }.font(.caption)
                    Text(chinese ? "右侧：SHORT.SH 公司详情，2/25 10:30 分时过期后回退已确认收盘" : "Right: SHORT.SH company details at 2/25 10:30, expired tick falls back to the confirmed close")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(12).frame(width: 600, alignment: .leading)
                .background(.secondary.opacity(0.08), in: .rect(cornerRadius: 12))
                CompanyDrawer(chinese: chinese, data: drawer, close: {}, research: {}, earnings: {}).frame(height: 650)
            }.padding().frame(width: 1080, height: 690, alignment: .topLeading))
        case "year-shanghai":
            // Synthetic Shanghai 2026 YTD on the real Markets board: year-start waiting, a same-price first trade, long and
            // short amounts, entry cost without a 2025 row, a missing exact 2025-12-31 close and a stale close.
            let (opening, board, boardNow) = try! Watchlist.syntheticShanghaiYear()
            let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
            let wait = opening.quotes["WAIT.SH"]!, first = opening.ticks["WAIT.SH"]!
            let holiday = instant("2026-01-02T04:00:00Z"), beforeOpen = instant("2026-01-05T01:00:00Z")
            let morning = instant("2026-01-05T02:00:00Z"), firstTrade = instant("2026-01-05T03:05:00Z")
            let lunch = instant("2026-01-05T04:00:00Z"), afterClose = instant("2026-01-05T07:30:00Z")
            let near = { (value: Double?, expected: Double) in value.map { abs($0 - expected) < 1e-9 } ?? false }
            func mark(_ now: Date, tick: IntradayQuote? = nil) -> MarketMark? { MarketMark(wait, tick: tick, now: now) }
            func held(_ now: Date) -> MarketBoard.Contribution? {
                MarketBoard([Position(symbol: "WAIT.SH", shares: 100, cost: 20)], quotes: opening.quotes, ticks: opening.ticks,
                            basis: .year, now: now).segments.first?.items.first
            }
            let book = MarketBoard(board.positions, quotes: board.quotes, ticks: board.ticks, basis: .year, now: boardNow)
            let items = Dictionary(uniqueKeysWithValues: (book.segments.first?.items ?? []).map { ($0.id, $0) })
            func notice(_ symbol: String) -> String? { items[symbol]?.yearNotice(mark: book.marks[symbol], chinese: false) }
            guard mark(holiday)?.awaitingYearQuote == true, mark(holiday)?.waitingLabel(.year) == "Awaiting open",
                  mark(holiday)?.percent(.year) == nil, mark(holiday)?.base(.year) == nil, mark(holiday)?.stale == false,
                  mark(beforeOpen)?.waitingLabel(.year) == "Awaiting open", mark(morning)?.waitingLabel(.year) == "Awaiting quote",
                  mark(lunch, tick: first)?.waitingLabel(.year) == "Awaiting quote", !first.valid(for: wait, at: lunch),
                  first.valid(for: wait, at: firstTrade), mark(firstTrade, tick: first)?.awaitingYearQuote == false,
                  mark(firstTrade, tick: first)?.percent(.year) == 0, mark(firstTrade, tick: first)?.waitingLabel(.year) == nil,
                  MarketData.dailyIssue(wait, at: afterClose) == .missing("2026-01-05"), mark(afterClose)?.stale == true,
                  mark(afterClose)?.waitingLabel(.year) == nil, mark(afterClose)?.percent(.year) == nil,
                  held(holiday)?.year == nil, held(holiday)?.yearNotice(mark: mark(holiday), chinese: false) == "Awaiting open",
                  held(lunch)?.yearNotice(mark: mark(lunch, tick: first), chinese: false) == "Awaiting quote",
                  MarketData.yearBase(wait, at: firstTrade) == nil, MarketData.yearAnchor(wait, at: firstTrade) == nil,
                  near(book.marks["LONG.SH"]?.percent(.year), 6), near(items["LONG.SH"]?.year, 180), near(items["LONG.SH"]?.day, 60),
                  near(book.marks["SHORT.SH"]?.percent(.year), -5), near(items["SHORT.SH"]?.year, 200), near(items["SHORT.SH"]?.day, 100),
                  book.marks["FLAT.SH"]?.percent(.year) == 0, items["FLAT.SH"]?.year == 0, items["FLAT.SH"]?.day == 0,
                  near(items["ENTRY.SH"]?.year, 100), items["ENTRY.SH"]?.entryDay == "2026-01-05", book.marks["ENTRY.SH"]?.base(.year) == nil,
                  items["NOBASE.SH"]?.year == nil, book.marks["NOBASE.SH"]?.waitingLabel(.year) == nil, notice("NOBASE.SH") == "No YTD base",
                  near(items["NOBASE.SH"]?.day, 30),
                  near(book.marks["OPEN.SH"]?.percent(.year), 4), near(items["OPEN.SH"]?.year, 200), items["OPEN.SH"]?.day == nil,
                  near(book.marks["OPEN.SH"]?.percent(.day), (52.0 / 51 - 1) * 100),
                  items["PRE.SH"]?.year == nil, notice("PRE.SH") == "Pre-entry price", near(items["PRE.SH"]?.day, 30),
                  items["FUTURE.SH"]?.year == nil, notice("FUTURE.SH") == "Future entry", near(items["FUTURE.SH"]?.day, -50),
                  items["STALE.SH"]?.stale == true, items["STALE.SH"]?.year == nil, items["STALE.SH"]?.day == nil,
                  notice("STALE.SH") == nil, near(items["STALE.SH"]?.net, 6_100), near(items["STALE.SH"]?.gain, 100),
                  let group = book.segments.first, group.year.covered == 5, near(group.year.value, 680),
                  group.day.covered == 7, near(group.day.value, 220) else {
                preconditionFailure("year-shanghai fixture no longer yields Shanghai 2026 year-start waiting, a 0% first trade, +6%/−5% long and short YTD, entry-cost and missing-base rows, or 5/9 YTD and 7/9 day coverage")
            }
            let scenes: [(String, Date)] = [
                (chinese ? "元旦休市 · 1/2 12:00：末根仍为 2025-12-31" : "New Year closure · 1/2 12:00: last bar still 2025-12-31", holiday),
                (chinese ? "首个交易日午休 · 1/5 12:00，无当年行情" : "First-session lunch · 1/5 12:00, no 2026 quote", lunch),
                (chinese ? "首笔成交 · 1/5 11:05，同价 24.00" : "First trade · 1/5 11:05 at the same 24.00", firstTrade),
                (chinese ? "收盘后仍无 1/5 日线 · 15:30：过期，无年内" : "No 1/5 bar after the close · 15:30: stale, no YTD", afterClose),
            ]
            return AnyView(HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(chinese ? "上海 2026 股票 · 年内涨跌与贡献" : "Shanghai 2026 equities · YTD and contributions").font(.headline)
                    Text(chinese ? "年初基准只认确切 2025-12-31 收盘，12/30 不替代；周末、休市占位和未来行不计。"
                                 : "The YTD base is the exact 2025-12-31 close only; 12/30 never substitutes. Weekend, closure placeholder and future rows never count.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    ForEach(scenes, id: \.0) { scene in
                        Text(scene.0).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        MarketBoardView(chinese: chinese, positions: opening.positions, list: opening, active: "WAIT.SH",
                                        previewTime: scene.1, company: CompanyContext(), layout: .constant(.list),
                                        basis: .constant(.year), details: .constant(false), choose: { _ in })
                            .frame(height: scene.1 == afterClose ? 150 : 122) // The stale scene adds the quote check menu.
                    }
                }.frame(width: 330, alignment: .leading)
                VStack(alignment: .leading, spacing: 4) {
                    Text(chinese ? "1/6 10:30 查看 · 单日按有效分时或已确认收盘对" : "Viewed 1/6 10:30 · Day uses a valid tick or the confirmed close pair")
                        .font(.caption).foregroundStyle(.secondary)
                    MarketBoardView(chinese: chinese, positions: board.positions, list: board, active: "LONG.SH",
                                    previewTime: boardNow, company: CompanyContext(), layout: .constant(.list),
                                    basis: .constant(.year), details: .constant(false), previewBreakdown: true, choose: { _ in })
                        .background(.background, in: .rect(cornerRadius: 14))
                }
            }.padding(10).frame(width: 1100, height: 700, alignment: .topLeading))
        case "year-chart-shanghai":
            // Synthetic Shanghai 2026 YTD daily charts through the real MarketHistoryView, viewed 2026-01-14 15:30 local and
            // fetched 15:01. Every raw series carries closure and weekend placeholders (1/1, 1/3, 1/10, 1/11) with absurd
            // closes and no ranges: they must never plot, set an extreme, break the daily ranges or count toward 21D.
            let zone = "Asia/Shanghai"
            let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
            let now = instant("2026-01-14T07:30:00Z"), settled = instant("2026-01-14T07:01:00Z")
            let tickNow = instant("2026-01-15T02:30:00Z")          // 1/15 10:30, raw series still fetched 1/14 15:01
            let newYearNow = instant("2026-01-02T04:00:00Z")       // 1/2 12:00, New Year closure
            func bar(_ day: String, _ close: Double, _ high: Double, _ low: Double) -> DailyPrice {
                DailyPrice(day: day, close: close, high: high, low: low)
            }
            func listing(_ symbol: String, _ bars: [DailyPrice], fetched: Date) -> QuoteHistory {
                QuoteHistory(symbol: symbol, currency: "CNY", timezone: zone, bars: bars.sorted { $0.day < $1.day }, fetchedAt: fetched)
            }
            // December 2025 weekdays before the year end (2025 is not on the SSE list, so its rows stay as they are).
            let weekdays = (1...26).filter { ![6, 7, 13, 14, 20, 21].contains($0) }
            let december: [DailyPrice] = weekdays.enumerated().map { i, day in
                let index = Double(i)
                let drift = index * 0.04
                let wave = 0.25 * sin(index / 2.0)
                let value = 18.2 + drift + wave
                let close = (value * 100.0).rounded() / 100.0
                return bar(String(format: "2025-12-%02d", day), close, close + 0.3, close - 0.3)
            }
            let yearEnd = [bar("2025-12-29", 19.6, 19.9, 19.4), bar("2025-12-30", 19.0, 19.7, 18.9), bar("2025-12-31", 20.0, 20.2, 19.0)]
            let placeholders = [DailyPrice(day: "2026-01-01", close: 99), DailyPrice(day: "2026-01-03", close: 0.5),
                                DailyPrice(day: "2026-01-10", close: 50), DailyPrice(day: "2026-01-11", close: 0.1)]
            let sessions = [bar("2026-01-05", 20.6, 20.9, 19.8), bar("2026-01-06", 21.4, 21.6, 20.5), bar("2026-01-07", 22.3, 22.8, 21.2),
                            bar("2026-01-08", 21.7, 22.5, 21.3), bar("2026-01-09", 21.0, 21.8, 20.7), bar("2026-01-12", 20.4, 21.1, 19.6),
                            bar("2026-01-13", 20.9, 21.0, 20.2), bar("2026-01-14", 21.5, 21.7, 20.8)]
            let raw = december + yearEnd + placeholders + sessions
            let base = listing("BASE.SH", raw, fetched: settled)
            let noBase = listing("NOBASE.SH", raw.filter { $0.day != "2025-12-31" }, fetched: settled)
            let unsettled = listing("S59.SH", raw, fetched: settled - 1)
            let ahead = listing("AHEAD.SH", raw + [bar("2026-01-15", 30, 30.5, 29)], fetched: settled)
            let future = listing("FUTURE.SH", raw, fetched: now + 600)
            let late = listing("LATE.SH", raw.filter { $0.day != "2026-01-14" }, fetched: settled)
            let closesOnly = listing("BASE.SH", raw.map { $0.day == "2026-01-13" ? DailyPrice(day: $0.day, close: $0.close) : $0 }, fetched: settled)
            let newYear = listing("WAIT.SH", [bar("2025-12-30", 19.0, 19.7, 18.9), bar("2025-12-31", 20.0, 20.2, 19.0),
                                              DailyPrice(day: "2026-01-01", close: 99)], fetched: instant("2025-12-31T07:05:00Z"))
            let cost = 20.1
            let ytd = MarketHistory(base, period: .ytd, now: now, position: Position(symbol: "BASE.SH", shares: 100, cost: cost))
            let bare = MarketHistory(noBase, period: .ytd, now: now, position: Position(symbol: "NOBASE.SH", shares: 100, cost: cost))
            let stale = MarketHistory(unsettled, period: .ytd, now: now)
            let month = MarketHistory(base, period: .month, now: now)
            let half = MarketHistory(base, period: .halfYear, now: now)
            let issues: [(QuoteHistory, MarketData.DailyIssue)] = [(unsettled, .unsettled), (ahead, .unverified), (future, .future),
                                                                   (late, .missing("2026-01-14"))]
            func tick(_ price: Double, at time: Date) -> IntradayQuote {
                IntradayQuote(symbol: "BASE.SH", currency: "CNY", price: price, timestamp: time, phase: .regular, base: 21.5)
            }
            let up = tick(23.4, at: tickNow - 300), down = tick(21.66, at: tickNow - 300)
            let expired = tick(23.4, at: instant("2026-01-15T01:31:00Z"))   // 09:31, older than 20 minutes at 10:30
            let dailyPeak = MarketHistory.YearPeak(base, now: now, tick: nil)
            let upPeak = MarketHistory.YearPeak(base, now: tickNow, tick: up)
            let downPeak = MarketHistory.YearPeak(base, now: tickNow, tick: down)
            let expiredPeak = MarketHistory.YearPeak(base, now: tickNow, tick: expired)
            let closesPeak = MarketHistory.YearPeak(closesOnly, now: now, tick: nil)
            let near = { (value: Double?, expected: Double) in value.map { abs($0 - expected) < 1e-9 } ?? false }
            let hidden: Set<String> = ["2026-01-01", "2026-01-03", "2026-01-10", "2026-01-11"]
            let drawdown = (21.5 / 22.8 - 1) * 100
            // YTD chart with base: exact 12/31 close, real sessions only, full ranges, cost near the base moves to the footer.
            guard ytd.bars.map(\.day) == sessions.map(\.day), ytd.anchor?.day == "2025-12-31", ytd.anchor?.close == 20,
                  ytd.usesRanges, ytd.high == MarketHistory.Extreme(day: "2026-01-07", value: 22.8),
                  ytd.low == MarketHistory.Extreme(day: "2026-01-12", value: 19.6),
                  near(ytd.change(at: 2), (22.3 / 20 - 1) * 100), near(ytd.change(at: 7), (21.5 / 20 - 1) * 100),
                  ytd.previousChange(at: 2)?.day == "2026-01-06", near(ytd.previousChange(at: 2)?.percent, (22.3 / 21.4 - 1) * 100),
                  ytd.previousChange(at: 0)?.day == "2025-12-31", near(ytd.previousChange(at: 0)?.percent, (20.6 / 20 - 1) * 100),
                  near(ytd.fromHigh, drawdown), ytd.cost == .nearBase(cost), base.bars.count == raw.count else {
                preconditionFailure("year-chart-shanghai no longer yields the 2025-12-31 base 20, the 1/7 high 22.8 (+11.5%, +4.21% vs 1/6), the 1/12 low 19.6 or a cost hidden near the base")
            }
            // Missing base and daily issues: history and extremes stay, base, YTD return and YTD high are hidden.
            guard bare.anchor == nil, bare.bars == ytd.bars, bare.high == ytd.high, bare.low == ytd.low, bare.change(at: 2) == nil,
                  bare.cost == .visible(cost), bare.previousChange(at: 0)?.day == "2025-12-30",
                  MarketHistory.YearPeak(noBase, now: now, tick: nil) == nil,
                  issues.allSatisfy({ MarketData.dailyIssue($0.0, at: now) == $0.1 }),
                  issues.allSatisfy({ MarketHistory($0.0, period: .ytd, now: now).anchor == nil && MarketHistory.YearPeak($0.0, now: now, tick: nil) == nil }),
                  issues.dropLast().allSatisfy({ MarketHistory($0.0, period: .ytd, now: now).bars == ytd.bars }),
                  MarketHistory(late, period: .ytd, now: now).bars.count == 7, stale.high == ytd.high, stale.change(at: 2) == nil,
                  month.bars.count == 21, month.bars.first?.day == "2025-12-15", month.bars.allSatisfy({ !hidden.contains($0.day) }),
                  month.anchor == nil, month.previousChange(at: 0)?.day == "2025-12-12", half.anchor == nil,
                  MarketHistory(newYear, period: .ytd, now: newYearNow).bars.isEmpty, MarketData.dailyIssue(newYear, at: newYearNow) == nil,
                  MarketHistory.YearPeak(newYear, now: newYearNow, tick: nil) == nil else {
                preconditionFailure("year-chart-shanghai no longer keeps history without a base, hides the base and YTD high on daily issues, filters placeholders before 21D or shows no New Year chart")
            }
            // Cross-period YTD high: ranges, a valid regular tick only raises the high or refreshes the distance, expired ignored.
            guard let dailyPeak, dailyPeak.high == 22.8, dailyPeak.usesRanges, !dailyPeak.regular, near(dailyPeak.fromHigh, drawdown),
                  up.valid(for: base, at: tickNow), let upPeak, upPeak.regular, upPeak.high == 23.4, upPeak.fromHigh == 0,
                  let downPeak, downPeak.regular, downPeak.high == 22.8, abs(downPeak.fromHigh + 5) < 1e-9,
                  !expired.valid(for: base, at: tickNow), let expiredPeak, !expiredPeak.regular, expiredPeak.high == 22.8,
                  near(expiredPeak.fromHigh, drawdown), let closesPeak, !closesPeak.usesRanges, closesPeak.high == 22.3 else {
                preconditionFailure("year-chart-shanghai no longer yields YTD highs 22.8 (−5.70%), 23.40 (0.0%), 22.8 (−5.0%), an ignored expired tick or a 22.3 close high")
            }
            let money = { (value: Double) in String(format: "%.2f", value) }
            func peakRow(_ caption: String, _ peak: MarketHistory.YearPeak?) -> some View {
                VStack(alignment: .leading, spacing: 1) {
                    Text(caption).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let peak {
                        HStack(spacing: 6) {
                            Text(peak.regular ? (chinese ? "正盘报价" : "Regular quote") : (chinese ? "日线" : "Daily"))
                            Text(peak.usesRanges ? (chinese ? "年内高" : "YTD high")
                                 : (peak.regular ? (chinese ? "年内高 · 收盘与现价" : "YTD high · closes + quote") : (chinese ? "年内收盘高" : "YTD close high")))
                            Text(money(peak.high)).bold()
                            Text(chinese ? "距高点" : "From high")
                            Text(String(format: "%.1f%%", peak.fromHigh)).bold()
                        }.font(.callout).monospacedDigit()
                    } else {
                        Text(chinese ? "年内高隐藏" : "YTD high hidden").font(.callout).foregroundStyle(.orange)
                    }
                }
            }
            func chart(_ caption: String, _ history: MarketHistory, pin: Bool = false, stale: Bool = false) -> some View {
                VStack(alignment: .leading, spacing: 4) {
                    Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                    MarketHistoryView(history: history, currency: "CNY", chinese: chinese, previewHigh: pin, previewStyle: .line, stale: stale)
                }.frame(width: 368, height: 328, alignment: .topLeading)
            }
            return AnyView(HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(chinese ? "上海 2026 股票 · 年内日线图" : "Shanghai 2026 equities · YTD daily chart").font(.headline)
                    Text(chinese ? "1/14 15:30 查看，15:01 获取。原始序列含休市与周末占位（1/1 99.00、1/3 0.50、1/10 50.00、1/11 0.10），从不入图、不计极值。年初基准只认确切 2025-12-31 已确认收盘，12/30 不替代。"
                                 : "Viewed 1/14 15:30, fetched 15:01. The raw series has closure and weekend placeholders (1/1 99.00, 1/3 0.50, 1/10 50.00, 1/11 0.10) that never plot or set extremes. The year base is only the exact confirmed 2025-12-31 close; 12/30 never substitutes.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    Text(chinese ? "跨周期年内高（任一图表周期）" : "Cross-period YTD high (any chart period)").font(.subheadline.bold())
                    peakRow(chinese ? "日线 · 1/14 15:30：1/7 日内高 22.80" : "Daily · 1/14 15:30: 1/7 intraday high 22.80", dailyPeak)
                    peakRow(chinese ? "有效正盘 23.40 · 1/15 10:30（10:25 分时）：抬高年内高，不写入历史" : "Valid regular 23.40 · 1/15 10:30 (10:25 tick): raises the high, never stored", upPeak)
                    peakRow(chinese ? "有效正盘 21.66 · 同一时刻：只刷新距高点" : "Valid regular 21.66 · same time: refreshes the distance only", downPeak)
                    peakRow(chinese ? "失效分时 23.40 · 09:31 已过期：忽略，回到 1/14 收盘" : "Expired tick 23.40 · 09:31: ignored, back to the 1/14 close", expiredPeak)
                    peakRow(chinese ? "1/13 缺高低 · 全年退收盘价" : "1/13 lacks a range · whole year falls back to closes", closesPeak)
                    Divider()
                    Text(chinese ? "原始日线有问题：保留历史，隐藏基准、年内收益与年内高" : "Raw daily issue: history kept; base, YTD return and YTD high hidden").font(.subheadline.bold())
                    ForEach(issues, id: \.0.symbol) { item in
                        let shown = MarketHistory(item.0, period: .ytd, now: now)
                        Text(item.0.symbol + " · " + item.1.label(chinese) + " · " + (chinese ? "\(shown.bars.count) 根，无基准" : "\(shown.bars.count) bars, no base"))
                            .font(.caption.monospacedDigit()).fixedSize(horizontal: false, vertical: true)
                    }
                    Text(chinese ? "元旦 1/2 12:00 · 仅 2025 收盘与 1/1 占位：无年内图、无年内高" : "New Year 1/2 12:00 · only 2025 closes and the 1/1 placeholder: no YTD chart, no YTD high")
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                }
                .padding(10).frame(width: 318, alignment: .leading)
                .background(.secondary.opacity(0.08), in: .rect(cornerRadius: 12))
                Grid(horizontalSpacing: 12, verticalSpacing: 18) {
                    GridRow {
                        chart(chinese ? "年内 · 基准 12/31 20.00 · 成本近基准移至底栏 · 光标 1/7 高" : "YTD · base 12/31 20.00 · cost near base in footer · cursor 1/7 high",
                              ytd, pin: true)
                        chart(chinese ? "缺 12/31 基准（12/30 不替代）· 仍画历史、极值与成本线" : "No 12/31 base (12/30 not used) · history, extremes, cost line",
                              bare, pin: true)
                    }
                    GridRow {
                        chart(chinese ? "S59.SH 收盘后 59 秒获取 · 保留历史，无基准与年内收益" : "S59.SH fetched close + 59 s · history kept, no base or YTD %",
                              stale, stale: true)
                        chart(chinese ? "21 日 · 先滤 4 个占位再取 21 个交易日 · 无基准线" : "21D · 4 placeholders removed before 21 sessions · no base line",
                              month)
                    }
                }
            }.padding(10).frame(width: 1100, height: 720, alignment: .topLeading))
        case "daily-shanghai":
            // Synthetic Shanghai 2026 daily health after the Spring Festival closure, 2026-02-24 15:30 local.
            let (model, now) = try! Watchlist.syntheticShanghaiDaily()
            let quote = { (symbol: String) in model.quotes[symbol]! }
            let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
            // Early January: 1/5 pairs with the fixed 2025-12-31 session; without it the prior close is missing.
            let january = [DailyPrice(day: "2025-12-30", close: 23.9), DailyPrice(day: "2025-12-31", close: 24.1),
                           DailyPrice(day: "2026-01-01", close: 24.1), DailyPrice(day: "2026-01-05", close: 25)]
            let januaryNow = instant("2026-01-05T07:30:00Z")
            func listing(_ bars: [DailyPrice]) -> QuoteHistory {
                QuoteHistory(symbol: "JAN.SH", currency: "CNY", timezone: "Asia/Shanghai", bars: bars, fetchedAt: instant("2026-01-05T07:01:00Z"))
            }
            let shown = MarketData.displayHistory(quote("FULL.SH"), at: now)
            guard shown.bars.map(\.day) == ["2026-02-11", "2026-02-12", "2026-02-13", "2026-02-24"],
                  quote("FULL.SH").bars.count == 7, shown.fetchedAt == quote("FULL.SH").fetchedAt,
                  MarketData.dailyIssue(quote("FULL.SH"), at: now) == nil,
                  MarketMark(quote("FULL.SH"), tick: nil, now: now)?.base(.day) == 99.8,
                  MarketData.dailyIssue(quote("GAP.SH"), at: now) == nil,
                  MarketMark(quote("GAP.SH"), tick: nil, now: now)?.missingPriorDay == "2026-02-13",
                  MarketMark(quote("GAP.SH"), tick: nil, now: now)?.base(.day) == nil,
                  MarketData.dailyIssue(quote("LATE.SH"), at: now) == .missing("2026-02-24"),
                  MarketMark(quote("LATE.SH"), tick: nil, now: now)?.day == "2026-02-13",
                  MarketData.dailyIssue(quote("EARLY.SH"), at: now) == .unsettled,
                  MarketData.dailyIssue(quote("AHEAD.SH"), at: now) == .unverified,
                  MarketData.latestDisplayBar(quote("AHEAD.SH"), at: now)?.day == "2026-02-24",
                  MarketMark(listing(january), tick: nil, now: januaryNow)?.base(.day) == 24.1,
                  MarketMark(listing(january.filter { $0.day != "2025-12-31" }), tick: nil, now: januaryNow)?.missingPriorDay == "2025-12-31" else {
                preconditionFailure("daily-shanghai fixture no longer yields the expected Shanghai 2026 daily checks")
            }
            // Empty, offline news on the same 2/24 clock, so the shared news sample (December failures and recovery
            // notes) never appears beside this scenario. The path points to a file that is never created in the temporary
            // fixture folder: loading an absent file yields an empty state and an empty state is never saved.
            let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "daily-shanghai-news.json")),
                                      client: offline, now: { now }, personalAccess: { false }, readKey: { _ in nil })
            emptyNews.loadIfNeeded()
            precondition(emptyNews.sources.isEmpty && emptyNews.storageError == nil)
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                Text(chinese ? "上海 2026 春节休市后（2026-02-24 15:30 查看）逐标的日线核对：周末与休市占位行（2/16、2/17、2/20）不显示；GAP.SH 缺 2/13 前收，LATE.SH 缺 2/24 收盘，EARLY.SH 收盘后 59 秒获取待确认，AHEAD.SH 含晚于今日的 2/25 行。"
                             : "Shanghai 2026 per-symbol daily checks after the Spring Festival closure, viewed 2026-02-24 15:30. Weekend and closure placeholders (2/16, 2/17, 2/20) are hidden. GAP.SH lacks the 2/13 prior close, LATE.SH misses the 2/24 close, EARLY.SH was retrieved 59 seconds after the close and AHEAD.SH has a 2/25 row after today.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                WorkspaceHealth(chinese: chinese, list: model, news: emptyNews, alerts: alerts, briefing: briefing,
                                automatic: false, visible: [], previewNow: now)
            }.padding().frame(width: 1050, height: 600))
        case "daily-tokyo":
            // Synthetic Tokyo (JPX) daily rules through the real Markets board and Workspace health: both covered year
            // ends and Golden Week, each viewed 16:00 local after the 15:31 confirmation.
            let scenes = try! Watchlist.syntheticTokyoDaily()
            let (model, now) = scenes[0]
            let quote = { (symbol: String) in model.quotes[symbol]! }
            let next = scenes[1], golden = scenes[2]
            guard MarketData.displayHistory(quote("FULL.T"), at: now).bars.map(\.day) == ["2025-12-29", "2025-12-30", "2026-01-05"],
                  MarketData.confirmedCloses(quote("FULL.T"), at: now)?.base == 2_430,
                  MarketMark(quote("FULL.T"), tick: nil, now: now)?.base(.year) == 2_430,
                  MarketMark(quote("GAP.T"), tick: nil, now: now)?.missingPriorDay == "2025-12-30",
                  MarketData.dailyIssue(quote("EARLY.T"), at: now) == .unsettled,
                  MarketData.dailyIssue(quote("LATE.T"), at: now) == .missing("2026-01-05"),
                  MarketData.confirmedCloses(next.list.quotes["NEXT.T"]!, at: next.now)?.base == 3_000,
                  MarketData.confirmedCloses(golden.list.quotes["GOLD.T"]!, at: golden.now)?.base == 2_500 else {
                preconditionFailure("daily-tokyo fixture no longer yields the JPX year-end, Golden Week and daily health checks")
            }
            // Empty offline news on the same clock; the file is never created, so nothing is saved.
            let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "daily-tokyo-news.json")),
                                      client: offline, now: { now }, personalAccess: { false }, readKey: { _ in nil })
            emptyNews.loadIfNeeded()
            precondition(emptyNews.sources.isEmpty && emptyNews.storageError == nil)
            // NEXT.T and GOLD.T as two compact lines each, read from the same MarketMark and SessionDaily the board uses.
            func summary(_ scene: (list: Watchlist, now: Date), _ symbol: String) -> (String, String) {
                let q = scene.list.quotes[symbol]!
                let scope = SessionDaily(q, at: scene.now)
                guard let mark = MarketMark(q, tick: nil, now: scene.now, chinese: chinese),
                      let prior = scope?.previousSession(before: mark.day) else { return (symbol, "—") }
                let percent = { (value: Double?) in value.map { String(format: "%+.2f%%", $0) } ?? "—" }
                let price = { (value: Double) in value.formatted(.number.precision(.fractionLength(0))) }
                var detail = (chinese ? "单日 " : "Day ") + percent(mark.percent(.day)) + (chinese ? "，前收 " : " vs ") + prior
                    + (mark.base(.day).map { " " + price($0) } ?? "")
                if let anchor = scope?.yearAnchor(q), mark.base(.year) != nil {
                    detail += (chinese ? " · 年内 " : " · YTD ") + percent(mark.percent(.year)) + (chinese ? "，基准 " : " vs ")
                        + anchor.day + " " + price(anchor.close)
                }
                return ("\(symbol) · \(mark.day) · \(price(mark.price)) JPY", detail)
            }
            let summaries = [(chinese ? "2027 年初" : "2027 year start", summary(next, "NEXT.T")),
                             (chinese ? "黄金周后" : "After Golden Week", summary(golden, "GOLD.T"))]
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                Text(chinese ? "东京 JPX 日线（16:00 查看，15:31 确认收盘）：2026-01-05 前收为 2025-12-30，12/31、1/1、1/2 占位行不显示；GAP.T 缺 12/30 前收不补，EARLY.T 早 1 秒获取待确认，LATE.T 缺 1/5 收盘。"
                             : "Tokyo JPX daily bars (viewed 16:00, close confirmed 15:31): 2026-01-05 uses the 2025-12-30 close and the 12/31, 1/1 and 1/2 placeholders are hidden. GAP.T lacks 12/30 and is not filled, EARLY.T was retrieved one second early and LATE.T misses the 1/5 close.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(chinese ? "2026-01-05 · 年内" : "2026-01-05 · YTD").font(.caption).foregroundStyle(.secondary)
                        MarketBoardView(chinese: chinese, positions: model.positions, list: model, active: "FULL.T",
                                        previewTime: now, company: CompanyContext(), layout: .constant(.list),
                                        basis: .constant(.year), details: .constant(false), choose: { _ in })
                            .frame(height: 300)
                        ForEach(summaries, id: \.0) { item in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.0 + " · " + item.1.0).font(.caption.bold())
                                Text(item.1.1).font(.caption).foregroundStyle(.secondary)
                            }
                            .monospacedDigit().fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                        }
                    }.frame(width: 400, alignment: .leading)
                    WorkspaceHealth(chinese: chinese, list: model, news: emptyNews, alerts: alerts, briefing: briefing,
                                    automatic: false, visible: [], previewNow: now)
                        .frame(width: 660, height: 620)
                }
            }.padding(10).frame(width: 1100, height: 720, alignment: .topLeading))
        case "daily-hk":
            // Synthetic Hong Kong (HKEX) daily rules through the real Markets board and Workspace health: the 2026 year start
            // after the 2025-12-31 half day, then Lunar New Year, the Christmas Eve half day and the 2027 year start. A close
            // counts from 16:11, or 12:11 after a half day (the latest closing auction end plus 60 seconds).
            let scenes = try! Watchlist.syntheticHongKongDaily()
            let (model, now) = scenes[0]
            let quote = { (symbol: String) in model.quotes[symbol]! }
            let spring = scenes[1], half = scenes[2], next = scenes[3]
            let halfQuote = half.list.quotes["HALF.HK"]!
            // The same half-day close retrieved one second before 12:11.
            let halfEarly = QuoteHistory(symbol: halfQuote.symbol, currency: halfQuote.currency, timezone: halfQuote.timezone,
                                         bars: halfQuote.bars, fetchedAt: halfQuote.fetchedAt - 1, instrumentType: halfQuote.instrumentType)
            guard MarketData.displayHistory(quote("FULL.HK"), at: now).bars.map(\.day) == ["2025-12-30", "2025-12-31", "2026-01-02"],
                  MarketData.confirmedCloses(quote("FULL.HK"), at: now)?.base == 50,
                  MarketMark(quote("FULL.HK"), tick: nil, now: now)?.base(.year) == 50,
                  MarketMark(quote("GAP.HK"), tick: nil, now: now)?.missingPriorDay == "2025-12-31",
                  MarketData.dailyIssue(quote("EARLY.HK"), at: now) == .unsettled,
                  MarketData.dailyIssue(quote("LATE.HK"), at: now) == .missing("2026-01-02"),
                  MarketData.confirmedCloses(spring.list.quotes["SPRING.HK"]!, at: spring.now)?.base == 61,
                  MarketData.confirmedCloses(halfQuote, at: half.now)?.base == 40,
                  MarketData.dailyIssue(halfEarly, at: half.now) == .unsettled,
                  MarketData.confirmedCloses(next.list.quotes["NEXT.HK"]!, at: next.now)?.base == 52.5 else {
                preconditionFailure("daily-hk fixture no longer yields the HKEX year-end, Lunar New Year and half-day close checks")
            }
            // Empty offline news on the same clock; the file is never created, so nothing is saved.
            let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "daily-hk-news.json")),
                                      client: offline, now: { now }, personalAccess: { false }, readKey: { _ in nil })
            emptyNews.loadIfNeeded()
            precondition(emptyNews.sources.isEmpty && emptyNews.storageError == nil)
            // SPRING.HK, HALF.HK and NEXT.HK as two compact lines each, read from the same MarketMark and SessionDaily the
            // board uses.
            func summary(_ scene: (list: Watchlist, now: Date), _ symbol: String) -> (String, String) {
                let q = scene.list.quotes[symbol]!
                let scope = SessionDaily(q, at: scene.now)
                guard let mark = MarketMark(q, tick: nil, now: scene.now, chinese: chinese),
                      let prior = scope?.previousSession(before: mark.day) else { return (symbol, "—") }
                let percent = { (value: Double?) in value.map { String(format: "%+.2f%%", $0) } ?? "—" }
                let price = { (value: Double) in value.formatted(.number.precision(.fractionLength(2))) }
                var detail = (chinese ? "单日 " : "Day ") + percent(mark.percent(.day)) + (chinese ? "，前收 " : " vs ") + prior
                    + (mark.base(.day).map { " " + price($0) } ?? "")
                if let anchor = scope?.yearAnchor(q), mark.base(.year) != nil {
                    detail += (chinese ? " · 年内 " : " · YTD ") + percent(mark.percent(.year)) + (chinese ? "，基准 " : " vs ")
                        + anchor.day + " " + price(anchor.close)
                }
                return ("\(symbol) · \(mark.day) · \(price(mark.price)) HKD", detail)
            }
            var halfLine = summary(half, "HALF.HK")
            halfLine.1 += (chinese ? " · 12:10:59 获取：" : " · Fetched 12:10:59: ")
                + (MarketData.dailyIssue(halfEarly, at: half.now)?.label(chinese) ?? "—")
            let summaries = [(chinese ? "春节后 2/20" : "After Lunar New Year", summary(spring, "SPRING.HK")),
                             (chinese ? "平安夜半日市 12:30" : "Christmas Eve half day 12:30", halfLine),
                             (chinese ? "2027 年初" : "2027 year start", summary(next, "NEXT.HK"))]
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                Text(chinese ? "香港 HKEX 日线（16:30 查看，16:11 确认收盘，半日市 12:11）：2026-01-02 前收为 2025-12-31 半日市，1/1 假期占位行不显示；GAP.HK 缺 12/31 前收，不以 12/30 替代；EARLY.HK 16:10:59 获取待确认；LATE.HK 缺 1/2 收盘。"
                             : "Hong Kong HKEX daily bars (viewed 16:30; close confirmed 16:11, or 12:11 after a half day): 2026-01-02 uses the 2025-12-31 half-day close and the 1/1 holiday placeholder is hidden. GAP.HK lacks 12/31 and 12/30 never substitutes, EARLY.HK was retrieved at 16:10:59 and LATE.HK misses the 1/2 close.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(chinese ? "2026-01-02 · 年内" : "2026-01-02 · YTD").font(.caption).foregroundStyle(.secondary)
                        MarketBoardView(chinese: chinese, positions: model.positions, list: model, active: "FULL.HK",
                                        previewTime: now, company: CompanyContext(), layout: .constant(.list),
                                        basis: .constant(.year), details: .constant(false), choose: { _ in })
                            .frame(height: 300)
                        ForEach(summaries, id: \.0) { item in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.0 + " · " + item.1.0).font(.caption.bold())
                                Text(item.1.1).font(.caption).foregroundStyle(.secondary)
                            }
                            .monospacedDigit().fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                        }
                    }.frame(width: 400, alignment: .leading)
                    WorkspaceHealth(chinese: chinese, list: model, news: emptyNews, alerts: alerts, briefing: briefing,
                                    automatic: false, visible: [], previewNow: now)
                        .frame(width: 660, height: 620)
                }
            }.padding(10).frame(width: 1100, height: 720, alignment: .topLeading))
        case "daily-tw":
            // Synthetic Taipei (TWSE) daily rules through the real Markets board and Workspace health: the 2026 year start
            // after the fixed 2025-12-31 close, Lunar New Year 2026 (2/12–2/13 settlement-only, 2/16–2/20 holidays), the 2027
            // year start and Lunar New Year 2027. A close counts from 13:31 (close + 60 s). ^TWII only follows the sessions.
            let scenes = try! Watchlist.syntheticTaipeiDaily()
            let (model, now) = scenes[0]
            let quote = { (symbol: String) in model.quotes[symbol]! }
            let spring = scenes[1], next = scenes[2], lunar = scenes[3]
            guard MarketData.displayHistory(quote("FULL.TW"), at: now).bars.map(\.day) == ["2025-12-30", "2025-12-31", "2026-01-02"],
                  MarketData.confirmedCloses(quote("FULL.TW"), at: now)?.base == 610,
                  MarketMark(quote("FULL.TW"), tick: nil, now: now)?.base(.year) == 610,
                  MarketMark(quote("GAP.TW"), tick: nil, now: now)?.missingPriorDay == "2025-12-31",
                  MarketData.dailyIssue(quote("EARLY.TW"), at: now) == .unsettled,
                  MarketData.dailyIssue(quote("LATE.TW"), at: now) == .missing("2026-01-02"),
                  !MarketData.coversSessionDaily(quote("^TWII"), at: now),
                  MarketData.confirmedCloses(spring.list.quotes["SPRING.TW"]!, at: spring.now)?.base == 700,
                  MarketData.confirmedCloses(next.list.quotes["NEXT.TW"]!, at: next.now)?.base == 810,
                  MarketData.confirmedCloses(lunar.list.quotes["LUNAR.TW"]!, at: lunar.now)?.base == 900 else {
                preconditionFailure("daily-tw fixture no longer yields the TWSE year-end, Lunar New Year and 13:31 close checks")
            }
            // Empty offline news on the same clock; the file is never created, so nothing is saved.
            let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "daily-tw-news.json")),
                                      client: offline, now: { now }, personalAccess: { false }, readKey: { _ in nil })
            emptyNews.loadIfNeeded()
            precondition(emptyNews.sources.isEmpty && emptyNews.storageError == nil)
            // SPRING.TW, NEXT.TW and LUNAR.TW as two compact lines each, read from the same MarketMark and SessionDaily the
            // board uses.
            func summary(_ scene: (list: Watchlist, now: Date), _ symbol: String) -> (String, String) {
                let q = scene.list.quotes[symbol]!
                let scope = SessionDaily(q, at: scene.now)
                guard let mark = MarketMark(q, tick: nil, now: scene.now, chinese: chinese),
                      let prior = scope?.previousSession(before: mark.day) else { return (symbol, "—") }
                let percent = { (value: Double?) in value.map { String(format: "%+.2f%%", $0) } ?? "—" }
                let price = { (value: Double) in value.formatted(.number.precision(.fractionLength(2))) }
                var detail = (chinese ? "单日 " : "Day ") + percent(mark.percent(.day)) + (chinese ? "，前收 " : " vs ") + prior
                    + (mark.base(.day).map { " " + price($0) } ?? "")
                if let anchor = scope?.yearAnchor(q), mark.base(.year) != nil {
                    detail += (chinese ? " · 年内 " : " · YTD ") + percent(mark.percent(.year)) + (chinese ? "，基准 " : " vs ")
                        + anchor.day + " " + price(anchor.close)
                }
                return ("\(symbol) · \(mark.day) · \(price(mark.price)) TWD", detail)
            }
            let summaries = [(chinese ? "春节后 2026-02-23" : "After Lunar New Year 2026", summary(spring, "SPRING.TW")),
                             (chinese ? "2027 年初" : "2027 year start", summary(next, "NEXT.TW")),
                             (chinese ? "春节后 2027-02-11" : "After Lunar New Year 2027", summary(lunar, "LUNAR.TW"))]
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                Text(chinese ? "台北 TWSE 日线（14:00 查看，13:31 确认收盘）：2026-01-02 前收为固定的 2025-12-31，1/1 休市占位行不显示；GAP.TW 缺 12/31 前收，不以 12/30 替代；EARLY.TW 13:30:59 获取待确认；LATE.TW 缺 1/2 收盘；^TWII 指数只按台湾证交所时段，日线未核对。"
                             : "Taipei TWSE daily bars (viewed 14:00; close confirmed 13:31): 2026-01-02 uses the fixed 2025-12-31 close and the 1/1 holiday placeholder is hidden. GAP.TW lacks 12/31 and 12/30 never substitutes, EARLY.TW was retrieved at 13:30:59, LATE.TW misses the 1/2 close and the ^TWII index follows TWSE sessions only, with daily bars unchecked.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(chinese ? "2026-01-02 · 年内" : "2026-01-02 · YTD").font(.caption).foregroundStyle(.secondary)
                        MarketBoardView(chinese: chinese, positions: model.positions, list: model, active: "FULL.TW",
                                        previewTime: now, company: CompanyContext(), layout: .constant(.list),
                                        basis: .constant(.year), details: .constant(false), choose: { _ in })
                            .frame(height: 300)
                        ForEach(summaries, id: \.0) { item in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.0 + " · " + item.1.0).font(.caption.bold())
                                Text(item.1.1).font(.caption).foregroundStyle(.secondary)
                            }
                            .monospacedDigit().fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                        }
                    }.frame(width: 400, alignment: .leading)
                    WorkspaceHealth(chinese: chinese, list: model, news: emptyNews, alerts: alerts, briefing: briefing,
                                    automatic: false, visible: [], previewNow: now)
                        .frame(width: 660, height: 620)
                }
            }.padding(10).frame(width: 1100, height: 720, alignment: .topLeading))
        case "daily-kr":
            // Synthetic Seoul (KRX 2026) daily rules through the real Markets board and Workspace health: the 2026 year start
            // after the fixed 2025-12-30 close on the 10:00 delayed-open day, Seollal (2/16–2/18), the 11/19 exam day
            // (10:00–16:30, confirmed 16:31) and the 12/31 closure. Every confirmation reads the session's own close.
            let scenes = try! Watchlist.syntheticSeoulDaily()
            let (model, now) = scenes[0]
            let quote = { (symbol: String) in model.quotes[symbol]! }
            let spring = scenes[1], exam = scenes[2], yearEnd = scenes[3]
            let examEarly = exam.list.quotes["EXAMEARLY.KS"]!
            guard MarketData.displayHistory(quote("FULL.KS"), at: now).bars.map(\.day) == ["2025-12-29", "2025-12-30", "2026-01-02"],
                  MarketData.confirmedCloses(quote("FULL.KS"), at: now)?.base == 50_000,
                  MarketMark(quote("FULL.KS"), tick: nil, now: now)?.base(.year) == 50_000,
                  MarketMark(quote("GAP.KS"), tick: nil, now: now)?.missingPriorDay == "2025-12-30",
                  MarketData.dailyIssue(quote("EARLY.KS"), at: now) == .unsettled,
                  MarketData.dailyIssue(quote("LATE.KS"), at: now) == .missing("2026-01-02"),
                  !MarketData.coversSessionDaily(quote("^KS11"), at: now),
                  MarketData.confirmedCloses(spring.list.quotes["SPRING.KS"]!, at: spring.now)?.base == 60_000,
                  MarketData.confirmedCloses(exam.list.quotes["EXAM.KS"]!, at: exam.now)?.base == 70_000,
                  MarketData.dailyIssue(examEarly, at: exam.now) == .unsettled,
                  MarketData.confirmedCloses(yearEnd.list.quotes["YEAREND.KS"]!, at: yearEnd.now)?.day == "2026-12-30" else {
                preconditionFailure("daily-kr fixture no longer yields the KRX year-end, Seollal, exam-day and closure checks")
            }
            // Empty offline news on the same clock; the file is never created, so nothing is saved.
            let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "daily-kr-news.json")),
                                      client: offline, now: { now }, personalAccess: { false }, readKey: { _ in nil })
            emptyNews.loadIfNeeded()
            precondition(emptyNews.sources.isEmpty && emptyNews.storageError == nil)
            // SPRING.KS, EXAM.KS and YEAREND.KS as two compact lines each, read from the same MarketMark and SessionDaily the
            // board uses.
            func summary(_ scene: (list: Watchlist, now: Date), _ symbol: String) -> (String, String) {
                let q = scene.list.quotes[symbol]!
                let scope = SessionDaily(q, at: scene.now)
                guard let mark = MarketMark(q, tick: nil, now: scene.now, chinese: chinese),
                      let prior = scope?.previousSession(before: mark.day) else { return (symbol, "—") }
                let percent = { (value: Double?) in value.map { String(format: "%+.2f%%", $0) } ?? "—" }
                let price = { (value: Double) in value.formatted(.number.precision(.fractionLength(0))) }
                var detail = (chinese ? "单日 " : "Day ") + percent(mark.percent(.day)) + (chinese ? "，前收 " : " vs ") + prior
                    + (mark.base(.day).map { " " + price($0) } ?? "")
                if let anchor = scope?.yearAnchor(q), mark.base(.year) != nil {
                    detail += (chinese ? " · 年内 " : " · YTD ") + percent(mark.percent(.year)) + (chinese ? "，基准 " : " vs ")
                        + anchor.day + " " + price(anchor.close)
                }
                return ("\(symbol) · \(mark.day) · \(price(mark.price)) KRW", detail)
            }
            var examLine = summary(exam, "EXAM.KS")
            examLine.1 += (chinese ? " · 16:30:59 获取：" : " · Fetched 16:30:59: ")
                + (MarketData.dailyIssue(examEarly, at: exam.now)?.label(chinese) ?? "—")
            let summaries = [(chinese ? "春节后 2026-02-19" : "After Seollal 2026-02-19", summary(spring, "SPRING.KS")),
                             (chinese ? "高考日 11-19 17:00" : "Exam day 11-19 17:00", examLine),
                             (chinese ? "12-31 休市日" : "12-31 closure", summary(yearEnd, "YEAREND.KS"))]
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                Text(chinese ? "首尔 KRX 日线（16:00 查看）：2026-01-02 10:00 开盘、15:30 收盘，15:31 确认；前收为固定的 2025-12-30，12/31、1/1 休市占位行不显示；GAP.KS 缺 12/30 前收，不以 12/31 或 12/29 替代；EARLY.KS 15:30:59 获取待确认；LATE.KS 缺 1/2 收盘；^KS11 指数只按韩交所时段，日线未核对。"
                             : "Seoul KRX daily bars (viewed 16:00): 2026-01-02 opened at 10:00 and closed at 15:30, confirmed from 15:31, against the fixed 2025-12-30 close; the 12/31 and 1/1 holiday placeholders are hidden. GAP.KS lacks 12/30 and neither 12/31 nor 12/29 substitutes, EARLY.KS was retrieved at 15:30:59, LATE.KS misses the 1/2 close and the ^KS11 index follows KRX sessions only, with daily bars unchecked.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(chinese ? "2026-01-02 · 年内" : "2026-01-02 · YTD").font(.caption).foregroundStyle(.secondary)
                        MarketBoardView(chinese: chinese, positions: model.positions, list: model, active: "FULL.KS",
                                        previewTime: now, company: CompanyContext(), layout: .constant(.list),
                                        basis: .constant(.year), details: .constant(false), choose: { _ in })
                            .frame(height: 300)
                        ForEach(summaries, id: \.0) { item in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.0 + " · " + item.1.0).font(.caption.bold())
                                Text(item.1.1).font(.caption).foregroundStyle(.secondary)
                            }
                            .monospacedDigit().fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                        }
                    }.frame(width: 400, alignment: .leading)
                    WorkspaceHealth(chinese: chinese, list: model, news: emptyNews, alerts: alerts, briefing: briefing,
                                    automatic: false, visible: [], previewNow: now)
                        .frame(width: 660, height: 620)
                }
            }.padding(10).frame(width: 1100, height: 720, alignment: .topLeading))
        default: return nil
        }
    }
}
