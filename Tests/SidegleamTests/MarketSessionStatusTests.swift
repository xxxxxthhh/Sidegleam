import Foundation
import Testing
@testable import Sidegleam

// Synthetic listings only, no network. Shanghai, Hong Kong and Taipei are UTC+8, Tokyo and Seoul UTC+9 all year;
// New York is UTC-5 in late November. Calendars: SSE 2026, JPX, HKEX and TWSE 2026–2027 (TradingSchedule), NYSE rules.
private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func quote(_ zone: String, symbol: String = "SYNTH", currency: String = "USD") -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: currency, timezone: zone, bars: [], fetchedAt: at("2026-01-01T00:00:00Z"))
}
private func zh(_ q: QuoteHistory, _ time: String) -> String { MarketSessionStatus(q, at: at(time)).text(at: at(time), chinese: true) }
private func en(_ q: QuoteHistory, _ time: String) -> String { MarketSessionStatus(q, at: at(time)).text(at: at(time), chinese: false) }

struct MarketSessionStatusTests {
    @Test func calendarCoverageChangesAtEachExchangeMidnight() {
        let seoul = quote("Asia/Seoul", symbol: "KR", currency: "KRW")
        let shanghai = quote("Asia/Shanghai", symbol: "CN", currency: "CNY")
        let midnightKR = at("2026-12-31T15:00:00Z")
        let midnightCN = at("2026-12-31T16:00:00Z")
        #expect(MarketSessionStatus(seoul, at: midnightKR - 1).kind == .calendarEnded)
        #expect(MarketSessionStatus(seoul, at: midnightKR).estimated)
        #expect(MarketSessionStatus(shanghai, at: midnightKR).kind == .calendarEnded)
        #expect(MarketSessionStatus(shanghai, at: midnightCN).estimated)

        let tokyo = quote("Asia/Tokyo", symbol: "JP", currency: "JPY")
        let other = quote("Asia/Seoul", symbol: "KR2", currency: "KRW")
        let markets = [seoul, shanghai, tokyo, other]
        let notices = CalendarCoverageNotice.notices(markets, at: midnightKR)
        #expect(notices.count == 3)
        #expect(notices.contains { $0.cities == [.seoul] && $0.kind == .currentYearEstimated })
        #expect(notices.contains { $0.cities == [.shanghai] && $0.kind == .nextYearEstimated && $0.estimatedFrom == 2027 })
        #expect(notices.contains { $0.cities == [.tokyo] && $0.kind == .nextYearEstimated && $0.estimatedFrom == 2028 })
        let later = CalendarCoverageNotice.notices(markets, at: midnightCN)
        #expect(later.count == 2)
        #expect(later.contains { Set($0.cities) == [.seoul, .shanghai] && $0.kind == .currentYearEstimated })
    }

    @Test func morningCountsDownToLunchNotTheClose() {
        let sh = quote("Asia/Shanghai", currency: "CNY"), tk = quote("Asia/Tokyo", currency: "JPY"), hk = quote("Asia/Hong_Kong", currency: "HKD")
        #expect(MarketSessionStatus(sh, at: at("2026-12-14T02:00:00Z")).kind == .morning)
        #expect(zh(sh, "2026-12-14T02:00:00Z") == "上午盘 · 距午休 1:30:00")
        #expect(en(sh, "2026-12-14T02:00:00Z") == "Morning · lunch in 1:30:00")
        #expect(zh(sh, "2026-12-14T04:00:00Z") == "午休 · 距复开 1:00:00")
        #expect(zh(sh, "2026-12-14T06:00:00Z") == "交易中 · 距收市 1:00:00")
        #expect(zh(sh, "2026-12-14T00:00:00Z") == "未开盘 · 当地 09:30 开盘 · 还有 1:30:00")
        #expect(zh(tk, "2026-12-14T02:00:00Z") == "上午盘 · 距午休 0:30:00")
        #expect(en(tk, "2026-12-14T03:00:00Z") == "Lunch · reopens in 0:30:00")
        #expect(zh(hk, "2026-12-14T04:30:00Z") == "午休 · 距复开 0:30:00")
        let detail = MarketSessionStatus(sh, at: at("2026-12-14T02:00:00Z"))
            .detail(at: at("2026-12-14T02:00:00Z"), chinese: true, local: TimeZone(identifier: "UTC")!)
        #expect(detail.contains("11:30 起午休，13:00 复开，15:00 收市。") && detail.contains("本段已开 30 分，剩余 1 小时 30 分"))
    }

    @Test func hongKongHalfDayClosesAtNoonWithoutReopening() {
        let hk = quote("Asia/Hong_Kong", currency: "HKD")
        let morning = MarketSessionStatus(hk, at: at("2026-12-24T03:00:00Z"))
        #expect(morning.kind == .halfDay && morning.nextOpen == nil)
        #expect(zh(hk, "2026-12-24T03:00:00Z") == "半日市 · 距收市 1:00:00")
        let help = morning.detail(at: at("2026-12-24T03:00:00Z"), chinese: true, local: TimeZone(identifier: "Asia/Hong_Kong")!)
        #expect(!help.contains("13:00") && !help.contains("复开") && help.contains("不代表收盘价已确认"))
        let after = MarketSessionStatus(hk, at: at("2026-12-24T04:30:00Z"))
        #expect(after.kind == .closed && !after.estimated)
        #expect(zh(hk, "2026-12-24T04:30:00Z") == "半日市已收市 · 当地 12-28 周一 09:30 开盘")
        #expect(en(hk, "2026-12-24T04:30:00Z") == "Half day closed · opens Mon Dec 28 09:30 exchange time")
        let afterHelp = after.detail(at: at("2026-12-24T04:30:00Z"), chinese: false, local: TimeZone(identifier: "UTC")!)
        #expect(!afterHelp.contains("13:00") && afterHelp.contains("closed at 12:00"))
    }

    @Test func closedMarketsNameTheNextExchangeLocalOpen() {
        // Spring Festival and Lunar New Year closures, a covered year end and an uncovered one.
        #expect(zh(quote("Asia/Shanghai", currency: "CNY"), "2026-02-18T04:00:00Z") == "休市 · 当地 02-24 周二 09:30 开盘")
        #expect(zh(quote("Asia/Hong_Kong", currency: "HKD"), "2026-02-18T04:00:00Z") == "休市 · 当地 02-20 周五 09:30 开盘")
        let tokyo = MarketSessionStatus(quote("Asia/Tokyo", currency: "JPY"), at: at("2026-12-30T07:00:00Z"))
        #expect(!tokyo.estimated && tokyo.nextOpen == at("2027-01-04T00:00:00Z"))
        #expect(tokyo.text(at: at("2026-12-30T07:00:00Z"), chinese: true) == "已收市 · 当地 2027-01-04 周一 09:00 开盘")
        // A weekday fallback on New Year’s Day cannot establish the next opening date.
        let shanghai = MarketSessionStatus(quote("Asia/Shanghai", currency: "CNY"), at: at("2026-12-31T08:00:00Z"))
        #expect(shanghai.kind == .calendarEnded && shanghai.nextOpen == nil)
        #expect(shanghai.text(at: at("2026-12-31T08:00:00Z"), chinese: true) == "已收市 · 下一年日历待核实")
        #expect(en(quote("Asia/Shanghai", currency: "CNY"), "2026-12-31T08:00:00Z") == "Closed for the day · next year’s calendar unverified")
        // A weekend in New York keeps its rule-based calendar: not an estimate.
        let weekend = MarketSessionStatus(quote("America/New_York"), at: at("2026-12-19T15:00:00Z"))
        #expect(!weekend.estimated && weekend.text(at: at("2026-12-19T15:00:00Z"), chinese: false) == "Closed · opens Mon Dec 21 09:30 exchange time")
    }

    @Test func weekdayFallbacksAreEstimates() {
        // Seoul is verified by the KRX list in 2026 only (SeoulScheduleTests); 2027 falls back to weekdays.
        #expect(en(quote("Asia/Seoul", currency: "KRW"), "2027-03-02T01:00:00Z") == "Open · closes in 5:30:00 (est.)")
        #expect(en(quote("Asia/Seoul", currency: "KRW"), "2026-12-14T01:00:00Z") == "Open · closes in 5:30:00")
        // Taipei is verified by the TWSE list in 2026–2027 only; 2028 falls back to weekdays.
        #expect(zh(quote("Asia/Taipei", currency: "TWD"), "2028-03-01T02:00:00Z") == "交易中 · 距收市 3:30:00 · 预计")
        #expect(zh(quote("Asia/Taipei", currency: "TWD"), "2026-12-14T02:00:00Z") == "交易中 · 距收市 3:30:00")
        #expect(MarketSessionStatus(quote("Asia/Tokyo", currency: "JPY"), at: at("2028-03-01T01:00:00Z")).estimated)
        #expect(!MarketSessionStatus(quote("Asia/Tokyo", currency: "JPY"), at: at("2027-03-01T01:00:00Z")).estimated)
    }

    @Test func northAmericanEarlyCloseAndExtendedHours() {
        let ny = quote("America/New_York")
        #expect(MarketSessionStatus(ny, at: at("2026-11-27T17:00:00Z")).kind == .earlyClose)
        #expect(en(ny, "2026-11-27T17:00:00Z") == "Early close · closes in 1:00:00")
        #expect(zh(ny, "2026-11-27T18:30:00Z") == "盘后 · 距结束 6:30:00")
        #expect(zh(ny, "2026-11-30T15:00:00Z") == "交易中 · 距收市 6:00:00")
        #expect(zh(ny, "2026-11-30T13:30:00Z") == "盘前 · 距开盘 1:00:00")
    }

    @Test func unknownSessionsShowNoTimes() {
        for q in [quote("Europe/London", currency: "GBP"), quote("Mars/Base"), quote("America/New_York", symbol: "GC=F")] {
            let status = MarketSessionStatus(q, at: at("2026-12-14T15:00:00Z"))
            #expect(status.kind == .unknown && status.countdownTarget(at: at("2026-12-14T15:00:00Z")) == nil)
            #expect(status.text(at: at("2026-12-14T15:00:00Z"), chinese: true) == "交易时段未知")
            let help = status.detail(at: at("2026-12-14T15:00:00Z"), chinese: false, local: TimeZone(identifier: "UTC")!)
            #expect(!help.contains { $0.isNumber })
        }
        let pair = QuoteHistory(symbol: "BTC/USD", currency: "USD", timezone: "UTC", bars: [], fetchedAt: at("2026-01-01T00:00:00Z"))
        let status = MarketSessionStatus(pair, at: at("2026-12-14T15:00:00Z"))
        #expect(status.kind == .pair && status.text(at: at("2026-12-14T15:00:00Z"), chinese: false, pairLabel: "FX · UTC daily") == "FX · UTC daily")
    }
}
