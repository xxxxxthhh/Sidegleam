import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only: invented symbols and closes, in-memory archives, no news, earnings or network.
// Asia/Hong_Kong and Asia/Shanghai are UTC+8, Asia/Tokyo UTC+9. The HKEX 2026-02-16 half day closes at 12:00 (04:00Z),
// its recap window is 12:10–16:00 HKT and its close is confirmed from 12:11 (04:11Z).
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private let utc = TimeZone(identifier: "UTC")!

private func history(_ symbol: String, _ zone: String, _ currency: String, fetched: String,
                     _ bars: [(String, Double)]) -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: bars.map { DailyPrice(day: $0.0, close: $0.1) },
                 fetchedAt: at(fetched))
}

@MainActor private func store(_ archive: BriefingArchive) -> BriefingStore {
    let bytes = try! JSONEncoder().encode(archive)
    let store = BriefingStore(persistence: BriefingPersistence(load: { bytes }, save: { _ in }), news: { [] },
                              client: WebClient { _ in
                                  Issue.record("Unexpected request")
                                  throw URLError(.cancelled)
                              }, readKey: { _ in nil })
    store.loadIfNeeded()
    return store
}

private func automatic(last: Date? = nil) -> BriefingArchive {
    var archive = BriefingArchive()
    archive.automatic = true
    archive.lastAutomaticAt = last
    return archive
}

private func rows(_ positions: [Position], _ quotes: [String: QuoteHistory], at now: Date, _ archive: BriefingArchive,
                  chinese: Bool = false) -> [BriefingTimelineRow] {
    BriefingTimelineRow.rows(markets: BriefingMarket.markets(positions: positions, quotes: quotes, includeAsian: true),
                             now: now, archive: archive, chinese: chinese, quotes: quotes)
}

private func open(_ rows: [BriefingTimelineRow], _ market: String) -> BriefingTimelineRow? {
    rows.first { $0.id.market == market && $0.status == .open }
}

private func text(_ row: BriefingTimelineRow?, _ chinese: Bool, _ market: String, _ zone: TimeZone) -> [String]? {
    row?.wait.map { let value = $0.text(chinese: chinese, marketName: market, display: zone); return [value.status, value.detail] }
}

@MainActor struct BriefingWaitTests {
    /// The `briefing-wait` preview: fallback, awaiting-close and ready windows at once, in both languages, and the
    /// real tick then writes only the ready Hong Kong recap and starts the shared cooldown.
    @Test func previewFixtureMatchesTickAndCooldown() throws {
        let fixture = PreviewPages.briefingWait(chinese: false)
        let briefing = store(fixture.archive)
        let before = rows(fixture.positions, fixture.quotes, at: fixture.now, briefing.archive)
        let jp = try #require(open(before, "JP")), cn = try #require(open(before, "CN")), hk = try #require(open(before, "HK"))
        #expect(jp.wait == .fallback && hk.wait == .closeReady)
        #expect(cn.wait == .awaitingClose(day: "2026-12-17", confirmedFrom: at("2026-12-17T07:01:00Z"),
                                          zone: TimeZone(identifier: "Asia/Shanghai")!, fallback: at("2026-12-17T10:45:00Z")))
        let us = try #require(before.first { $0.id == .init(market: "US", tradingDay: "2026-12-16", kind: .afterHours) })
        #expect(us.status == .generated && us.hasEntry && us.wait == nil)
        #expect(before.filter { $0.status != .open }.allSatisfy { $0.wait == nil })

        let zone = fixture.zone
        #expect(text(jp, false, "Japan", zone) == ["No confirmed close, last 15 min", "Needs news, earnings or a snapshot to generate"])
        #expect(text(jp, true, "日本", zone) == ["最后 15 分钟仍无确认价", "可用新闻、财报或盘中快照，无资料时跳过"])
        #expect(text(cn, false, "Mainland China", zone) ==
                ["Waiting for confirmed close", "2026-12-17 close · quotes from 15:01 Mainland China time · other sources from 18:45 local"])
        #expect(text(cn, true, "中国内地", zone) == ["等待确认收盘", "2026-12-17 收盘 · 中国内地时间 15:01 起取数确认 · 本机 18:45 起可用其他资料"])
        #expect(text(hk, false, "Hong Kong", zone) == ["Confirmed close ready", "Waiting for the next check (about 30 s)"])
        #expect(text(hk, true, "香港", zone) == ["已有确认收盘价", "待下一轮检查（约 30 秒）"])

        // The empty Tokyo and Shanghai digests write nothing; the ready Hong Kong close is written by the same tick.
        briefing.tick(now: fixture.now, positions: fixture.positions, quotes: fixture.quotes, chinese: false)
        #expect(briefing.entries.map(\.id) == [.init(market: "HK", tradingDay: "2026-12-17", kind: .afterHours),
                                               .init(market: "US", tradingDay: "2026-12-16", kind: .afterHours)])
        let after = rows(fixture.positions, fixture.quotes, at: fixture.now, briefing.archive)
        let until = at("2026-12-17T10:35:00Z")
        #expect(after.first { $0.id == .init(market: "HK", tradingDay: "2026-12-17", kind: .afterHours) }?.status == .generated)
        #expect(open(after, "JP")?.wait == .cooldown(until: until, pastWindow: true))
        #expect(open(after, "CN")?.wait == .cooldown(until: until, pastWindow: false))
        #expect(text(open(after, "JP"), false, "Japan", zone) == ["Global cooldown", "Until 18:35, past this window's end"])
        #expect(text(open(after, "JP"), true, "日本", zone) == ["全局冷却中", "冷却到 18:35，本窗口结束前不再检查"])
        #expect(text(open(after, "CN"), false, "Mainland China", zone) == ["Global cooldown", "Checks again from 18:35"])
        #expect(text(open(after, "CN"), true, "中国内地", zone) == ["全局冷却中", "18:35 起再检查"])
    }

    /// Hong Kong half day: from 12:10 the recap names the 2026-02-16 close and the 12:11 HKT confirmation; a 12:11
    /// retrieval is ready and the tick writes it. The 2026-02-20 preview targets the same half day across the holidays.
    @Test func hongKongHalfDayNamesLocalConfirmation() throws {
        let bars: [(String, Double)] = [("2026-02-12", 90), ("2026-02-13", 100), ("2026-02-16", 110)]
        let positions = [Position(symbol: "QZHK", shares: 1)]
        func quotes(_ fetched: String) -> [String: QuoteHistory] {
            ["QZHK": history("QZHK", "Asia/Hong_Kong", "HKD", fetched: fetched, bars)]
        }
        let hongKong = TimeZone(identifier: "Asia/Hong_Kong")!
        let early = try #require(open(rows(positions, quotes("2026-02-16T04:10:00Z"), at: at("2026-02-16T04:10:30Z"), automatic()), "HK"))
        #expect(early.id == .init(market: "HK", tradingDay: "2026-02-16", kind: .afterHours))
        #expect(early.window == at("2026-02-16T04:10:00Z")..<at("2026-02-16T08:00:00Z"))
        #expect(early.wait == .awaitingClose(day: "2026-02-16", confirmedFrom: at("2026-02-16T04:11:00Z"), zone: hongKong,
                                             fallback: at("2026-02-16T07:45:00Z")))
        #expect(text(early, true, "香港", hongKong)?.last == "2026-02-16 收盘 · 香港时间 12:11 起取数确认 · 本机 15:45 起可用其他资料")
        #expect(text(early, false, "Hong Kong", utc)?.last == "2026-02-16 close · quotes from 12:11 Hong Kong time · other sources from 07:45 local")

        let ready = quotes("2026-02-16T04:11:00Z")
        let now = at("2026-02-16T04:11:30Z")
        #expect(open(rows(positions, ready, at: now, automatic()), "HK")?.wait == .closeReady)
        let briefing = store(automatic())
        briefing.tick(now: now, positions: positions, quotes: ready, chinese: false)
        #expect(briefing.entries.first?.id == .init(market: "HK", tradingDay: "2026-02-16", kind: .afterHours))

        // Preview of the 2026-02-20 reopening (08:30–09:30 HKT): the target is the 02-16 half day, holidays skipped.
        let preview = try #require(open(rows(positions, quotes("2026-02-16T04:10:59Z"), at: at("2026-02-20T00:45:00Z"), automatic()), "HK"))
        #expect(preview.id == .init(market: "HK", tradingDay: "2026-02-20", kind: .preMarket))
        #expect(preview.wait == .awaitingClose(day: "2026-02-16", confirmedFrom: at("2026-02-16T04:11:00Z"), zone: hongKong,
                                               fallback: at("2026-02-20T01:15:00Z")))
    }

    /// Cooldown follows the tick's half-open rule and window end; Automatic off carries no reason.
    @Test func cooldownBoundariesFallbackAndAutomaticOff() throws {
        let positions = [Position(symbol: "ZNTH", shares: 1)]
        let quotes = ["ZNTH": history("ZNTH", "America/New_York", "USD", fetched: "2026-12-11T21:05:00Z",
                                      [("2026-12-10", 95), ("2026-12-11", 100)])]
        let cooldown = BriefingStore.automaticCooldown
        // US preview window 2026-12-14 13:30–14:30Z; a confirmed 12-11 close is already in memory.
        let now = at("2026-12-14T13:40:00Z")
        #expect(open(rows(positions, quotes, at: now, automatic()), "US")?.wait == .closeReady)
        let before = at("2026-12-14T14:15:00Z")
        #expect(open(rows(positions, quotes, at: at("2026-12-14T14:05:00Z"), automatic(last: before - cooldown)), "US")?.wait ==
                .cooldown(until: before, pastWindow: false))
        let end = at("2026-12-14T14:30:00Z")
        #expect(open(rows(positions, quotes, at: at("2026-12-14T14:20:00Z"), automatic(last: end - cooldown)), "US")?.wait ==
                .cooldown(until: end, pastWindow: true))
        // Exactly 15 minutes later, or a future timestamp, no longer holds the tick.
        #expect(open(rows(positions, quotes, at: now, automatic(last: now - cooldown)), "US")?.wait == .closeReady)
        #expect(open(rows(positions, quotes, at: now, automatic(last: now + 60)), "US")?.wait == .closeReady)

        // Without a confirmed close the preview waits for the 12-11 close, then falls back in its last 15 minutes.
        let stale = ["ZNTH": history("ZNTH", "America/New_York", "USD", fetched: "2026-12-11T20:59:00Z", [("2026-12-10", 95)])]
        #expect(open(rows(positions, stale, at: now, automatic()), "US")?.wait ==
                .awaitingClose(day: "2026-12-11", confirmedFrom: at("2026-12-11T21:00:00Z"),
                               zone: TimeZone(identifier: "America/New_York")!, fallback: at("2026-12-14T14:15:00Z")))
        #expect(open(rows(positions, stale, at: at("2026-12-14T14:15:00Z"), automatic()), "US")?.wait == .fallback)

        let manual = try #require(open(rows(positions, quotes, at: now, BriefingArchive()), "US"))
        #expect(manual.wait == nil)
    }

    /// Six markets: the earliest eight windows would hide open recaps; they are kept, in time order.
    @Test func openWindowsSurviveTheRowLimit() throws {
        let fixture = PreviewPages.briefingWait(chinese: false)
        var quotes = fixture.quotes
        quotes["QZKR"] = history("QZKR", "Asia/Seoul", "KRW", fetched: "2026-12-16T07:00:00Z", [("2026-12-16", 50_000)])
        quotes["QZTW"] = history("QZTW", "Asia/Taipei", "TWD", fetched: "2026-12-16T06:00:00Z", [("2026-12-16", 600)])
        let positions = fixture.positions + [Position(symbol: "QZKR", shares: 0), Position(symbol: "QZTW", shares: 0)]
        let markets = BriefingMarket.markets(positions: positions, quotes: quotes, includeAsian: true)
        #expect(markets.count == 6)
        let all = BriefingTimelineRow.rows(markets: markets, now: fixture.now, archive: fixture.archive, chinese: false,
                                           quotes: quotes, limit: 100)
        let current = all.filter { $0.window.contains(fixture.now) }
        #expect(current.count >= 3)
        #expect(all.dropFirst(8).contains { $0.window.contains(fixture.now) }, "the old earliest-eight rule would hide an open window")
        let shown = BriefingTimelineRow.rows(markets: markets, now: fixture.now, archive: fixture.archive, chinese: false, quotes: quotes)
        #expect(shown.count == 8)
        #expect(current.allSatisfy(shown.contains))
        #expect(zip(shown, shown.dropFirst()).allSatisfy { $0.window.lowerBound <= $1.window.lowerBound })
        let others = all.filter { !$0.window.contains(fixture.now) }
        #expect(shown.filter { !$0.window.contains(fixture.now) } == Array(others.prefix(8 - current.count)))
    }
}
