import Foundation
import Testing
@testable import Sidegleam

@MainActor struct ResearchVisibilityTests {
    let today = "2026-10-23"
    var verdict: ResearchVerdict {
        var row = ResearchSample.verdicts(today: today).first { !$0.monitoring.isEmpty }!
        row.archived = false
        row.sample = false
        return row
    }

    @Test func staleRecordsStayIndependentFromArchiveAndLegacyImport() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("research.json")
        let store = ResearchStore(fileURL: file)
        store.load()
        let data = try ResearchCodec.encode(verdicts: [verdict], indicators: [], benchmark: "", now: .now)
        let legacy = try ResearchSnapshot.decode(data).content
        #expect(legacy.verdicts.first?.stale == nil)
        store.merge(legacy)
        store.setStale(true, id: verdict.id)
        store.merge(legacy)
        let saved = try #require(store.verdict(id: verdict.id))
        #expect(ResearchVisibility.stale.includes(saved) && !saved.active)
        let snapshot = try ResearchSnapshot.decode(Data(contentsOf: file))
        #expect(snapshot.content.verdicts.first?.stale == true)
        store.setArchived(true, id: saved.id)
        let reopened = ResearchStore(fileURL: file)
        reopened.load()
        let archived = try #require(reopened.verdict(id: saved.id))
        #expect(ResearchVisibility.archived.includes(archived) && !ResearchVisibility.stale.includes(archived))
        reopened.setArchived(false, id: saved.id)
        #expect(reopened.verdict(id: saved.id)?.active == false)
        reopened.setStale(false, id: saved.id)
        #expect(reopened.verdict(id: saved.id)?.active == true)
        #expect(reopened.verdict(id: saved.id)?.monitoring == verdict.monitoring)
    }

    @Test func pauseAndRestoreWithinOneSheetRetainsOtherBaselines() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("research.json")
        let now = try #require(EarningsDay.date(today)) + 43200
        var row = verdict
        var other = row
        other.id = "other"
        let positions = [Position(symbol: row.symbol, shares: 1)]
        func open() -> PriceAlertStore {
            PriceAlertStore(persistence: .file(dir.appending(path: "alerts.json")), notifier: .none, calendar: .current)
        }
        let store = open()
        store.setResearchAlerts(true)
        try ResearchCodec.encode(verdicts: [row, other], indicators: [], benchmark: "", now: now).write(to: file)
        store.checkResearch(positions: positions, now: now, file: file)
        #expect(store.state.research.baseline.count == 2)
        store.setPaused(true)
        store.forgetResearchBaseline(row)
        row.stance = row.stance == .constructive ? .bearishAvoid : .constructive
        try ResearchCodec.encode(verdicts: [row, other], indicators: [], benchmark: "", now: now).write(to: file)
        let restored = open()
        restored.loadIfNeeded()
        #expect(restored.state.research.baseline == [ResearchAlerts.baselineKey(other): other.stance])
        restored.setPaused(false)
        restored.checkResearch(positions: positions, now: now, file: file)
        #expect(restored.state.research.log.isEmpty && restored.state.research.baseline.count == 2)
    }

    @Test func expiredEvidenceDoesNotDriveBadgesTotalsOrAlerts() throws {
        var row = verdict
        let now = try #require(EarningsDay.date(today)) + 43200
        var alerts = ResearchAlerts(enabled: true)
        alerts.evaluate([row], watched: [row.symbol], now: now)
        #expect(alerts.baseline.count == 1)
        row.stale = true
        row.stance = row.stance == .constructive ? .bearishAvoid : .constructive
        alerts.evaluate([row], watched: [row.symbol], now: now)
        #expect(alerts.baseline.isEmpty && alerts.log.isEmpty)
        let summary = ResearchMath.summary([row], quotes: [:], positions: [], benchmark: "", today: today)
        #expect(summary.open == 0 && summary.stale == 1 && summary.overdue == 0 && summary.averageChangePct == nil)
        #expect(ResearchMath.monitoringRows([row], today: today).isEmpty)
        let event = EarningsEvent(symbol: row.symbol, day: today, researchID: row.id, updatedAt: now)
        var alternative = verdict
        alternative.id = "alternative"
        let context = CompanyContext(verdicts: [row, alternative], today: today)
        #expect(context.verdict(for: event) == nil && context.candidates(for: event).count == 1)
        #expect(CompanyContext(verdicts: [row], today: today).badges.isEmpty)
        row.stale = false
        alerts.evaluate([row], watched: [row.symbol], now: now)
        #expect(alerts.baseline.count == 1 && alerts.log.isEmpty)
    }
}
