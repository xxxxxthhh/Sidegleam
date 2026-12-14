import Foundation
import Testing
@testable import Sidegleam

/// Earnings edit links for monitored items. Synthetic only: no file, network or view.
@MainActor struct EarningsMonitorEditTests {
    let today = "2026-10-23"

    /// Two active verdicts on one listing whose items share an ID and a name but not a trigger.
    var rows: [ResearchVerdict] {
        var newer = ResearchSample.verdicts(today: today).first { !$0.monitoring.isEmpty }!
        newer.sample = false
        newer.archived = false
        newer.stale = false
        newer.id = "edit-newer"
        newer.stanceDay = "2026-10-01"
        newer.monitoring = [newer.monitoring[0]]
        newer.monitoring[0].id = "shared"
        newer.monitoring[0].metric = "Margin"
        newer.monitoring[0].trigger = "newer"
        var older = newer
        older.id = "edit-older"
        older.stanceDay = "2026-09-01"
        older.monitoring[0].trigger = "older"
        return [newer, older]
    }

    func event(_ symbol: String, link: String? = nil, source: EarningsSource = .manual) -> EarningsEvent {
        var e = EarningsEvent(symbol: symbol, day: "2026-10-20", fiscalPeriod: "Q3", researchID: link, updatedAt: .now)
        e.epsActual = 1
        e.source = source
        return e
    }

    /// What the Earnings link passes (symbol, shown verdict, item) resolved the way the Research sheet does after loading.
    func open(_ e: EarningsEvent, item: String, in verdicts: [ResearchVerdict]) -> (verdict: String, item: ResearchMonitorItem)? {
        guard let shown = CompanyContext(verdicts: rows, events: [e], today: today).monitoring(for: e, today: today) else { return nil }
        let focus = ResearchFocus.resolve(symbol: e.symbol, id: shown.verdict, alert: nil, in: verdicts, today: today, canDraft: true)
        return ResearchFocus.monitor(item, focus: focus, in: verdicts)
    }

    @Test func automaticAndChosenVerdictsOpenTheirOwnSameNamedItem() {
        let rows = rows
        let symbol = rows[0].symbol
        // Automatic: the latest verdict shown; chosen: the linked older one, never the other's identical ID and name.
        let automatic = open(event(symbol), item: "shared", in: rows)
        #expect(automatic?.verdict == "edit-newer" && automatic?.item.trigger == "newer")
        let chosen = open(event(symbol, link: "edit-older"), item: "shared", in: rows)
        #expect(chosen?.verdict == "edit-older" && chosen?.item.trigger == "older")
        #expect(ResearchMonitorDraft(editing: chosen!.item).oldID == "shared")
    }

    @Test func goneItemOrVerdictOpensNothingAndSubstitutesNothing() {
        var later = rows
        let symbol = later[0].symbol
        // Item removed from the chosen verdict after the click: no editor, the newer verdict's twin is not used.
        later[1].monitoring = []
        #expect(open(event(symbol, link: "edit-older"), item: "shared", in: later) == nil)
        // Verdict archived (or moved) after the click: the focus fails, so no item resolves.
        later = rows
        later[1].archived = true
        let focus = ResearchFocus.resolve(symbol: symbol, id: "edit-older", alert: nil, in: later, today: today, canDraft: true)
        #expect(focus == .verdictUnavailable)
        #expect(ResearchFocus.monitor("shared", focus: focus, in: later) == nil)
        #expect(ResearchFocus.monitor("shared", focus: .draft, in: later) == nil)
    }

    @Test func samplesAndBrokenLinksStayReadOnlyAndOrdinaryOpensAreUnchanged() {
        let rows = rows
        let symbol = rows[0].symbol
        let context = CompanyContext(verdicts: rows, today: today)
        // No rows means no section and so no edit link.
        #expect(context.monitoring(for: event(symbol, source: .sample), today: today) == nil)
        #expect(context.monitoring(for: event(symbol, link: "gone"), today: today) == nil)
        // Open research keeps its symbol/ID resolution; without an item nothing else happens.
        #expect(ResearchFocus.resolve(symbol: symbol, id: nil, alert: nil, in: rows, today: today, canDraft: true)
                == .select("edit-newer", .active, updated: false))
        #expect(ResearchFocus.resolve(symbol: symbol, id: "edit-older", alert: nil, in: rows, today: today, canDraft: true)
                == .select("edit-older", .active, updated: false))
    }
}
