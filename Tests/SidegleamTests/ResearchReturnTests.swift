import Foundation
import Testing
@testable import Sidegleam

/// Synthetic only: invented SMPL listings, no file, network or view.
@MainActor struct ResearchReturnTests {
    let today = "2026-10-23"

    /// Two personal (non-sample) active verdicts under different symbols, plus a stale one.
    var rows: [ResearchVerdict] {
        let base = ResearchSample.verdicts(today: today).filter { !$0.archived }
        var alpha = base.first { $0.symbol == "SMPL.A" }!
        var beta = base.first { $0.symbol == "SMPL.B" }!
        alpha.sample = false
        beta.sample = false
        var stale = alpha
        stale.id = "smpl-a-stale"
        stale.stale = true
        return [alpha, beta, stale]
    }

    @Test func failedTargetNeverShowsTheFirstRowOrTheRememberedOne() {
        let rows = rows
        let remembered = ResearchReturnPoint(tab: .macro, visibility: .stale, stanceFilter: .cautious, sort: .name,
                                             attentionOnly: true, verdict: rows[1].id, indicator: "ind-1")
        let failures: [ResearchFocus?] = [
            // Missing ID, ID under another symbol, stale record and a vanished alert.
            ResearchFocus.resolve(symbol: "SMPL.A", id: "gone", alert: nil, in: rows, today: today, canDraft: true),
            ResearchFocus.resolve(symbol: "SMPL.A", id: rows[1].id, alert: nil, in: rows, today: today, canDraft: true),
            ResearchFocus.resolve(symbol: "SMPL.A", id: "smpl-a-stale", alert: nil, in: rows, today: today, canDraft: true),
            ResearchFocus.resolve(symbol: nil, id: nil, alert: StanceChange(id: "old", symbol: "SMPL.A", day: today, previous: .cautious,
                                                                     current: .constructive, time: .now), in: rows, today: today, canDraft: true),
        ]
        #expect(failures == [.verdictUnavailable, .verdictUnavailable, .verdictUnavailable, .alertUnavailable])
        for focus in failures {
            let point = remembered.focused(focus)
            // Verdicts, Active, no stance filter and nothing selected; sort, Monitoring and Macro choices stay.
            #expect(point == ResearchReturnPoint(tab: .verdicts, visibility: .active, stanceFilter: nil, sort: .name,
                                                 attentionOnly: true, verdict: nil, indicator: "ind-1"))
            let visible = rows.filter(point.visibility.includes)
            #expect(ResearchReturnPoint.shown(visible, selected: point.verdict, exact: true) == nil)
            // A row the user then chooses is shown.
            #expect(ResearchReturnPoint.shown(visible, selected: rows[1].id, exact: true)?.id == rows[1].id)
        }
        // A symbol alone without a usable verdict drafts (or stays blank when the file failed), never showing another company.
        #expect(ResearchFocus.resolve(symbol: "SMPL.Z", id: nil, alert: nil, in: rows, today: today, canDraft: true) == .draft)
        #expect(ResearchFocus.resolve(symbol: "SMPL.Z", id: nil, alert: nil, in: rows, today: today, canDraft: false) == .blank)
        #expect(ResearchReturnPoint.shown(rows, selected: remembered.focused(.draft).verdict, exact: true) == nil)
        var failed = remembered.focused(.verdictUnavailable)
        #expect(failed.forReopening(after: remembered, unresolved: true) == nil)
        failed.tab = .macro
        failed.indicator = "ind-2"
        var expected = remembered
        expected.indicator = "ind-2"
        #expect(failed.forReopening(after: remembered, unresolved: true) == expected)
        failed.tab = .monitoring
        failed.attentionOnly = false
        expected.tab = .monitoring
        expected.attentionOnly = false
        #expect(failed.forReopening(after: remembered, unresolved: true) == expected)
    }

    @Test func validTargetSelectsItAndClearsBlockingFilters() {
        let rows = rows
        let remembered = ResearchReturnPoint(tab: .monitoring, visibility: .stale, stanceFilter: .bearishAvoid, verdict: rows[1].id)
        let exact = ResearchFocus.resolve(symbol: "SMPL.A", id: rows[0].id, alert: nil, in: rows, today: today, canDraft: true)
        #expect(exact == .select(rows[0].id, .active, updated: false))
        let point = remembered.focused(exact)
        #expect(point.tab == .verdicts && point.visibility == .active && point.stanceFilter == nil && point.verdict == rows[0].id)
        #expect(ResearchReturnPoint.shown(rows.filter(point.visibility.includes), selected: point.verdict, exact: false)?.id == rows[0].id)
        // Symbol only picks its latest usable verdict, never the stale one.
        #expect(ResearchFocus.resolve(symbol: "SMPL.A", id: nil, alert: nil, in: rows, today: today, canDraft: true)
                == .select(rows[0].id, .active, updated: false))
    }

    @Test func ordinaryReopenRestoresAndKeepsBrowsingFallback() {
        let rows = rows
        let memory = ResearchReturnMemory()
        #expect(memory.point == nil)
        let point = ResearchReturnPoint(tab: .macro, visibility: .all, stanceFilter: .cautious, sort: .recent,
                                        attentionOnly: true, verdict: rows[1].id, indicator: "ind-2")
        memory.remember(point, session: memory.session)
        #expect(memory.point == point)
        #expect(ResearchReturnPoint.shown(rows, selected: memory.point?.verdict, exact: false)?.id == rows[1].id)
        // A remembered verdict that is gone or filtered out keeps the ordinary first-row fallback.
        #expect(ResearchReturnPoint.shown(rows, selected: "deleted", exact: false)?.id == rows[0].id)
    }

    @Test func sessionEndClearsAndRejectsLateWrites() {
        let memory = ResearchReturnMemory()
        let first = memory.session
        memory.remember(ResearchReturnPoint(tab: .monitoring, attentionOnly: true), session: first)
        memory.end()
        #expect(memory.point == nil && memory.session != first)
        memory.remember(ResearchReturnPoint(tab: .macro), session: first)
        #expect(memory.point == nil)
        memory.remember(ResearchReturnPoint(sort: .name), session: memory.session)
        #expect(memory.point?.sort == .name)
    }
}
