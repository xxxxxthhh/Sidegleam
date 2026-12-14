import Foundation
import Testing
@testable import Sidegleam

struct TradingScheduleTests {
    @Test func newYorkPhasesFollowHalfOpenWallClockSegmentsInBothSeasons() {
        let quote = history()
        let edges: [(winter: String, summer: String, phase: TradingPhase)] = [
            ("2026-12-07T08:59:59Z", "2026-07-15T07:59:59Z", .overnight),
            ("2026-12-07T09:00:00Z", "2026-07-15T08:00:00Z", .preMarket),
            ("2026-12-07T14:29:59Z", "2026-07-15T13:29:59Z", .preMarket),
            ("2026-12-07T14:30:00Z", "2026-07-15T13:30:00Z", .regular),
            ("2026-12-07T20:59:59Z", "2026-07-15T19:59:59Z", .regular),
            ("2026-12-07T21:00:00Z", "2026-07-15T20:00:00Z", .afterHours),
            ("2026-12-08T00:59:59Z", "2026-07-15T23:59:59Z", .afterHours),
            ("2026-12-08T01:00:00Z", "2026-07-16T00:00:00Z", .closed),
            ("2026-12-08T01:59:59Z", "2026-07-16T00:59:59Z", .closed),
            ("2026-12-08T02:00:00Z", "2026-07-16T01:00:00Z", .overnight),
        ]
        for (winter, summer, phase) in edges {
            for time in [winter, summer] {
                let now = date(time)
                let schedule = TradingSchedule.current(quote, at: now)
                #expect(schedule.phase == phase, "\(time)")
                if let interval = schedule.interval {
                    #expect(interval.start <= now && now < interval.end, "\(time)")
                } else {
                    #expect(schedule.phase == .closed, "\(time)")
                }
            }
        }
    }

    @Test func overnightBelongsToNextTradingDayAcrossWeekendsHolidaysAndDST() {
        let quote = history()
        for (start, end) in [
            ("2026-12-14T02:00:00Z", "2026-12-14T09:00:00Z"),
            ("2026-11-27T02:00:00Z", "2026-11-27T09:00:00Z"),
            ("2027-03-15T01:00:00Z", "2027-03-15T08:00:00Z"),
            ("2027-11-08T02:00:00Z", "2027-11-08T09:00:00Z"),
        ] {
            let interval = DateInterval(start: date(start), end: date(end))
            for time in [interval.start, interval.end.addingTimeInterval(-1)] {
                let schedule = TradingSchedule.current(quote, at: time)
                #expect(schedule.phase == .overnight)
                #expect(schedule.interval == interval)
            }
        }
        for closed in ["2026-12-12T02:00:00Z", "2026-12-12T17:00:00Z", "2026-12-14T01:59:59Z",
                       "2026-11-26T02:00:00Z", "2026-11-26T15:00:00Z", "2026-12-25T02:00:00Z",
                       "2027-06-18T07:20:00Z", "2027-12-24T15:00:00Z", "2028-11-23T16:00:00Z"] {
            let schedule = TradingSchedule.current(quote, at: date(closed))
            #expect(schedule.phase == .closed, "\(closed)")
            #expect(schedule.interval == nil, "\(closed)")
        }
    }

    @Test func earlyCloseStartsPostMarketAtThirteenAndEndsAtTwenty() {
        let quote = history()
        let open = date("2026-11-27T14:30:00Z")
        let close = date("2026-11-27T18:00:00Z")
        let postEnd = date("2026-11-28T01:00:00Z")
        let regular = TradingSchedule.current(quote, at: close.addingTimeInterval(-1))
        #expect(regular.phase == .regular)
        #expect(regular.interval == DateInterval(start: open, end: close))
        for now in [close, date("2026-11-27T22:00:00Z"), postEnd.addingTimeInterval(-1)] {
            let post = TradingSchedule.current(quote, at: now)
            #expect(post.phase == .afterHours)
            #expect(post.interval == DateInterval(start: close, end: postEnd))
        }
        #expect(TradingSchedule.current(quote, at: postEnd).phase == .closed)
        #expect(TradingSchedule.current(quote, at: date("2026-12-24T23:00:00Z")).phase == .afterHours)
    }

    @Test func torontoUsesItsOwnHolidayCalendarAndRegularHoursOnly() {
        for zone in ["America/Toronto", "Canada/Eastern", "America/New_York"] {
            let quote = history("SHOP:TSX", zone: zone)
            for day in ["2026-07-01T16:00:00Z", "2026-07-03T12:00:00Z", "2026-07-03T20:00:00Z",
                        "2026-10-12T16:00:00Z", "2026-12-24T18:00:00Z", "2026-12-28T16:00:00Z"] {
                #expect(TradingSchedule.current(quote, at: date(day)).phase == .closed, "\(zone), \(day)")
            }
            let early = TradingSchedule.current(quote, at: date("2026-12-24T17:59:59Z"))
            #expect(early.phase == .regular)
            #expect(early.interval == DateInterval(start: date("2026-12-24T14:30:00Z"), end: date("2026-12-24T18:00:00Z")))
            #expect(TradingSchedule.current(quote, at: date("2026-07-03T16:00:00Z")).phase == .regular)
        }
    }

    @Test func asianLunchSplitsTheRegularSessionAtTheExactLocalBoundaries() {
        let exchanges = [
            ("Asia/Shanghai", "01:30:00", "03:30:00", "05:00:00", "07:00:00"),
            ("Asia/Hong_Kong", "01:30:00", "04:00:00", "05:00:00", "08:00:00"),
            ("Asia/Tokyo", "00:00:00", "02:30:00", "03:30:00", "06:30:00"),
        ]
        for (zone, openText, lunchText, resumeText, closeText) in exchanges {
            let quote = history("TEST", zone: zone)
            let open = date("2026-11-25T\(openText)Z")
            let lunch = date("2026-11-25T\(lunchText)Z")
            let resume = date("2026-11-25T\(resumeText)Z")
            let close = date("2026-11-25T\(closeText)Z")
            for (start, end, phase) in [(open, lunch, TradingPhase.regular), (lunch, resume, .lunch), (resume, close, .regular)] {
                let schedule = TradingSchedule.current(quote, at: start)
                #expect(schedule.phase == phase, "\(zone), \(start)")
                #expect(schedule.interval == DateInterval(start: start, end: end))
            }
            #expect(TradingSchedule.current(quote, at: open.addingTimeInterval(-1)).phase == .closed)
            #expect(TradingSchedule.current(quote, at: close).phase == .closed)
            #expect(TradingSchedule.current(quote, at: date("2026-11-28T04:00:00Z")).phase == .closed)
        }
    }

    @Test func seoulAndTaipeiTradeThroughMiddayAndIdentifiersAreCaseSensitive() {
        let midday = date("2026-11-25T04:00:00Z")
        for (zone, open, close) in [("Asia/Seoul", "00:00:00", "06:30:00"), ("Asia/Taipei", "01:00:00", "05:30:00")] {
            let schedule = TradingSchedule.current(history("TEST", zone: zone), at: midday)
            #expect(schedule.phase == .regular)
            #expect(schedule.interval == DateInterval(start: date("2026-11-25T\(open)Z"), end: date("2026-11-25T\(close)Z")))
        }
        #expect(TradingSchedule.current(history(zone: "US/Eastern"), at: date("2026-11-25T15:00:00Z")).phase == .regular)
        for zone in ["asia/Hong_Kong", "America/new_York", "Asia/HONG_KONG", "Europe/London", "UTC", "Mars/Olympus"] {
            let schedule = TradingSchedule.current(history(zone: zone), at: midday)
            #expect(schedule.phase == .unknown, "\(zone)")
            #expect(schedule.interval == nil, "\(zone)")
        }
    }

    @Test func quotesUseRegularHoursForUSIndicesAndNoEquityClockForContinuousSymbols() {
        let night = date("2026-12-11T07:20:00Z")
        let regular = date("2026-12-11T15:00:00Z")
        let index = history("^GSPC:NYSE")
        #expect(TradingSchedule.current(index, at: night).phase == .closed)
        #expect(TradingSchedule.current(index, at: regular).phase == .regular)
        for quote in [history("CNY=X"), history("GC=F"), history("BTC-USD", zone: "UTC")] {
            #expect(TradingSchedule.current(quote, at: night).phase == .unknown)
            #expect(due(quote, from: night, at: night) == night.addingTimeInterval(15))
        }
    }

    @Test func nextOpenReturnsTheStrictlyNextRegularOpeningOrLunchResume() {
        let hongKong = history("0700.HK", zone: "Asia/Hong_Kong")
        let morning = date("2026-11-25T01:30:00Z")
        let resume = date("2026-11-25T05:00:00Z")
        #expect(TradingSchedule.nextOpen(hongKong, after: morning.addingTimeInterval(-1)) == morning)
        #expect(TradingSchedule.nextOpen(hongKong, after: morning) == resume)
        #expect(TradingSchedule.nextOpen(hongKong, after: date("2026-11-25T04:30:00Z")) == resume)
        #expect(TradingSchedule.nextOpen(hongKong, after: resume) == date("2026-11-26T01:30:00Z"))
        #expect(TradingSchedule.nextOpen(hongKong, after: date("2026-11-28T04:30:00Z")) == date("2026-11-30T01:30:00Z"))

        let quote = history()
        #expect(TradingSchedule.nextOpen(quote, after: date("2026-11-25T21:00:00Z")) == date("2026-11-27T14:30:00Z"))
        #expect(TradingSchedule.nextOpen(quote, after: date("2027-03-12T22:00:00Z")) == date("2027-03-15T13:30:00Z"))
        let toronto = history("SHOP:TSX", zone: "America/Toronto")
        #expect(TradingSchedule.nextOpen(toronto, after: date("2026-07-01T13:00:00Z")) == date("2026-07-02T13:30:00Z"))
        #expect(TradingSchedule.nextOpen(history(zone: "UTC"), after: morning) == nil)
    }

    @Test func allTradingPhasesHaveEnglishAndSimplifiedChineseLabels() {
        let labels: [(TradingPhase, String, String)] = [
            (.regular, "Market open", "交易中"), (.preMarket, "Pre-market", "盘前"),
            (.afterHours, "After-hours", "盘后"), (.overnight, "Overnight", "夜盘"),
            (.lunch, "Lunch break", "午休"), (.closed, "Market closed", "休市"),
            (.unknown, "Session unavailable", "交易时段未知"),
        ]
        for (phase, english, chinese) in labels {
            #expect(phase.label(chinese: false) == english)
            #expect(phase.label(chinese: true) == chinese)
        }
    }

    @Test func deadlineUsesVisibilityBaseAndEachSymbolsCurrentPhase() {
        let quote = history()
        let night = date("2026-12-11T07:20:00Z")
        let pre = date("2026-12-11T10:00:00Z")
        let post = date("2026-12-11T22:00:00Z")
        let open = date("2026-12-11T15:00:00Z")
        for (now, visible, background) in [(night, 120.0, 600.0), (pre, 60, 600), (post, 60, 600), (open, 15, 300)] {
            #expect(due(quote, from: now, at: now) == now.addingTimeInterval(visible))
            #expect(due(quote, from: now, at: now, visible: false) == now.addingTimeInterval(background))
            #expect(due(quote, from: now, at: now, visible: false, base: 900) == now.addingTimeInterval(900))
        }
        #expect(due(quote, from: night, at: night, extended: false) == night.addingTimeInterval(1800))
        #expect(due(history("^GSPC"), from: night, at: night) == night.addingTimeInterval(1800))
        #expect(due(history("0700.HK", zone: "Asia/Hong_Kong"), from: night, at: night) == night.addingTimeInterval(15))
        #expect(due(history(zone: "UTC"), from: night, at: night, visible: false) == night.addingTimeInterval(300))
        let lunch = date("2026-11-25T04:30:00Z")
        #expect(due(history("0700.HK", zone: "Asia/Hong_Kong"), from: lunch, at: lunch) == lunch.addingTimeInterval(300))
    }

    @Test func deadlineCatchesRegularOpenCloseAndLunchResumeAfterClockAdvances() {
        let quote = history()
        let open = date("2026-11-25T14:30:00Z")
        let close = date("2026-11-25T21:00:00Z")
        let resume = date("2026-11-25T05:00:00Z")
        let hongKong = history("0700.HK", zone: "Asia/Hong_Kong")
        #expect(due(quote, from: open.addingTimeInterval(-30), at: open, visible: false, extended: false) == open)
        #expect(due(quote, from: close.addingTimeInterval(-30), at: close.addingTimeInterval(60), extended: false)
                == close.addingTimeInterval(60))
        #expect(due(quote, from: close.addingTimeInterval(-30), at: date("2026-11-26T15:00:00Z"), base: 600, extended: false)
                == close.addingTimeInterval(60))
        #expect(due(hongKong, from: resume.addingTimeInterval(-30), at: resume, base: 60) == resume)
        #expect(due(hongKong, from: resume, at: resume, base: 60) == resume.addingTimeInterval(60))
        let holiday = date("2026-11-26T14:30:00Z")
        let receipt = holiday.addingTimeInterval(-90)
        #expect(due(quote, from: receipt, at: holiday, extended: false) == receipt.addingTimeInterval(1800))
        #expect(due(quote, from: receipt, at: holiday) == receipt.addingTimeInterval(1800))
    }

    @Test func extendedBoundaryGraceRefreshesSnapshotsReceivedBeforeSettling() {
        let quote = history()
        for (text, grace, receiptOffset) in [
            ("2026-12-11T09:00:00Z", 30.0, 10.0), // Pre-market start
            ("2026-12-11T14:30:00Z", 30.0, 10.0), // Regular open, after the immediate boundary
            ("2026-11-27T18:00:00Z", 30.0, 10.0), // Early regular close / post-market start
            ("2026-11-28T01:00:00Z", 60.0, 40.0), // Early day's post-market end
            ("2026-12-14T02:00:00Z", 30.0, 10.0), // Sunday's overnight start
        ] {
            let boundary = date(text)
            let settled = boundary.addingTimeInterval(grace)
            #expect(due(quote, from: boundary.addingTimeInterval(receiptOffset), at: settled, base: 60) == settled, "\(text)")
        }
        let friday = date("2026-12-12T01:01:00Z")
        #expect(due(quote, from: friday, at: friday, base: 3 * 86400) == date("2026-12-14T02:00:30Z"))
        let springFriday = date("2027-03-13T01:01:00Z")
        #expect(due(quote, from: springFriday, at: springFriday, base: 3 * 86400) == date("2027-03-15T01:00:30Z"))
        let post = date("2026-12-12T00:50:00Z")
        let maintenance = date("2026-12-12T01:00:00Z")
        #expect(due(quote, from: post, at: maintenance) == friday)
        #expect(due(quote, from: post, at: maintenance, extended: false) == date("2026-12-12T01:20:00Z"))
    }

    private func history(_ symbol: String = "AAPL", zone: String = "America/New_York") -> QuoteHistory {
        QuoteHistory(symbol: symbol, currency: "USD", timezone: zone, bars: [], fetchedAt: .distantPast)
    }

    private func date(_ value: String) -> Date {
        ISO8601DateFormatter().date(from: value)!
    }

    private func due(_ history: QuoteHistory, from receipt: Date, at now: Date, visible: Bool = true,
                     base: TimeInterval = 15, extended: Bool = true) -> Date {
        TradingSchedule.deadline(history, fetchedAt: receipt, visible: visible, base: base, extended: extended, at: now)
    }
}
