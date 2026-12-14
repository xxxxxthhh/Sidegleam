import Foundation
import Testing
@testable import Sidegleam

/// Data health quote times: exchange-zone stamps with date and zone, explicit local time for unknown zones, and
/// intraday quotes split into current, closed-session review and old cache.
@Suite struct HealthQuoteTimesTests {
    private func at(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

    @Test func stampKeepsExchangeDateAndZoneAcrossYears() {
        // 09:00 UTC on 2026-12-31 is 18:00 in Seoul, never the 17:00 local clock of a GMT+8 machine.
        let local = TimeZone(secondsFromGMT: 8 * 3600)!
        #expect(HealthQuoteTimes.stamp(at("2026-12-31T09:00:00Z"), zone: "Asia/Seoul", chinese: true, local: local) == "2026-12-31 18:00:00 GMT+9")
        #expect(HealthQuoteTimes.stamp(at("2026-12-31T16:30:00Z"), zone: "Asia/Tokyo", chinese: false, local: local) == "2027-01-01 01:30:00 GMT+9")
        #expect(HealthQuoteTimes.stamp(at("2026-12-31T08:50:00Z"), zone: "America/New_York", chinese: false, local: local).hasPrefix("2026-12-31 03:50:00 "))
    }

    @Test func unknownZoneSaysLocalTime() {
        let local = TimeZone(secondsFromGMT: 8 * 3600)!
        #expect(HealthQuoteTimes.stamp(at("2026-12-31T09:00:00Z"), zone: "Nowhere/Synthetic", chinese: false, local: local) == "2026-12-31 17:00:00 GMT+8 · local time")
        #expect(HealthQuoteTimes.stamp(at("2026-12-31T09:00:00Z"), zone: "", chinese: true, local: local) == "2026-12-31 17:00:00 GMT+8 · 本机时间")
    }

    @Test func sourceNamesProviderAndOvernightDelay() {
        let now = at("2026-12-31T16:29:00Z")
        func tick(_ phase: TradingPhase, delay: TimeInterval = 0) -> IntradayQuote {
            IntradayQuote(symbol: "SYN", currency: "USD", price: 101, timestamp: now, phase: phase, base: 100, declaredDelay: delay)
        }
        #expect(HealthQuoteTimes.source(tick(.regular), chinese: false) == "Twelve Data · 1m")
        #expect(HealthQuoteTimes.source(tick(.afterHours), chinese: true) == "Twelve Data · 盘后 1m")
        #expect(HealthQuoteTimes.source(tick(.overnight, delay: 900), chinese: false) == "Alpaca overnight · delayed 15m")
        #expect(HealthQuoteTimes.source(tick(.overnight), chinese: true) == "Alpaca 夜盘 · BOATS")
        #expect(HealthQuoteTimes.label(.current, chinese: true) == nil && HealthQuoteTimes.label(.cached, chinese: true) == "旧缓存")
    }

    @Test func tickFromAnEarlierSegmentIsNeverCurrent() {
        let now = at("2026-12-31T16:30:00Z")
        let history = QuoteHistory(symbol: "SYN", currency: "USD", timezone: "America/New_York",
                                   bars: [DailyPrice(day: "2026-12-29", close: 100), DailyPrice(day: "2026-12-30", close: 101)],
                                   fetchedAt: at("2026-12-31T09:00:00Z"))
        let current = IntradayQuote(symbol: "SYN", currency: "USD", price: 101.8, timestamp: now - 60, phase: .regular, base: 101)
        let overnight = IntradayQuote(symbol: "SYN", currency: "USD", price: 100.6, timestamp: at("2026-12-31T08:50:00Z"),
                                      phase: .overnight, base: 101, declaredDelay: 900)
        #expect(HealthQuoteTimes.tick(current, history: history, at: now) == .current)
        // The same quote 25 minutes later is past the 20-minute limit: old cache, not current.
        #expect(HealthQuoteTimes.tick(current, history: history, at: now + 1500) == .cached)
        #expect(HealthQuoteTimes.tick(overnight, history: history, at: now) == .cached)
        #expect(HealthQuoteTimes.tick(current, history: nil, at: now) == .cached)
    }

    @Test func localScheduleStampHasDateZoneAndLocalMark() {
        // 02:30:45 UTC on 2026-12-14 is 10:30:45 on this GMT+8 Mac; the date rolls with the local zone, not the exchange.
        let local = TimeZone(identifier: "Asia/Singapore")!
        #expect(HealthQuoteTimes.localStamp(at("2026-12-14T02:30:45Z"), chinese: false, local: local) == "2026-12-14 10:30:45 GMT+8 · local time")
        #expect(HealthQuoteTimes.localStamp(at("2026-12-31T16:30:00Z"), chinese: true, local: local) == "2027-01-01 00:30:00 GMT+8 · 本机时间")
        let until = at("2026-12-14T02:35:45Z")
        #expect(HealthQuoteTimes.cooldownLine(alpaca: false, until: until, chinese: false, local: local)
                == "Twelve Data daily and minute rate limit until 2026-12-14 10:35:45 GMT+8 · local time")
        #expect(HealthQuoteTimes.cooldownLine(alpaca: true, until: until, chinese: true, local: local)
                == "Alpaca 夜盘限流至 2026-12-14 10:35:45 GMT+8 · 本机时间")
    }

    @Test func scheduleTagAndLineCoverManualDueOvernightAndScheduled() {
        let local = TimeZone(identifier: "Asia/Singapore")!
        let now = at("2026-12-14T02:30:45Z")
        let night = Watchlist.AutomaticRefresh(at: now + 120, overnight: true)
        let plain = Watchlist.AutomaticRefresh(at: now + 300, overnight: false)
        let due = Watchlist.AutomaticRefresh(at: now, overnight: false)
        #expect(HealthQuoteTimes.scheduleTag(nil, at: now, chinese: true) == "手动")
        #expect(HealthQuoteTimes.scheduleLine(nil, at: now, chinese: false, local: local) == nil)
        #expect(HealthQuoteTimes.scheduleTag(due, at: now, chinese: false) == "Due")
        #expect(HealthQuoteTimes.scheduleTag(Watchlist.AutomaticRefresh(at: now - 1, overnight: true), at: now, chinese: true) == "夜盘待刷新")
        #expect(HealthQuoteTimes.scheduleLine(due, at: now, chinese: true, local: local) == nil)
        #expect(HealthQuoteTimes.scheduleTag(night, at: now, chinese: false) == "Overnight sooner")
        #expect(HealthQuoteTimes.scheduleLine(night, at: now, chinese: true, local: local)
                == "较早夜盘机会（Alpaca，沿用缓存日线，届时仍需符合条件） · 2026-12-14 10:32:45 GMT+8 · 本机时间")
        #expect(HealthQuoteTimes.scheduleTag(plain, at: now, chinese: true) == "已排期")
        #expect(HealthQuoteTimes.scheduleLine(plain, at: now, chinese: false, local: local)
                == "Next automatic refresh · 2026-12-14 10:35:45 GMT+8 · local time")
    }

    /// The health-ticks and health-schedule previews check their own states in both locales.
    @MainActor @Test func previewFixtureHolds() throws {
        #expect(PreviewPages.names.contains("health-ticks") && PreviewPages.names.contains("health-calendar")
                && PreviewPages.names.contains("health-schedule"))
        // One fresh folder per page: the preview fixture saves its own sample archives once per folder.
        for chinese in [false, true] {
            for page in ["health-ticks", "health-schedule", "health-overnight-due"] {
                let dir = FileManager.default.temporaryDirectory.appending(path: "sidegleam-\(page)-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
                defer { try? FileManager.default.removeItem(at: dir) }
                _ = try PreviewPages(folder: dir, chinese: chinese).view(page)
            }
        }
    }
}
