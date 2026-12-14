import Foundation
import Testing
@testable import Sidegleam

// Synthetic listings only, no network. Coverage years are read from TradingSchedule, never repeated here as constants.
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func quote(_ zone: String, symbol: String = "SYNTH", currency: String = "USD", type: String? = nil) -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: [], fetchedAt: at("2026-01-01T00:00:00Z"),
                 instrumentType: type)
}

struct CalendarCoverageTests {
    @Test func onlyYearBoundExchangeTablesQualify() {
        let now = at("2026-12-14T05:00:00Z")
        for zone in ["Asia/Shanghai", "Asia/Hong_Kong", "Asia/Tokyo", "Asia/Seoul", "Asia/Taipei"] {
            let q = quote(zone)
            let coverage = TradingSchedule.calendarCoverage(q, at: now)
            #expect(coverage != nil && CalendarCoverage(q, at: now)?.years == coverage?.years)
        }
        // New York and Toronto follow MarketCalendar rules; pairs, FX, futures and unknown zones have no schedule.
        let none = [quote("America/New_York", symbol: "AAPL"), quote("America/Toronto", symbol: "RY:TSX", currency: "CAD"),
                    quote("Asia/Shanghai", symbol: "USD/CNY", currency: "CNY"), quote("Asia/Tokyo", symbol: "JPY=X", currency: "JPY"),
                    quote("Asia/Hong_Kong", symbol: "HSI=F", currency: "HKD"), quote("Europe/London", symbol: "VOD", currency: "GBP"),
                    quote("UTC", symbol: "XAU/USD")]
        for q in none {
            #expect(TradingSchedule.calendarCoverage(q, at: now) == nil)
            #expect(CalendarCoverage(q, at: now) == nil)
        }
        #expect(CalendarCoverageNotice.notices(none, at: at("2030-06-01T00:00:00Z")).isEmpty)
        // An index follows its schedule: a Shanghai index gets the same coverage as an equity.
        let index = quote("Asia/Shanghai", symbol: "000001.SS", currency: "CNY", type: "Index")
        #expect(index.isIndex && CalendarCoverage(index, at: now)?.years == TradingSchedule.calendarCoverage(quote("Asia/Shanghai"), at: now)?.years)
    }

    @Test func kindsFollowTheExchangeLocalYear() throws {
        let q = quote("Asia/Taipei")
        let years = try #require(TradingSchedule.calendarCoverage(q, at: Date())?.years)
        func instant(_ year: Int) -> Date { at(String(format: "%04d-06-15T04:00:00Z", year)) }
        let before = try #require(CalendarCoverage(q, at: instant(years.lowerBound - 1)))
        #expect(before.kind == .beforeCoverage && before.estimatedFrom == years.lowerBound - 1)
        let last = try #require(CalendarCoverage(q, at: instant(years.upperBound)))
        #expect(last.kind == .nextYearEstimated && last.estimatedFrom == years.upperBound + 1)
        let past = try #require(CalendarCoverage(q, at: instant(years.upperBound + 2)))
        #expect(past.kind == .currentYearEstimated && past.estimatedFrom == years.upperBound + 1)
        if years.count > 1 { #expect(CalendarCoverage(q, at: instant(years.lowerBound))?.kind == nil) }
        // Never called expired before the table starts.
        let early = CalendarCoverageNotice.notices([q], at: instant(years.lowerBound - 1))
        #expect(early.count == 1 && !early[0].line(chinese: true).contains("过期") && !early[0].line(chinese: false).contains("expire"))
    }

    @Test func sameCityCountsOnceAndMatchingMarketsShareOneLine() throws {
        let sh = quote("Asia/Shanghai", symbol: "600000.SS", currency: "CNY"), sh2 = quote("Asia/Shanghai", symbol: "000001.SS", currency: "CNY", type: "Index")
        let kr = quote("Asia/Seoul", symbol: "005930.KS", currency: "KRW")
        let years = try #require(TradingSchedule.calendarCoverage(sh, at: Date())?.years)
        try #require(TradingSchedule.calendarCoverage(kr, at: Date())?.years == years)
        let now = at(String(format: "%04d-12-14T05:00:00Z", years.upperBound))
        let notices = CalendarCoverageNotice.notices([kr, sh, sh2, kr], at: now)
        #expect(notices.count == 1)
        let notice = try #require(notices.first)
        #expect(notice.cities == [.shanghai, .seoul] && notice.kind == .nextYearEstimated)
        let end = String(years.upperBound), next = String(years.upperBound + 1)
        #expect(notice.line(chinese: true) == "上海、首尔 · 日历覆盖至 \(end) 年，\(next) 年起按工作日估算")
        #expect(notice.line(chinese: false) == "Shanghai and Seoul · Calendar through \(end). Weekday estimates from \(next).")
        let later = CalendarCoverageNotice.notices([sh], at: at(String(format: "%04d-03-02T05:00:00Z", years.upperBound + 1)))
        #expect(later.first?.line(chinese: true) == "上海 · 日历覆盖至 \(end) 年，当前按工作日估算（\(next) 年起）")
        #expect(later.first?.line(chinese: false) == "Shanghai · Calendar through \(end). Now on weekday estimates since \(next).")
    }

    /// The health-calendar preview checks its own fixture (two groups, nothing counted) in both locales.
    @MainActor @Test func previewFixtureHolds() throws {
        #expect(PreviewPages.names.contains("health-calendar"))
        for chinese in [false, true] {
            let dir = FileManager.default.temporaryDirectory.appending(path: "sidegleam-health-calendar-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: dir) }
            _ = try PreviewPages(folder: dir, chinese: chinese).view("health-calendar")
        }
    }


    @MainActor @Test func noticesAreNeverCountedAsFaults() {
        // WorkspaceHealthIssues has no calendar input: a watchlist whose calendars all ended still adds nothing.
        #expect(WorkspaceHealthIssues(at: at("2030-06-01T00:00:00Z")).total == 0)
    }
}
