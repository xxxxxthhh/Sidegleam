import Testing
import Foundation
@testable import Sidegleam

struct EarningsWeekTests {
    let today = "2026-12-30"
    func event(_ symbol: String, _ day: String, _ session: EarningsSession, reported: Bool = false) -> EarningsEvent {
        EarningsEvent(symbol: symbol, day: day, session: session, epsActual: reported ? 0 : nil, updatedAt: .now)
    }

    @Test func localNamesStayWithWatchedListingsAndOutsideCalendarExports() throws {
        let labels = ["ABC": "US name", "ABC:TSX": "  Toronto label  ", "BAD": "two\nlines", "DUP": "DUP"]
        let names = EarningsNames(symbols: ["ABC:TSX", "BAD", "DUP"], lookup: { labels[$0] })
        let toronto = event("ABC:TSX", today, .unknown)
        #expect(names[toronto] == "Toronto label")
        #expect(names[event("ABC", today, .unknown)] == nil)
        #expect(names[event("BAD", today, .unknown)] == nil)
        #expect(names[event("DUP", today, .unknown)] == nil)
        var sample = toronto
        sample.source = .sample
        #expect(names[sample] == nil)
        let afterRemoval = EarningsNames(symbols: [], lookup: { labels[$0] })
        #expect(afterRemoval[toronto] == nil)
        let bytes = try EarningsCodec.encode([toronto], now: .now)
        #expect(!String(decoding: bytes, as: UTF8.self).contains("Toronto label"))
        let restored = try EarningsCodec.decode(bytes)
        #expect(restored.events.first?.symbol == "ABC:TSX")
    }

    @Test func cardStatusDistinguishesCallAndReleaseCertaintyAndMissingResults() throws {
        let now = try Date("2026-12-30T12:00:00Z", strategy: .iso8601)
        var entry = event("ABC", today, .unknown)
        func status() -> EarningsWeek.CardStatus { .init(entry, today: today, now: now) }
        entry.callTime = EarningsMoment(day: today, time: "15:00", zone: "UTC")
        entry.callStatus = .confirmed
        entry.dateStatus = .estimated
        #expect(status() == .unconfirmed)
        entry.dateStatus = .confirmed
        #expect(status() == .confirmed)
        entry.releaseTime = EarningsMoment(day: today, time: "12:00", zone: "UTC")
        #expect(status() == .missing)
        entry.revenueActual = 0
        #expect(status() == .reported)
        entry.revenueActual = nil
        entry.releaseTime = nil
        entry.dateStatus = .stale
        #expect(status() == .stale)
        entry.dateStatus = nil
        entry.callOnly = true
        #expect(status() == .call)
    }

    @Test @MainActor func savedBellwethersRespectAccessReopenAndChangedPreferences() throws {
        let suite = "SidegleamTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var first = EarningsBellwethers()
        first.load(defaults, enabled: true)
        let saved = first.set("ABC:TSX", saved: true, in: defaults, enabled: true)
        #expect(saved)
        var reopened = EarningsBellwethers()
        reopened.load(UserDefaults(suiteName: suite), enabled: true)
        #expect(reopened.saved == ["ABC:TSX"])
        let denied = reopened.set("ABC", saved: true, in: defaults, enabled: false)
        #expect(!denied)
        reopened.load(defaults, enabled: false)
        #expect(reopened.saved.isEmpty)
        reopened.load(nil, enabled: true)
        #expect(reopened.saved.isEmpty)
        reopened.load(defaults, enabled: true)
        let removed = reopened.set("ABC:TSX", saved: false, in: defaults, enabled: true)
        #expect(removed && defaults.object(forKey: EarningsBellwethers.key) == nil)
        let stale = first.set("OTHER", saved: true, in: defaults, enabled: true)
        #expect(!stale && first.blocked)
        defaults.set(["bad symbol"], forKey: EarningsBellwethers.key)
        reopened.load(defaults, enabled: true)
        let overwritten = reopened.set("ABC", saved: true, in: defaults, enabled: true)
        #expect(reopened.blocked && !overwritten)
        #expect(defaults.stringArray(forKey: EarningsBellwethers.key) == ["bad symbol"])
    }

    @Test func cardPriorityKeepsPendingCallsAndExactWatchlistWithinEachSlot() throws {
        let now = try Date("2026-12-30T08:00:00Z", strategy: .iso8601)
        let zone = try #require(TimeZone(identifier: "UTC"))
        let symbols = ["PAST", "CALL", "ABC", "OTHER", "ABC:TSX", "STAR", "NOON"]
        var pool = symbols.enumerated().map { index, symbol in
            var row = event(symbol, today, .unknown)
            row.releaseTime = EarningsMoment(day: today, time: String(format: "%02d:00", 6 + index), zone: "UTC")
            return row
        }
        pool[1].callTime = EarningsMoment(day: today, time: "09:00", zone: "UTC")
        let agenda = EarningsWeek().agenda(pool, today: today, now: now, local: zone)
        let card = EarningsWeek.Card(agenda.rows, placements: agenda.placements, now: now,
                                     watched: ["ABC:TSX"], bellwethers: ["PAST", "STAR", "NOON"])
        #expect(card.shown.map(\.symbol) == ["STAR", "ABC:TSX", "CALL", "ABC", "NOON"])
        #expect(card.hidden == 2)
        #expect(agenda.rows.map(\.symbol) == symbols)
        let later = EarningsWeek.Card(agenda.rows, placements: agenda.placements, now: now + 3601,
                                      watched: ["ABC:TSX"], bellwethers: ["PAST", "STAR"])
        #expect(later.shown.map(\.symbol) == ["STAR", "ABC:TSX", "PAST", "CALL", "NOON"])
    }

    @Test func denseWeekCardPreservesEverySlotAndFullDay() throws {
        let zone = try #require(TimeZone(identifier: "UTC"))
        let pool = ["06:00", "07:00", "08:00", "09:00", "10:00", "12:00", "22:00", ""].enumerated().map { index, clock in
            var row = event("D.\(index)", today, .unknown)
            if !clock.isEmpty { row.releaseTime = EarningsMoment(day: today, time: clock, zone: "UTC") }
            return row
        }
        var week = EarningsWeek()
        let agenda = week.agenda(pool.reversed(), today: today, local: zone)
        let card = EarningsWeek.Card(agenda.days[0].events, placements: agenda.placements)
        #expect(card.shown.map(\.symbol) == ["D.0", "D.1", "D.5", "D.6", "D.7"])
        #expect(card.hidden == 3)
        week.select(today, today: today)
        #expect(week.agenda(pool, today: today, local: zone).rows == pool)
        let filtered = week.agenda(Array(pool.suffix(5)), today: today, local: zone)
        let small = EarningsWeek.Card(filtered.rows, placements: filtered.placements)
        #expect(small.hidden == 0 && small.shown == filtered.rows)
    }

    @Test func daypartHeadersCountOnlyVisibleRowsInLocalOrder() throws {
        let local = try #require(TimeZone(identifier: "Asia/Singapore"))
        func timed(_ symbol: String, _ day: String, _ time: String) -> EarningsEvent {
            var row = event(symbol, day, .unknown)
            row.releaseTime = EarningsMoment(day: day, time: time, zone: "UTC")
            return row
        }
        let first = timed("A", "2026-12-29", "21:30")
        let morning = timed("B", today, "01:00")
        let noon = timed("C", today, "04:00")
        let evening = timed("D", today, "10:00")
        let unknown = event("E", today, .unknown)
        let next = timed("F", today, "22:00")
        let pool = [next, evening, unknown, morning, noon, first]
        var week = EarningsWeek()
        let all = week.agenda(pool, today: today, local: local)
        #expect(all.rows == [first, morning, noon, evening, unknown, next])
        let headers = all.slotHeaders
        #expect(headers.count == 5 && headers[first.id]?.count == 2 && headers[morning.id] == nil)
        #expect(headers[noon.id]?.slot == .afternoon && headers[evening.id]?.slot == .evening)
        #expect(headers[unknown.id] != nil && headers[unknown.id]?.slot == nil)
        #expect(headers[next.id]?.day == "2026-12-31" && headers[next.id]?.slot == .morning)
        week.select(today, today: today)
        let filtered = week.agenda(pool.filter { $0.id != first.id }, today: today, local: local)
        #expect(filtered.slotHeaders[morning.id]?.count == 1 && filtered.slotHeaders[next.id] == nil)
        #expect(filtered.slotHeaders.values.reduce(0) { $0 + $1.count } == filtered.rows.count)
    }

    @Test func emptyWeekShowsFilteredNeighborsAndRespectsSessionOrder() {
        let next = event("Z", "2027-01-06", .beforeOpen)
        let recent = event("LAST", "2026-12-28", .afterClose, reported: true)
        let other = event("A", next.day, .afterClose)
        let pool = [event("OLD", "2026-10-01", .unknown, reported: true), other,
                    event("MISSING", "2026-12-29", .unknown), recent, next]
        let agenda = EarningsWeek().agenda(pool, today: today)
        #expect(agenda.rows.isEmpty)
        #expect(agenda.next?.event == next)
        #expect(agenda.recent?.event == recent)
        #expect(EarningsMath.stats(pool, today: today).next == next)
        let filtered = EarningsWeek().agenda([other], today: today)
        #expect(filtered.next?.event == other)
        #expect(filtered.recent == nil)
    }

    @Test func daySelectionAndNoncurrentPagesSuppressNearbyHints() {
        var week = EarningsWeek()
        let pool = [event("NOW", today, .afterClose), event("LATER", "2027-05-12", .unknown)]
        #expect(week.agenda(pool, today: today).next == nil)
        week.select("2027-01-01", today: today)
        #expect(week.agenda(pool, today: today).next == nil)
        week.move(1, today: today, earliest: nil)
        #expect(week.agenda(pool, today: today).next == nil)
        #expect(EarningsWeek().agenda([pool[1]], today: today).next?.event == pool[1])
    }

    @Test func nextCallAcrossReportsAndStandaloneNeverMovesTheReleaseCount() throws {
        let now = try Date("2026-12-30T23:30:00Z", strategy: .iso8601)
        let call = EarningsMoment(day: "2026-12-31", time: "08:15", zone: "Asia/Singapore")
        let start = try #require(call.instant)
        var result = event("AAA", today, .unknown, reported: true)
        result.callTime = call
        var separate = event("BBB", call.day, .unknown)
        separate.callOnly = true
        separate.callTime = call
        var release = event("CCC", "2027-01-12", .unknown)
        release.callTime = EarningsMoment(day: "2027-01-18", time: "10:00", zone: "UTC")
        let rows = [separate, result, release]
        let stats = EarningsMath.stats(rows, today: today, now: now, local: .gmt)
        #expect(stats.next == release && stats.upcomingSoon == 1 && stats.upcoming == 1)
        let first = try #require(stats.nextCall)
        #expect(first.event == result)
        #expect(first.caption(now: now, chinese: true, zone: .gmt) == "本地 2026-12-31 00:15 · 还剩45分")
        #expect(first.caption(now: start - 1, chinese: false, zone: .gmt).hasSuffix("in 1m"))
        #expect(EarningsMath.stats(rows, today: today, now: start).nextCall?.event == release)
        // Same symbol, next quarter: each summary card targets its own entry id.
        let nextQuarter = event("AAA", "2027-01-05", .unknown)
        let sameSymbol = EarningsMath.stats([result, nextQuarter], today: today, now: now, local: .gmt)
        #expect(nextQuarter.id != result.id && sameSymbol.next?.id == nextQuarter.id && sameSymbol.nextCall?.event.id == result.id)
        result.callStatus = .stale
        let filtered = EarningsMath.stats([result, separate], today: today, now: now)
        #expect(filtered.nextCall?.event == separate && filtered.next == nil)
        #expect(EarningsMath.stats([result], today: today, now: now).nextCall == nil)
    }

    @Test func peerNamesRequireExactWatchedListingAndNonSampleReport() {
        var report = event("ABC", today, .afterClose, reported: true)
        report.source = .manual
        let names = EarningsNames(symbols: ["DALE:NASDAQ"]) { _ in "  Valley  " }
        #expect(names.peerName("DALE:NASDAQ", for: report) == "Valley")
        #expect(names.peerName("DALE", for: report) == nil)
        #expect(names.peerName("DALE:TSX", for: report) == nil)
        report.source = .sample
        #expect(names.peerName("DALE:NASDAQ", for: report) == nil)
    }

    @Test func historicalPeersFollowVisibleReportsAndCurrentGroupMembership() {
        let rows = [event("ABC", today, .afterClose, reported: true), event("XYZ", today, .afterClose, reported: true),
                    event("ABC:TSX", today, .afterClose, reported: true), event("NEXT", today, .afterClose)]
        let recap = EarningsWeek.Recap(rows, quotes: [:], now: .now)
        var book = EarningsImpactBook()
        #expect(recap.peerReports(in: book).isEmpty)
        book.addGroup(name: "Local", id: "one")
        book.add(symbol: "ABC", to: "one")
        book.add(symbol: "NEXT", to: "one")
        book.related["XYZ"] = ["one"]
        book.related["ABC:TSX"] = ["removed"]
        #expect(recap.peerReports(in: book).map(\.symbol) == ["ABC", "XYZ"])
        let filtered = EarningsWeek.Recap([rows[1]], quotes: [:], now: .now)
        #expect(filtered.peerReports(in: book) == [rows[1]])
        book.groups.removeAll()
        #expect(recap.peerReports(in: book).isEmpty)
    }

    @Test func historicalRecapSeparatesReportedEPSMovesAndMatchedPairs() throws {
        let now = try Date("2026-10-16T22:00:00Z", strategy: .iso8601)
        let day = "2026-10-13"
        var rows = [EarningsEvent]()
        var prices = [String: QuoteHistory]()
        for (index, symbol) in ["A", "B", "C", "D"].enumerated() {
            rows.append(EarningsEvent(symbol: symbol, day: day, session: .afterClose, epsEstimate: 1,
                                      epsActual: index == 2 ? nil : [1.2, 0.9, 0, 1][index], revenueActual: 0, updatedAt: now))
            prices[symbol] = QuoteHistory(symbol: index == 3 ? "D:TSX" : symbol, currency: "USD", timezone: "America/New_York",
                                          bars: [DailyPrice(day: day, close: 100), DailyPrice(day: "2026-10-14", close: [95, 103, 100, 109][index])], fetchedAt: now)
        }
        var sample = rows[0]
        sample.source = .sample
        let recap = EarningsWeek.Recap(rows + [sample, event("E", day, .unknown)], quotes: prices, now: now)
        #expect(recap.reported == 4 && recap.compared == 3)
        #expect(recap.beats == 1 && recap.inline == 1 && recap.misses == 1)
        #expect(recap.moves == 3 && recap.median == 0 && recap.up == 1)
        #expect(recap.paired == 2 && recap.beatAndFell == 1)
        let pair = EarningsWeek.Recap(Array(rows.prefix(2)), quotes: prices, now: now)
        let median = try #require(pair.median)
        #expect(abs(median + 0.01) < 0.00001)
        let missing = EarningsWeek.Recap([rows[2]], quotes: [:], now: now)
        #expect(missing.reported == 1 && missing.compared == 0 && missing.median == nil)
    }

    @Test func localWindowUsesProjectedDayAndInstantForNextReport() throws {
        let local = try #require(TimeZone(identifier: "Asia/Singapore"))
        var a = event("A", "2027-01-05", .afterClose)
        a.releaseTime = EarningsMoment(day: a.day, time: "18:00", zone: "America/New_York")
        var z = event("Z", "2027-01-06", .beforeOpen)
        z.releaseTime = EarningsMoment(day: z.day, time: "06:00", zone: local.identifier)
        let agenda = EarningsWeek().agenda([a,z], today: today, local: local)
        #expect(agenda.next?.event == z)
        #expect(EarningsMath.stats([a,z], today: today, local: local).next == z)
        #expect(EarningsWeek().agenda([a,z], today: today).rows == [a])
    }

    @Test @MainActor func onlyAwayPagesReturnAfterMoreThanThreeIdleMinutes() {
        let start = ContinuousClock.now
        let clock = EarningsWeekActivity(now: start)
        var week = EarningsWeek()
        week.select(today, today: today)
        #expect(!clock.shouldReturn(week, at: start + .seconds(500)))
        week.move(-1, today: today, earliest: "2026-12-01")
        #expect(!clock.shouldReturn(week, at: start + .seconds(180)))
        #expect(clock.shouldReturn(week, at: start + .seconds(181)))
        clock.touch(at: start + .seconds(182))
        #expect(!clock.shouldReturn(week, at: start + .seconds(360)))
        #expect(clock.shouldReturn(week, at: start + .seconds(363)))
    }

    @Test @MainActor func nestedHoldsAndRepeatedDismissalDoNotReturnEarly() {
        let start = ContinuousClock.now
        let clock = EarningsWeekActivity(now: start)
        var week = EarningsWeek()
        week.move(1, today: today, earliest: nil)
        let scroll = UUID(), sheet = UUID()
        clock.hold(scroll, active: true, at: start)
        clock.hold(sheet, active: true, at: start + .seconds(30))
        clock.hold(scroll, active: false, at: start + .seconds(60))
        #expect(!clock.shouldReturn(week, at: start + .seconds(500)))
        clock.hold(sheet, active: false, at: start + .seconds(501))
        clock.hold(sheet, active: false, at: start + .seconds(600))
        #expect(!clock.shouldReturn(week, at: start + .seconds(681)))
        #expect(clock.shouldReturn(week, at: start + .seconds(682)))
    }

    @Test @MainActor func pinOnlyAppliesToTheSelectedPage() {
        let start = ContinuousClock.now
        let clock = EarningsWeekActivity(now: start)
        var week = EarningsWeek()
        week.togglePin()
        #expect(!week.pinned)
        week.move(1, today: today, earliest: nil)
        week.togglePin()
        week.select("2027-01-07", today: today)
        #expect(week.pinned)
        #expect(!clock.shouldReturn(week, at: start + .seconds(600)))
        week.move(1, today: today, earliest: nil)
        #expect(!week.pinned)
        #expect(week.selection == nil)
    }

    @Test func weekIncludesWeekendsAndExcludesEighthDay() {
        var week = EarningsWeek()
        let events = [event("LATE", "2027-01-06", .beforeOpen), event("END", "2027-01-05", .afterClose),
                      event("ZERO", today, .unknown, reported: true), event("SAT", "2027-01-02", .beforeOpen)]
        let buckets = week.buckets(events, today: today)
        #expect(buckets.count == 7)
        #expect(buckets.first?.reported == 1)
        #expect(buckets.last?.upcoming == 1)
        #expect(week.rows(events, today: today).map(\.symbol) == ["ZERO", "SAT", "END"])
        week.select("2027-01-02", today: today)
        #expect(week.rows(events, today: today).map(\.symbol) == ["SAT"])
        week.select("2027-01-03", today: today)
        #expect(week.rows(events, today: today).isEmpty)
        week.select("2027-01-03", today: today)
        #expect(week.rows(events, today: today).count == 3)
    }

    @Test func historySeparatesMissingResultsAndOrdersSessions() {
        let day = "2026-12-29"
        var week = EarningsWeek()
        let events = [event("A", day, .unknown), event("C", day, .afterClose), event("D", day, .beforeOpen, reported: true), event("B", day, .duringMarket)]
        week.move(-1, today: today, earliest: day)
        let last = week.buckets(events, today: today).last
        #expect(last?.reported == 1)
        #expect(last?.awaiting == 3)
        #expect(last?.upcoming == 0)
        #expect(last?.events.map(\.symbol) == ["D", "B", "C", "A"])
        #expect(!week.canMove(-1, today: today, earliest: day))
        #expect(week.days(today: "2026-12-31").last == day)
        week.move(1, today: "2026-12-31", earliest: nil)
        #expect(week.days(today: "2026-12-31").first == "2026-12-31")
    }

    @Test func futureNavigationRemainsReversibleAcrossEmptyFilters() {
        var week = EarningsWeek()
        week.select(today, today: today)
        for _ in 0..<9 { week.move(1, today: today, earliest: nil) }
        #expect(week.page == 8)
        #expect(week.selection == nil)
        #expect(week.days(today: today).first == "2027-02-24")
        for _ in 0..<9 { week.move(-1, today: today, earliest: nil) }
        #expect(week.page == 0)
        #expect(week.anchor == nil)
        #expect(week.days(today: "2028-02-28")[1] == "2028-02-29")
    }

    @MainActor @Test func returnPointKeepsBrowsingAcrossPagesInOneSession() {
        // Synthetic only. Fixed page, pin, day and filters survive; the current page drops a day that rolled away.
        var fixed = EarningsWeek()
        fixed.move(-1, today: today, earliest: "2026-12-01")
        fixed.togglePin()
        fixed.select("2026-12-24", today: today)
        let point = EarningsReturnPoint(scope: .week, symbolFilter: "ABC", watchOnly: true, week: fixed,
                                        localDates: false, weekCards: true, selection: "ABC-2026-12-24")
        let later = point.reopened(today: "2027-01-02", watched: true)
        #expect(later == point)
        #expect(later.week.pinned && later.week.days(today: "2027-01-02").first == "2026-12-23")
        #expect(point.reopened(today: today, watched: false).watchOnly == false)
        var current = EarningsWeek()
        current.select(today, today: today)
        let rolled = EarningsReturnPoint(week: current).reopened(today: "2026-12-31", watched: false)
        #expect(rolled.week.selection == nil)
        #expect(EarningsReturnPoint(week: current).reopened(today: today, watched: false).week.selection == today)

        // A filter needs a calendar entry or watched listing; no watchlist cancels Watchlist only.
        #expect(point.loaded(calendar: ["ABC"], watched: []).symbolFilter == "ABC")
        #expect(point.loaded(calendar: [], watched: ["ABC"]).symbolFilter == "ABC")
        let stale = point.loaded(calendar: ["XYZ"], watched: [])
        #expect(stale.symbolFilter.isEmpty && !stale.watchOnly && stale.week == fixed && stale.selection == point.selection)

        // Late writes from an ended Personal session are rejected.
        let memory = EarningsReturnMemory()
        memory.remember(point, session: memory.session)
        #expect(memory.point == point)
        let old = memory.session
        memory.end()
        memory.remember(point, session: old)
        #expect(memory.point == nil)
    }
}
