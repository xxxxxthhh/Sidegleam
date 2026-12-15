import SwiftUI

/// Receives the earnings-fetch-result batch while the preview spins the main run loop.
@MainActor private final class PreviewFetchBox {
    var report: EarningsFetchReport?
}

@MainActor extension PreviewPages {
    /// Earnings, company drawer and research previews; `nil` for other pages.
    func earningsPage(_ name: String) -> AnyView? {
        switch name {
        case "company-overnight":
            let list = try! Watchlist.syntheticExtendedContribution(overnight: true)
            let now = list.ticks["SHORT"]!.timestamp + 900
            let data = CompanySnapshot(symbol: "SHORT", positions: list.positions, quotes: list.quotes,
                                       context: CompanyContext(), news: [], now: now, ticks: list.ticks)
            return AnyView(CompanyDrawer(chinese: chinese, data: data, close: {}, research: {}, earnings: {}).frame(height: 650))
        case "company-overnight-dates":
            // Same drawer price section before and after the delayed trade expires.
            let model = try! Watchlist.syntheticOvernightDates()
            guard let history = model.quotes["QZNT"], let tick = model.ticks["QZNT"] else {
                preconditionFailure("company-overnight-dates fixture lost QZNT")
            }
            let now = history.fetchedAt
            let data = CompanySnapshot(symbol: "QZNT", positions: model.positions, quotes: model.quotes, context: CompanyContext(),
                                       news: [], now: now, ticks: model.ticks, regular: model.regularMinutes)
            let expired = CompanyPrices(symbol: "QZNT", positions: model.positions, quotes: model.quotes, ticks: model.ticks,
                                        regular: model.regularMinutes, now: tick.timestamp + 2101)
            guard data.prices.overnightDates == OvernightDates(traded: "2026-12-13 23:55", zone: "EST", session: "2026-12-14", baseClose: "2026-12-11"),
                  data.prices.tick?.phase == .overnight, data.prices.minutes?.kind == .regular, data.prices.minutes?.baseDay == "2026-12-10",
                  expired.tick == nil, expired.overnightDates == nil, expired.minutes?.baseDay == "2026-12-10" else {
                preconditionFailure("company-overnight-dates fixture no longer dates Sunday 23:55 ET to 12-14 against 12-11 beside the 12-10 replay")
            }
            let drawer = CompanyDrawer(chinese: chinese, data: data, close: {}, research: {}, earnings: {})
            struct PricePanel: View {
                let title: String
                let drawer: CompanyDrawer
                let snapshot: CompanyPrices
                @Environment(\.colorScheme) private var scheme
                var body: some View {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title).font(.headline)
                        Divider()
                        drawer.prices(snapshot, palette: ResearchPalette(dark: scheme == .dark))
                    }.padding(12).frame(width: 480).background(.regularMaterial, in: .rect(cornerRadius: 12))
                }
            }
            func panel(_ title: String, _ snapshot: CompanyPrices) -> some View {
                PricePanel(title: title, drawer: drawer, snapshot: snapshot)
            }
            return AnyView(HStack(alignment: .top, spacing: 18) {
                panel(chinese ? "QZNT · 夜盘有效 · 00:10 EST" : "QZNT · Overnight · 00:10 EST", data.prices)
                panel(chinese ? "QZNT · 夜盘报价已过期 · 00:30:01 EST" : "QZNT · Quote expired · 00:30:01 EST", expired)
            })
        case "company-replay":
            // The `replay-hk` fixture in the real 410-point company drawer: a long DEMO.HK holding viewed 2026-02-18 during
            // the Lunar New Year closures. Its stale 2/16 half-day tick is no live quote; the drawer replays the recorded
            // 09:30–11:59 minutes against the exact 2/13 close, while price, valuation and weight stay on daily bars.
            let (tick, _, history, now) = Self.hongKongHalfDay()
            let rows = [Position(symbol: "DEMO.HK", shares: 200, cost: 47.5)]
            let data = CompanySnapshot(symbol: "DEMO.HK", positions: rows, quotes: ["DEMO.HK": history], context: CompanyContext(),
                                       news: [], now: now, ticks: ["DEMO.HK": tick], regular: ["DEMO.HK": tick])
            let plain = CompanyPrices(symbol: "DEMO.HK", positions: rows, quotes: ["DEMO.HK": history], ticks: ["DEMO.HK": tick], now: now)
            guard let review = data.prices.minutes, review.kind == .regular, review.baseDay == "2026-02-13",
                  review.recordedDay == "2026-02-16", review.crossDay, data.prices.tick == nil, plain.minutes == nil,
                  data.prices.position?.marketValue == plain.position?.marketValue, data.prices.weight == plain.weight,
                  data.prices.regularMove?.live != true else {
                preconditionFailure("company-replay fixture no longer replays 2/16 against 2/13 on 2/18 outside valuation")
            }
            return AnyView(CompanyDrawer(chinese: chinese, data: data, close: {}, research: {}, earnings: {}).frame(height: 650))
        case "company-coverage":
            let now = try! Date("2026-10-23T21:20:00Z", strategy: .iso8601)
            let rows = [Position(symbol: "ABC", shares: 4, cost: 90), Position(symbol: "GAP", shares: -1), Position(symbol: "OTHER", shares: 2)]
            let quotes = ["ABC": QuoteHistory(symbol: "ABC", currency: "USD", timezone: "America/New_York",
                                             bars: [DailyPrice(day: "2026-10-22", close: 100), DailyPrice(day: "2026-10-23", close: 102)], fetchedAt: now),
                          "GAP": QuoteHistory(symbol: "GAP", currency: "USD", timezone: "America/New_York", bars: [], fetchedAt: now)]
            let data = CompanySnapshot(symbol: "ABC", positions: rows, quotes: quotes, context: CompanyContext(), news: [], now: now)
            return AnyView(CompanyDrawer(chinese: chinese, data: data, close: {}, research: {}, earnings: {}).frame(height: 650))
        case "earnings-peer-results", "earnings-origin", "earnings-link", "earnings-call", "earnings-market", "earnings-months", "earnings-stale", "earnings-certainty", "earnings-coverage", "earnings-close-batch", "earnings-close-check", "earnings-peer-prices", "earnings-daily-price", "earnings-daily-checked", "earnings-restored", "earnings-tracking", "earnings-retry", "earnings-batch", "earnings-saved", "earnings-backfill", "earnings-reaction", "health-tasks":
            let published = EarningsMoment(day: "2026-10-17", time: "04:05", zone: "Asia/Singapore")
            let clock = published.instant!.addingTimeInterval(name == "earnings-tracking" ? 3600 : ["earnings-retry", "earnings-restored", "health-tasks"].contains(name) ? 18000 : 4 * 86400)
            let file = folder.appending(path: name + ".json")
            let fixture = EarningsStore(fileURL: file)
            fixture.load()
            let event = EarningsEvent(symbol: "DEMO.A", day: "2026-10-16", session: .beforeOpen,
                                      reportedTime: published, epsEstimate: 1.2, epsActual: 1.41, updatedAt: clock)
            fixture.merge([event], now: clock)
            let history = QuoteHistory(symbol: event.symbol, currency: "USD", timezone: "America/New_York",
                                       bars: [DailyPrice(day: "2026-10-16", close: 100), DailyPrice(day: "2026-10-19", close: 105)], fetchedAt: clock)
            if name == "health-tasks", let window = EarningsAfterHoursHistory(event, history: history, now: clock) {
                // Real Data health with this session's three faulted post-earnings tasks, one item each: the after-hours retry
                // stopped on a basis mismatch, the daily history run still going with one close mismatch, and the first-close
                // refresh stopped after a failed request. Every fetch and refresh is synthetic and returns at once; nothing is
                // sent, no key is read and only temporary fixture files are written.
                var second = event
                second.symbol = "DEMO.B"
                fixture.merge([second], now: clock)
                let other = QuoteHistory(symbol: second.symbol, currency: history.currency, timezone: history.timezone,
                                         bars: history.bars, fetchedAt: clock)
                guard let secondWindow = EarningsAfterHoursHistory(fixture.events.first(where: { $0.symbol == second.symbol })!, history: other, now: clock) else {
                    preconditionFailure("health-tasks fixture lost its second window")
                }
                let daily = EarningsHistoryDaily(quotes: { [event.symbol: history, second.symbol: other] }, allowed: { true }, clock: { clock },
                                                 readKey: { "fixture" }, fetch: { item, _ in
                    throw item.symbol == event.symbol ? EarningsAfterHoursHistory.TrackingError.basisMismatch : EarningsAfterHoursHistory.TrackingError.noBars
                })
                daily.start([window, secondWindow], store: fixture)
                daily.tick(clock)
                // The retry starts from a saved partial reading and its first check is an hour later.
                let data = Data(#"{"status":"ok","meta":{"symbol":"DEMO.A","currency":"USD","interval":"5min"},"values":[{"datetime":"2026-10-16 23:20:00","close":"103.50"}]}"#.utf8)
                let retryClock = PreviewClock(clock)
                let retry = EarningsHistoryRetry(current: { _ in history }, allowed: { true }, readKey: { "fixture" }, clock: { retryClock.now },
                                                 liveClient: offline, fetch: { _, _ in throw EarningsAfterHoursHistory.TrackingError.basisMismatch })
                // Close refresh: a Friday-only series four days after the report is due for a refresh that fails at once.
                let closeAt = published.instant! + 4 * 86400
                let friday = QuoteHistory(symbol: event.symbol, currency: "USD", timezone: history.timezone,
                                          bars: [DailyPrice(day: event.day, close: 100)], fetchedAt: published.instant! + 3600)
                let close = EarningsCloseRefresh(allowed: { _ in true }, history: { _ in friday }, clock: { closeAt }, refresh: { _ in .idle })
                let deadline = Date() + 2
                func settle(_ done: () -> Bool) { while !done() && Date() < deadline { RunLoop.main.run(mode: .default, before: Date() + 0.01) } }
                settle { !daily.busy }
                fixture.historyArchive.save(try! window.decode(data), for: window)
                retry.start(window, store: fixture)
                retryClock.set(clock + 3600)
                retry.tick(clock + 3600)
                close.start(fixture.events.first(where: { $0.symbol == event.symbol })!, store: fixture)
                settle { retry.reason != nil && close.end != nil }
                let emptyList = Watchlist(file: nil, key: { nil })
                let emptyNews = NewsStore(persistence: NewsPersistence(fileURL: folder.appending(path: "health-tasks-news.json")),
                                          client: offline, now: { clock }, personalAccess: { false }, readKey: { _ in nil })
                emptyNews.loadIfNeeded()
                let issues = WorkspaceHealthIssues(list: emptyList, news: emptyNews, historyRetry: retry, historyDaily: daily, closeRefresh: close, at: clock)
                guard retry.reason == .basisMismatch, daily.active, daily.reason == nil, daily.mismatches == 1, close.end == .failed,
                      issues.earningsTasks == [.retry(basisMismatch: true), .daily(failed: false, conflicts: true, running: true), .close(peers: false)],
                      issues.total == 3 else {
                    preconditionFailure("health-tasks fixture no longer stops the retry, keeps the daily conflict and fails the close refresh")
                }
                // No-op entry so the one shared Earnings button shows in place of the per-line hints; it opens nothing.
                return AnyView(WorkspaceHealth(chinese: chinese, list: emptyList, news: emptyNews, alerts: alerts, briefing: briefing,
                                               automatic: false, visible: [], historyRetry: retry, historyDaily: daily, closeRefresh: close,
                                               previewNow: clock, openEarnings: {}).frame(width: 1050, height: 600))
            }
            if name == "earnings-market" {
                // Standalone call for a watched zero-share TSX listing; the stored US DEMO.A report is not watched and never matches it.
                let call = EarningsMoment(day: "2026-10-23", time: "08:30", zone: "America/Toronto")
                let entry = EarningsEvent(symbol: "DEMO.A:TSX", day: call.day, callOnly: true, fiscalPeriod: "3Q2026", callStatus: .confirmed,
                                          callTime: call, updatedAt: clock)
                fixture.merge([entry], now: clock)
                return AnyView(EarningsView(chinese: chinese, symbols: [entry.symbol], localName: { $0 == entry.symbol ? (chinese ? "示例矿业" : "Demo Mining") : nil },
                                            client: offline, storeURL: file, now: clock, focusSymbol: entry.symbol, openCompany: { _ in }, openResearch: { _, _ in },
                                            openMarket: { _ in false }, previewStore: fixture))
            }
            if ["earnings-call", "earnings-link", "earnings-origin"].contains(name) {
                let call = EarningsMoment(day: "2026-10-23", time: "17:00", zone: history.timezone)
                let entry = EarningsEvent(symbol: "DEMO.B", day: call.day, callOnly: true, fiscalPeriod: name == "earnings-link" ? "3Q2026" : nil, callStatus: .confirmed,
                                          callTime: call, updatedAt: clock)
                fixture.merge([entry], now: clock)
                if name == "earnings-link" || name == "earnings-origin" {
                    let report = EarningsEvent(symbol: entry.symbol, day: "2026-10-22", fiscalPeriod: "Q3", dateStatus: .estimated, updatedAt: clock)
                    fixture.merge([report], now: clock)
                    if name == "earnings-origin", let plan = EarningsCallLink(entry, report), fixture.attachCall(plan),
                       let saved = fixture.event(id: report.id) {
                        fixture.recordCheck(saved, at: clock)
                        return AnyView(EarningsView(chinese: chinese, symbols: [entry.symbol], client: offline, storeURL: file,
                                                    now: clock, focusSymbol: entry.symbol, previewStore: fixture))
                    }
                    return AnyView(EarningsCallLinkSheet(chinese: chinese, store: fixture, call: entry, saved: { _ in },
                                                         selected: EarningsCallLink(entry, report))
                        .background(.background, in: .rect(cornerRadius: 12)))
                }
                return AnyView(EarningsView(chinese: chinese, symbols: [entry.symbol], client: offline, storeURL: file, now: clock,
                                            focusSymbol: entry.symbol, previewStore: fixture))
            }
            if name == "earnings-months" {
                fixture.addUndated("DEMO.A")
                fixture.setMonth("2026-09", symbol: "DEMO.B")
                fixture.setMonth("2026-11", symbol: "DEMO.C")
                return AnyView(EarningsMonths(store: fixture, chinese: chinese, today: "2026-10-20", selected: "DEMO.A")
                    .background(.background, in: .rect(cornerRadius: 12)))
            }
            if name == "earnings-stale" {
                let entry = EarningsEvent(symbol: "DEMO.B", day: "2026-10-22", session: .afterClose,
                                          dateStatus: .stale, callStatus: .confirmed,
                                          releaseTime: EarningsMoment(day: "2026-10-22", time: "16:05", zone: history.timezone),
                                          callTime: EarningsMoment(day: "2026-10-23", time: "17:00", zone: history.timezone), updatedAt: clock)
                fixture.merge([entry], now: clock)
                fixture.setMonth("2026-11", symbol: "DEMO.C")
                return AnyView(EarningsView(chinese: chinese, symbols: [entry.symbol], client: offline, storeURL: file, now: clock,
                                            focusSymbol: entry.symbol, previewStore: fixture))
            }
            if name == "earnings-certainty" {
                let planned = EarningsEvent(symbol: "DEMO.B", day: "2026-10-22", session: .afterClose,
                                            dateStatus: .estimated, callStatus: .confirmed,
                                            callTime: EarningsMoment(day: "2026-10-29", time: "17:00", zone: history.timezone), updatedAt: clock)
                let confirmed = EarningsEvent(symbol: "DEMO.C", day: "2026-10-23", session: .beforeOpen,
                                              dateStatus: .confirmed, updatedAt: clock)
                fixture.merge([planned, confirmed], now: clock)
                return AnyView(EarningsView(chinese: chinese, symbols: [planned.symbol, confirmed.symbol], client: offline,
                                            storeURL: file, now: clock, previewStore: fixture))
            }
            if name == "earnings-coverage" {
                let stale = EarningsEvent(symbol: "DEMO.B", day: "2026-10-19", updatedAt: clock)
                let scheduled = EarningsEvent(symbol: "DEMO.D", day: "2026-11-10", updatedAt: clock)
                var call = EarningsEvent(symbol: "DEMO.C", day: "2026-10-29", callStatus: .confirmed,
                    callTime: EarningsMoment(day: "2026-10-29", time: "17:00", zone: "America/New_York"), updatedAt: clock)
                call.callOnly = true
                let coverage = EarningsScheduleCoverage(symbols: [event.symbol, stale.symbol, call.symbol, scheduled.symbol, "DEMO.E"],
                                                        events: [event, stale, scheduled, call], quotes: [:], today: "2026-10-20", now: clock,
                                                        months: ["DEMO.E": "2026-11"])
                return AnyView(EarningsCoverageSheet(chinese: chinese, coverage: coverage, open: { _ in }, add: { _ in },
                    resolve: { _, _ in false }, resolving: .init(symbol: "DEMO.E", month: "2026-11"))
                    .background(.background, in: .rect(cornerRadius: 12)))
            }
            if name == "earnings-close-batch" {
                var other = event
                other.symbol = "DEMO.B"
                var prior = event
                prior.day = "2026-07-16"
                prior.reportedTime = EarningsMoment(day: "2026-07-16", time: "16:05", zone: history.timezone)
                fixture.merge([other, prior], now: clock)
                let session = EarningsCloseRefresh(allowed: { _ in false }, history: { _ in nil }, refresh: { _ in .idle })
                return AnyView(EarningsCloseSheet(chinese: chinese, store: fixture, session: session, watch: [event.symbol, other.symbol],
                                                  quotes: [:], now: clock, previewSelection: [event.id, prior.id, other.id])
                    .background(.background, in: .rect(cornerRadius: 12)))
            }
            if name == "earnings-close-check" {
                let before = published.instant! + 3600
                let friday = QuoteHistory(symbol: event.symbol, currency: "USD", timezone: history.timezone,
                                          bars: [DailyPrice(day: event.day, close: 100)], fetchedAt: before)
                let session = EarningsCloseRefresh(allowed: { _ in true }, history: { _ in friday }, clock: { before }, refresh: { _ in .idle })
                session.start(fixture.events[0], store: fixture)
                precondition(session.waiting)
                return AnyView(EarningsView(chinese: chinese, symbols: [event.symbol], client: offline, storeURL: file, now: before,
                                            quotes: [event.symbol: friday], focusSymbol: event.symbol, previewStore: fixture, closeRefresh: session))
            }
            if name == "earnings-peer-prices" || name == "earnings-peer-results" {
                var book = EarningsImpactBook()
                book.addGroup(name: "Peers", id: "demo")
                for symbol in [event.symbol, "DEMO.B", "DEMO.C"] { book.add(symbol: symbol, to: "demo") }
                book.setBenchmark("BROAD")
                let old = QuoteHistory(symbol: "DEMO.C", currency: "USD", timezone: history.timezone,
                                       bars: [DailyPrice(day: event.day, close: 98)], fetchedAt: clock)
                let plan = EarningsPeerPrices.plan(event, book: book, watch: ["BROAD", "DEMO.B", "DEMO.C"],
                                                   quotes: [event.symbol: history, old.symbol: old], now: clock)!
                if name == "earnings-peer-results" {
                    var series = [event.symbol: history, old.symbol: old]
                    for symbol in ["BROAD", "DEMO.B"] {
                        series[symbol] = QuoteHistory(symbol: symbol, currency: "USD", timezone: history.timezone,
                                                      bars: history.bars, fetchedAt: clock)
                    }
                    let checks = Dictionary(uniqueKeysWithValues: plan.items.map { ($0.id, plan.checkSaved($0.id, quotes: series, now: clock)) })
                    let preview = EarningsPeerBatch(previewChecks: checks)
                    precondition(preview.savedCount == 3 && preview.comparableCount == 2)
                    return AnyView(EarningsPeerPriceSheet(chinese: chinese, plan: plan, current: { nil }, refresh: { _ in .idle },
                                                         batch: preview, selected: Set(checks.keys))
                        .background(.background, in: .rect(cornerRadius: 12)))
                }
                return AnyView(EarningsPeerPriceSheet(chinese: chinese, plan: plan, current: { plan }, refresh: { _ in .idle },
                                                     schedule: { _ in false }, automatic: true, selected: ["BROAD", "DEMO.C"])
                    .background(.background, in: .rect(cornerRadius: 12)))
            }
            if name == "earnings-daily-price" {
                let early = EarningsMoment(day: "2026-10-19", time: "16:05", zone: history.timezone).instant!
                let stale = QuoteHistory(symbol: history.symbol, currency: history.currency, timezone: history.timezone, bars: history.bars, fetchedAt: early)
                return AnyView(EarningsView(chinese: chinese, symbols: [event.symbol], client: offline, storeURL: file, now: clock,
                                            quotes: [event.symbol: stale], focusSymbol: event.symbol, previewStore: fixture, dailyRefresh: { _ in .idle }))
            }
            if name == "earnings-daily-checked" {
                // Saved single-listing refresh re-checked with the real local check at the fixed sample time.
                let check = EarningsDailyPriceView.check(event, quotes: [event.symbol: history], now: clock)
                let live = EarningsImpact.reaction(event, history: history, now: clock)
                let run = EarningsDailyPriceView.Run(event: event, feedback: .init(status: .saved, check: check))
                var measured = false
                if case .measured = check { measured = true }
                precondition(measured && EarningsDailyPriceView.visible(run, event: event, live: live))
                return AnyView(EarningsDailyPriceView(event: event, chinese: chinese, refresh: { _ in .idle }, live: live, run: .constant(run))
                    .padding(18).frame(width: 625, alignment: .leading).background(.background, in: .rect(cornerRadius: 12)))
            }
            if name == "earnings-tracking", let window = EarningsAfterHoursHistory(event, history: history, now: clock, tracking: true) {
                let retry = EarningsHistoryRetry(current: { _ in history }, allowed: { true }, readKey: { nil }, clock: { clock }, liveClient: offline)
                retry.track(window, store: fixture)
                retry.tick(window.end + 60)
                return AnyView(VStack(alignment: .leading, spacing: 14) {
                    EarningsRetryStatus(retry: retry, chinese: chinese)
                    Divider()
                    EarningsLiveHistoryView(window: window, retry: retry, store: fixture, now: window.end + 60, chinese: chinese)
                }.padding(18).frame(width: 625).background(.background, in: .rect(cornerRadius: 12)))
            }
            if name == "earnings-batch" {
                var second = event
                second.symbol = "DEMO.B"
                fixture.merge([second], now: clock)
                let other = QuoteHistory(symbol: second.symbol, currency: history.currency, timezone: history.timezone,
                                         bars: history.bars, fetchedAt: clock)
                return AnyView(EarningsHistoryBatchView(chinese: chinese, store: fixture, quotes: [event.symbol: history, second.symbol: other], client: offline, now: clock, daily: EarningsHistoryDaily(quotes: { [:] }, allowed: { false }), previewDaily: true).background(.background, in: .rect(cornerRadius: 12)))
            }
            if name != "earnings-reaction", let window = EarningsAfterHoursHistory(event, history: history, now: clock) {
                let data = Data(#"{"status":"ok","meta":{"symbol":"DEMO.A","currency":"USD","interval":"5min"},"values":[{"datetime":"2026-10-16 23:20:00","close":"103.50"}]}"#.utf8)
                let reading = try! window.decode(data)
                if name == "earnings-restored" {
                    fixture.historyArchive.save(reading, for: window)
                    let reopened = EarningsStore(fileURL: file)
                    reopened.load()
                    let friday = QuoteHistory(symbol: event.symbol, currency: "USD", timezone: history.timezone,
                                              bars: [DailyPrice(day: event.day, close: 100)], fetchedAt: clock)
                    return AnyView(EarningsView(chinese: chinese, symbols: [], client: offline, storeURL: file, now: clock,
                                                quotes: [event.symbol: friday], focusSymbol: event.symbol, previewStore: reopened))
                }
                if name == "earnings-retry" {
                    fixture.historyArchive.save(reading, for: window)
                    let retry = EarningsHistoryRetry(current: { _ in history }, allowed: { true }, readKey: { nil }, clock: { clock }, fetch: { _, _ in throw MarketFailure.unavailable })
                    retry.start(window, store: fixture)
                    precondition(retry.window == window)
                    return AnyView(VStack(alignment: .leading, spacing: 14) {
                        EarningsRetryStatus(retry: retry, chinese: chinese)
                        Divider()
                        EarningsAfterHoursHistoryView(window: window, chinese: chinese, client: offline, archive: fixture.historyArchive, canFetch: true, retry: retry, calendarStore: fixture, now: clock)
                    }.padding(18).frame(width: 625).background(.background, in: .rect(cornerRadius: 12)))
                }
                if name == "earnings-saved" {
                    fixture.historyArchive.save(reading, for: window)
                    let archive = EarningsHistoryArchive(calendar: file)
                    archive.load()
                    precondition(archive.reading(window) == reading)
                    return AnyView(EarningsAfterHoursHistoryView(window: window, chinese: chinese, client: offline, archive: archive, canFetch: false)
                        .padding(18).frame(width: 355).background(.background, in: .rect(cornerRadius: 12)))
                }
                return AnyView(EarningsHistoryReading(window: window, observation: reading, chinese: chinese)
                    .padding(18).frame(width: 355).background(.background, in: .rect(cornerRadius: 12)))
            }
            return AnyView(EarningsView(chinese: chinese, symbols: [], client: offline, storeURL: file, now: clock,
                                        quotes: [event.symbol: history], focusSymbol: event.symbol, previewStore: fixture))
        case "earnings-index":
            // Synthetic Tokyo listing published on 4/29 10:00 JST, the first day of the 2026 Golden Week (Showa Day, a JPX
            // closure; the provider placeholder bar is skipped). First day = 4/28 close → 4/30 close. The user-chosen ^N225
            // benchmark is a stored Markets series with a confirmed index type (points, JPX calendar): saved, reloaded and
            // compared over the same closes. Read at 4/30 16:00 from bars fetched at 15:45. Nothing is requested.
            let zone = "Asia/Tokyo"
            let published = EarningsMoment(day: "2026-04-29", time: "10:00", zone: zone)
            let fetched = EarningsMoment(day: "2026-04-30", time: "15:45", zone: zone).instant!
            let clock = EarningsMoment(day: "2026-04-30", time: "16:00", zone: zone).instant!
            let event = EarningsEvent(symbol: "DEMO.T", day: published.day, reportedTime: published, currency: "JPY",
                                      epsEstimate: 85, epsActual: 92, updatedAt: clock)
            func series(_ symbol: String, _ closes: [Double], type: String? = nil) -> QuoteHistory {
                QuoteHistory(symbol: symbol, currency: "JPY", timezone: zone,
                             bars: zip(["2026-04-27", "2026-04-28", "2026-04-29", "2026-04-30"], closes).map { DailyPrice(day: $0, close: $1) },
                             fetchedAt: fetched, instrumentType: type)
            }
            let stored = ["DEMO.T": series("DEMO.T", [1980, 2000, 2000, 2120]), "PEER.T": series("PEER.T", [1490, 1500, 1500, 1530]),
                          "PEER2.T": series("PEER2.T", [805, 800, 800, 788]),
                          "^N225": series("^N225", [37_900, 38_000, 38_000, 38_380], type: "Index")]
            let file = folder.appending(path: name + "-peers.json")
            let editor = EarningsImpactStore(fileURL: file)
            editor.load()
            editor.update { book in
                book.addGroup(name: chinese ? "东京制造" : "Tokyo makers", id: "tokyo")
                for symbol in ["DEMO.T", "PEER.T", "PEER2.T"] { book.add(symbol: symbol, to: "tokyo") }
                book.setBenchmark(" ^n225 ")
            }
            let peers = EarningsImpactStore(fileURL: file)
            peers.load()
            let listings = EarningsImpact.keyed(stored)
            let indices = EarningsImpact.indexBenchmarks(stored)
            let reaction = EarningsImpact.reaction(event, history: listings[event.symbol], now: clock)
            guard peers.book.benchmark == "^N225", listings["^N225"] == nil, indices.keys.sorted() == ["^N225"],
                  case let .value(baseDay, _, endDay, _) = reaction, baseDay == "2026-04-28", endDay == "2026-04-30",
                  let change = reaction.change, abs(change - 0.06) < 1e-9,
                  case let .observation(o) = EarningsImpact.observation(for: event, events: [event], quotes: listings.merging(indices) { a, _ in a },
                                                                        book: peers.book, now: clock),
                  o.benchmarkIssue == nil, o.benchmark == .value(baseDay: "2026-04-28", base: 38_000, endDay: "2026-04-30", end: 38_380),
                  let excess = o.groups.first?.all.excessMedian, abs(excess - 1) < 1e-9 else {
                preconditionFailure("earnings-index fixture no longer yields 4/28 → 4/30: DEMO.T +6.0%, ^N225 +1.0%, median excess +1.0 pp")
            }
            return AnyView(EarningsIndexPreview(chinese: chinese, event: event, quotes: listings, indexQuotes: indices, store: peers, now: clock)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(20))
        case "earnings-shanghai":
            // Synthetic Shanghai listing published on 10/5 10:00, inside the 2026 National Day closure. Placeholder bars
            // on 10/2 and 10/5 must be skipped, so the first-day window is 9/30 close → 10/8 close (+5.0%).
            let zone = "Asia/Shanghai"
            let published = EarningsMoment(day: "2026-10-05", time: "10:00", zone: zone)
            let fetched = EarningsMoment(day: "2026-10-08", time: "15:30", zone: zone).instant!
            let clock = EarningsMoment(day: "2026-10-08", time: "16:00", zone: zone).instant!
            let file = folder.appending(path: name + ".json")
            let fixture = EarningsStore(fileURL: file)
            fixture.load()
            let event = EarningsEvent(symbol: "DEMO.SH", day: published.day, reportedTime: published, currency: "CNY",
                                      epsEstimate: 0.8, epsActual: 0.92, updatedAt: clock)
            fixture.merge([event], now: clock)
            let bars = [("2026-09-28", 98.0), ("2026-09-29", 99.0), ("2026-09-30", 100.0), ("2026-10-02", 100.0),
                        ("2026-10-05", 100.0), ("2026-10-08", 105.0)].map { DailyPrice(day: $0.0, close: $0.1) }
            let history = QuoteHistory(symbol: event.symbol, currency: "CNY", timezone: zone, bars: bars, fetchedAt: fetched)
            let reaction = EarningsImpact.reaction(event, history: history, now: clock)
            guard case let .value(baseDay, _, endDay, _) = reaction, baseDay == "2026-09-30", endDay == "2026-10-08",
                  let change = reaction.change, abs(change - 0.05) < 1e-9, EarningsImpact.closedDay(history, at: published.instant!) else {
                preconditionFailure("earnings-shanghai fixture no longer yields 9/30 → 10/8 +5.0%")
            }
            return AnyView(EarningsView(chinese: chinese, symbols: [], client: offline, storeURL: file, now: clock,
                                        quotes: [event.symbol: history], focusSymbol: event.symbol, previewStore: fixture))
        case "earnings-tokyo":
            // Synthetic Tokyo listing published on 5/5 10:00 JST, inside the 2026 JPX Golden Week closure (5/4–5/6). The
            // 4/29, 5/4 and 5/6 placeholder bars are skipped, so the first-day window is 5/1 close → 5/7 close (+6.0%),
            // read at 5/7 16:00 from bars fetched at 15:45 (close + 15 minutes).
            let zone = "Asia/Tokyo"
            let published = EarningsMoment(day: "2026-05-05", time: "10:00", zone: zone)
            let fetched = EarningsMoment(day: "2026-05-07", time: "15:45", zone: zone).instant!
            let clock = EarningsMoment(day: "2026-05-07", time: "16:00", zone: zone).instant!
            let file = folder.appending(path: name + ".json")
            let fixture = EarningsStore(fileURL: file)
            fixture.load()
            let event = EarningsEvent(symbol: "DEMO.T", day: published.day, reportedTime: published, currency: "JPY",
                                      epsEstimate: 85, epsActual: 92, updatedAt: clock)
            fixture.merge([event], now: clock)
            let bars = [("2026-04-28", 1940.0), ("2026-04-29", 1960.0), ("2026-04-30", 1980.0), ("2026-05-01", 2000.0),
                        ("2026-05-04", 2000.0), ("2026-05-06", 2000.0), ("2026-05-07", 2120.0)].map { DailyPrice(day: $0.0, close: $0.1) }
            let history = QuoteHistory(symbol: event.symbol, currency: "JPY", timezone: zone, bars: bars, fetchedAt: fetched)
            let reaction = EarningsImpact.reaction(event, history: history, now: clock)
            guard case let .value(baseDay, _, endDay, _) = reaction, baseDay == "2026-05-01", endDay == "2026-05-07",
                  let change = reaction.change, abs(change - 0.06) < 1e-9, EarningsImpact.closedDay(history, at: published.instant!) else {
                preconditionFailure("earnings-tokyo fixture no longer yields 5/1 → 5/7 +6.0%")
            }
            return AnyView(EarningsView(chinese: chinese, symbols: [], client: offline, storeURL: file, now: clock,
                                        quotes: [event.symbol: history], focusSymbol: event.symbol, previewStore: fixture))
        case "earnings-recent":
            let result = EarningsMoment(day: "2026-10-22", time: "16:07", zone: "America/New_York")
            let clock = result.instant!.addingTimeInterval(7200)
            let file = folder.appending(path: "recent-results.json")
            let fixture = EarningsStore(fileURL: file)
            fixture.load()
            fixture.merge([
                EarningsEvent(symbol: "DEMO.A", day: result.day, reportedTime: result, epsEstimate: 1.2, epsActual: 1.41, updatedAt: clock),
                EarningsEvent(symbol: "DEMO.B", day: "2026-10-21", reportedTime: EarningsMoment(day: "2026-10-21", time: "16:00", zone: result.zone), revenueActual: 54000000, updatedAt: clock),
                EarningsEvent(symbol: "DEMO.C", day: "2026-10-26", session: .afterClose, updatedAt: clock)
            ], now: clock)
            return AnyView(EarningsView(chinese: chinese, symbols: [], client: offline, storeURL: file, now: clock,
                                        previewStore: fixture, previewWeek: true))
        case "earnings-local", "earnings-timing":
            let release = EarningsMoment(day: "2026-10-22", time: "16:05", zone: "America/New_York")
            let clock = release.instant!.addingTimeInterval(-2100)
            let call = EarningsMoment(day: "2026-10-23", time: "09:00", zone: "Asia/Tokyo")
            let file = folder.appending(path: name + ".json")
            let fixture = EarningsStore(fileURL: file)
            fixture.load()
            fixture.merge([EarningsEvent(symbol: "DEMO.A", day: release.day, session: .afterClose, fiscalPeriod: "Q3 2026",
                                         releaseTime: release, callTime: call, epsEstimate: 1.35, source: .sample, updatedAt: clock)], now: clock)
            if name == "earnings-local" {
                let quotes = ["DEMO.B": QuoteHistory(symbol: "DEMO.B", currency: "USD", timezone: release.zone, bars: [], fetchedAt: clock)]
                fixture.merge([
                    EarningsEvent(symbol: "DEMO.B", day: "2026-10-26", session: .afterClose, source: .sample, updatedAt: clock),
                    EarningsEvent(symbol: "DEMO.C", day: "2026-10-23", callTime: call, source: .sample, updatedAt: clock),
                    EarningsEvent(symbol: "DEMO.D", day: "2026-10-27", source: .sample, updatedAt: clock)
                ], now: clock)
                return AnyView(EarningsView(chinese: chinese, symbols: [], client: offline, storeURL: file, now: clock,
                                            quotes: quotes, previewStore: fixture, previewWeek: true))
            }
            return AnyView(EarningsView(chinese: chinese, symbols: [], client: offline, storeURL: file, now: clock,
                                        focusSymbol: "DEMO.A", previewStore: fixture))
        case "company-release-review":
            let now = Date(timeIntervalSince1970: 1_792_796_400)
            let moment = EarningsMoment(day: "2026-11-05", time: "17:00", zone: "America/New_York")
            let previous = EarningsEvent(symbol: "ABC", day: "2026-11-04", fiscalPeriod: "Q3", dateStatus: .stale,
                                         callStatus: .confirmed, callTime: moment, updatedAt: now)
            let scheduled = EarningsEvent(symbol: "ABC", day: "2026-11-06", dateStatus: .estimated, updatedAt: now)
            let data = CompanySnapshot(symbol: "ABC", positions: [], quotes: [:], context: CompanyContext(events: [previous, scheduled]), news: [], now: now)
            // Clickable like the Markets/News drawer; preview links do nothing.
            return AnyView(CompanyEarnings(chinese: chinese, data: data, open: { _ in }).padding(18).frame(width: 410).background(.background))
        case "company-month", "company-undated":
            let now = Date(timeIntervalSince1970: 1_792_796_400)
            let moment = EarningsMoment(day: "2026-11-05", time: "17:00", zone: "America/New_York")
            let call = EarningsEvent(symbol: "ABC", day: moment.day, callOnly: true, callStatus: .confirmed, callTime: moment, updatedAt: now)
            guard name == "company-month" else {
                let context = CompanyContext(events: [call], expectedMonths: ["ABC": EarningsCodec.unknownMonth])
                let data = CompanySnapshot(symbol: "ABC", positions: [], quotes: [:], context: context, news: [], now: now)
                return AnyView(CompanyEarnings(chinese: chinese, data: data).padding(18).frame(width: 410).background(.background))
            }
            // A passed plan with no saved result beside an older reported quarter, the month forecast and the call.
            let gap = EarningsEvent(symbol: "ABC", day: "2026-10-21", fiscalPeriod: "Q3 FY2026", dateStatus: .estimated, updatedAt: now)
            let older = EarningsEvent(symbol: "ABC", day: "2026-07-22", fiscalPeriod: "Q2 FY2026", epsEstimate: 1.1, epsActual: 1.2, updatedAt: now)
            let context = CompanyContext(events: [call, gap, older], expectedMonths: ["ABC": "2026-11"])
            let data = CompanySnapshot(symbol: "ABC", positions: [], quotes: [:], context: context, news: [], now: now)
            return AnyView(CompanyEarnings(chinese: chinese, data: data, open: { _ in }).padding(18).frame(width: 410).background(.background))
        case "company-tracking":
            let now = Date(timeIntervalSince1970: 1_792_796_400)
            var verdict = ResearchSample.verdicts(today: "2026-10-23").first { !$0.monitoring.isEmpty }!
            verdict.archived = false
            verdict.sample = false
            verdict.stale = false
            verdict.stanceDay = "2026-09-01"
            var item = verdict.monitoring[0]
            item.metric = chinese ? "新订单增长" : "New order growth"
            item.trigger = chinese ? "同比增幅低于 5%" : "Annual growth below 5%"
            item.latest = "Q3 FY2026 · +8%"
            item.readingAsOf = "2026-10-05"
            item.sourceReading = ResearchSourceReading(latest: "Q3 FY2026 · +8%", reading: .within, day: "2026-10-06")
            verdict.monitoring = [item]
            let next = EarningsEvent(symbol: verdict.symbol, day: "2026-10-26", fiscalPeriod: "Q4 FY2026", researchID: verdict.id, updatedAt: now)
            var last = EarningsEvent(symbol: verdict.symbol, day: "2026-10-02", fiscalPeriod: "Q3 FY2026", updatedAt: now)
            last.epsActual = 1.2
            let context = CompanyContext(verdicts: [verdict], events: [next, last], today: "2026-10-23")
            let data = CompanySnapshot(symbol: verdict.symbol, positions: [], quotes: [:], context: context, news: [], now: now)
            // Edit buttons as in the Markets, News and Earnings drawers; preview edits do nothing.
            return AnyView(CompanyEarnings(chinese: chinese, data: data, edit: { _, _ in }).padding(18).frame(width: 410).background(.background))
        case "company-earnings":
            let now = Date(timeIntervalSince1970: 1_792_796_400)
            var next = EarningsEvent(symbol: "DEMO.A", day: "2026-10-26", fiscalPeriod: "Q4 FY2026", updatedAt: now)
            next.releaseTime = EarningsMoment(day: next.day, time: "16:30", zone: "America/New_York")
            next.callTime = EarningsMoment(day: "2026-10-27", time: "08:00", zone: "America/New_York")
            next.callStatus = .confirmed
            next.dateStatus = .estimated
            next.epsEstimate = 1.4
            next.epsAnalysts = 12
            next.epsTrend = EarningsEpsTrend(current: 1.4, d7: 1.35, d30: 1.30)
            next.consensus = [
                EarningsConsensusSnapshot(takenAt: now - 10 * 86400, revenueEstimate: 5.6e9, revenueCurrency: "USD"),
                EarningsConsensusSnapshot(takenAt: now - 86400, revenueEstimate: 5.4e9, revenueCurrency: "USD")
            ]
            next.revisions = [EarningsRevision(asOf: "2026-10-02", epsEstimate: 1.35)]
            var reports = [next]
            for i in 0..<4 {
                var past = EarningsEvent(symbol: next.symbol, day: ["2026-07-23", "2026-04-23", "2026-01-23", "2025-10-23"][i], updatedAt: now)
                past.epsActual = 1.24
                past.epsEstimate = 1.2
                past.revenueActual = 5_520_000_000
                reports.append(past)
            }
            let data = CompanySnapshot(symbol: next.symbol, positions: [], quotes: [:], context: CompanyContext(events: reports), news: [], now: now)
            // Clickable like the Markets/News drawer; preview links do nothing.
            return AnyView(CompanyEarnings(chinese: chinese, data: data, open: { _ in }).padding(18).frame(width: 410).background(.background))
        case "company-stale":
            var v = ResearchSample.verdicts(today: "2026-10-23").first!
            v.stale = true
            v.archived = false
            v.sample = false
            v.stanceDay = "2026-10-01"
            v.thesis = chinese ? "当时预计需求回升，仍需核对后续订单。" : "Demand was expected to recover, pending confirmation from orders."
            v.evidence = [ResearchEvidence(id: "sample", day: "2026-10-16", direction: .contradicts,
                title: chinese ? "订单增速回落" : "Order growth slowed", detail: "", source: chinese ? "示例季度报告" : "Sample quarterly report")]
            return AnyView(CompanyStaleResearch(verdict: v, chinese: chinese, expanded: true).padding(18).frame(width: 410).background(.background))
        case "company-research":
            let now = Date(timeIntervalSince1970: 1_792_796_400)
            var v = ResearchSample.verdicts(today: "2026-10-23").first { !$0.monitoring.isEmpty }!
            v.sample = false
            v.archived = false
            v.stale = false
            v.stanceDay = "2026-10-01"
            v.priceAtStance = 100
            v.monitoring[0].nextCheck = "2026-10-10"
            v.monitoring[0].reading = nil
            v.monitoring[0].readingAsOf = nil
            func quote(_ symbol: String, _ price: Double) -> QuoteHistory {
                QuoteHistory(symbol: symbol, currency: v.currency, timezone: "America/New_York",
                             bars: [DailyPrice(day: v.stanceDay, close: 100), DailyPrice(day: "2026-10-23", close: price)], fetchedAt: now)
            }
            let summary = CompanyResearch(v, benchmark: "^GSPC", quotes: [v.symbol: quote(v.symbol, 102), "^GSPC": quote("^GSPC", 105)], now: now)!
            return AnyView(CompanyResearchSection(summary: summary, chinese: chinese).padding(18).frame(width: 410).background(.background))
        case "company-news":
            let now = Date(timeIntervalSince1970: 1_792_796_400)
            let items = ["Quarterly results", "Investor meeting", "Revenue rises"].enumerated().map { index, title in
                NewsItem(id: String(index), sourceID: "demo", sourceTitle: index == 2 ? "Demo Wire" : "Sample News", title: "[ABC] " + title,
                         link: nil, published: now - 3600 * Double(index + 1), snippet: index == 1 ? "Synthetic excerpt" : "")
            }
            let event = NewsRankedEvent(id: "fixture", batchID: "preview", title: chinese ? "季度营收增长，全年展望不变" : "Quarterly revenue rises, outlook unchanged", importance: .high,
                                        members: [NewsRankedMember(item: items[0]), NewsRankedMember(item: items[2])], rankedAt: now - 90, model: "demo")
            let brief = NewsOverviewArchive.Entry(id: UUID(), savedAt: now - 30,
                text: chinese ? "示例公司本季营收增长 8%，管理层维持全年预期。" : "The fictional company grew revenue 8% and maintained its full-year outlook.", eventID: event.id)
            let data = CompanySnapshot(symbol: "ABC", positions: [], quotes: [:], context: CompanyContext(), news: Array(items.prefix(2)), now: now, events: [event], briefs: [brief])
            // Temporary archive only: the whole synthetic event is saved, so the row shows its filled star.
            let disk = NewsPersistence(fileURL: folder.appending(path: chinese ? "company-news-zh.json" : "company-news-en.json"))
            var feed = NewsState()
            feed.sources = [NewsSource(id: "demo", url: "https://example.org/rss", title: "Sample News", addedAt: now)]
            feed.cache["demo"] = NewsFeedSnapshot(title: "Sample News", items: Array(items.prefix(2)), fetchedAt: now)
            feed.ranking.events = [event]
            try! disk.save(feed)
            let fixture = NewsStore(persistence: disk, client: offline, now: { now }, personalAccess: { true }, readKey: { _ in nil })
            fixture.prepareCompanyEvents()
            if fixture.savedEvents.entry(event.id) == nil { precondition(fixture.saveCompanyEvent(event) == .done) }
            return AnyView(VStack(alignment: .leading, spacing: 18) {
                CompanyHeadlines(data: data, chinese: chinese, news: fixture, expanded: 0)
            }.padding(18).frame(width: 410).background(.background))
        case "company-share-class":
            // Synthetic records saved only under GOOG, viewed from a GOOGL drawer opened in Markets or News. GOOGL keeps its own
            // price and empty stance; the compact box links GOOG's exact verdict and its Earnings list. Preview links do nothing.
            let now = Date(timeIntervalSince1970: 1_792_796_400)
            var v = ResearchSample.verdicts(today: "2026-10-23").first!
            v.symbol = "GOOG"
            v.company = "Alphabet"
            v.sample = false
            v.archived = false
            v.stale = false
            v.stanceDay = "2026-10-01"
            var report = EarningsEvent(symbol: "GOOG", day: "2026-07-23", fiscalPeriod: "Q2 2026", updatedAt: now)
            report.epsActual = 2.1
            let context = CompanyContext(verdicts: [v], events: [report], today: "2026-10-23")
            let quote = QuoteHistory(symbol: "GOOGL", currency: "USD", timezone: "America/New_York",
                                     bars: [DailyPrice(day: "2026-10-22", close: 100), DailyPrice(day: "2026-10-23", close: 101)], fetchedAt: now)
            let data = CompanySnapshot(symbol: "GOOGL", positions: [], quotes: ["GOOGL": quote], context: context, news: [], now: now)
            guard let related = data.related, related.symbol == "GOOG", related.verdictID == v.id, related.hasReports,
                  data.verdict == nil, data.last == nil else {
                preconditionFailure("company-share-class fixture no longer links GOOG's verdict and reports from GOOGL alone")
            }
            return AnyView(CompanyDrawer(chinese: chinese, data: data, close: {}, research: {}, earnings: {},
                                         relatedResearch: { _, _ in }, relatedEarnings: { _ in }).frame(height: 650))
        case "company-detail":
            let now = Date(timeIntervalSince1970: 1_792_796_400)
            let context = CompanyContext.read(research: folder.appending(path: "period.json"), earnings: folder.appending(path: "release.json"), today: ResearchDay.string(now))
            let symbol = context.marketVerdicts.first!.symbol
            let quote = QuoteHistory(symbol: symbol, currency: "USD", timezone: "America/New_York", bars: [DailyPrice(day: "2026-10-22", close: 100), DailyPrice(day: "2026-10-23", close: 102)], fetchedAt: now)
            let points = (0..<45).map { index in
                MinutePoint(time: now.addingTimeInterval(Double(index - 44) * 60),
                            price: 102.4 + Double(index) * 0.04 + 0.35 * sin(Double(index) / 3), run: 0)
            }
            let tick = IntradayQuote(symbol: symbol, currency: "USD", price: points.last!.price, timestamp: now, phase: .afterHours, base: 102, minutes: points)
            let data = CompanySnapshot(symbol: symbol, positions: [Position(symbol: symbol, shares: 10, cost: 90)], quotes: [symbol: quote], context: context,
                                       news: [NewsItem(id: "fixture", sourceID: "local", sourceTitle: "Sample News", title: "[" + symbol + "] Quarterly results", link: nil, published: now, snippet: "")], now: now, ticks: [symbol: tick])
            return AnyView(CompanyDrawer(chinese: chinese, data: data, close: {}, research: {}, earnings: {})
                .environment(\.indicatorChartFormat, IndicatorFormat(name: "", unit: .points, decimals: 4)).frame(height: 680))
        case "earnings-research":
            let clock = Date(timeIntervalSince1970: 1_792_800_000)
            let file = folder.appending(path: "release.json")
            let fixture = EarningsStore(fileURL: file)
            fixture.load()
            let context = CompanyContext.read(research: folder.appending(path: "period.json"), earnings: nil, today: EarningsDay.string(clock))
            return AnyView(EarningsView(chinese: chinese, symbols: fixture.events.map(\.symbol), client: offline,
                                        storeURL: file, now: clock, company: context, focusSymbol: fixture.events.first?.symbol,
                                        openResearch: { _, _ in }, editMonitor: { _, _, _ in }, previewStore: fixture))
        case "earnings-unmatched":
            // period.json: one personal match, one personal reading before the release whose source matched, one unverified period.
            let today = "2026-11-01"
            let context = CompanyContext.read(research: folder.appending(path: "period.json"), earnings: folder.appending(path: "release.json"), today: today)
            let release = context.lastReport(context.marketVerdicts.first!.symbol, today: today)!
            let monitoring = context.monitoring(for: release, today: today)!
            precondition(monitoring.unmatchedPersonal.map(\.id) == ["period-1", "period-2"], "earnings-unmatched fixture lost its personal gaps")
            return AnyView(HStack(alignment: .top, spacing: 18) {
                EarningsResearchSection(chinese: chinese, monitoring: monitoring, edit: { _ in }).frame(width: 380)
                EarningsResearchFullText(chinese: chinese, monitoring: monitoring, unmatchedOnly: .constant(true), edit: { _ in })
                    .frame(width: 425, height: 380).background(.background, in: .rect(cornerRadius: 12))
            }.padding(18))
        case "earnings-pick", "earnings-pick-hourly":
            // Synthetic 12-symbol watchlist with local names; picks include late rows. The sheet confirms nothing here.
            let codes = ["ALTO", "BAY", "COVE", "DALE:NASDAQ", "EMBR", "FERN", "GLEN", "HARB", "IRIS", "JUNO:NYSE", "KEEL", "LUMA"]
            let local = chinese
                ? ["ALTO": "青峰科技", "COVE": "湾岸零售", "DALE:NASDAQ": "戴尔谷能源", "IRIS": "虹膜医疗", "JUNO:NYSE": "朱诺物流", "LUMA": "流明半导体"]
                : ["ALTO": "Alto Technology", "COVE": "Cove Retail", "DALE:NASDAQ": "Dale Valley Energy", "IRIS": "Iris Health", "JUNO:NYSE": "Juno Logistics", "LUMA": "Luma Semiconductor"]
            let hourly = name == "earnings-pick-hourly"
            let picked = hourly ? ["ALTO", "COVE", "DALE:NASDAQ", "GLEN", "IRIS", "JUNO:NYSE", "KEEL", "LUMA"] : ["BAY", "IRIS", "JUNO:NYSE", "LUMA"]
            let preview = EarningsFetchSelection(watch: codes, picked: picked)
            precondition(preview.targets == picked && preview.full == hourly, "earnings-pick fixture lost its watchlist-order selection")
            return AnyView(EarningsFetchPicker(chinese: chinese, mode: hourly ? .hourly : .fetch, watch: codes, name: { local[$0] },
                                               previewPicked: picked, confirm: { _ in false })
                .background(.background, in: .rect(cornerRadius: 12)))
        case "earnings-fetch-result":
            // A manual 8-symbol batch through the real provider parser and calendar store, answered by a scripted offline
            // client: two saved, one empty reply (older entry kept), three per-symbol failures, then a rate limit stops it.
            let clock = Date(timeIntervalSince1970: 1_792_188_000)
            let today = EarningsDay.string(clock)
            let codes = ["ALTO", "BAY", "COVE", "DALE:NASDAQ", "EMBR", "FERN", "GLEN", "HARB"]
            let local = chinese
                ? ["ALTO": "青峰科技", "BAY": "海湾银行", "COVE": "湾岸零售", "DALE:NASDAQ": "戴尔谷能源", "GLEN": "格伦材料"]
                : ["ALTO": "Alto Technology", "BAY": "Bay Bank", "COVE": "Cove Retail", "DALE:NASDAQ": "Dale Valley Energy", "GLEN": "Glen Materials"]
            let file = folder.appending(path: "fetch-result.json")
            let fixture = EarningsStore(fileURL: file)
            fixture.load()
            let next = EarningsDay.shifted(today, by: 6)!, later = EarningsDay.shifted(today, by: 12)!, prior = EarningsDay.shifted(today, by: -84)!
            _ = fixture.merge([
                EarningsEvent(symbol: "BAY", day: next, session: .afterClose, epsEstimate: 0.8, source: .twelveData, updatedAt: clock.addingTimeInterval(-7 * 86400)),
                EarningsEvent(symbol: "COVE", day: later, epsEstimate: 2.1, updatedAt: clock.addingTimeInterval(-3 * 86400))
            ], now: clock)
            let replies: [String: (Int, String)] = [
                "ALTO": (200, #"{"status":"ok","meta":{"symbol":"ALTO","currency":"USD"},"earnings":[{"date":"\#(later)","time":"After Hours","eps_estimate":"1.12","eps_actual":null},{"date":"\#(prior)","time":"After Hours","eps_estimate":1.01,"eps_actual":1.08}]}"#),
                "BAY": (200, #"{"status":"ok","meta":{"symbol":"BAY","currency":"USD"},"earnings":[{"date":"\#(next)","time":"After Hours","eps_estimate":0.84,"eps_actual":null}]}"#),
                "COVE": (200, #"{"status":"ok","meta":{"symbol":"COVE","currency":"USD"},"earnings":[]}"#),
                "DALE:NASDAQ": (200, #"{"status":"error","code":404,"message":"symbol not found"}"#),
                "EMBR": (502, ""),
                "FERN": (200, "<html>maintenance</html>"),
                "GLEN": (200, #"{"status":"error","code":429,"message":"You have run out of API credits for the current minute."}"#)
            ]
            let scripted = WebClient { request in
                let symbol = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first(where: { $0.name == "symbol" })?.value ?? ""
                guard let reply = replies[symbol], let url = request.url,
                      let response = HTTPURLResponse(url: url, statusCode: reply.0, httpVersion: nil, headerFields: nil) else {
                    preconditionFailure("earnings-fetch-result requested a symbol after the batch should have stopped")
                }
                return (Data(reply.1.utf8), response)
            }
            let box = PreviewFetchBox()
            Task { @MainActor in
                box.report = await EarningsFetchBatch.run(codes, store: fixture, today: today, now: clock, allowed: { true }) { symbol in
                    try await TwelveDataEarnings(client: scripted).fetch(symbol: symbol, key: "fixture", now: clock)
                }
            }
            let deadline = Date() + 2
            while box.report == nil && Date() < deadline { RunLoop.main.run(mode: .default, before: Date() + 0.01) }
            guard let report = box.report, report.saved == ["ALTO", "BAY"], report.empty == ["COVE"], report.stop == .provider,
                  report.unrequested == ["HARB"], fixture.event(id: "COVE|" + later)?.epsEstimate == 2.1,
                  report.retryTargets(watch: codes) == ["DALE:NASDAQ", "EMBR", "FERN", "GLEN", "HARB"] else {
                preconditionFailure("earnings-fetch-result fixture no longer shows a mixed manual batch")
            }
            return AnyView(EarningsView(chinese: chinese, symbols: codes, localName: { local[$0] }, client: offline, storeURL: file, now: clock,
                                        openCompany: { _ in }, openResearch: { _, _ in }, previewStore: fixture, previewFetch: report))
        case "earnings-fetch-retry":
            // The Retry… review for the earnings-fetch-result batch, built from a synthetic report. HARB has since moved to
            // the front of the watchlist, yet the list keeps batch order; FERN is unchecked. The sheet confirms nothing here.
            let codes = ["ALTO", "BAY", "COVE", "DALE:NASDAQ", "EMBR", "FERN", "GLEN", "HARB"]
            let watch = ["HARB"] + codes.dropLast()
            let local = chinese
                ? ["DALE:NASDAQ": "戴尔谷能源", "GLEN": "格伦材料", "HARB": "港湾航运"]
                : ["DALE:NASDAQ": "Dale Valley Energy", "GLEN": "Glen Materials", "HARB": "Harbor Shipping"]
            let report = EarningsFetchReport(targets: codes, items: [
                .init(symbol: "ALTO", result: .saved(EarningsMergeSummary())), .init(symbol: "BAY", result: .saved(EarningsMergeSummary())),
                .init(symbol: "COVE", result: .empty), .init(symbol: "DALE:NASDAQ", result: .failed(.notFound)),
                .init(symbol: "EMBR", result: .failed(.server(502))), .init(symbol: "FERN", result: .failed(.malformed)),
                .init(symbol: "GLEN", result: .failed(.rateLimited))
            ], stop: .provider, unrequested: ["HARB"])
            let retry = report.retryTargets(watch: watch)
            let picked = ["DALE:NASDAQ", "EMBR", "GLEN", "HARB"]
            var preview = EarningsFetchSelection(watch: watch, retry: retry)
            preview.toggle("FERN")
            precondition(retry == ["DALE:NASDAQ", "EMBR", "FERN", "GLEN", "HARB"] && preview.targets == picked
                         && preview.confirmed(watch: watch, authorized: true) == picked, "earnings-fetch-retry fixture lost its batch-order retry list")
            return AnyView(EarningsFetchPicker(chinese: chinese, mode: .retry, watch: watch, retry: retry, name: { local[$0] },
                                               previewPicked: picked, confirm: { _ in false })
                .background(.background, in: .rect(cornerRadius: 12)))
        case "earnings-conflicts":
            return AnyView(EarningsConflictDetail(items: [
                .init(symbol: "ALTO:NASDAQ", day: "2026-10-15"),
                .init(symbol: "BAY:NYSE", day: "2026-10-14"),
                .init(symbol: "ALTO:NASDAQ", day: "2026-07-16")
            ], chinese: chinese).background(.regularMaterial, in: .rect(cornerRadius: 12)))
        case "earnings-quiet", "earnings-blocked", "earnings-no-benchmark", "earnings-windows", "earnings-history", "earnings-week", "earnings-cards", "earnings-stopped", "earnings":
            let calendarFile = folder.appending(path: name == "earnings" ? "earnings.json" : name + ".json")
            let fixture = EarningsStore(fileURL: calendarFile)
            let peerWindow = ["earnings-windows", "earnings-no-benchmark", "earnings-blocked"].contains(name)
            let calendarNow = peerWindow || ["earnings-cards", "earnings-history"].contains(name) ? Date(timeIntervalSince1970: 1_792_188_000) : Date()
            var calendarQuotes = list.quotes
            var calendarCompany = CompanyContext()
            var calendarPeers: EarningsImpactStore?
            if name != "earnings" {
                let today = EarningsDay.string(calendarNow)
                var rows = EarningsSample.events(today: today)
                if name == "earnings-quiet" { rows = Array(rows.prefix(5)) }
                let offsets = name == "earnings-quiet" ? [-2, 10, 10, 32, 90] : name == "earnings-week" ? [0, 1, 2, 2, 6] : [-7, -5, -5, -3, -1]
                for (i, offset) in offsets.enumerated() {
                    rows[i].day = EarningsDay.shifted(today, by: offset) ?? today
                    rows[i].symbol = "DEMO." + String(i + 1)
                    if name == "earnings-week" && i == 0 { rows[i].source = .manual }
                    if name == "earnings-week" && (i == 2 || i == 3) {
                        rows[i].releaseTime = EarningsMoment(day: rows[i].day, time: i == 2 ? "09:00" : "14:00", zone: "Asia/Singapore")
                    }
                    if name == "earnings-week" && i == 1, let following = EarningsDay.shifted(rows[i].day, by: 1) {
                        rows[i].releaseTime = EarningsMoment(day: rows[i].day, time: "16:30", zone: "America/New_York")
                        rows[i].callTime = EarningsMoment(day: following, time: "08:00", zone: "America/New_York")
                    }
                    rows[i].epsActual = i == 0 ? 1.45 : nil
                    rows[i].revenueActual = nil
                }
                if name == "earnings-history" || peerWindow {
                    let groups = EarningsImpactStore(fileURL: folder.appending(path: "history-preview-peers.json"))
                    groups.update { book in
                        book.addGroup(name: chinese ? "模拟同行" : "Demo peers", id: "demo")
                        for symbol in ["ALTO", "BAY", "COVE"] { book.add(symbol: symbol, to: "demo") }
                    }
                    calendarPeers = groups
                    rows = ["ALTO", "BAY", "COVE", "DALE"].enumerated().map { i, symbol in
                        let day = i < 2 ? "2026-10-13" : "2026-10-14"
                        if i < 3 {
                            calendarQuotes[symbol] = QuoteHistory(symbol: symbol, currency: "USD", timezone: "America/New_York",
                                bars: [DailyPrice(day: day, close: 100), DailyPrice(day: EarningsDay.shifted(day, by: 1)!, close: [95, 103, 100][i])], fetchedAt: calendarNow)
                        }
                        return EarningsEvent(symbol: symbol, day: day, session: .afterClose, epsEstimate: i == 2 ? nil : 1,
                                             epsActual: i == 2 ? nil : [1.2, 0.9, 0, 1][i], revenueActual: 100_000_000, updatedAt: calendarNow)
                    }
                }
                if peerWindow, var book = calendarPeers?.book {
                    book.add(symbol: "DALE:NASDAQ", to: "demo")
                    book.setBenchmark("BENCH")
                    calendarQuotes["BENCH"] = QuoteHistory(symbol: "BENCH", currency: "USD", timezone: "America/New_York",
                        bars: [DailyPrice(day: "2026-10-13", close: 100), DailyPrice(day: "2026-10-14", close: 101)], fetchedAt: calendarNow)
                    if name == "earnings-no-benchmark" { calendarQuotes["BENCH"] = nil }
                    if name == "earnings-blocked" {
                        calendarQuotes["BENCH"] = QuoteHistory(symbol: "BENCH", currency: "USD", timezone: "America/New_York",
                            bars: [DailyPrice(day: "2026-10-13", close: 100)], fetchedAt: calendarNow)
                    }
                    let recap = EarningsWeek.Recap(Array(rows.prefix(2)), quotes: calendarQuotes, now: calendarNow)
                    return AnyView(EarningsPeerWindows(chinese: chinese, reports: recap.peerReports(in: book), events: rows,
                        quotes: calendarQuotes, book: book, now: calendarNow,
                        names: EarningsNames(symbols: ["ALTO", "DALE:NASDAQ"]) { symbol in
                            symbol == "ALTO" ? (chinese ? "青峰科技" : "Alto Technology") : (chinese ? "戴尔谷能源" : "Dale Valley Energy")
                        }, initiallyExpanded: ["demo"])
                        .background(.regularMaterial, in: .rect(cornerRadius: 12)))
                }
                if name == "earnings-cards" {
                    var stance = ResearchSample.verdicts(today: today)[0]
                    stance.symbol = "D.9"
                    stance.sample = false
                    stance.archived = false
                    stance.stance = .cautious
                    stance.stanceDay = "2026-10-16"
                    stance.monitoring = []
                    calendarCompany = CompanyContext(verdicts: [stance], today: today)
                    calendarQuotes["D.9"] = QuoteHistory(symbol: "D.9", currency: "USD", timezone: "America/New_York",
                        bars: [DailyPrice(day: "2026-10-15", close: 100), DailyPrice(day: "2026-10-16", close: 95)], fetchedAt: calendarNow)
                    rows = ["05:30", "07:00", "08:00", "09:00", "10:00", "13:30", "19:00", "", "10:00", "13:00"].enumerated().map { index, clock in
                        let day = EarningsDay.shifted(today, by: index < 8 ? 1 : index - 5)!
                        let moment = clock.isEmpty ? nil : EarningsMoment(day: day, time: clock, zone: "Asia/Singapore")
                        var row = EarningsEvent(symbol: "D." + String(index + 1), day: day, releaseTime: moment, updatedAt: .now)
                        if index == 1 { row.dateStatus = .confirmed }
                        if index == 5, let tomorrow = EarningsDay.shifted(day, by: 1) {
                            row.callTime = EarningsMoment(day: tomorrow, time: "09:00", zone: "Asia/Singapore")
                            row.callStatus = .confirmed
                        }
                        if index == 8 {
                            row.day = "2026-10-15"
                            row.releaseTime = nil
                            row.reportedTime = EarningsMoment(day: row.day, time: "16:07", zone: "America/New_York")
                            row.callTime = EarningsMoment(day: "2026-10-17", time: "06:45", zone: "Asia/Singapore")
                            row.callStatus = .confirmed
                            row.epsActual = 0
                            row.epsEstimate = -0.05
                            row.revenueActual = 4_500_000_000
                            row.revenueEstimate = 5_000_000_000
                        }
                        if index == 9 {
                            row.callOnly = true
                            row.callTime = moment
                            row.releaseTime = nil
                            row.callStatus = .confirmed
                        }
                        return row
                    }
                }
                _ = fixture.merge(rows)
            }
            fixture.load()
            precondition(!fixture.events.isEmpty, "Missing synthetic earnings")
            // earnings-stopped: an hourly refresh stopped by a synthetic rate limit, keeping its confirmed list for Re-enable….
            // The fetch throws at once; no key, network or real provider is touched.
            let watched = list.positions.map(\.symbol)
            let hourly = name == "earnings-stopped"
                ? EarningsPolling(watched: { watched }, authorized: { true }, readKey: { "fixture" }, fetch: { _, _ in throw EarningsFetchError.rateLimited })
                : EarningsPolling(watched: { [] }, authorized: { false })
            if name == "earnings-stopped" {
                let confirmed = Array(watched.prefix(3))
                hourly.start(confirmed, calendar: fixture, now: calendarNow)
                let deadline = Date() + 2
                while hourly.active && Date() < deadline { RunLoop.main.run(mode: .default, before: Date() + 0.01) }
                guard hourly.halt == .provider(.rateLimited), hourly.stopped == confirmed, hourly.canResume else {
                    preconditionFailure("earnings-stopped fixture no longer keeps the stopped list for Re-enable")
                }
            }
            return AnyView(EarningsView(chinese: chinese, symbols: name == "earnings-cards" ? ["D.4", "D.9"] : list.positions.map(\.symbol),
                                                      localName: { ["D.4": chinese ? "星海" : "Nova", "D.9": chinese ? "青岚能源" : "Blue Ridge Energy"][$0] }, client: offline,
                                                      storeURL: calendarFile, now: calendarNow, quotes: calendarQuotes, company: calendarCompany,
                                                      openCompany: { _ in }, openResearch: { _, _ in }, previewStore: fixture, previewPeers: calendarPeers, previewWeek: name == "earnings-week" || name == "earnings-quiet" || name == "earnings-cards", previewCards: name == "earnings-cards", previewHistory: name == "earnings-history",
                                                      polling: hourly))
        case "research-fetch", "research-hourly", "research-daily":
            let existing = ResearchStore(fileURL: folder.appending(path: "snapshot-preview.json"))
            let day = ResearchDay.string(.now)
            let content = ResearchImport(verdicts: ResearchSample.verdicts(today: day), indicators: ResearchSample.indicators(today: day), benchmark: nil, skipped: 0)
            let snapshot = ResearchSnapshot(exportedAt: .now, content: content)
            let session = ResearchPolling(authorized: { true }, fetch: { _ in throw ResearchSnapshot.Failure.invalid })
            if name == "research-hourly" { session.start(address: "https://example.org/research.json", reviewed: snapshot, now: .now) }
            if name == "research-daily" { session.start(address: "https://example.org/research.json", reviewed: snapshot, now: .now, cadence: .daily) }
            return AnyView(ResearchSnapshotView(chinese: chinese, store: existing, polling: session,
                           fixture: snapshot, applied: {}).background(.background))
        case "research-paused":
            // A 24-hour session paused by a synthetic failed check, reviewed with its address, reason and retry button.
            // The fetch throws at once, so the example address is never contacted, even if Retry is pressed.
            let existing = ResearchStore(fileURL: folder.appending(path: "paused-preview.json"))
            let opened = Date()
            let day = ResearchDay.string(opened)
            let content = ResearchImport(verdicts: ResearchSample.verdicts(today: day), indicators: ResearchSample.indicators(today: day), benchmark: nil, skipped: 0)
            let session = ResearchPolling(authorized: { true }, fetch: { _ in throw ResearchSnapshot.Failure.invalid })
            session.start(address: "https://example.org/research.json", reviewed: ResearchSnapshot(exportedAt: opened, content: content), now: opened, cadence: .daily)
            session.tick(opened + ResearchPolling.Cadence.daily.interval)
            let deadline = Date() + 2
            while (session.paused == nil || session.busy) && Date() < deadline {
                RunLoop.main.run(mode: .default, before: Date() + 0.01)
            }
            guard session.paused == .failed, !session.busy, session.next == nil, session.latest != nil else {
                preconditionFailure("research-paused fixture no longer pauses after a failed check")
            }
            return AnyView(ResearchSnapshotView(chinese: chinese, store: existing, polling: session, applied: {}).background(.background))
        case "research-items", "research-revision":
            let store = ResearchStore(fileURL: folder.appending(path: "items.json"))
            store.load()
            var row = ResearchSample.verdicts(today: ResearchDay.string(.now)).first { !$0.monitoring.isEmpty }!
            row.sample = false
            row.archived = false
            var local = row
            if name == "research-revision" {
                local.monitoring[0].sourceReading = ResearchSourceReading(latest: "Terms under review", reading: .unclear, day: "2026-01-01")
                row.monitoring[0].latest = "Preliminary terms announced, subject to approval."
                row.monitoring[0].reading = .within
                row.monitoring[0].readingAsOf = ResearchDay.string(.now)
            } else { local.monitoring = [] }
            _ = store.save(local, replacing: local.id)
            let snapshot = ResearchSnapshot(exportedAt: .now, content: ResearchImport(verdicts: [row], indicators: [], benchmark: nil, skipped: 0))
            return AnyView(ResearchSnapshotView(chinese: chinese, store: store, fixture: snapshot, applied: {}).background(.background))
        case "research-flags":
            let store = ResearchStore(fileURL: folder.appending(path: "flags.json"))
            store.load()
            var rows = Array(ResearchSample.verdicts(today: ResearchDay.string(.now)).prefix(2))
            for i in rows.indices { rows[i].sample = false; rows[i].archived = false; rows[i].stale = i == 1 }
            _ = store.merge(ResearchImport(verdicts: rows, indicators: [], benchmark: nil, skipped: 0))
            for i in rows.indices { rows[i].stale = i == 0 }
            let snapshot = ResearchSnapshot(exportedAt: .now, content: ResearchImport(verdicts: rows, indicators: [], benchmark: nil, skipped: 0))
            return AnyView(ResearchSnapshotView(chinese: chinese, store: store, fixture: snapshot, applied: {}).background(.background))
        case "research-stale":
            return AnyView(ResearchView(chinese: chinese, positions: [], quotes: [:], storeURL: folder.appending(path: "stale.json"),
                                        previewVisibility: .stale).frame(width: 1050, height: 600))
        case "research-excess", "market-research":
            let fixed = Date(timeIntervalSince1970: 1_796_000_000)
            let quotes = ["DEMO.A": QuoteHistory(symbol: "DEMO.A", currency: "USD", timezone: "America/New_York",
                                                bars: [DailyPrice(day: "2026-10-21", close: 102)], fetchedAt: fixed),
                          "BASE": QuoteHistory(symbol: "BASE", currency: "USD", timezone: "America/New_York",
                                               bars: [DailyPrice(day: "2026-09-01", close: 100), DailyPrice(day: "2026-10-21", close: 105),
                                                      DailyPrice(day: "2026-10-22", close: 110)], fetchedAt: fixed)]
            if name == "market-research" {
                let day = ResearchDay.string(fixed)
                let context = CompanyContext.read(research: folder.appending(path: "excess.json"), earnings: nil, today: day)
                return AnyView(MarketResearchBoard(chinese: chinese, company: context, quotes: quotes, today: day,
                                                  positions: [Position(symbol: "DEMO.A", shares: 0)], chart: { _ in },
                                                  open: { _, _ in }).frame(width: 900, height: 425))
            }
            return AnyView(ResearchView(chinese: chinese, positions: [Position(symbol: "DEMO.A", shares: 0)], quotes: quotes, storeURL: folder.appending(path: "excess.json"),
                                        now: fixed, openMarket: { _ in false }, openCompany: { _ in }).frame(width: 1050, height: 600))
        case "research-company":
            // The stale Toronto row stays selected under Stale while its Company drawer covers the detail inside the same
            // Research sheet. The drawer shows that exact listing's current verdict, not the stale row or the US namesake,
            // and reads only this temporary fixture; the listing is outside the synthetic watchlist.
            let fixed = Date(timeIntervalSince1970: 1_796_000_000)
            let file = folder.appending(path: "research-company.json")
            let context = CompanyContext.read(research: file, earnings: nil, today: ResearchDay.string(fixed))
            let data = CompanySnapshot(symbol: "NORTH:TSX", positions: list.positions, quotes: [:], context: context, news: [], now: fixed)
            return AnyView(ResearchView(chinese: chinese, positions: list.positions, quotes: [:], storeURL: file, now: fixed,
                                        previewVisibility: .stale, openMarket: { _ in false }, openCompany: { _ in })
                .frame(width: 1050, height: 600)
                .companyOverlay(chinese: chinese, list: list, detail: .constant(data), origin: .research(calendarSymbol: nil),
                                research: { _, _ in }, earnings: { _, _ in }))
        case "research-period", "research-dates":
            let fixed = Date(timeIntervalSince1970: 1_796_000_000)
            let day = ResearchDay.string(fixed)
            let file = folder.appending(path: "period.json")
            var event = EarningsSample.events(today: day)[0]
            event.symbol = try! ResearchCodec.decode(Data(contentsOf: file)).verdicts[0].symbol
            event.source = .manual
            event.day = "2026-10-22"
            event.epsActual = 1.2
            event.fiscalPeriod = "Q1 FY2027"
            guard name == "research-dates" else {
                return AnyView(ResearchView(chinese: chinese, positions: [], quotes: [:], storeURL: file, now: fixed,
                                           coveragePreview: CompanyContext(events: [event], today: day)).frame(width: 1050, height: 600))
            }
            // Same synthetic verdict and report plus an upcoming quarter: the verdict detail shows both report-date
            // links beside Back to calendar, as when Research is opened from that listing's calendar.
            var next = event
            next.day = "2027-01-21"
            next.epsActual = nil
            next.revenueActual = nil
            next.fiscalPeriod = "Q2 FY2027"
            return AnyView(ResearchView(chinese: chinese, positions: [], quotes: [:], storeURL: file, now: fixed,
                                       coveragePreview: CompanyContext(events: [event, next], today: day),
                                       openEarnings: { _, _ in }, calendarSymbol: event.symbol).frame(width: 1050, height: 600))
        case "research": return AnyView(ResearchView(chinese: chinese, positions: list.positions, quotes: list.quotes,
                                                      storeURL: folder.appending(path: "research.json")).frame(width: 1050, height: 600))
        default: return nil
        }
    }
}

/// The real earnings impact section for one entry, with the palette of the rendered color scheme and a caption
/// stating the index closes in points.
private struct EarningsIndexPreview: View {
    let chinese: Bool
    let event: EarningsEvent
    let quotes: [String: QuoteHistory]
    let indexQuotes: [String: QuoteHistory]
    let store: EarningsImpactStore
    let now: Date
    @Environment(\.colorScheme) private var scheme

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    /// "2026-04-28 38,000.00 → 2026-04-30 38,380.00 pts" from the stored index bars.
    private func closes(_ history: QuoteHistory?) -> String {
        guard let history else { return "—" }
        var parts: [String] = []
        for day in ["2026-04-28", "2026-04-30"] {
            guard let bar = history.bars.first(where: { $0.day == day }) else { continue }
            let level: String = bar.close.formatted(.number.precision(.fractionLength(2)))
            parts.append(day + " " + level)
        }
        return parts.joined(separator: " → ") + " " + history.displayUnit(chinese: chinese)
    }

    var body: some View {
        let palette = EarningsPalette(dark: scheme == .dark)
        let symbol = store.book.benchmark ?? ""
        let closes = closes(indexQuotes[symbol])
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Tokyo Golden Week first day · 2026-04-29 Showa Day, JPX closed", "东京黄金周首日 · 2026-04-29 昭和之日，JPX 休市"))
                .font(.headline)
            Text(tr("Benchmark \(symbol) (stored index, points): \(closes)", "基准 \(symbol)（本机已存指数，点位）：\(closes)"))
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            EarningsImpactSection(chinese: chinese, palette: palette, event: event, events: [event], quotes: quotes, intraday: [:],
                                  candidates: quotes.keys.sorted(), now: now, store: store, indexQuotes: indexQuotes)
        }
        .padding(16)
        .frame(width: 660, alignment: .topLeading)
        .background(palette.surface, in: .rect(cornerRadius: 12))
        .foregroundStyle(palette.ink)
    }
}
