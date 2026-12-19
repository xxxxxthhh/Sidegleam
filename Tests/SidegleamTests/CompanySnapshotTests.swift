import Foundation
import Testing
@testable import Sidegleam

struct CompanySnapshotTests {
    @Test func shareClassLinksOpenOtherRecordsWithoutChangingTheSelectedListing() throws {
        let today = "2026-10-23"
        let now = try Date("2026-10-23T22:00:00Z", strategy: .iso8601)
        var verdict = try #require(ResearchSample.verdicts(today: today).first)
        verdict.symbol = "GOOG"
        verdict.stanceDay = today
        verdict.sample = false
        verdict.archived = false
        verdict.stale = nil
        let report = EarningsEvent(symbol: "GOOG", day: "2026-10-20", epsActual: 2, updatedAt: now)
        let context = CompanyContext(verdicts: [verdict], events: [report], today: today)
        let link = try #require(context.relatedListing(for: "GOOGL"))
        #expect(link.symbol == "GOOG" && link.verdictID == verdict.id && link.hasReports)
        let focus = ResearchFocus.resolve(symbol: link.symbol, id: link.verdictID, alert: nil, in: [verdict], today: today, canDraft: true)
        #expect(focus == .select(verdict.id, .active, updated: false))
        #expect(context.lastReport(link.symbol, today: today)?.id == report.id)
        #expect(context.relatedListing(for: "GOOGL:TSX") == nil)
        let positions = [Position(symbol: "GOOGL", shares: 2, cost: 30), Position(symbol: "GOOG", shares: 7, cost: 80)]
        func history(_ symbol: String, _ price: Double) -> QuoteHistory {
            QuoteHistory(symbol: symbol, currency: "USD", timezone: "America/New_York",
                         bars: [DailyPrice(day: today, close: price)], fetchedAt: now)
        }
        let news = NewsItem(id: "test", sourceID: "feed", sourceTitle: "Test", title: "GOOG earnings", link: nil, published: now, snippet: "")
        let drawer = CompanySnapshot(symbol: "GOOGL", positions: positions, quotes: ["GOOGL": history("GOOGL", 40), "GOOG": history("GOOG", 90)],
                                     context: context, news: [news], now: now)
        #expect(drawer.prices.position?.marketValue == 80 && drawer.prices.position?.gain == 20)
        #expect(drawer.verdict == nil && drawer.last == nil && drawer.stories.isEmpty)
    }

    @Test func otherShareClassCalendarNeedsANonSampleReleaseDate() throws {
        let sample = EarningsEvent(symbol: "GOOGL", day: "2026-10-23", source: .sample, updatedAt: .now)
        let call = EarningsEvent(symbol: "GOOGL", day: "2026-10-24", callOnly: true, updatedAt: .now)
        #expect(CompanyContext(events: [sample, call]).relatedListing(for: "GOOG") == nil)
        let report = EarningsEvent(symbol: "GOOGL", day: "2026-10-23", updatedAt: .now)
        let link = try #require(CompanyContext(events: [report]).relatedListing(for: "GOOG"))
        #expect(link.symbol == "GOOGL" && link.verdictID == nil && link.hasReports)
    }

    @MainActor @Test func overnightAndFridayReplayKeepSeparateCloseDates() throws {
        let list = try Watchlist.syntheticOvernightDates()
        let trade = try #require(list.ticks["QZNT"])
        func panel(_ age: TimeInterval) -> CompanyPrices {
            CompanyPrices(symbol: "QZNT", positions: list.positions, quotes: list.quotes, ticks: list.ticks,
                          regular: list.regularMinutes, now: trade.timestamp + age)
        }
        let live = panel(900)
        let night = try #require(live.overnightDates)
        #expect(night.traded == "2026-12-13 23:55")
        #expect(night.session == "2026-12-14" && night.baseClose == "2026-12-11")
        #expect(panel(2100).overnightDates == night)
        #expect(live.minutes?.kind == .regular)
        #expect(live.minutes?.recordedDay == "2026-12-11")
        #expect(live.minutes?.baseDay == "2026-12-10")
        #expect(live.position?.marketValue == 1034)
        let expired = panel(2101)
        #expect(expired.tick == nil && expired.extendedContribution == nil)
        #expect(expired.overnightDates == nil)
        #expect(expired.position?.marketValue == 1020)
        #expect(expired.minutes?.baseDay == "2026-12-10")
    }

    @MainActor @Test func overnightDrawerMatchesBoardAndDropsExpiredImpact() throws {
        let list = try Watchlist.syntheticExtendedContribution(overnight: true)
        let tick = try #require(list.ticks["SHORT"])
        func prices(_ age: Double) -> CompanyPrices {
            CompanyPrices(symbol: "SHORT", positions: list.positions, quotes: list.quotes,
                          ticks: list.ticks, now: tick.timestamp + age)
        }
        let active = prices(900)
        let board = MarketBoard(list.positions, quotes: list.quotes, ticks: list.ticks, basis: .day, now: tick.timestamp + 900)
        let item = try #require(board.segments.first?.items.first { $0.id == "SHORT" })
        #expect(active.regularMove?.contribution == -20 && active.extendedContribution == 50)
        #expect(active.extendedContribution == item.extendedChange && active.regularMove?.contribution == item.day)
        #expect(active.tick?.declaredDelay == 900 && active.position?.gain == 10)
        #expect(prices(2100).extendedContribution == 50)
        #expect(prices(2101).extendedContribution == nil && prices(2101).regularMove?.contribution == -20)
        #expect(tick.extendedContribution(shares: .greatestFiniteMagnitude) == nil)
    }

    @MainActor @Test func drawerFollowsExactPinnedQuotePrecisionWithoutRenamingCompany() throws {
        let list = Watchlist(file: nil, key: { nil })
        try list.replace([Position(symbol: "ABC", shares: 0), Position(symbol: "ABC:TSX", shares: 0)])
        let format = try #require(IndicatorFormat(name: "Private indicator", unit: .points, decimals: 4))
        let make = { (symbol: String) in
            CompanySnapshot(symbol: symbol, positions: list.positions, quotes: [:], context: CompanyContext(), news: [], now: .now)
        }
        let toronto = make("ABC:TSX")
        try list.setIndicator("ABC:TSX", unit: .points, format: format)
        #expect(toronto.quoteFormat(in: list) == format)
        #expect(toronto.displayName(in: list) == nil)
        #expect(make("ABC").quoteFormat(in: list) == nil)
        try list.setIndicator("ABC:TSX", unit: nil)
        #expect(toronto.quoteFormat(in: list) == nil)
    }

    @Test func earningsStanceDistinguishesCurrentLinkedAndUnavailable() throws {
        let today = "2026-10-23"
        var current = try #require(ResearchSample.verdicts(today: today).first)
        current.sample = false
        current.archived = false
        current.stale = nil
        current.symbol = "ABC:TSX"
        current.stance = .cautious
        current.stanceDay = today
        var old = current
        old.id = "prior"
        old.stanceDay = "2026-10-18"
        old.stance = .constructive
        var stale = current
        stale.id = "stale"
        stale.stale = true
        let context = CompanyContext(verdicts: [old, current, stale], today: today)
        var event = EarningsEvent(symbol: current.symbol, day: "2026-10-20", epsActual: 0, updatedAt: .now)
        #expect(context.earningsStance(event, chinese: true) == "最新观点 · 谨慎 · 2026-10-23")
        event.researchID = old.id
        #expect(context.earningsStance(event, chinese: false) == "Linked stance · Constructive · 2026-10-18")
        event.researchID = stale.id
        #expect(context.earningsStance(event, chinese: true) == "研究关联失效")
        event.researchID = nil
        event.symbol = "ABC"
        #expect(context.earningsStance(event, chinese: true) == nil)
        event.symbol = current.symbol
        event.source = .sample
        #expect(context.earningsStance(event, chinese: true) == nil)
        event.source = .manual
        event.callOnly = true
        #expect(context.earningsStance(event, chinese: true) == nil)
    }

    @Test func openDrawerAdvancesLocalMonthReleaseAndCallWithoutReopening() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let midnight = try #require(calendar.date(from: DateComponents(year: 2027, month: 2, day: 1)))
        // The host may report GMT rather than the supported UTC spelling.
        func moment(in zone: String) -> EarningsMoment {
            EarningsMoment(day: "2027-02-01", time: "00:00", zone: zone)
        }
        let local = moment(in: calendar.timeZone.identifier)
        let release: EarningsMoment
        if local.instant == midnight {
            release = local
        } else {
            let zones = ["UTC"] + TimeZone.knownTimeZoneIdentifiers
            release = try #require(zones.lazy.map { moment(in: $0) }.first { $0.instant == midnight })
        }
        let first = EarningsEvent(symbol: "ABC", day: release.day, releaseTime: release, callTime: release, updatedAt: midnight - 60)
        let second = EarningsEvent(symbol: "ABC", day: "2027-02-02", updatedAt: midnight - 60)
        let context = CompanyContext(events: [first, second], expectedMonths: ["ABC": "2027-01"])
        let drawer = CompanySnapshot(symbol: "ABC", positions: [], quotes: [:], context: context, news: [], now: midnight - 60)
        #expect(drawer.next == first && drawer.call == first && drawer.forecast?.passed == false)
        let refreshed = drawer.earnings(at: midnight, quote: nil)
        #expect(refreshed.now == midnight && refreshed.next == second && refreshed.call == nil)
        #expect(refreshed.forecast?.passed == true && refreshed.last == nil)
        let afterSleep = drawer.earnings(at: midnight + 3 * 86400, quote: nil)
        #expect(afterSleep.next == nil && afterSleep.call == nil)
        #expect(refreshed.awaiting == first && afterSleep.awaiting == second)
        #expect(drawer.now == midnight - 60 && drawer.next == first && drawer.call == first)
    }

    @Test func nextReleaseUsesExactTimeAcrossSourceDaysAndKeepsCallsSeparate() throws {
        let west = EarningsMoment(day: "2027-01-14", time: "23:30", zone: "America/New_York")
        let east = EarningsMoment(day: "2027-01-15", time: "12:00", zone: "Asia/Tokyo")
        let first = try #require(east.instant)
        let second = try #require(west.instant)
        let ny = EarningsEvent(symbol: "ABC", day: west.day, releaseTime: west, callTime: east, updatedAt: first - 3600)
        let tokyo = EarningsEvent(symbol: "ABC", day: east.day, releaseTime: east, updatedAt: first - 3600)
        let events = [ny, tokyo]
        let context = CompanyContext(events: events)
        func check(_ now: Date, expected: EarningsEvent?) {
            let today = EarningsDay.string(now)
            let data = CompanySnapshot(symbol: "ABC", positions: [], quotes: [:], context: context, news: [], now: now)
            let list = EarningsScheduleCoverage(symbols: ["ABC"], events: events, quotes: [:], today: today, now: now)
            let stats = EarningsMath.stats(events, today: today, now: now, local: .current)
            #expect(data.next == expected && stats.next == expected)
            #expect(list.rows.first { $0.state == .upcoming }?.event == expected)
        }
        check(first - 1, expected: tokyo)
        check(first, expected: ny)
        check(second - 1, expected: ny)
        check(second, expected: nil)
        let panel = CompanySnapshot(symbol: "ABC", positions: [], quotes: [:], context: context, news: [], now: first - 1)
        #expect(panel.earningsState.awaiting == nil)
        #expect(panel.earnings(at: first, quote: nil).awaiting == tokyo)
        #expect(panel.earnings(at: second, quote: nil).awaiting == ny)
        let today = EarningsDay.string(second)
        let undetermined = EarningsEvent(symbol: "ABC", day: today, updatedAt: second)
        #expect(CompanyContext(events: [undetermined]).nextReport("ABC", today: today, now: second) == undetermined)
    }

    @Test func awaitingResultStaysWithItsListingUntilReported() throws {
        let now = try Date("2026-12-14T15:00:00Z", strategy: .iso8601)
        let symbol = "ABC:TSX"
        let last = EarningsEvent(symbol: symbol, day: "2026-08-01", epsActual: 0, updatedAt: now)
        let plan = EarningsEvent(symbol: symbol, day: "2026-11-02", updatedAt: now)
        let us = EarningsEvent(symbol: "ABC", day: "2026-12-01", updatedAt: now)
        let sample = EarningsEvent(symbol: symbol, day: "2026-12-02", source: .sample, updatedAt: now)
        let stale = EarningsEvent(symbol: symbol, day: "2026-12-03", dateStatus: .stale, updatedAt: now)
        let call = EarningsEvent(symbol: symbol, day: "2026-12-04", callOnly: true, updatedAt: now)
        func state(_ events: [EarningsEvent]) -> CompanySnapshot.EarningsState {
            CompanySnapshot(symbol: symbol, positions: [Position(symbol: symbol, shares: 0)], quotes: [:],
                            context: CompanyContext(events: events), news: [], now: now).earningsState
        }
        let others = [us, sample, stale, call]
        #expect(state(others).awaiting == nil)
        let panel = state(others + [last, plan])
        #expect(panel.awaiting?.id == plan.id && panel.last == last && panel.next == nil)
        var filled = plan
        filled.revenueActual = 0
        #expect(state([last, filled]).awaiting == nil)
        filled.day = "2026-12-07"
        #expect(state([plan, filled]).awaiting == nil)
        filled.day = "2027-01-05"
        #expect(state([plan, filled]).awaiting == plan)
    }

    @Test func staleReleaseFollowsItsUpcomingCallWithoutBecomingTheNextReport() throws {
        let moment = EarningsMoment(day: "2027-01-15", time: "12:00", zone: "UTC")
        let start = try #require(moment.instant)
        let linked = EarningsEvent(symbol: "ABC", day: "2027-01-13", dateStatus: .stale, callStatus: .confirmed,
                                   callTime: moment, updatedAt: start - 3600)
        let later = EarningsEvent(symbol: "ABC", day: "2027-01-18", dateStatus: .stale, updatedAt: start - 3600)
        let scheduled = EarningsEvent(symbol: "ABC", day: "2027-01-19", updatedAt: start - 3600)
        func snapshot(_ rows: [EarningsEvent], at now: Date, symbol: String = "ABC") -> CompanySnapshot {
            CompanySnapshot(symbol: symbol, positions: [], quotes: [:], context: CompanyContext(events: rows), news: [], now: now)
        }
        let rows = [later, scheduled, linked]
        let before = snapshot(rows, at: start - 1)
        #expect(before.releaseReview?.previous == linked && before.releaseReview?.additional == 1)
        #expect(before.releaseReview?.linkedToCall == true && before.call == linked && before.next == scheduled)
        let boundary = snapshot(rows, at: start)
        #expect(boundary.call == nil && boundary.releaseReview?.previous == later)
        #expect(boundary.releaseReview?.linkedToCall == false && boundary.next == scheduled)
        #expect(snapshot(rows, at: start, symbol: "ABC:TSX").releaseReview == nil)
        let only = snapshot([linked], at: start - 1)
        #expect(only.next == nil && only.last == nil && only.nextMonitoring == nil && only.call == linked)
    }

    @Test func undatedCompanyTrackingIsIndependentOfReleasesAndCalls() throws {
        let now = try Date("2026-12-15T12:00:00Z", strategy: .iso8601)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let call = EarningsEvent(symbol: "ABC:TSX", day: "2027-01-15", callOnly: true,
                                 callTime: EarningsMoment(day: "2027-01-15", time: "12:00", zone: "UTC"), updatedAt: now)
        let report = EarningsEvent(symbol: "XYZ", day: "2027-01-20", updatedAt: now)
        let encoded = try EarningsCodec.encode([call, report], now: now,
            months: ["ABC:TSX": EarningsCodec.unknownMonth, "XYZ": EarningsCodec.unknownMonth])
        try encoded.write(to: file)
        let context = CompanyContext.read(research: nil, earnings: file, today: EarningsDay.string(now))
        func view(_ symbol: String) -> CompanySnapshot {
            CompanySnapshot(symbol: symbol, positions: [], quotes: [:], context: context, news: [], now: now)
        }
        let canadian = view("ABC:TSX")
        #expect(!context.unavailable && context.expectedMonths.isEmpty)
        #expect(canadian.trackedWithoutMonth && canadian.forecast == nil && canadian.next == nil)
        #expect(canadian.call?.id == call.id && canadian.nextMonitoring == nil)
        #expect(!view("ABC").trackedWithoutMonth && view("ABC").call == nil)
        #expect(view("XYZ").trackedWithoutMonth && view("XYZ").next?.id == report.id)
        #expect(try Data(contentsOf: file) == encoded)
    }

    @Test func companyMonthSurvivesArchiveReadWithoutInventingARelease() throws {
        let now = try Date("2026-12-15T12:00:00Z", strategy: .iso8601)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let call = EarningsEvent(symbol: "ABC:TSX", day: "2027-01-15", callOnly: true,
                                 callTime: EarningsMoment(day: "2027-01-15", time: "12:00", zone: "UTC"), updatedAt: now)
        let report = EarningsEvent(symbol: "ABC", day: "2027-01-20", updatedAt: now)
        let encoded = try EarningsCodec.encode([call, report], now: now,
            months: ["ABC:TSX": "2027-01", "ABC": "2026-11", "XYZ": "2026-12", "BAD": "2026-13"])
        try encoded.write(to: file)
        let context = CompanyContext.read(research: nil, earnings: file, today: EarningsDay.string(now))
        func view(_ symbol: String) -> CompanySnapshot {
            CompanySnapshot(symbol: symbol, positions: [], quotes: [:], context: context, news: [], now: now)
        }
        let canadian = view("ABC:TSX")
        #expect(canadian.forecast?.month == "2027-01" && canadian.forecast?.passed == false)
        #expect(canadian.next == nil && canadian.nextMonitoring == nil && canadian.call?.callOnly == true)
        #expect(view("ABC").next?.day == report.day && view("ABC").forecast?.passed == true)
        #expect(view("XYZ").forecast?.passed == false && view("XYZ").next == nil)
        #expect(view("BAD").forecast == nil && context.unavailable)
        let unchanged = try Data(contentsOf: file)
        #expect(unchanged == encoded)
    }

    @Test func independentCallUsesInstantWithoutCreatingARelease() throws {
        let now = try Date("2026-10-23T23:00:00Z", strategy: .iso8601)
        func make(_ symbol: String, _ day: String, _ time: String, _ zone: String) -> EarningsEvent {
            EarningsEvent(symbol: symbol, day: day, callOnly: true, callTime: EarningsMoment(day: day, time: time, zone: zone), updatedAt: now)
        }
        let standalone = make("AAA", "2026-10-24", "07:15", "Asia/Singapore")
        var stale = make("AAA", "2026-10-23", "19:30", "America/New_York")
        stale.callOnly = false
        stale.dateStatus = .stale
        var sample = make("AAA", "2026-10-23", "23:01", "UTC")
        sample.source = .sample
        let other = make("AAA:TSX", "2026-10-23", "23:02", "UTC")
        let context = CompanyContext(events: [sample, stale, standalone, other])
        #expect(context.nextCall("AAA", after: now) == standalone)
        #expect(context.nextCall("AAA", after: now + 900) == stale)
        #expect(context.nextCall("AAA", after: now + 1800) == nil)
        #expect(context.nextReport("AAA", today: "2026-10-23") == nil)
    }

    @Test func latestFourReportsRetainOnlyTheirOwnRevisions() throws {
        let now = try Date("2026-10-23T23:00:00Z", strategy: .iso8601)
        var events = (1...6).map { index in
            EarningsEvent(symbol: "AAA", day: "2026-0\(index)-01", epsEstimate: 1, epsActual: 0,
                          revisions: [EarningsRevision(asOf: "2025-12-31", epsEstimate: Double(index))], updatedAt: now)
        }
        events[5].source = .sample
        events.append(EarningsEvent(symbol: "AAA", day: "2026-12-01", epsActual: 2, updatedAt: now))
        let data = CompanySnapshot(symbol: "AAA", positions: [], quotes: [:], context: CompanyContext(events: events), news: [], now: now)
        #expect(data.last == events[4])
        #expect(data.recent.compactMap { $0.estimateHistory().first?.epsEstimate } == [5, 4, 3, 2])
    }

    @MainActor @Test func earningsDrawerPreservesListingAndWeekDuringInspection() throws {
        let today = "2026-12-14"
        var event = EarningsEvent(symbol: "ABC:TSX", day: "2026-12-07", updatedAt: .now)
        for source in [EarningsSource.manual, .imported, .twelveData] {
            event.source = source
            #expect(event.companyTarget == "ABC:TSX")
        }
        event.callOnly = true
        #expect(event.companyTarget == "ABC:TSX")
        event.source = .sample
        #expect(event.companyTarget == nil)
        event.source = .manual
        event.symbol = "abc:tsx "
        #expect(event.companyTarget == nil)
        var week = EarningsWeek()
        week.move(-1, today: today, earliest: "2026-12-01")
        week.select(event.day, today: today)
        let start = ContinuousClock.now
        let activity = EarningsWeekActivity(now: start)
        let drawer = UUID()
        activity.hold(drawer, active: true, at: start)
        #expect(!activity.shouldReturn(week, at: start + .seconds(600)))
        activity.hold(drawer, active: false, at: start + .seconds(600))
        #expect(week.selection == event.day && week.page == -1)
        #expect(!activity.shouldReturn(week, at: start + .seconds(780)))
        #expect(activity.shouldReturn(week, at: start + .seconds(781)))
    }

    @MainActor @Test func drawerIdentityFollowsExactListingAndCurrentWatchState() throws {
        let now = try Date("2026-10-23T21:00:00Z", strategy: .iso8601)
        let list = Watchlist(file: nil, key: { nil })
        let positions = [Position(symbol: "ABC", shares: -1), Position(symbol: "ABC:TSX", shares: 0)]
        try list.replace(positions, nameEdit: ("ABC", "US listing"))
        var verdict = try #require(ResearchSample.verdicts(today: "2026-10-23").first)
        verdict.sample = false
        verdict.archived = false
        verdict.stale = false
        verdict.symbol = "ABC:TSX"
        verdict.company = "Canadian issuer"
        let context = CompanyContext(verdicts: [verdict], today: "2026-10-23")
        let history = QuoteHistory(symbol: "ABC:TSX", currency: "CAD", timezone: "America/Toronto",
                                   bars: [DailyPrice(day: "2026-10-22", close: 11)], fetchedAt: now - 86400)
        let data = CompanySnapshot(symbol: "ABC:TSX", positions: positions, quotes: [history.symbol: history], context: context, news: [], now: now)
        #expect(data.displayName(in: list) == "Canadian issuer")
        #expect(data.prices.status(true) == "仅关注" && data.prices.dailyIssue != nil)
        try list.replace(positions, nameEdit: ("ABC:TSX", "Toronto"))
        #expect(data.displayName(in: list) == "Toronto")
        try list.replace([positions[0]])
        #expect(data.displayName(in: list) == "Canadian issuer")
        let outside = CompanyPrices(symbol: "ABC:TSX", positions: list.positions, quotes: [:], ticks: [:], now: now)
        #expect(outside.status(false) == "Outside watchlist" && outside.dailyIssue == nil)
        let short = CompanyPrices(symbol: "ABC", positions: list.positions, quotes: [:], ticks: [:], now: now)
        #expect(short.status(true) == "空头")
    }

    @Test func companyDailyLabelFollowsCloseEvidenceIndependentlyOfPreviousBar() throws {
        let close = try Date("2026-10-23T20:00:00Z", strategy: .iso8601)
        func view(_ fetch: Double, _ elapsed: Double, previous: Bool = true) -> CompanyPrices {
            let prior = previous ? [DailyPrice(day: "2026-10-22", close: 90)] : []
            let q = QuoteHistory(symbol: "ABC", currency: "USD", timezone: "America/New_York",
                                 bars: prior + [DailyPrice(day: "2026-10-23", close: 100)], fetchedAt: close + fetch)
            return CompanyPrices(symbol: "ABC", positions: [], quotes: ["ABC": q], ticks: [:], now: close + elapsed)
        }
        #expect(view(-60, -1).dailyLabel(true) == "缓存日线 · 交易日尚未收盘")
        #expect(view(-60, 300).dailyIssue == .unsettled)
        #expect(view(59, 300).dailyLabel(true) == "缓存日线")
        #expect(view(59, 300).regularMove == nil)
        #expect(view(60, 60).dailyLabel(false) == "Cached daily bar · Fetched after close")
        #expect(view(60, 60).regularMove?.live == false)
        let single = view(60, 300, previous: false)
        #expect(single.dailyLabel(true) == "缓存日线 · 收盘后获取" && single.regularMove == nil)
        #expect(view(301, 300).dailyIssue == .future)
        #expect(view(301, 300).dailyLabel(true) == "缓存日线")
    }

    @Test func companyWeightDisclosesUnassignedAndKnownCurrencyGaps() throws {
        let now = try Date("2026-10-23T19:55:00Z", strategy: .iso8601)
        let rows = ["ABC", "USDGAP", "EURGAP", "MISSING", "WRONG", "WATCH"].map {
            Position(symbol: $0, shares: $0 == "WATCH" ? 0 : -1)
        }
        func quote(_ symbol: String, _ currency: String, priced: Bool = false) -> QuoteHistory {
            QuoteHistory(symbol: symbol, currency: currency, timezone: "America/New_York",
                         bars: priced ? [DailyPrice(day: "2026-10-23", close: 100)] : [], fetchedAt: now)
        }
        var quotes = ["ABC": quote("ABC", "USD", priced: true), "USDGAP": quote("USDGAP", "USD"),
                      "EURGAP": quote("EURGAP", "EUR"), "WRONG": quote("ABC", "USD", priced: true)]
        func view() -> CompanyPrices { CompanyPrices(symbol: "ABC", positions: rows, quotes: quotes, ticks: [:], now: now) }
        let initial = view()
        #expect(initial.weight == 100 && initial.excludedInCurrency == 1)
        #expect(initial.excludedSymbols == ["EURGAP", "MISSING", "USDGAP", "WRONG"])
        quotes["USDGAP"] = quote("USDGAP", "USD", priced: true)
        let updated = view()
        #expect(updated.weight == 50 && updated.excludedInCurrency == 0)
        #expect(updated.excludedSymbols == ["EURGAP", "MISSING", "WRONG"])
    }

    @Test func intradayValuationRechecksSessionAgeAndEveryWeight() throws {
        let now = try Date("2026-10-23T19:55:00Z", strategy: .iso8601)
        let positions = [Position(symbol: "AAA", shares: 2, cost: 80), Position(symbol: "BBB", shares: 1)]
        let bars = [DailyPrice(day: "2026-10-22", close: 90), DailyPrice(day: "2026-10-23", close: 100)]
        let quotes = Dictionary(uniqueKeysWithValues: positions.map { p in
            (p.symbol, QuoteHistory(symbol: p.symbol, currency: "USD", timezone: "America/New_York", bars: bars, fetchedAt: now - 60))
        })
        func mark(_ ticker: String, _ price: Double, _ age: Double) -> IntradayQuote {
            IntradayQuote(symbol: ticker, currency: "USD", price: price, timestamp: now - age, phase: .regular, base: 90)
        }
        let ticks = ["AAA": mark("AAA", 110, 1200), "BBB": mark("BBB", 180, 0)]
        func view(_ elapsed: TimeInterval) -> CompanyPrices {
            CompanyPrices(symbol: "AAA", positions: positions, quotes: quotes, ticks: ticks, now: now + elapsed)
        }
        let current = view(0)
        #expect(current.tick?.price == 110 && current.position?.marketValue == 220 && current.position?.gain == 60)
        #expect(current.regularMove?.live == true && current.regularMove?.contribution == 40)
        #expect(view(1).regularMove == nil)
        #expect(abs((current.weight ?? 0) - 55) < 0.0001)
        let expired = view(1)
        #expect(expired.hadTick && expired.tick == nil && expired.position?.marketValue == 200)
        #expect(abs((expired.weight ?? 0) - 20000.0 / 380.0) < 0.0001)
        #expect(abs((view(301).weight ?? 0) - 200.0 / 3.0) < 0.0001)
    }

    @Test func regularContributionExcludesExtendedTicksAndUnconfirmedCloses() throws {
        let now = try Date("2026-10-23T23:00:00Z", strategy: .iso8601)
        let extended = IntradayQuote(symbol: "AAA", currency: "USD", price: 85, timestamp: now, phase: .afterHours, base: 110)
        func view(_ shares: Double, previous: String = "2026-10-22", age: Double = 600) -> CompanyPrices {
            let history = QuoteHistory(symbol: "AAA", currency: "USD", timezone: "America/New_York",
                                       bars: [DailyPrice(day: previous, close: 100), DailyPrice(day: "2026-10-23", close: 110)], fetchedAt: now - age)
            return CompanyPrices(symbol: "AAA", positions: [Position(symbol: "AAA", shares: shares, cost: 90)],
                                 quotes: ["AAA": history], ticks: ["AAA": extended], now: now)
        }
        let short = view(-2)
        #expect(short.position?.gain == 10 && short.position?.marketValue == -170)
        #expect(short.extendedContribution == 50 && view(2).extendedContribution == -50)
        #expect(view(0).extendedContribution == nil)
        let move = try #require(short.regularMove)
        #expect(!move.live && abs(move.percent - 10) < 0.0001 && move.contribution == -20)
        #expect(view(2).regularMove?.contribution == 20)
        #expect(view(0).regularMove?.contribution == nil)
        #expect(view(2, previous: "2026-10-21").regularMove == nil)
        #expect(view(2, age: 12000).regularMove == nil)
    }

    @Test func afterHoursRequiresVerifiedCloseAndExactIdentity() throws {
        let now = try Date("2026-10-23T23:00:00Z", strategy: .iso8601)
        let history = QuoteHistory(symbol: "AAA", currency: "USD", timezone: "America/New_York",
                                   bars: [DailyPrice(day: "2026-10-23", close: 100)], fetchedAt: now - 600)
        func panel(_ tick: IntradayQuote) -> CompanyPrices {
            CompanyPrices(symbol: "AAA", positions: [Position(symbol: "AAA", shares: -1, cost: 110)], quotes: ["AAA": history], ticks: ["AAA": tick], now: now)
        }
        func tick(_ name: String, _ base: Double, _ date: Date) -> IntradayQuote {
            IntradayQuote(symbol: name, currency: "USD", price: 105, timestamp: date, phase: .afterHours, base: base)
        }
        let current = panel(tick("AAA", 100, now))
        #expect(current.tick?.phase == .afterHours && current.position?.gain == 5)
        #expect(panel(tick("AAA", 90, now)).tick == nil)
        #expect(panel(tick("AAA:TSX", 100, now)).tick == nil)
        #expect(panel(tick("AAA", 100, now + 1)).tick == nil)
    }

    @Test func upcomingMonitoringNeverInheritsReportedCoverageOrReplacesBrokenLinks() throws {
        let now = try Date("2026-10-23T12:00:00Z", strategy: .iso8601)
        var base = try #require(ResearchSample.verdicts(today: "2026-10-23").first { !$0.monitoring.isEmpty })
        base.sample = false
        base.archived = false
        base.stale = false
        base.stanceDay = "2026-09-01"
        var item = base.monitoring[0]
        item.latest = "Q3 FY2026 · +8%"
        item.readingAsOf = "2026-10-05"
        item.sourceReading = ResearchSourceReading(latest: item.latest, reading: .within, day: "2026-10-06")
        base.monitoring = [item]
        var chosen = base
        chosen.id = "chosen"
        chosen.stanceDay = "2026-08-01"
        var last = EarningsEvent(symbol: base.symbol, day: "2026-10-02", fiscalPeriod: "Q3 FY2026", updatedAt: now)
        last.epsActual = 0
        let next = EarningsEvent(symbol: base.symbol, day: "2026-10-26", fiscalPeriod: "Q4 FY2026", researchID: chosen.id, updatedAt: now)
        func view(_ linked: ResearchVerdict) -> CompanySnapshot {
            let context = CompanyContext(verdicts: [base, linked], events: [last, next], today: "2026-10-23")
            return CompanySnapshot(symbol: base.symbol, positions: [], quotes: [:], context: context, news: [], now: now)
        }
        let data = view(chosen)
        let pending = try #require(data.nextMonitoring?.rows.first)
        #expect(data.nextMonitoring?.stanceDay == chosen.stanceDay && !data.nextLinkUnavailable)
        #expect(pending.coverage == nil && pending.sourceCoverage == nil)
        let released = try #require(data.monitoring?.rows.first)
        #expect(released.coverage == .matched && released.sourceCoverage == .matched)
        chosen.monitoring = []
        let empty = view(chosen)
        #expect(empty.nextMonitoring == nil && !empty.nextLinkUnavailable)
        chosen.stale = true
        let broken = view(chosen)
        #expect(broken.nextLinkUnavailable && broken.nextMonitoring == nil && broken.monitoring != nil)
    }

    @Test func staleDrawerHistoryNeverBecomesAnActiveTarget() throws {
        let now = try Date("2026-10-23T12:00:00Z", strategy: .iso8601)
        let today = "2026-10-23"
        var active = try #require(ResearchSample.verdicts(today: today).first { !$0.monitoring.isEmpty })
        active.symbol = "ABC:TSX"
        active.sample = false
        active.archived = false
        active.stale = false
        active.stanceDay = "2026-10-01"
        var stale = active
        stale.id = "stale"
        stale.stanceDay = "2026-10-15"
        stale.stale = true
        var older = stale; older.id = "older"; older.stanceDay = "2026-10-10"
        var hidden = stale; hidden.id = "hidden"; hidden.archived = true
        var sample = stale; sample.id = "sample"; sample.sample = true
        var future = stale; future.id = "future"; future.stanceDay = "2026-10-30"
        var other = stale; other.id = "other"; other.symbol = "ABC"
        let rows = [older, future, stale, hidden, sample, other]
        let context = CompanyContext(verdicts: rows, today: today)
        let snapshot = CompanySnapshot(symbol: active.symbol, positions: [], quotes: [:], context: context, news: [], now: now)
        #expect(snapshot.staleVerdict == stale && snapshot.verdict == nil && snapshot.researchSummary == nil)
        #expect(context.badges.isEmpty && context.marketVerdicts.isEmpty)
        let mixed = CompanyContext(verdicts: rows + [active], today: today)
        #expect(mixed.staleVerdict(active.symbol) == stale && mixed.latestVerdict(active.symbol) == active)
        #expect(mixed.marketVerdicts == [active])
        let event = EarningsEvent(symbol: active.symbol, day: today, researchID: stale.id, updatedAt: now)
        #expect(mixed.verdict(for: event) == nil && mixed.monitoring(for: event, today: today) == nil)
        #expect(mixed.candidates(for: event) == [active])
    }

    @Test func companyResearchSeparatesOverdueTriggersAndComparableReturns() throws {
        let calendar = Calendar(identifier: .gregorian)
        let midnight = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 24)))
        let now = midnight - 1
        var v = try #require(ResearchSample.verdicts(today: "2026-10-23").first { !$0.monitoring.isEmpty })
        v.symbol = "ABC:TSX"
        v.sample = false
        v.archived = false
        v.stale = false
        v.stanceDay = "2026-10-01"
        v.priceAtStance = 100
        v.lastPrice = 110
        var item = v.monitoring[0]
        item.nextCheck = "2026-10-10"
        item.reading = nil
        item.readingAsOf = nil
        var trigger = item
        trigger.id = "breach"
        trigger.reading = .breached
        v.monitoring = [item, trigger]
        func quote(_ symbol: String, _ price: Double, _ day: String = "2026-10-22") -> QuoteHistory {
            QuoteHistory(symbol: symbol, currency: v.currency, timezone: "America/Toronto",
                         bars: [DailyPrice(day: v.stanceDay, close: 100), DailyPrice(day: day, close: price)], fetchedAt: now)
        }
        func summary(_ own: QuoteHistory, _ day: String = "2026-10-22") -> CompanyResearch? {
            CompanyResearch(v, benchmark: "^INDEX", quotes: [v.symbol: own, "^INDEX": quote("^INDEX", 105, day)], now: now)
        }
        let own = quote(v.symbol, 102)
        let result = try #require(summary(own))
        #expect(result.overdue == 1)
        #expect(result.breached == 1)
        #expect(result.performance.daysHeld == 22)
        let next = CompanyResearch(v, benchmark: "", quotes: [:], now: midnight)
        #expect(next?.performance.daysHeld == 23)
        #expect(abs((result.performance.relativePct ?? 0) + 3) < 0.0001)
        #expect(summary(own, "2026-10-23")?.performance.relativePct == nil)
        let manual = try #require(summary(quote("ABC", 120)))
        #expect(manual.performance.source == .manual && manual.performance.relativePct == nil)
        v.stale = true
        #expect(summary(own) == nil)
    }

    @Test func companyRetainsRankedLinksWithoutBorrowingRevisedExcerpts() throws {
        let now = Date(timeIntervalSince1970: 1_792_796_400)
        func item(_ title: String, _ age: Double) -> NewsItem {
            NewsItem(id: "shared", sourceID: "feed", sourceTitle: "Wire", title: title,
                     link: "https://example.invalid/" + String(Int(age)), published: now - age, snippet: title)
        }
        let old = item("[ABC] First", 604799), replacement = item("[ABC] New", 20)
        let rows = [old, item("[ABC] Expired", 604800), item("[ABC:TSX] Other", 10), item("[ABC] Future", -1)]
        func snapshot(_ news: [NewsItem]?, age: Double = 120) -> CompanySnapshot {
            let event = NewsRankedEvent(id: "e", batchID: "b", title: "Report", importance: .high,
                                        members: rows.map(NewsRankedMember.init(item:)), rankedAt: now - age, model: "demo")
            let brief = NewsOverviewArchive.Entry(id: UUID(), savedAt: now - 1, text: "Saved", eventID: "e")
            return CompanySnapshot(symbol: "ABC", positions: [], quotes: [:], context: CompanyContext(), news: news,
                                   now: now, events: [event], briefs: [brief])
        }
        let panel = snapshot([replacement])
        #expect(panel.headlines.count == 2 && panel.headlines.first?.brief == nil)
        let restored = try #require(panel.headlines.last?.items.first)
        #expect(restored.openableURL == old.openableURL && restored.snippet.isEmpty)
        #expect(panel.archivedMembers == [NewsRankedMember(item: old)])
        #expect(snapshot([]).headlines.first?.brief?.text == "Saved")
        #expect(snapshot([old]).archivedMembers.isEmpty && snapshot([old]).stories == [old])
        #expect(snapshot([], age: 604800).stories.isEmpty && snapshot(nil).stories.isEmpty)
    }

    @Test func companyGroupsExactCoverageOnceByLatestRankAndMatchingPublication() throws {
        let now = Date(timeIntervalSince1970: 1_792_796_400)
        func item(_ title: String, _ age: Double) -> NewsItem {
            NewsItem(id: title, sourceID: "feed", sourceTitle: "Test", title: title, link: nil, published: now - age, snippet: "")
        }
        let a = item("[ABC:TSX] Revenue", 60), b = item("[ABC:TSX] Outlook", 90)
        let other = item("[ABC] Revenue", 1), old = item("[ABC:TSX] Old", 604800)
        let standalone = item("[ABC:TSX] Update", 30)
        func ranked(_ id: String, _ age: Double) -> NewsRankedEvent {
            NewsRankedEvent(id: id, batchID: id, title: "Report", importance: .high,
                            members: [other, b, a, old].map(NewsRankedMember.init(item:)), rankedAt: now - age, model: "demo")
        }
        let previous = NewsOverviewArchive.Entry(id: UUID(), savedAt: now - 2, text: "Old brief", eventID: "previous")
        let snapshot = CompanySnapshot(symbol: "ABC:TSX", positions: [], quotes: [:], context: CompanyContext(),
            news: [a, old, other, b, a, standalone], now: now,
            events: [ranked("future", -1), ranked("new", 5), ranked("previous", 10)], briefs: [previous])
        #expect(snapshot.headlines.map(\.items) == [[standalone], [a, b]])
        let merged = try #require(snapshot.headlines.last)
        #expect(merged.event?.id == "new" && merged.brief == nil)
    }

    @Test func savedBriefRequiresMatchingStoryAndValidSaveTime() throws {
        let now = Date(timeIntervalSince1970: 1_792_796_400)
        func item(_ title: String) -> NewsItem {
            NewsItem(id: "same", sourceID: "feed", sourceTitle: "News", title: title, link: nil, published: now - 600, snippet: "local")
        }
        let first = item("[ABC] Results"), revision = item("[ABC] Revised results")
        let event = NewsRankedEvent(id: "e", batchID: "b", title: "Results", importance: .high,
                                    members: [NewsRankedMember(item: first)], rankedAt: now - 300, model: "fixture")
        func entry(_ offset: Double) -> NewsOverviewArchive.Entry {
            .init(id: UUID(), savedAt: now + offset, text: "Saved", eventID: "e")
        }
        let latest = entry(-10)
        let data = CompanySnapshot(symbol: "ABC", positions: [], quotes: [:], context: CompanyContext(), news: [first, revision], now: now,
                                   events: [event], briefs: [entry(1), entry(-301), entry(-120), latest])
        #expect(data.headlines.first(where: { $0.items == [first] })?.brief == latest)
        #expect(data.headlines.count == 2 && data.headlines.last?.event == nil)
        let missing = CompanySnapshot(symbol: "ABC", positions: [], quotes: [:], context: CompanyContext(), news: [first], now: now,
                                      events: [event], briefs: nil)
        #expect(missing.briefsUnavailable && missing.headlines.first?.brief == nil && missing.stories == [first])
    }

    @MainActor @Test func drawerNeverStartsNewsRecoveryOrRepairsBrokenStorage() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let store = NewsStore(persistence: NewsPersistence(fileURL: file), client: .live)
        #expect(store.companyStories()?.isEmpty == true)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let broken = Data("invalid".utf8)
        try broken.write(to: file)
        #expect(store.companyStories() == nil)
        #expect(!store.loaded)
        let after = try Data(contentsOf: file)
        #expect(after == broken)
    }

    @Test func exactSymbolsDatedNewsAndCurrencyExposure() throws {
        let now = Date(timeIntervalSince1970: 1_792_800_000)
        let symbol = "ABC:TSX"
        let day = ResearchDay.string(now)
        func news(_ title: String, _ age: Double?) -> NewsItem {
            NewsItem(id: title, sourceID: "test", sourceTitle: "Fixture", title: title, link: nil,
                     published: age.map { now - $0 }, snippet: "[ABC:TSX]")
        }
        let stories = [news("(TSX: ABC) older", 604799), news("[ABC:TSX] now", 0), news("$ABC", 1),
                       news("[ABC:TSX] missing", nil), news("[ABC:TSX] future", -1), news("[ABC:TSX] old", 604800)]
        func quote(_ code: String, _ currency: String) -> QuoteHistory {
            QuoteHistory(symbol: code, currency: currency, timezone: "America/Toronto", bars: [DailyPrice(day: day, close: 10)], fetchedAt: now)
        }
        let positions = [Position(symbol: symbol, shares: 1, cost: 8), Position(symbol: "XYZ", shares: 3), Position(symbol: "ABC", shares: 10)]
        var verdict = try #require(ResearchSample.verdicts(today: day).first { !$0.monitoring.isEmpty })
        verdict.sample = false
        verdict.archived = false
        verdict.symbol = symbol
        var last = EarningsEvent(symbol: symbol, day: day, researchID: "missing", updatedAt: now)
        last.epsActual = 0
        let next = EarningsEvent(symbol: symbol, day: "2026-12-10", updatedAt: now)
        let context = CompanyContext(verdicts: [verdict], events: [last, next], today: day)
        let data = CompanySnapshot(symbol: symbol, positions: positions, quotes: [symbol: quote(symbol, "CAD"), "XYZ": quote("XYZ", "CAD"), "ABC": quote("ABC", "USD")], context: context, news: stories, now: now)
        #expect(data.weight == 25 && data.position?.gain == 2)
        #expect(data.stories.map(\.title) == ["[ABC:TSX] now", "(TSX: ABC) older"])
        #expect(data.verdict?.id == verdict.id && data.monitoring == nil)
        #expect(data.last?.id == last.id && data.next?.id == next.id)
        let missing = CompanySnapshot(symbol: symbol, positions: positions, quotes: [symbol: quote("ABC", "USD")], context: context, news: [], now: now)
        #expect(missing.history == nil && missing.position == nil && missing.last != nil)
    }
}
