import SwiftUI

/// Scripted offline replies for the health-retry fixture: which symbols fail their next daily or minute request with
/// HTTP 503. Every other request gets a fixed synthetic series. Nothing leaves the process.
private final class HealthRetryScript: @unchecked Sendable {
    private let lock = NSLock()
    private var daily: Set<String> = []
    private var minute: Set<String> = []
    func fail(daily: Set<String> = [], minute: Set<String> = []) { lock.withLock { self.daily = daily; self.minute = minute } }
    func reply(_ request: URLRequest, at now: Date) throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let symbol = fields.first(where: { $0.name == "symbol" })?.value ?? ""
        let isMinute = fields.contains { $0.name == "interval" && $0.value == "1min" }
        let failing = lock.withLock { isMinute ? minute.contains(symbol) : daily.contains(symbol) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:00"
        let body = failing ? "" : isMinute
            ? #"{"status":"ok","meta":{"symbol":"\#(symbol)","currency":"USD"},"values":[{"datetime":"\#(formatter.string(from: now))","close":"101.5"}]}"#
            : #"{"status":"ok","meta":{"symbol":"\#(symbol)","currency":"USD","exchange_timezone":"America/New_York"},"values":[{"datetime":"2026-12-11","close":"101"},{"datetime":"2026-12-10","close":"100"}]}"#
        return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: failing ? 503 : 200, httpVersion: nil, headerFields: nil)!)
    }
}

@MainActor extension PreviewPages {
    /// Market board, intraday, replay, indicator and data-health previews; `nil` for other pages.
    func marketPage(_ name: String) -> AnyView? {
        switch name {
        case "market-overnight", "market-overnight-replay":
            // Real Markets pane on the synthetic overnight-across-midnight watchlist (Sunday 23:55 ET delayed trade viewed
            // Monday 00:10 ET): the quote box adds the trade date and time, the 12-14 trading day and the Friday 12-11 base
            // close. The replay page selects the eligible Friday Regular replay; its strip already names 12-11, so the
            // overnight line drops the base. No task fetches: previewLayout pins the clock to the series retrieval time.
            let model = try! Watchlist.syntheticOvernightDates()
            let replay = name == "market-overnight-replay"
            guard let history = model.quotes["QZNT"], let tick = model.ticks["QZNT"],
                  OvernightDates.resolve(tick, history: history, at: history.fetchedAt)
                      == OvernightDates(traded: "2026-12-13 23:55", zone: "EST", session: "2026-12-14", baseClose: "2026-12-11"),
                  model.regularMinutes["QZNT"]?.replayBaseDay(for: history, at: history.fetchedAt) == "2026-12-10" else {
                preconditionFailure("market-overnight fixture no longer dates Sunday 23:55 ET to trading day 12-14 against 12-11")
            }
            var selection = MarketSelection()
            selection.show(.all)
            return AnyView(MarketPane(chinese: chinese, list: model, refresh: {}, retryDaily: { _ in }, automatic: .constant(false),
                                      market: .constant(selection), windowVisible: false, previewLayout: .list, company: CompanyContext(),
                                      research: { _, _ in }, snapshot: { _ in nil }, earnings: { _, _ in }, previewReplay: replay))
        case "health-schedule", "health-overnight-due":
            // Real Data health in Automatic mode at two instants of one Twelve Data cooldown. At 10:30:45 (GMT+8, this Mac)
            // SYN and SYNO may refresh earlier from Alpaca overnight on their cached daily bars once the Alpaca cooldown ends
            // at 10:32:45; SYN.T waits for the Twelve Data end at 10:35:45. At 10:32:45 the overnight pair is due and SYN.T
            // still waits; at 10:35:45 the pending SYN daily fetch resumes at once. Quote and fetch times stay in exchange zones.
            let (model, now, night, until) = healthScheduleModel()
            let zone = TimeZone(identifier: "Asia/Singapore")!
            let shown = Set(model.positions.map(\.symbol))
            func plan(_ symbol: String, _ at: Date) -> Watchlist.AutomaticRefresh {
                model.automaticRefresh(for: symbol, visible: true, at: at)
            }
            guard !model.damaged, model.retryAfter == until, model.overnightRetry == night,
                  plan("SYN", now) == .init(at: night, overnight: true), plan("SYNO", now) == .init(at: night, overnight: true),
                  plan("SYN.T", now) == .init(at: until, overnight: false),
                  plan("SYNO", night).at <= night, plan("SYN.T", night) == .init(at: until, overnight: false),
                  plan("SYN", until) == .init(at: until, overnight: false) else {
                preconditionFailure("health-schedule fixture no longer shows an earlier overnight chance during the Twelve Data cooldown")
            }
            let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "health-schedule-news.json")),
                                      client: offline, now: { now }, personalAccess: { false }, readKey: { _ in nil })
            emptyNews.loadIfNeeded()
            let instant = name == "health-schedule" ? now : night
            return AnyView(VStack(alignment: .leading, spacing: 6) {
                Text(HealthQuoteTimes.localStamp(instant, chinese: chinese, local: zone))
                    .font(.caption).foregroundStyle(.secondary)
                WorkspaceHealth(chinese: chinese, list: model, news: emptyNews, alerts: alerts, briefing: briefing,
                                automatic: true, visible: shown, previewNow: instant, localZone: zone)
                    .frame(width: 1080, height: 640)
            }.padding(10).frame(width: 1100, height: 700, alignment: .topLeading))
        case "year-opening":
            let model = try! Watchlist.syntheticYearOpening()
            return AnyView(HStack(spacing: 16) {
                ForEach([MarketLayout.list, .standard, .compact]) { layout in
                    let stamp = layout == .standard ? "2026-01-02T15:30:00Z" : "2026-01-01T15:30:00Z"
                    MarketBoardView(chinese: chinese, positions: model.positions, list: model, active: "UP",
                                    previewTime: try! Date(stamp, strategy: .iso8601), company: CompanyContext(),
                                    layout: .constant(layout), basis: .constant(.year), details: .constant(false), choose: { _ in })
                        .frame(width: layout == .standard ? 360 : 310)
                }
            }.frame(height: 540))
        case "indicator-minutes":
            let now = minuteIndicators.ticks["AAPL"]?.timestamp
            return AnyView(VStack(alignment: .leading, spacing: 12) {
                ForEach([MarketBasis.day, .year], id: \.self) { basis in
                    Text(basis == .day ? (chinese ? "单日" : "Day") : (chinese ? "年内" : "YTD")).font(.headline)
                    IndicatorStrip(list: minuteIndicators, chinese: chinese, basis: basis, metrics: [], yields: [],
                        openYield: { _ in }, active: nil, previewTime: now, select: { _ in })
                }
            }.padding())
        case "indicator-year":
            return AnyView(IndicatorStrip(list: yearIndicators, chinese: chinese, basis: .year, metrics: [], yields: [],
                openYield: { _ in }, active: nil, previewTime: yearIndicators.quotes["UP"]?.fetchedAt, select: { _ in }).padding())
        case "indicator-format":
            return AnyView(IndicatorEditor(symbol: "^SAMPLE", chinese: chinese, unit: .basisPoints,
                format: IndicatorFormat(name: chinese ? "示例收益率" : "Sample yield", unit: .basisPoints, decimals: 3)) { _ in })
        case "extended-impact", "overnight-impact", "missing-prior":
            let night = name == "overnight-impact"
            let model = try! Watchlist.syntheticExtendedContribution(overnight: night, missingPrior: name == "missing-prior")
            let view = MarketBoardView(chinese: chinese, positions: model.positions, list: model, active: "SHORT",
                                       previewTime: model.ticks["SHORT"]!.timestamp + (night ? 900 : 0), company: CompanyContext(), layout: .constant(.list),
                                       basis: .constant(.day), details: .constant(false), previewBreakdown: true, choose: { _ in })
            return AnyView(view.background(.background, in: .rect(cornerRadius: 14)))
        case "replay-tail", "company-replay-tail":
            // Friday replay ends at 15:30 ET. The intraday chart must distinguish it from the 16:00 close.
            let model = try! Watchlist.syntheticReplayTail()
            let close = try! Date("2026-12-11T21:00:00Z", strategy: .iso8601)
            guard let history = model.quotes["QZRT"], let tick = model.regularMinutes["QZRT"],
                  tick.replayBaseDay(for: history, at: history.fetchedAt) == "2026-12-10",
                  MinuteClock.label(tick.timestamp, zone: TimeZone(identifier: "America/New_York")!) == "15:30",
                  tick.missingReplayTailClose(for: history) == close else {
                preconditionFailure("replay-tail fixture no longer stops at 15:30 ET short of the 16:00 close against 12-10")
            }
            if name == "replay-tail" {
                var selection = MarketSelection()
                selection.show(.all)
                return AnyView(MarketPane(chinese: chinese, list: model, refresh: {}, retryDaily: { _ in }, automatic: .constant(false),
                                          market: .constant(selection), windowVisible: false, previewLayout: .list, company: CompanyContext(),
                                          research: { _, _ in }, snapshot: { _ in nil }, earnings: { _, _ in }, previewReplay: true))
            }
            let data = CompanySnapshot(symbol: "QZRT", positions: model.positions, quotes: ["QZRT": history], context: CompanyContext(),
                                       news: [], now: history.fetchedAt, regular: ["QZRT": tick])
            guard let review = data.prices.minutes, review.kind == .regular, review.baseDay == "2026-12-10",
                  review.tailClose == close, data.prices.tick == nil else {
                preconditionFailure("company-replay-tail fixture no longer replays the 15:30 recording with its 16:00 close note")
            }
            return AnyView(CompanyDrawer(chinese: chinese, data: data, close: {}, research: {}, earnings: {}).frame(height: 650))
        case "board-impact", "year-contributions", "excluded-holdings", "year-entry-status":
            let opening = name != "board-impact"
            let model = try! opening ? Watchlist.syntheticYearContributions(withEntry: true) : Watchlist.syntheticContributionBoard()
            let now = model.ticks[opening ? "FLAT" : "NVDA"]!.timestamp
            if name == "excluded-holdings" {
                try! model.replace(model.positions + [Position(symbol: "LOCAL", shares: -1), Position(symbol: "OTHER", shares: 3)])
            }
            var visible = model.positions.filter { $0.symbol != "OTHER" }
            if name == "year-entry-status" {
                visible = visible.map { row in
                    guard row.symbol == "UP" || row.symbol == "STALE" else { return row }
                    return Position(symbol: row.symbol, shares: row.shares, cost: row.cost,
                                    since: row.symbol == "UP" ? "2026-01-05" : "2026-01-02")
                }
            }
            let view = MarketBoardView(chinese: chinese, positions: visible, list: model, active: "NVDA",
                                       previewTime: now, company: CompanyContext(), layout: .constant(.list),
                                       basis: .constant(.year), details: .constant(false), previewBreakdown: true, choose: { _ in })
            return AnyView(view.background(.background, in: .rect(cornerRadius: 14)))
        case "board-attention":
            let model = try! Watchlist.synthetic()
            let missing = Position(symbol: "SAMPLE", shares: 0)
            let rows = [missing] + Array(model.positions.prefix(3))
            return AnyView(MarketBoardView(chinese: chinese, positions: rows, list: model, active: missing.symbol,
                                          previewTime: ISO8601DateFormatter().date(from: "2026-12-14T22:00:00Z"),
                                          company: CompanyContext(), layout: .constant(.list), basis: .constant(.day),
                                          details: .constant(false), choose: { _ in }).frame(width: 335, height: 530))
        case "tile-minutes":
            let model = try! Watchlist.syntheticBoardMinutes()
            try! model.setIndicator("NVDA", unit: .percent, format: IndicatorFormat(name: "", unit: .percent, decimals: 4))
            return AnyView(HStack(spacing: 20) {
                ForEach([MarketLayout.standard, .compact]) { layout in
                    VStack(spacing: 12) {
                        ForEach([MarketBasis.day, .year], id: \.rawValue) { basis in
                            MarketBoardView(chinese: chinese, positions: Array(model.positions.prefix(4)), list: model, active: "NVDA",
                                            previewTime: model.ticks["NVDA"]?.timestamp, company: CompanyContext(),
                                            layout: .constant(layout), basis: .constant(basis), details: .constant(false), choose: { _ in })
                        }
                    }.frame(width: layout == .standard ? 360 : 300)
                }
            }.frame(height: 660))
        case "board-minutes":
            let model = try! Watchlist.syntheticBoardMinutes()
            return AnyView(HStack(spacing: 20) {
                ForEach([MarketBasis.day, .year], id: \.rawValue) { basis in
                    MarketBoardView(chinese: chinese, positions: model.positions, list: model, active: "NVDA",
                                    previewTime: model.ticks["NVDA"]?.timestamp, company: CompanyContext(),
                                    layout: .constant(.list), basis: .constant(basis), details: .constant(false), choose: { _ in })
                }
            }.frame(width: 710, height: 640))
        case "daily-inspect":
            // Synthetic NVDA month inspected in Markets as Points with 4 decimals: the pinned high's previous-close and
            // period changes and the footer's period change read in the same 4-decimal pt unit as the prices.
            let quote = list.quotes["NVDA"]!
            let history = MarketHistory(quote, period: .month, now: quote.fetchedAt)
            let format = IndicatorFormat(name: "", unit: .points, decimals: 4)!
            let model = Watchlist(file: nil, key: { nil })
            try! model.replace([Position(symbol: "NVDA", shares: 0)])
            try! model.setIndicator("NVDA", unit: .points, format: format)
            let readout = IndicatorReadout(list: model, symbol: "NVDA", inspecting: "NVDA")
            guard readout.unit == .points, readout.format == format else {
                preconditionFailure("daily-inspect readout no longer matches its 4-decimal pt chart format")
            }
            return AnyView(MarketHistoryView(history: history, currency: quote.currency, chinese: chinese,
                                             previewHigh: true, previewStyle: .candles, readout: readout)
                .environment(\.indicatorChartFormat, format)
                .frame(width: 760, height: 380).padding())
        case "minutes-prior":
            let open = try! Date("2026-11-27T14:30:00Z", strategy: .iso8601)
            let bars = (0..<210).map { i in
                MinutePoint(time: open + Double(i) * 60, price: 100 + sin(Double(i) / 15) + Double(i) / 90, run: 0)
            }
            let tick = IntradayQuote(symbol: "DEMO", currency: "USD", price: bars.last!.price, timestamp: bars.last!.time,
                                     phase: .regular, base: 100, minutes: bars)
            return AnyView(MinuteChart(tick: tick, position: Position(symbol: "DEMO", shares: 0),
                                       zone: TimeZone(identifier: "America/New_York")!, chinese: chinese, closeReview: true, replayBaseDay: "2026-11-25")
                .frame(width: 620, height: 310).padding())
        case "market-rotation":
            // Real MarketGroupBar and MarketRotationStatus at fixed instants of the synthetic rotation fixture, laid out at
            // the Markets pane width (window minus 22-point padding). The bindings are constant and no rotation task runs.
            let positions = MarketRotationSample.positions, quotes = MarketRotationSample.quotes, ticks = MarketRotationSample.ticks
            var selection = MarketSelection()
            selection.show(.all)
            let scenes: [(String, String, Date, String?, MarketRotation, Bool)] = [
                ("Fri 10:00 New York · regular, 4s into the step", "周五 10:00 纽约 · 正盘，本轮已过 4 秒",
                 MarketRotationSample.regular, "QZAA", MarketRotation(enabled: true, started: MarketRotationSample.regular - 4), true),
                ("Fri 16:05 New York · only QZBB has a valid after-hours quote", "周五 16:05 纽约 · 仅 QZBB 有有效盘后报价",
                 MarketRotationSample.afterHours, "QZAA", MarketRotation(enabled: true, started: MarketRotationSample.afterHours - 7), true),
                ("Fri 16:05 New York · QZBB already shown", "周五 16:05 纽约 · 已显示 QZBB",
                 MarketRotationSample.afterHours, "QZBB", MarketRotation(enabled: true, started: MarketRotationSample.afterHours - 7), true),
                ("Mon 12:30 Hong Kong lunch · morning quote not reused", "周一 12:30 香港午休 · 不沿用早盘报价",
                 MarketRotationSample.lunch, "QZHK", MarketRotation(enabled: true, started: MarketRotationSample.lunch - 3), true),
                ("Pointer over the panel", "指针在面板上",
                 MarketRotationSample.regular, "QZAA", MarketRotation(enabled: true, hovering: true, started: MarketRotationSample.regular - 4), false),
                ("Manual choice 18 seconds ago", "18 秒前手动选择",
                 MarketRotationSample.regular, "QZBB", MarketRotation(enabled: true, pinnedUntil: MarketRotationSample.regular + 42,
                                                                       started: MarketRotationSample.regular - 18), true),
                ("Editor open", "编辑器打开",
                 MarketRotationSample.regular, "QZAA", MarketRotation(enabled: true, started: MarketRotationSample.regular - 4), false),
            ]
            return AnyView(VStack(alignment: .leading, spacing: 10) {
                Text(chinese ? "轮播状态 · 固定时刻" : "Rotation status · fixed instants").font(.headline)
                ForEach(Array(scenes.enumerated()), id: \.offset) { index, scene in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(chinese ? scene.1 : scene.0).font(.caption).foregroundStyle(.secondary)
                        MarketGroupBar(chinese: chinese, totals: selection.visibleCounts(positions, quotes: quotes),
                                       market: .constant(selection), timer: .constant(scene.4), automatic: index == 1,
                                       status: MarketRotationStatus(timer: scene.4, running: scene.5, chinese: chinese, current: scene.3,
                                                                    members: selection.members(positions, quotes: quotes),
                                                                    quotes: quotes, ticks: ticks, names: MarketRotationSample.names,
                                                                    previewTime: scene.2))
                    }
                }
                Spacer(minLength: 0)
            }.padding(22).frame(width: 1100, height: 700, alignment: .topLeading))
        case "market-session":
            // Real MarketSessionRow and MarketSessionClock at fixed instants (no timeline), each beside the densest Markets
            // controls (Regular replay, 1 min and the 280-point period picker) at the 1100-point detail width (694 points).
            // Synthetic listings only; the period binding is constant and nothing is fetched.
            let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
            let listing = { (zone: String, symbol: String, currency: String) in
                QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: [], fetchedAt: instant("2026-01-01T00:00:00Z"))
            }
            let scenes: [(String, String, QuoteHistory, Date)] = [
                ("Shanghai Mon 10:00 · morning, counts down to lunch", "上海 周一 10:00 · 上午盘，倒计时到午休",
                 listing("Asia/Shanghai", "DEMO.SH", "CNY"), instant("2026-12-14T02:00:00Z")),
                ("Hong Kong Mon 12:30 · lunch break", "香港 周一 12:30 · 午休",
                 listing("Asia/Hong_Kong", "DEMO.HK", "HKD"), instant("2026-12-14T04:30:00Z")),
                ("Hong Kong 12-24 11:00 · half day, 12:00 is the close", "香港 12-24 11:00 · 半日市，12:00 即收市",
                 listing("Asia/Hong_Kong", "DEMO.HK", "HKD"), instant("2026-12-24T03:00:00Z")),
                ("Hong Kong 12-24 12:30 · after the half day", "香港 12-24 12:30 · 半日市收市后",
                 listing("Asia/Hong_Kong", "DEMO.HK", "HKD"), instant("2026-12-24T04:30:00Z")),
                ("Shanghai 02-18 · Spring Festival closure", "上海 02-18 · 春节休市",
                 listing("Asia/Shanghai", "DEMO.SH", "CNY"), instant("2026-02-18T04:00:00Z")),
                ("Shanghai 12-31 16:00 · next open in unlisted 2027", "上海 12-31 16:00 · 下次开盘在未列出的 2027 年",
                 listing("Asia/Shanghai", "DEMO.SH", "CNY"), instant("2026-12-31T08:00:00Z")),
                ("New York 11-27 12:00 · early close", "纽约 11-27 12:00 · 提前收市",
                 listing("America/New_York", "DEMO", "USD"), instant("2026-11-27T17:00:00Z")),
                ("Seoul Mon 10:00 · KRX 2026 calendar", "首尔 周一 10:00 · 按韩交所 2026 日历",
                 listing("Asia/Seoul", "DEMO.KS", "KRW"), instant("2026-12-14T01:00:00Z")),
                ("Futures code · no session", "期货代码 · 无交易时段",
                 listing("America/New_York", "GC=F", "USD"), instant("2026-12-14T15:00:00Z")),
            ]
            let checks = [
                (scenes[0], "上午盘 · 距午休 1:30:00"), (scenes[2], "半日市 · 距收市 1:00:00"),
                (scenes[3], "半日市已收市 · 当地 12-28 周一 09:30 开盘"), (scenes[5], "已收市 · 下一年日历待核实"),
            ]
            guard checks.allSatisfy({ MarketSessionStatus($0.0.2, at: $0.0.3).text(at: $0.0.3, chinese: true) == $0.1 }) else {
                preconditionFailure("market-session fixture no longer yields the lunch, half-day and calendar-boundary labels")
            }
            let tr = { (en: String, zh: String) in chinese ? zh : en }
            return AnyView(VStack(alignment: .leading, spacing: 7) {
                Text(tr("Session status · fixed instants · Markets detail width at 1100", "交易时段状态 · 固定时刻 · 1100 宽 Markets 详情")).font(.headline)
                ForEach(Array(scenes.enumerated()), id: \.offset) { _, scene in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(chinese ? scene.1 : scene.0).font(.caption).foregroundStyle(.tertiary)
                        MarketSessionRow(status: MarketSessionClock(history: scene.2, chinese: chinese, previewTime: scene.3,
                                                                    local: TimeZone(identifier: "UTC")!)) {
                            Button(tr("Regular replay", "正盘回看")) {}
                            Button(tr("1 min", "分时")) {}
                            Picker(tr("Chart period", "图表周期"), selection: .constant(MarketPeriod.ytd)) {
                                ForEach(MarketPeriod.allCases) { option in Text(option.label(chinese)).tag(option) }
                            }.labelsHidden().pickerStyle(.segmented).frame(width: 280)
                        }.frame(width: 694, alignment: .leading)
                    }
                }
                Spacer(minLength: 0)
            }.padding(22).frame(width: 1100, height: 700, alignment: .topLeading))
        case "market-zones":
            // Real MarketBoardView lists in the 310-point list column of an 1100-point Markets window. One synthetic
            // watchlist interleaves New York (QZEN, QZAL stored as US/Eastern), Toronto (QZEN.TO, same local name), Hong
            // Kong, Tokyo, Seoul (KRX 2026 calendar), a pair, an unscheduled London code and an unpriced code in its own order.
            // The third column is the real automatic market filter at that instant: New York is open, so it keeps QZEN and
            // QZAL (US/Eastern folded in) and drops the pair. One market, so rows drop the city label.
            let late = try! Watchlist.syntheticMarketZones(overnight: true), early = try! Watchlist.syntheticMarketZones(overnight: false)
            var following = MarketSelection()
            following.select(nil, markets: MarketSelection.representatives(early.list.positions, early.list.quotes), now: early.now)
            let filtered = following.members(early.list.positions, quotes: early.list.quotes)
            func labels(_ fixture: (list: Watchlist, now: Date), _ rows: [Position]) -> MarketSessionLabels {
                let board = MarketBoard(rows, quotes: fixture.list.quotes, ticks: fixture.list.ticks, basis: .day, now: fixture.now, chinese: true)
                return MarketSessionLabels(rows, quotes: fixture.list.quotes, marks: board.marks, now: fixture.now, chinese: true)
            }
            let night = labels(late, late.list.positions), day = labels(early, early.list.positions), single = labels(early, filtered)
            let expected = ["QZEN": "纽约 · 夜盘", "QZHK": "香港 · 午休", "QZEN.TO": "多伦多 · 已收市", "QZJP": "东京 · 交易中",
                            "QZAL": "纽约 · 已收市", "QZKR": "首尔 · 交易中"]
            guard following.current == .city(.newYork), filtered.map(\.symbol) == ["QZEN", "QZAL"],
                  night.mixed, day.mixed, !single.mixed, night.entries.mapValues(\.row) == expected,
                  day.entries["QZEN"]?.row == "纽约 · 交易中", day.entries["QZHK"]?.row == "香港 · 已收市" else {
                preconditionFailure("market-zones fixture no longer yields the mixed city and session labels")
            }
            let tr = { (en: String, zh: String) in chinese ? zh : en }
            let scenes: [(String, (list: Watchlist, now: Date), [Position])] = [
                (tr("Tue 12:30 Hong Kong · Mon 23:30 New York", "周二 12:30 香港 · 周一 23:30 纽约"), late, late.list.positions),
                (tr("Mon 10:00 New York · 23:00 Hong Kong", "周一 10:00 纽约 · 23:00 香港"), early, early.list.positions),
                (tr("Same time, following New York", "同一时刻，自动跟随纽约"), early, filtered),
            ]
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                Text(tr("Trading city and session in mixed lists · 310-point list column at 1100", "混合市场列表的交易城市与时段 · 1100 宽 310pt 列表栏")).font(.headline)
                HStack(alignment: .top, spacing: 14) {
                    ForEach(Array(scenes.enumerated()), id: \.offset) { _, scene in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(scene.0).font(.caption).foregroundStyle(.secondary)
                            MarketBoardView(chinese: chinese, positions: scene.2, list: scene.1.list, active: "QZEN", previewTime: scene.1.now,
                                            company: CompanyContext(), layout: .constant(.list), basis: .constant(.day),
                                            details: .constant(false), choose: { _ in })
                                .frame(width: 310)
                        }
                    }
                }
                Spacer(minLength: 0)
            }.padding(22).frame(width: 1100, height: 700, alignment: .topLeading))
        case "minutes-lunch", "minutes-review":
            let review = name == "minutes-review"
            let open = ISO8601DateFormatter().date(from: "2026-12-11T01:30:00Z")!
            let bars = (0...(review ? 149 : 330)).compactMap { i -> MinutePoint? in
                guard !(150..<210).contains(i) else { return nil }
                let x = Double(i)
                let price = 100 + x / 110 + sin(x / 13) + 0.25 * cos(x / 3)
                return MinutePoint(time: open + x * 60, price: price, run: i < 150 ? 0 : 1)
            }
            let tick = IntradayQuote(symbol: "DEMO", currency: "HKD", price: bars.last!.price, timestamp: bars.last!.time,
                                     phase: .regular, base: 100, minutes: bars,
                                     lunchBreak: review ? nil : DateInterval(start: open + 9000, end: open + 12600))
            return AnyView(MinuteChart(tick: tick, position: Position(symbol: "DEMO", shares: 0, cost: nil),
                                       zone: TimeZone(identifier: "Asia/Hong_Kong")!, chinese: chinese, morningReview: review,
                                       previewCursor: review ? open + 115 * 60 : nil)
                .environment(\.indicatorChartFormat, review ? IndicatorFormat(name: "", unit: .percent, decimals: 4) : nil)
                .frame(width: 800, height: 330).padding())
        case "minutes-indicator":
            // Synthetic yield quoted in percent, pinned as Basis points without a saved format and inspected in Markets.
            // The cursor rests on an earlier 4.35 bar against the 4.20 base (+15 bp); the 4.31 last bar (+11 bp) stays marked.
            let model = Watchlist(file: nil, key: { nil })
            try! model.replace([Position(symbol: "^YIELD", shares: 0)])
            try! model.setIndicator("^YIELD", unit: .basisPoints)
            let readout = IndicatorReadout(list: model, symbol: "^YIELD", inspecting: "^YIELD")
            let open = try! Date("2026-12-11T14:30:00Z", strategy: .iso8601)
            let bars = (0..<120).compactMap { i -> MinutePoint? in
                guard !(85..<90).contains(i) else { return nil }
                let price = i == 60 ? 4.35 : (i == 119 ? 4.31 : ((4.22 + 0.1 * sin(Double(i) / 38)) * 1000).rounded() / 1000)
                return MinutePoint(time: open + Double(i) * 60, price: price, run: i < 85 ? 0 : 1)
            }
            let tick = IntradayQuote(symbol: "^YIELD", currency: "%", price: bars.last!.price, timestamp: bars.last!.time,
                                     phase: .regular, base: 4.2, minutes: bars)
            let cursor = open + 60 * 60
            guard model.indicatorFormats.isEmpty, tick.nearestMinute(to: cursor)?.price == 4.35,
                  MinuteInspection.change(4.35, base: tick.base, readout: readout) == "+15 bp",
                  MinuteInspection.change(tick.price, base: tick.base, readout: readout) == "+11 bp" else {
                preconditionFailure("minutes-indicator fixture no longer shows +15 bp at the cursor and +11 bp at the last bar")
            }
            return AnyView(MinuteChart(tick: tick, position: Position(symbol: "^YIELD", shares: 0), zone: TimeZone(identifier: "America/New_York")!,
                                       chinese: chinese, previewCursor: cursor, readout: readout)
                .frame(width: 800, height: 330).padding())
        case "replay-shanghai":
            // Synthetic Shanghai 2026 Spring Festival closure (Feb 15–23). The 2/13 regular replay, viewed on 2/18 with a
            // daily refresh from 2/17, keeps its 2/12 baseline. Tail closure placeholders (2/16, 2/17) never replace it.
            let zone = TimeZone(identifier: "Asia/Shanghai")!
            let open = try! Date("2026-02-13T01:30:00Z", strategy: .iso8601)
            let minutes = (0..<330).compactMap { i -> MinutePoint? in
                guard !(120..<210).contains(i) else { return nil }
                let x = Double(i)
                return MinutePoint(time: open + x * 60, price: ((24.6 + x / 260 + 0.18 * sin(x / 17)) * 100).rounded() / 100,
                                   run: i < 120 ? 0 : 1)
            }
            let tick = IntradayQuote(symbol: "DEMO.SH", currency: "CNY", price: minutes.last!.price, timestamp: minutes.last!.time,
                                     phase: .regular, base: 24.5, minutes: minutes,
                                     lunchBreak: DateInterval(start: open + 7200, end: open + 12600))
            let placeholders = ["2026-02-16", "2026-02-17"].map { DailyPrice(day: $0, close: 25.1) }
            let history = QuoteHistory(symbol: "DEMO.SH", currency: "CNY", timezone: zone.identifier,
                                       bars: [DailyPrice(day: "2026-02-11", close: 24.3), DailyPrice(day: "2026-02-12", close: 24.5),
                                              DailyPrice(day: "2026-02-13", close: tick.price)] + placeholders,
                                       fetchedAt: try! Date("2026-02-17T02:00:00Z", strategy: .iso8601))
            let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
            let now = instant("2026-02-18T04:00:00Z")
            // Single-bar checks for the other recorded-day rules, all through replayBaseDay.
            func replay(_ last: String, base: Double, bars: [DailyPrice], fetched: String, at view: String) -> String? {
                let stamp = instant(last)
                let quote = QuoteHistory(symbol: "DEMO.SH", currency: "CNY", timezone: zone.identifier, bars: bars, fetchedAt: instant(fetched))
                return IntradayQuote(symbol: "DEMO.SH", currency: "CNY", price: 25, timestamp: stamp, phase: .regular, base: base,
                                     minutes: [MinutePoint(time: stamp, price: 25, run: 0)]).replayBaseDay(for: quote, at: instant(view))
            }
            let reopen = [DailyPrice(day: "2026-02-13", close: 24.8)] + placeholders + [DailyPrice(day: "2026-02-24", close: 25)]
            let january = [DailyPrice(day: "2025-12-30", close: 23.9), DailyPrice(day: "2025-12-31", close: 24.1),
                           DailyPrice(day: "2026-01-02", close: 24.4), DailyPrice(day: "2026-01-05", close: 25)]
            let yearEnd = [DailyPrice(day: "2026-12-30", close: 24.6), DailyPrice(day: "2026-12-31", close: 25)]
            guard tick.replayBaseDay(for: history, at: now) == "2026-02-12",
                  tick.replayBaseDay(for: history, at: instant("2026-02-24T01:29:59Z")) == "2026-02-12",
                  tick.replayBaseDay(for: history, at: instant("2026-02-24T01:30:00Z")) == nil,
                  tick.replayBaseDay(for: history, at: instant("2026-02-24T04:00:00Z")) == nil,
                  replay("2026-02-24T06:59:00Z", base: 24.8, bars: reopen, fetched: "2026-02-24T07:01:00Z", at: "2026-02-24T08:00:00Z") == "2026-02-13",
                  replay("2026-02-24T06:59:00Z", base: 25.1, bars: reopen, fetched: "2026-02-24T07:01:00Z", at: "2026-02-24T08:00:00Z") == nil,
                  replay("2026-01-05T06:59:00Z", base: 24.1, bars: january, fetched: "2026-01-05T07:01:00Z", at: "2026-01-05T09:00:00Z") == "2025-12-31",
                  replay("2026-01-05T06:59:00Z", base: 23.9, bars: Array(january.prefix(1)) + january.suffix(2), fetched: "2026-01-05T07:01:00Z", at: "2026-01-05T09:00:00Z") == nil,
                  replay("2026-12-31T06:59:00Z", base: 24.6, bars: yearEnd, fetched: "2026-12-31T07:01:00Z", at: "2026-12-31T15:00:00Z") == "2026-12-30",
                  replay("2026-12-31T06:59:00Z", base: 24.6, bars: yearEnd, fetched: "2026-12-31T07:01:00Z", at: "2026-12-31T16:00:00Z") == nil,
                  let baseDay = tick.replayBaseDay(for: history, at: now) else {
                preconditionFailure("replay-shanghai fixture no longer yields 2/13 replay on 2/18 against 2/12, ending at the 2/24 open")
            }
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                Text(chinese ? "春节休市中（2026-02-18 查看）回看 2/13 正盘；基准为录制日前一交易日 2/12 收盘，2/16–2/17 休市占位行不参与，2/24 09:30 开盘即失效。"
                             : "Viewed 2026-02-18 during the Spring Festival closure: the 2/13 regular replay keeps its 2/12 close. Placeholder bars on 2/16–2/17 are ignored. Replay ends at the 2/24 09:30 open.")
                    .font(.caption).foregroundStyle(.secondary)
                MinuteChart(tick: tick, position: Position(symbol: "DEMO.SH", shares: 0), zone: zone, chinese: chinese,
                            closeReview: true, replayBaseDay: baseDay, replayCrossDay: true)
            }.frame(width: 800, height: 350).padding())
        case "replay-tokyo":
            // Synthetic Tokyo JPX year end: 2026-12-30 is the last session (12/31 and 1/1 are listed closures, 1/2–1/3 a
            // weekend). The 12/30 regular replay, viewed on 2027-01-02, keeps its 12/29 baseline. Closure placeholders
            // (12/31, 1/1) never replace it and the 2027-01-04 09:00 open ends it.
            let zone = TimeZone(identifier: "Asia/Tokyo")!
            let open = try! Date("2026-12-30T00:00:00Z", strategy: .iso8601)
            let minutes = (0..<390).compactMap { i -> MinutePoint? in
                guard !(150..<210).contains(i) else { return nil }
                let x = Double(i)
                return MinutePoint(time: open + x * 60, price: (2_410 + x * 0.09 + 6 * sin(x / 19)).rounded(), run: i < 150 ? 0 : 1)
            }
            let tick = IntradayQuote(symbol: "DEMO.T", currency: "JPY", price: minutes.last!.price, timestamp: minutes.last!.time,
                                     phase: .regular, base: 2_400, minutes: minutes,
                                     lunchBreak: DateInterval(start: open + 9000, end: open + 12600))
            let placeholders = ["2026-12-31", "2027-01-01"].map { DailyPrice(day: $0, close: 2_455) }
            let history = QuoteHistory(symbol: "DEMO.T", currency: "JPY", timezone: zone.identifier,
                                       bars: [DailyPrice(day: "2026-12-28", close: 2_390), DailyPrice(day: "2026-12-29", close: 2_400),
                                              DailyPrice(day: "2026-12-30", close: tick.price)] + placeholders,
                                       fetchedAt: try! Date("2027-01-01T03:00:00Z", strategy: .iso8601))
            let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
            let now = instant("2027-01-02T03:00:00Z")
            // Single-bar checks for the other recorded-day rules, all through replayBaseDay.
            func replay(_ last: String, base: Double, bars: [DailyPrice], fetched: String, at view: String) -> String? {
                let stamp = instant(last)
                let quote = QuoteHistory(symbol: "DEMO.T", currency: "JPY", timezone: zone.identifier, bars: bars, fetchedAt: instant(fetched))
                return IntradayQuote(symbol: "DEMO.T", currency: "JPY", price: 2_460, timestamp: stamp, phase: .regular, base: base,
                                     minutes: [MinutePoint(time: stamp, price: 2_460, run: 0)]).replayBaseDay(for: quote, at: instant(view))
            }
            let reopen = [DailyPrice(day: "2026-12-30", close: 2_430)] + placeholders + [DailyPrice(day: "2027-01-04", close: 2_460)]
            let january = [DailyPrice(day: "2025-12-29", close: 2_350), DailyPrice(day: "2025-12-30", close: 2_360),
                           DailyPrice(day: "2025-12-31", close: 2_370), DailyPrice(day: "2026-01-05", close: 2_460)]
            let golden = [DailyPrice(day: "2026-04-30", close: 2_380), DailyPrice(day: "2026-05-04", close: 2_399)]
            let uncovered = [DailyPrice(day: "2027-12-28", close: 2_440), DailyPrice(day: "2027-12-29", close: 2_450)]
            guard tick.replayBaseDay(for: history, at: now) == "2026-12-29",
                  tick.replayBaseDay(for: history, at: instant("2027-01-03T23:59:59Z")) == "2026-12-29",
                  tick.replayBaseDay(for: history, at: instant("2027-01-04T00:00:00Z")) == nil,
                  tick.replayBaseDay(for: history, at: instant("2027-01-04T03:00:00Z")) == nil,
                  replay("2027-01-04T06:29:00Z", base: 2_430, bars: reopen, fetched: "2027-01-04T06:31:00Z", at: "2027-01-04T08:00:00Z") == "2026-12-30",
                  replay("2027-01-04T06:29:00Z", base: 2_455, bars: reopen, fetched: "2027-01-04T06:31:00Z", at: "2027-01-04T08:00:00Z") == nil,
                  replay("2026-01-05T06:29:00Z", base: 2_360, bars: january, fetched: "2026-01-05T06:31:00Z", at: "2026-01-05T09:00:00Z") == "2025-12-30",
                  replay("2026-01-05T06:29:00Z", base: 2_370, bars: january, fetched: "2026-01-05T06:31:00Z", at: "2026-01-05T09:00:00Z") == nil,
                  replay("2026-05-01T06:29:00Z", base: 2_380, bars: golden, fetched: "2026-05-04T03:00:00Z", at: "2026-05-06T03:00:00Z") == "2026-04-30",
                  replay("2026-05-01T06:29:00Z", base: 2_399, bars: golden, fetched: "2026-05-04T03:00:00Z", at: "2026-05-06T03:00:00Z") == nil,
                  replay("2027-12-30T06:29:00Z", base: 2_450, bars: uncovered, fetched: "2027-12-29T06:31:00Z", at: "2027-12-30T14:59:59Z") == "2027-12-29",
                  replay("2027-12-30T06:29:00Z", base: 2_450, bars: uncovered, fetched: "2027-12-29T06:31:00Z", at: "2027-12-30T15:00:00Z") == nil,
                  let baseDay = tick.replayBaseDay(for: history, at: now) else {
                preconditionFailure("replay-tokyo fixture no longer yields 12/30 replay on 1/2 against 12/29, ending at the 2027-01-04 open")
            }
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                Text(chinese ? "东京年末休市中（2027-01-02 查看）回看 2026-12-30 正盘；基准为录制日前一交易日 12/29 收盘，12/31、1/1 休市占位行不参与，2027-01-04 09:00 开盘即失效。"
                             : "Viewed 2027-01-02 during the Tokyo year-end closure: the 2026-12-30 regular replay keeps its 12/29 close. Placeholder bars on 12/31 and 1/1 are ignored. Replay ends at the 2027-01-04 09:00 open.")
                    .font(.caption).foregroundStyle(.secondary)
                MinuteChart(tick: tick, position: Position(symbol: "DEMO.T", shares: 0), zone: zone, chinese: chinese,
                            closeReview: true, replayBaseDay: baseDay, replayCrossDay: true)
            }.frame(width: 800, height: 350).padding())
        case "replay-hk":
            // Synthetic HKEX 2026 Lunar New Year eve half day: 2/16 trades 09:30–12:00 only (no lunch break, no afternoon),
            // then 2/17–2/19 are closures. The 2/16 replay, viewed on 2/18, keeps its 2/13 baseline (confirmed from 16:11).
            // The recorded last minute (11:59) is not the official close: the closing auction prices the 2/16 daily bar,
            // which is never the base. The 2026-02-20 09:30 open ends the replay.
            let zone = TimeZone(identifier: "Asia/Hong_Kong")!
            let (tick, auction, history, now) = Self.hongKongHalfDay()
            let minutes = tick.minutes
            let instant = { (text: String) in try! Date(text, strategy: .iso8601) }
            // Single-bar checks for the other recorded-day rules, all through replayBaseDay.
            func replay(_ last: String, base: Double, bars: [DailyPrice], fetched: String, at view: String) -> String? {
                let stamp = instant(last)
                let quote = QuoteHistory(symbol: "DEMO.HK", currency: "HKD", timezone: zone.identifier, bars: bars, fetchedAt: instant(fetched))
                return IntradayQuote(symbol: "DEMO.HK", currency: "HKD", price: 50, timestamp: stamp, phase: .regular, base: base,
                                     minutes: [MinutePoint(time: stamp, price: 50, run: 0)]).replayBaseDay(for: quote, at: instant(view))
            }
            let friday = [DailyPrice(day: "2026-02-12", close: 47.6), DailyPrice(day: "2026-02-13", close: 48)]
            let yearEnd = [DailyPrice(day: "2026-12-29", close: 49), DailyPrice(day: "2026-12-30", close: 49.5)]
            let late = [DailyPrice(day: "2027-12-29", close: 49), DailyPrice(day: "2027-12-30", close: 49.5)]
            let reopen = { (fetched: String) in
                TickSource.referenceBar(QuoteHistory(symbol: "DEMO.HK", currency: "HKD", timezone: zone.identifier, bars: friday + [auction],
                                                     fetchedAt: instant(fetched)), at: instant("2026-02-20T02:00:00Z"), phase: .regular)?.day
            }
            guard tick.lunchBreak == nil, minutes.last?.time == instant("2026-02-16T03:59:00Z"),
                  tick.replayBaseDay(for: history, at: now) == "2026-02-13",
                  tick.replayBaseDay(for: history, at: instant("2026-02-20T01:29:59Z")) == "2026-02-13",
                  tick.replayBaseDay(for: history, at: instant("2026-02-20T01:30:00Z")) == nil,
                  tick.replayBaseDay(for: history, at: instant("2026-02-20T04:30:00Z")) == nil,
                  replay("2026-02-16T03:59:00Z", base: 48, bars: friday, fetched: "2026-02-13T08:11:00Z", at: "2026-02-16T04:00:00Z") == "2026-02-13",
                  replay("2026-02-16T03:59:00Z", base: 48, bars: friday, fetched: "2026-02-13T08:10:59Z", at: "2026-02-16T04:00:00Z") == nil,
                  replay("2026-02-16T03:59:00Z", base: auction.close, bars: friday + [auction], fetched: "2026-02-16T04:11:00Z", at: "2026-02-16T05:00:00Z") == nil,
                  reopen("2026-02-16T04:10:59Z") == nil, reopen("2026-02-16T04:11:00Z") == "2026-02-16",
                  replay("2026-12-31T03:59:00Z", base: 49.5, bars: yearEnd, fetched: "2026-12-30T08:11:00Z", at: "2027-01-04T01:29:59Z") == "2026-12-30",
                  replay("2026-12-31T03:59:00Z", base: 49.5, bars: yearEnd, fetched: "2026-12-30T08:11:00Z", at: "2027-01-04T01:30:00Z") == nil,
                  replay("2027-12-31T03:59:00Z", base: 49.5, bars: late, fetched: "2027-12-30T08:11:00Z", at: "2027-12-31T15:59:59Z") == "2027-12-30",
                  replay("2027-12-31T03:59:00Z", base: 49.5, bars: late, fetched: "2027-12-30T08:11:00Z", at: "2027-12-31T16:00:00Z") == nil,
                  let baseDay = tick.replayBaseDay(for: history, at: now) else {
                preconditionFailure("replay-hk fixture no longer yields the 2/16 half-day replay on 2/18 against 2/13, ending at the 2/20 open")
            }
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                Text(chinese ? "港股春节前半日市（2026-02-18 查看）回看 2/16 正盘：仅 09:30–12:00 持续交易，无午休、无下午盘，末笔 11:59。基准为前一交易日 2/13 收盘（16:11 后获取确认），2/17–2/18 休市占位行不参与。"
                             : "HKEX Lunar New Year eve half day, viewed 2026-02-18: the 2/16 regular replay covers 09:30–12:00 only, with no lunch break or afternoon; last bar 11:59. The base is the prior session 2/13 (confirmed from data fetched after 16:11). Placeholder bars on 2/17–2/18 are ignored.")
                Text(chinese ? "末笔是录制的持续交易最后一笔，不是收市竞价后的官方收盘，2/16 日线不作基准。2/20 09:30 复开即失效（当日午休不恢复）；2/20 实时前收为 2/16 收盘，需 12:11 后获取。"
                             : "The last bar is the final recorded continuous-trading minute, not the official close set by the closing auction; the 2/16 daily bar is never the base. The replay ends at the 2/20 09:30 reopening (the lunch break does not revive it); live quotes on 2/20 use the 2/16 close, fetched after 12:11.")
                }.font(.caption).foregroundStyle(.secondary)
                MinuteChart(tick: tick, position: Position(symbol: "DEMO.HK", shares: 0), zone: zone, chinese: chinese,
                            closeReview: true, replayBaseDay: baseDay, replayCrossDay: true)
            }.frame(width: 800, height: 380).padding())
        case "health-calendar":
            // Real Data health for a synthetic watchlist at 2026-12-31 16:30 UTC: 00:30 on 2027-01-01 in Shanghai, Hong Kong and
            // Taipei, 01:30 in Tokyo and Seoul. Each market is judged in its own zone and counted once (two Shanghai listings,
            // a Tokyo index with the Tokyo equity); matching markets share one line. New York, Toronto and an unsupported zone
            // get no note (pairs, `=X` and `=F` codes are covered by CalendarCoverageTests), and nothing is counted as an issue. The archive file lives only in the
            // temporary fixture folder; nothing is fetched or saved.
            // Every row shows its daily date and exchange-local retrieval time with date and zone (Seoul 18:00 GMT+9).
            let (model, now, rows) = healthCalendarModel("health-calendar")
            let notices = CalendarCoverageNotice.notices(model.positions.compactMap { model.quotes[$0.symbol] }, at: now)
            guard model.quotes.count == rows, !model.damaged, notices.count == 2,
                  notices[0].cities == [.shanghai, .seoul], notices[0].kind == .currentYearEstimated,
                  notices[1].cities == [.hongKong, .tokyo, .taipei], notices[1].kind == .nextYearEstimated,
                  WorkspaceHealthIssues(list: model, at: now).total == 0 else {
                preconditionFailure("health-calendar fixture no longer groups Shanghai with Seoul and Hong Kong, Tokyo and Taipei")
            }
            let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "health-calendar-news.json")),
                                      client: offline, now: { now }, personalAccess: { false }, readKey: { _ in nil })
            emptyNews.loadIfNeeded()
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                Text(chinese ? "交易日历覆盖（UTC 2026-12-31 16:30，上海、香港、台北已是 2027-01-01 00:30，东京、首尔 01:30）：上海、首尔假日表止于 2026 年，当前已按工作日估算；香港、东京、台北覆盖至 2027 年，2028 年起估算。纽约、多伦多按规则日历，伦敦不在支持时区，均不提示；提示不计入异常。"
                             : "Calendar coverage at 2026-12-31 16:30 UTC (00:30 on 2027-01-01 in Shanghai, Hong Kong and Taipei, 01:30 in Tokyo and Seoul): the Shanghai and Seoul holiday tables end with 2026, so sessions are now weekday estimates; Hong Kong, Tokyo and Taipei run through 2027, with estimates from 2028. New York and Toronto follow rule calendars and London has no schedule, so they get no note. Notes are not counted as issues.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                WorkspaceHealth(chinese: chinese, list: model, news: emptyNews, alerts: alerts, briefing: briefing,
                                automatic: false, visible: [], previewNow: now)
                    .frame(width: 1080, height: 640)
            }.padding(10).frame(width: 1100, height: 720, alignment: .topLeading))
        case "health-retry":
            // Real Data health with per-symbol retry rows (see `healthRetryModel`): DUAL holds a daily and a current-session
            // intraday failure, READY a daily failure, each with its own cooldown. The scripted refreshes finish on the main
            // actor; give them a bounded moment, as health-checks does.
            @MainActor final class Built { var value: (model: Watchlist, now: Date)? }
            let built = Built()
            Task { @MainActor in built.value = await Self.healthRetryModel() }
            let deadline = Date() + 2
            while built.value == nil && Date() < deadline { RunLoop.main.run(mode: .default, before: Date() + 0.01) }
            guard let (model, now) = built.value else { preconditionFailure("health-retry fixture did not finish") }
            return healthRetryPage(model, now: now)
        case "health-ticks":
            // The health-calendar watchlist plus SYNO with four synthetic intraday quotes: SYN a current New York 1-minute
            // bar at 11:29 EST, SYN.T the Tokyo 2026-12-30 close (15:29 JST, still a closed-session review until the
            // 2027-01-04 open), SYN.KS a Seoul 2026-12-30 bar and SYNO an Alpaca overnight trade at 03:50 EST. Only SYN is
            // current; the others are tagged, dimmed and never counted. Nothing is fetched or saved.
            let (model, now, rows) = healthCalendarModel("health-ticks", intraday: true)
            let tokyoClose = try! Date("2026-12-30T06:29:00Z", strategy: .iso8601)
            let tokyoMinutes = (0..<30).map { i in
                MinutePoint(time: tokyoClose - Double(29 - i) * 60, price: 100.5 + Double(i) / 100, run: 0)
            }
            model.seedPreviewTicks([
                IntradayQuote(symbol: "SYN", currency: "USD", price: 101.8, timestamp: now - 60, phase: .regular, base: 101),
                IntradayQuote(symbol: "SYN.T", currency: "JPY", price: tokyoMinutes.last!.price, timestamp: tokyoClose,
                              phase: .regular, base: 100, minutes: tokyoMinutes),
                IntradayQuote(symbol: "SYN.KS", currency: "KRW", price: 101.2, timestamp: try! Date("2026-12-30T06:19:00Z", strategy: .iso8601),
                              phase: .regular, base: 100),
                IntradayQuote(symbol: "SYNO", currency: "USD", price: 100.6, timestamp: try! Date("2026-12-31T08:50:00Z", strategy: .iso8601),
                              phase: .overnight, base: 101, declaredDelay: 900),
            ])
            let states = ["SYN", "SYN.T", "SYN.KS", "SYNO"].map { HealthQuoteTimes.tick(model.ticks[$0]!, history: model.quotes[$0], at: now) }
            guard model.quotes.count == rows, !model.damaged, states == [.current, .closed, .cached, .cached],
                  WorkspaceHealthIssues(list: model, at: now).total == 0 else {
                preconditionFailure("health-ticks fixture no longer shows one current, one closed and two cached quotes")
            }
            let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "health-ticks-news.json")),
                                      client: offline, now: { now }, personalAccess: { false }, readKey: { _ in nil })
            emptyNews.loadIfNeeded()
            return AnyView(VStack(alignment: .leading, spacing: 8) {
                Text(chinese ? "纽约 11:30 · 对照当前分时、东京收盘回看，以及首尔和纽约夜盘的旧缓存。"
                             : "New York 11:30 · Current quote, Tokyo close and cached Seoul and overnight trades.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                WorkspaceHealth(chinese: chinese, list: model, news: emptyNews, alerts: alerts, briefing: briefing,
                                automatic: false, visible: [], previewNow: now)
                    .frame(width: 1080, height: 640)
            }.padding(10).frame(width: 1100, height: 720, alignment: .topLeading))
        case "health-checks":
            // Real Data health with this session's two stopped automatic checks: Research paused after a failed fetch and the
            // hourly Earnings calendar refresh stopped by a rate limit. Both fetches are synthetic and throw at once, the
            // example address is never contacted, and the calendar file in the temporary fixture folder is never created.
            let opened = Date()
            let content = ResearchImport(verdicts: [], indicators: [], benchmark: nil, skipped: 0)
            let research = ResearchPolling(authorized: { true }, fetch: { _ in throw ResearchSnapshot.Failure.invalid })
            research.start(address: "https://example.org/research.json", reviewed: ResearchSnapshot(exportedAt: opened, content: content), now: opened)
            research.tick(opened + ResearchPolling.Cadence.hourly.interval)
            let calendar = EarningsStore(fileURL: folder.appending(path: "health-checks-earnings.json"))
            calendar.load()
            let earnings = EarningsPolling(watched: { ["DEMO.A"] }, authorized: { true }, readKey: { "fixture" },
                                           fetch: { _, _ in throw EarningsFetchError.rateLimited })
            earnings.start(["DEMO.A"], calendar: calendar, now: opened)
            // Both checks finish on the main actor; give them a bounded moment before rendering.
            let deadline = Date() + 2
            while (research.paused == nil || earnings.busy || earnings.active) && Date() < deadline {
                RunLoop.main.run(mode: .default, before: Date() + 0.01)
            }
            // Empty watchlist and offline news, so only the two stopped checks are counted.
            let emptyList = Watchlist(file: nil, key: { nil })
            let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "health-checks-news.json")),
                                      client: offline, now: { opened }, personalAccess: { false }, readKey: { _ in nil })
            emptyNews.loadIfNeeded()
            let issues = WorkspaceHealthIssues(list: emptyList, news: emptyNews, research: research, earnings: earnings, at: opened)
            guard research.paused == .failed, earnings.halt == .provider(.rateLimited),
                  issues.total == 2, issues.research == 1, issues.earnings == 1,
                  !FileManager.default.fileExists(atPath: calendar.fileURL.path) else {
                preconditionFailure("health-checks fixture no longer pauses Research and stops the Earnings calendar refresh")
            }
            // No-op entries so both buttons show in place of the hints; they open, restart and clear nothing.
            return AnyView(WorkspaceHealth(chinese: chinese, list: emptyList, news: emptyNews, alerts: alerts,
                                           briefing: briefing, automatic: false, visible: [], research: research, earnings: earnings,
                                           previewNow: opened, openResearch: {}, openEarnings: {}).frame(width: 1050, height: 600))
        case "health":
            // Displaced stories loaded fresh, then two minutes pass with the page open: two cross seven days and await cleanup.
            let loadedAt = Date()
            let pageNow = loadedAt + 120
            let clock = PreviewClock(loadedAt)
            var state = news.state
            let feedTitle = state.sources.first?.title ?? ""
            func held(_ id: String, _ title: String, discovered: Date?) -> NewsItem {
                var item = NewsItem(id: id, sourceID: "fixture", sourceTitle: feedTitle, title: title, link: nil,
                                    published: discovered, snippet: "")
                item.discoveredAt = discovered
                return item
            }
            state.pending = [held("held-expiring-a", chinese ? "一周前发现的报道 A" : "Story discovered a week ago A", discovered: loadedAt - NewsStore.pendingRetention + 60),
                             held("held-expiring-b", chinese ? "一周前发现的报道 B" : "Story discovered a week ago B", discovered: loadedAt - NewsStore.pendingRetention + 90),
                             held("held-recent", chinese ? "昨日发现的报道" : "Story discovered yesterday", discovered: loadedAt - 86_400),
                             held("held-legacy", chinese ? "旧档报道（无发现时间）" : "Older archive story without discovery time", discovered: nil)]
            let disk = NewsPersistence(fileURL: folder.appending(path: "health-news.json"))
            try! disk.save(state)
            let fixture = NewsStore(persistence: disk, client: offline, now: { clock.now }, readKey: { _ in nil })
            fixture.loadIfNeeded()
            clock.set(pageNow)
            return AnyView(WorkspaceHealth(chinese: chinese, list: list, news: fixture, alerts: alerts,
                                           briefing: briefing, automatic: false, visible: [], previewNow: pageNow).frame(width: 1050, height: 600))
        default: return nil
        }
    }

    /// Synthetic health-calendar watchlist at 2026-12-31 16:30 UTC: 00:30 on 2027-01-01 in Shanghai, Hong Kong and Taipei,
    /// 01:30 in Tokyo and Seoul, 11:30 in New York. Daily bars were retrieved at 09:00 UTC (18:00 in Tokyo and Seoul).
    /// The intraday preview keeps only its four sample listings.
    private func healthCalendarModel(_ name: String, intraday: Bool = false) -> (model: Watchlist, now: Date, rows: Int) {
        struct Fixture: Encodable { var version = 1; var positions: [Position]; var quotes: [String: QuoteHistory] }
        let now = try! Date("2026-12-31T16:30:00Z", strategy: .iso8601)
        let fetched = try! Date("2026-12-31T09:00:00Z", strategy: .iso8601)
        let late = ["2026-12-29", "2026-12-30", "2026-12-31"], early = ["2026-12-29", "2026-12-30"]
        var rows: [(symbol: String, currency: String, zone: String, days: [String])] = [
            ("SYNA.SS", "CNY", "Asia/Shanghai", late), ("SYNB.SS", "CNY", "Asia/Shanghai", late),
            ("SYN.KS", "KRW", "Asia/Seoul", early), ("SYN.T", "JPY", "Asia/Tokyo", early), ("^SYNT", "JPY", "Asia/Tokyo", early),
            ("SYN.HK", "HKD", "Asia/Hong_Kong", late), ("SYN.TW", "TWD", "Asia/Taipei", late),
            ("SYN", "USD", "America/New_York", early), ("SYN:TSX", "CAD", "America/Toronto", early),
            ("SYN.L", "GBP", "Europe/London", early),
        ]
        if intraday {
            rows = rows.filter { ["SYN.KS", "SYN.T", "SYN"].contains($0.symbol) }
            rows.append(("SYNO", "USD", "America/New_York", early))
        }
        let positions = rows.map { Position(symbol: $0.symbol, shares: $0.symbol.hasPrefix("^") ? 0 : 10, cost: $0.symbol.hasPrefix("^") ? nil : 100) }
        var quotes: [String: QuoteHistory] = [:]
        for row in rows {
            quotes[row.symbol] = QuoteHistory(symbol: row.symbol, currency: row.currency, timezone: row.zone,
                                              bars: row.days.enumerated().map { DailyPrice(day: $1, close: 100 + Double($0)) },
                                              fetchedAt: fetched, instrumentType: row.symbol.hasPrefix("^") ? "Index" : nil)
        }
        let file = folder.appending(path: name + "-markets.json")
        try! JSONEncoder().encode(Fixture(positions: positions, quotes: quotes)).write(to: file)
        return (Watchlist(file: file, client: offline, clock: { now }, overnightKeys: { nil }, key: { nil }), now, rows.count)
    }

    /// Synthetic health-schedule watchlist on Sunday 2026-12-13 21:30:45 EST (02:30:45 UTC on 12-14, in the US overnight
    /// session), Automatic on with Alpaca overnight: the Twelve Data cooldown ends at 02:35:45 UTC and the Alpaca one at
    /// 02:32:45 UTC. SYN and SYNO hold fresh Friday daily bars (SYN's daily fetch is pending after the limit), SYN.T is a
    /// Tokyo equity without an overnight feed. Local times use a fixed Asia/Singapore zone; nothing is fetched or saved.
    private func healthScheduleModel() -> (model: Watchlist, now: Date, night: Date, until: Date) {
        struct Fixture: Encodable {
            var version = 1; var positions: [Position]; var quotes: [String: QuoteHistory]
            var retryAfter: Date; var overnightRetry: Date; var resumeSymbol: String; var pendingDaily: Bool
        }
        let now = try! Date("2026-12-14T02:30:45Z", strategy: .iso8601)
        let rows = [("SYN", "USD", "America/New_York", "2026-12-11T21:30:00Z"), ("SYNO", "USD", "America/New_York", "2026-12-11T21:30:00Z"),
                    ("SYN.T", "JPY", "Asia/Tokyo", "2026-12-11T09:00:00Z")]
        var quotes: [String: QuoteHistory] = [:]
        for (symbol, currency, zone, fetched) in rows {
            quotes[symbol] = QuoteHistory(symbol: symbol, currency: currency, timezone: zone,
                                          bars: [DailyPrice(day: "2026-12-10", close: 100), DailyPrice(day: "2026-12-11", close: 101)],
                                          fetchedAt: try! Date(fetched, strategy: .iso8601))
        }
        let file = folder.appending(path: "health-schedule-markets.json")
        try! JSONEncoder().encode(Fixture(positions: rows.map { Position(symbol: $0.0, shares: 10, cost: 100) }, quotes: quotes,
                                          retryAfter: now + 300, overnightRetry: now + 120, resumeSymbol: "SYN", pendingDaily: true))
            .write(to: file)
        let model = Watchlist(file: file, client: offline, clock: { now }, overnightKeys: { nil }, key: { nil })
        model.configure(RefreshOptions(minutes: 1, night: .overnight))
        return (model, now, now + 120, now + 300)
    }

    /// Synthetic health-retry watchlist on Monday 2026-12-14, New York regular session, driven through the real refresh
    /// paths with a scripted in-process client (fixed key text, no network, no saved archive):
    /// 10:20:45 EST everything loads; 10:30:45 READY's daily request and DUAL's minute request fail (HTTP 503, one-minute
    /// symbol backoff each); 10:31:30 DUAL's single daily request fails too (backoff to 10:32:30). Viewed at 10:32:00:
    /// READY daily and DUAL intraday may retry, DUAL daily still waits; CALM is healthy. Two symbols count, DUAL once.
    static func healthRetryModel() async -> (model: Watchlist, now: Date) {
        let opened = try! Date("2026-12-14T15:20:45Z", strategy: .iso8601)
        let clock = PreviewClock(opened)
        let script = HealthRetryScript()
        let model = Watchlist(file: nil, client: WebClient { try script.reply($0, at: clock.now) }, clock: { clock.now },
                              overnightKeys: { nil }, key: { "fixture" })
        try! model.replace([Position(symbol: "DUAL", shares: 10, cost: 100), Position(symbol: "READY", shares: 10, cost: 100),
                            Position(symbol: "CALM", shares: 5, cost: 90)])
        model.configure(RefreshOptions(minutes: 1, regular: true))
        await model.refresh(authorized: true)
        clock.set(opened + 600)
        script.fail(daily: ["READY"], minute: ["DUAL"])
        await model.refresh(authorized: true)
        clock.set(opened + 645)
        script.fail(daily: ["DUAL"])
        _ = await model.refreshDaily("DUAL", authorized: true)
        script.fail()
        clock.set(opened + 675)
        return (model, opened + 675)
    }

    /// The health-retry page for a built `healthRetryModel`; checks its states first. The Retry action is a no-op here,
    /// so no request is made; local times use a fixed Asia/Singapore zone.
    func healthRetryPage(_ model: Watchlist, now: Date) -> AnyView {
        let zone = TimeZone(identifier: "Asia/Singapore")!
        let dual = HealthRetry.rows("DUAL", list: model, busy: false, at: now)
        let ready = HealthRetry.rows("READY", list: model, busy: false, at: now)
        guard !model.damaged, !model.isRefreshing, model.retryAfter == nil,
              dual.map(\.kind) == [.daily, .intraday], dual.map(\.enabled) == [false, true], dual[0].until == now + 30,
              ready.map(\.kind) == [.daily], ready[0].enabled, HealthRetry.rows("CALM", list: model, busy: false, at: now).isEmpty,
              WorkspaceHealthIssues(list: model, at: now).symbols == 2 else {
            preconditionFailure("health-retry fixture no longer shows DUAL with two independent faults and READY ready to retry")
        }
        let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "health-retry-news.json")),
                                  client: offline, now: { now }, personalAccess: { false }, readKey: { _ in nil })
        emptyNews.loadIfNeeded()
        return AnyView(VStack(alignment: .leading, spacing: 8) {
            Text(chinese ? "纽约 10:32 · DUAL 日线与本交易段分时均失败，各自冷却、各自重试（日线待冷却结束）；READY 日线可重试；同一标的只计一项。示例按钮不发请求。"
                         : "New York 10:32 · DUAL failed both daily and current-session minutes, each with its own cooldown and Retry (daily still waiting); READY daily may retry. One symbol counts once. Sample buttons send nothing.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            WorkspaceHealth(chinese: chinese, list: model, news: emptyNews, alerts: alerts, briefing: briefing,
                            automatic: false, visible: [], previewNow: now, localZone: zone, retry: { _, _ in })
                .frame(width: 1080, height: 640)
        }.padding(10).frame(width: 1100, height: 720, alignment: .topLeading))
    }
}
