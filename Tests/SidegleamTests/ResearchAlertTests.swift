import Foundation
import Testing
@testable import Sidegleam

@MainActor struct ResearchAlertTests {
    @Test func alertOpensOriginalVerdictAcrossUpdatesAndArchiveWithoutParsingItsID() throws {
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        let today = ResearchDay.string(now)
        var row = try #require(ResearchSample.verdicts(today: today).first)
        row.id = "分析|A:1"
        row.sample = false
        row.archived = false
        row.stale = false
        row.stanceDay = "2026-11-01"
        row.stance = .neutralWatch
        var alerts = ResearchAlerts(enabled: true)
        alerts.evaluate([row], watched: [row.symbol], now: now)
        row.stance = .constructive
        alerts.evaluate([row], watched: [row.symbol], now: now)
        let saved = try JSONDecoder().decode(ResearchAlerts.self, from: JSONEncoder().encode(alerts))
        let change = try #require(saved.log.first)
        var newer = row
        newer.id = "different"
        newer.stanceDay = today
        let target = try #require(change.destination(in: [newer, row], today: today))
        #expect(target.verdict.id == row.id && target.visibility == .active && !target.updated)
        row.stance = .cautious
        row.stale = true
        let stale = try #require(change.destination(in: [row], today: today))
        #expect(stale.visibility == .stale && stale.updated)
        row.stanceDay = today
        row.stance = change.current
        row.archived = true
        let archived = try #require(change.destination(in: [row], today: today))
        #expect(archived.visibility == .archived && archived.updated)
        #expect(change.destination(in: [newer], today: today) == nil)
        #expect(change.destination(in: [row, row], today: today) == nil)
    }

    @Test func stanceLinkRejectsOtherListingsSamplesAndOutOfRangeDates() throws {
        let today = "2026-11-29"
        var row = try #require(ResearchSample.verdicts(today: today).first)
        row.sample = false
        row.symbol = "ABC:TSX"
        let day = "2026-11-01"
        let key = ResearchAlerts.baselineKey(row) + "|" + day + "|" + ResearchStance.constructive.rawValue
        let alert = StanceChange(id: key, symbol: row.symbol, day: day, previous: .cautious, current: .constructive, time: .now)
        row.stanceDay = day
        #expect(alert.destination(in: [row], today: today) != nil)
        row.sample = true
        #expect(alert.destination(in: [row], today: today) == nil)
        row.sample = false
        row.symbol = "ABC"
        #expect(alert.destination(in: [row], today: today) == nil)
        row.symbol = alert.symbol
        for invalid in ["2026-10-31", "2026-11-30"] {
            row.stanceDay = invalid
            #expect(alert.destination(in: [row], today: today) == nil)
        }
    }

    @Test func skipsSamplesArchivedFutureAndOtherListings() throws {
        let now = Date()
        var row = try #require(ResearchSample.verdicts(today: ResearchDay.string(now)).first)
        var history = ResearchAlerts(enabled: true)
        row.symbol = "ABC:TSX"
        func check() { history.evaluate([row], watched: ["ABC:TSX"], now: now) }
        check()
        #expect(history.baseline.isEmpty)
        row.sample = false
        row.archived = true
        check()
        #expect(history.baseline.isEmpty)
        row.archived = false
        row.stanceDay = "2099-12-31"
        check()
        #expect(history.baseline.isEmpty)
        row.stanceDay = ResearchDay.string(now)
        history.evaluate([row], watched: ["ABC"], now: now)
        #expect(history.baseline.isEmpty)
        row.stance = .neutralWatch
        check()
        row.stance = .cautious
        check()
        row.stance = .neutralWatch
        check()
        row.stance = .cautious
        check()
        #expect(history.log.map(\.current) == [.neutralWatch, .cautious])
    }
}
