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

    /// Company drawer: latest verdict, next release and last report each on a different verdict with the same item ID.
    func drawer(next link: String?, last lastLink: String?, extra: (inout [ResearchVerdict]) -> Void = { _ in }) throws -> (CompanySnapshot, [ResearchVerdict]) {
        var latest = rows[0]
        latest.id = "edit-latest"
        latest.stanceDay = "2026-10-10"
        latest.monitoring[0].trigger = "latest"
        var all = [latest] + rows
        extra(&all)
        let now = try Date("2026-10-23T12:00:00Z", strategy: .iso8601)
        let next = EarningsEvent(symbol: latest.symbol, day: "2026-10-28", fiscalPeriod: "Q4", researchID: link, updatedAt: now)
        let context = CompanyContext(verdicts: all, events: [next, event(latest.symbol, link: lastLink)], today: today)
        return (CompanySnapshot(symbol: latest.symbol, positions: [], quotes: [:], context: context, news: [], now: now), all)
    }

    @Test func companyDrawerGroupsEditTheirOwnLinkedVerdicts() throws {
        let (data, all) = try drawer(next: "edit-newer", last: "edit-older")
        // What each drawer Edit passes (listing, that group's `monitoring.verdict`, item), resolved as the Research sheet does.
        func edit(_ verdict: String?) -> ResearchMonitorItem? {
            let focus = ResearchFocus.resolve(symbol: data.symbol, id: verdict, alert: nil, in: all, today: today, canDraft: true)
            return ResearchFocus.monitor("shared", focus: focus, in: all)?.item
        }
        #expect(data.verdict?.id == "edit-latest" && edit(data.verdict?.id)?.trigger == "latest")
        #expect(data.nextMonitoring?.verdict == "edit-newer" && edit(data.nextMonitoring?.verdict)?.trigger == "newer")
        #expect(data.monitoring?.verdict == "edit-older" && edit(data.monitoring?.verdict)?.trigger == "older")
        #expect(!data.nextLinkUnavailable && !data.lastLinkUnavailable)
    }

    @Test func lastReportDistinguishesBrokenAndEmptyLinksLikeTheNextRelease() throws {
        // Archived after linking: unavailable, no group and so no Edit; the newer twin is not substituted.
        let (broken, _) = try drawer(next: "edit-older", last: "edit-older") { $0[2].archived = true }
        #expect(broken.lastLinkUnavailable && broken.monitoring == nil)
        #expect(broken.nextLinkUnavailable && broken.nextMonitoring == nil)
        // Valid but without items: not unavailable, still no group.
        let (empty, _) = try drawer(next: "edit-older", last: "edit-older") { $0[2].monitoring = [] }
        #expect(!empty.lastLinkUnavailable && empty.monitoring == nil && empty.last?.researchID == "edit-older")
        #expect(!empty.nextLinkUnavailable && empty.nextMonitoring == nil)
        // No link: the automatic latest verdict, never flagged.
        let (automatic, _) = try drawer(next: nil, last: nil)
        #expect(automatic.monitoring?.verdict == "edit-latest" && !automatic.lastLinkUnavailable)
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
