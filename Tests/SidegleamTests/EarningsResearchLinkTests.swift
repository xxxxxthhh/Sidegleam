import Foundation
import Testing
@testable import Sidegleam

@MainActor
struct EarningsResearchLinkTests {
    private let today = "2026-12-01"
    private func fixture() throws -> (EarningsEvent, ResearchVerdict) {
        var verdict = try #require(ResearchSample.verdicts(today: today).first { !$0.monitoring.isEmpty })
        verdict.sample = false
        verdict.archived = false
        verdict.stanceDay = "2026-09-01"
        verdict.id = "private-research-reference"
        return (EarningsEvent(symbol: verdict.symbol, day: "2026-12-15", source: .twelveData, updatedAt: Date()), verdict)
    }

    @Test func linkOverridesLatestAndNeverFallsBackWhenMissing() throws {
        var (event, older) = try fixture()
        var recent = older
        recent.id = "second"
        recent.stanceDay = "2026-11-01"
        let model = CompanyContext(verdicts: [older, recent], today: today)
        #expect(model.verdict(for: event)?.id == recent.id)
        event.researchID = older.id
        #expect(model.verdict(for: event)?.id == older.id)
        #expect(model.monitoring(for: event, today: today)?.stanceDay == older.stanceDay)
        older.archived = true
        let archived = CompanyContext(verdicts: [older, recent], today: today)
        #expect(archived.verdict(for: event) == nil)
        #expect(archived.monitoring(for: event, today: today) == nil)
        older.archived = false
        older.symbol = "OTHER"
        #expect(CompanyContext(verdicts: [older, recent], today: today).verdict(for: event) == nil)
    }

    @Test func storedLinkSurvivesRefreshAndDateEditButNotSymbolChange() throws {
        let (event, verdict) = try fixture()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let store = EarningsStore(fileURL: file)
        store.load()
        store.merge([event])
        store.linkResearch(verdict, to: event.id, today: today)
        let reload = EarningsStore(fileURL: file)
        reload.load()
        let linked = try #require(reload.event(id: event.id))
        #expect(linked.researchID == verdict.id)
        #expect(linked.consensus.isEmpty)
        #expect(linked.revisions.isEmpty)
        #expect(!EarningsMath.providerOnly(linked))
        var other = event
        other.day = "2026-12-16"
        reload.reconcile(fetched: [other], symbol: event.symbol, today: today)
        #expect(reload.event(id: event.id)?.researchID == verdict.id)
        reload.reconcile(fetched: [event], symbol: event.symbol, today: today)
        #expect(reload.event(id: event.id)?.researchID == verdict.id)
        var edit = event
        edit.day = "2026-12-17"
        #expect(reload.save(edited: edit, replacing: event.id))
        #expect(reload.event(id: edit.id)?.researchID == verdict.id)
        let prior = edit.id
        edit.symbol = "OTHER"
        #expect(reload.save(edited: edit, replacing: prior))
        #expect(reload.event(id: edit.id)?.researchID == nil)
        reload.linkResearch(verdict, to: edit.id, today: today)
        #expect(reload.event(id: edit.id)?.researchID == nil)
    }

    @Test func fileExchangeIgnoresPrivateLinksAndManualResetPersists() throws {
        let (raw, verdict) = try fixture()
        var event = raw
        event.researchID = verdict.id
        let data = try EarningsCodec.encode([event], now: .now)
        let imported = try EarningsCodec.decode(data, markAs: .imported)
        #expect(imported.events.first?.researchID == nil)
        let shared = try EarningsCodec.encode(EarningsCodec.withoutLinks([event]), now: .now)
        #expect(!String(decoding: shared, as: UTF8.self).contains(verdict.id))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try data.write(to: file)
        let store = EarningsStore(fileURL: file)
        store.load()
        store.merge(import: imported)
        #expect(store.event(id: event.id)?.researchID == verdict.id)
        store.linkResearch(nil, to: event.id, today: today)
        let copy = EarningsStore(fileURL: file)
        copy.load()
        #expect(copy.events.count == 1)
        #expect(copy.events.first?.researchID == nil)
    }

    @Test func onlyTheCalendarSourceReturnsAndOtherListingsReopenEarnings() {
        // Calendar first focused on A, the user filtered to B and opened B's research.
        let original = EarningsTarget(symbol: "DEMO.A")
        let source = ResearchView.calendarSource(page: .earnings, symbol: "DEMO.B")
        // B returns to the mounted calendar without touching the target.
        #expect(ResearchView.returnsToCalendar("DEMO.B", calendarSymbol: source))
        // Switching to A in Research opens Earnings explicitly: a new identity rebuilds even for the original symbol,
        // and no earlier report alert carries over.
        #expect(!ResearchView.returnsToCalendar("DEMO.A", calendarSymbol: source))
        let explicit = EarningsTarget(symbol: "DEMO.A")
        #expect(explicit.id != original.id)
        #expect(explicit.symbol == "DEMO.A" && explicit.alert == nil)
        // Research reached from any other page keeps View earnings.
        let markets = ResearchView.calendarSource(page: .markets, symbol: "DEMO.B")
        #expect(!ResearchView.returnsToCalendar("DEMO.B", calendarSymbol: markets))
    }

    @Test func researchDatesOpenTheirExactQuarterAndNeverAnother() throws {
        func entry(_ symbol: String, _ day: String, eps: Double? = nil) -> EarningsEvent {
            var event = EarningsEvent(symbol: symbol, day: day, source: .manual, updatedAt: Date(timeIntervalSince1970: 0))
            event.epsActual = eps
            return event
        }
        let older = entry("DEMO.A", "2026-07-22", eps: 1.0)
        let last = entry("DEMO.A", "2026-10-22", eps: 1.2)
        let next = entry("DEMO.A", "2027-01-21")
        let lookalike = entry("DEMO.AB", "2026-10-22", eps: 0.4)
        let events = [older, last, next, lookalike]
        let context = CompanyContext(events: events, today: today)
        let shownLast = try #require(context.lastReport("DEMO.A", today: today))
        let shownNext = try #require(context.nextReport("DEMO.A", today: today))
        #expect(EarningsTarget.destination(shownLast.id, symbol: "DEMO.A", in: events) == last.id)
        #expect(EarningsTarget.destination(shownNext.id, symbol: "DEMO.A", in: events) == next.id)
        let target = EarningsTarget(symbol: "DEMO.A", report: shownLast.id)
        #expect(target.report == last.id && target.alert == nil)
        // The clicked quarter moved or was removed: no selection, never the neighbouring quarter.
        #expect(EarningsTarget.destination(shownLast.id, symbol: "DEMO.A", in: [older, next, lookalike]) == nil)
        // Exact full code only.
        #expect(EarningsTarget.destination(shownLast.id, symbol: "DEMO.AB", in: events) == nil)
    }

    @Test func companyDrawerDatesOpenTheirOwnEntryIncludingStandaloneCalls() throws {
        let now = Date(timeIntervalSince1970: 1_796_126_400) // 2026-12-01 12:00 UTC, synthetic
        func entry(_ symbol: String, _ day: String, eps: Double? = nil) -> EarningsEvent {
            var event = EarningsEvent(symbol: symbol, day: day, source: .manual, updatedAt: Date(timeIntervalSince1970: 0))
            event.epsActual = eps
            return event
        }
        let older = entry("DEMO.A", "2026-07-22", eps: 1.0)
        let last = entry("DEMO.A", "2026-10-22", eps: 1.2)
        let next = entry("DEMO.A", "2027-01-21")
        let moment = EarningsMoment(day: "2026-12-10", time: "09:00", zone: "UTC")
        let call = EarningsEvent(symbol: "DEMO.A", day: moment.day, callOnly: true, callStatus: .confirmed, callTime: moment, updatedAt: now)
        let lookalike = EarningsEvent(symbol: "DEMO.AB", day: moment.day, callOnly: true, callStatus: .confirmed, callTime: moment, updatedAt: now)
        let events = [older, last, next, call, lookalike]
        let state = CompanySnapshot.EarningsState(symbol: "DEMO.A", context: CompanyContext(events: events, today: "2026-12-01"),
                                                  quote: nil, now: now)
        let shownNext = try #require(state.next)
        let shownCall = try #require(state.call)
        let shownLast = try #require(state.last)
        // The standalone call is its own entry, separate from the next release.
        #expect(shownCall.id != shownNext.id)
        let picked = [shownNext, shownCall, shownLast].map { shown -> String? in
            let target = EarningsTarget(symbol: "DEMO.A", report: shown.id)
            return target.report.flatMap { EarningsTarget.destination($0, symbol: target.symbol, in: events) }
        }
        #expect(picked == [next.id, call.id, last.id])
        #expect(Set(picked.compactMap { $0 }).count == 3 && !picked.contains(older.id))
        // A removed call never falls back to the release or the other company's call.
        #expect(EarningsTarget.destination(shownCall.id, symbol: "DEMO.A", in: [older, last, next, lookalike]) == nil)
    }
}
