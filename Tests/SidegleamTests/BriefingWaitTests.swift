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
}
