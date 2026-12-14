import Foundation
import Testing
@testable import Sidegleam

@MainActor struct EarningsCallLinkTests {
    let time = EarningsMoment(day: "2026-10-23", time: "09:00", zone: "UTC")
    var call: EarningsEvent {
        EarningsEvent(symbol: "ABC", day: time.day, callOnly: true, fiscalPeriod: "Q3", callStatus: .confirmed,
                      callTime: time, updatedAt: time.instant! - 3600)
    }
    var report: EarningsEvent {
        EarningsEvent(symbol: "ABC", day: "2026-10-22", dateStatus: .estimated, epsActual: 0, updatedAt: time.instant! - 7200)
    }

    @Test func rejectsConflictsAndKeepsExistingEquivalentTime() throws {
        var other = report
        other.symbol = "ABC:TSX"
        #expect(EarningsCallLink(call, other) == nil)
        other = report
        other.source = .sample
        #expect(EarningsCallLink(call, other) == nil)
        other = report
        other.fiscalPeriod = "Q2"
        #expect(EarningsCallLink(call, other) == nil)
        other = report
        other.callTime = EarningsMoment(day: time.day, time: "10:00", zone: "UTC")
        #expect(EarningsCallLink(call, other) == nil)
        other.callTime = EarningsMoment(day: time.day, time: "17:00", zone: "Asia/Singapore")
        other.callStatus = .estimated
        #expect(EarningsCallLink(call, other) == nil)
        other.callStatus = nil
        let link = try #require(EarningsCallLink(call, other))
        #expect(link.merged.callTime == other.callTime && link.merged.callStatus == .confirmed)
    }

    @Test func equivalentQuartersPreserveReleaseEvidenceAndConflictsStayExcluded() throws {
        var meeting = call
        var release = report
        release.fiscalPeriod = "Q3 FY2026"
        release.checkedAt = release.updatedAt
        for label in ["3Q2026", "2026-Q3", "q3 fy2026", "Q3"] {
            meeting.fiscalPeriod = label
            let plan = try #require(EarningsCallLink(meeting, release))
            #expect(plan.needsYearReview == (label == "Q3"))
            #expect(plan.merged.fiscalPeriod == release.fiscalPeriod && plan.merged.checkedAt == release.checkedAt)
        }
        for label in ["4Q2026", "Q3 FY2025", "Q3 guidance", "H2"] {
            meeting.fiscalPeriod = label
            #expect(EarningsCallLink(meeting, release) == nil)
        }
    }

    @Test func callYearEnrichmentRequiresReviewAndPersistsWithoutOldCheck() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("calendar.json")
        let store = EarningsStore(fileURL: file)
        store.load()
        var meeting = call
        meeting.fiscalPeriod = "3Q2026"
        var release = report
        release.fiscalPeriod = "Q3"
        release.checkedAt = release.updatedAt
        store.merge([meeting, release])
        let plan = try #require(EarningsCallLink(meeting, release))
        #expect(plan.needsYearReview && store.attachCall(plan))
        let reopened = EarningsStore(fileURL: file)
        reopened.load()
        let saved = try #require(reopened.event(id: release.id))
        #expect(saved.fiscalPeriod == "3Q2026" && saved.checkedAt == nil)
        #expect(saved.dateStatus == .estimated && saved.callStatus == .confirmed && saved.epsActual == 0)
        #expect(saved.callOrigin?.moment == time && reopened.events.count == 1)
    }

    @Test func mergePersistsAndDoesNotReplayAlerts() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("calendar.json")
        var results = Set<String>()
        let store = EarningsStore(fileURL: file) { _, new in results = new }
        store.load()
        store.merge([call, report])
        let plan = try #require(EarningsCallLink(call, report))
        var alerts = EarningsAlerts(enabled: true)
        alerts.evaluate(store.events, newlyReported: [], watched: ["ABC"], quotes: [:], now: call.updatedAt)
        #expect(store.attachCall(plan))
        #expect(results.isEmpty && !store.attachCall(plan))
        let reopened = EarningsStore(fileURL: file)
        reopened.load()
        #expect(reopened.events == [plan.merged])
        #expect(plan.merged.updatedAt == report.updatedAt && plan.merged.epsActual == 0)
        #expect(plan.merged.dateStatus == .estimated && plan.merged.fiscalPeriod == "Q3")
        alerts.evaluate(reopened.events, newlyReported: [], watched: ["ABC"], quotes: [:], now: call.updatedAt)
        #expect(alerts.log.count == 1 && alerts.log.first?.scheduleKind == .call)
    }

    @Test func changedReportAndFailedWriteKeepBothRows() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("calendar.json")
        let store = EarningsStore(fileURL: file)
        store.load()
        store.merge([call, report])
        let plan = try #require(EarningsCallLink(call, report))
        var changed = report
        changed.epsActual = 2
        #expect(store.save(edited: changed, replacing: report.id))
        #expect(!store.attachCall(plan))
        let second = try #require(EarningsCallLink(call, changed))
        let prior = store.events
        try FileManager.default.moveItem(at: file, to: dir.appendingPathComponent("backup.json"))
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(!store.attachCall(second))
        #expect(store.storageFailed && store.events == prior && prior.count == 2)
    }

    @Test func localEvidenceSurvivesReloadButCannotCrossExchange() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("calendar.json")
        var callbacks = 0
        let store = EarningsStore(fileURL: file) { _, _ in callbacks += 1 }
        store.load()
        var imported = call
        imported.source = .imported
        let plan = try #require(EarningsCallLink(imported, report))
        store.merge([imported, report])
        #expect(!store.recordCheck(imported, at: call.updatedAt))
        #expect(store.attachCall(plan))
        let count = callbacks
        #expect(store.recordCheck(plan.merged, at: call.updatedAt))
        #expect(!store.recordCheck(plan.merged, at: nil))
        #expect(callbacks == count)
        let reopened = EarningsStore(fileURL: file)
        reopened.load()
        let saved = try #require(reopened.events.first)
        #expect(saved.checkedAt == call.updatedAt && saved.updatedAt == report.updatedAt)
        #expect(saved.dateStatus == .estimated && saved.source == .manual)
        #expect(saved.callOrigin?.source == .imported && saved.callOrigin?.moment == time)
        let export = try EarningsCodec.encode(EarningsCodec.withoutLinks([saved]), now: call.updatedAt)
        let text = String(decoding: export, as: UTF8.self)
        #expect(!text.contains("callOrigin") && !text.contains("checkedAt"))
        let incoming = try #require(EarningsCodec.decode(Data(contentsOf: file), markAs: .imported).events.first)
        #expect(incoming.checkedAt == nil && incoming.callOrigin == nil)
        #expect(reopened.recordCheck(saved, at: nil))
        #expect(reopened.events.first?.checkedAt == nil && reopened.events.first?.callOrigin != nil)
    }

    @Test func editsInvalidateOnlyAffectedEvidence() throws {
        let link = try #require(EarningsCallLink(call, report))
        var old = link.merged
        old.checkedAt = call.updatedAt
        var changed = old
        changed.callTime = EarningsMoment(day: time.day, time: "10:00", zone: time.zone)
        let edited = EarningsMath.applyEdit(changed, over: old)
        #expect(edited.checkedAt != nil && edited.callOrigin == nil)
        changed = old
        changed.dateStatus = .confirmed
        let merged = EarningsMath.merge(existing: [old], incoming: [changed]).events[0]
        #expect(merged.checkedAt == nil && merged.callOrigin == old.callOrigin)
        changed = old
        changed.symbol = "ABC:TSX"
        let moved = EarningsMath.applyEdit(changed, over: old)
        #expect(moved.checkedAt == nil && moved.callOrigin == nil)
    }

    @Test func earlierCallRemainsEligibleBeforeDelayedRelease() {
        var target = report
        target.epsActual = nil
        target.day = "2026-10-24"
        target.releaseTime = EarningsMoment(day: target.day, time: "18:00", zone: "UTC")
        target.callTime = time
        #expect(EarningsAlerts.schedule(target, quote: nil, now: call.updatedAt)?.1 == .call)
    }
}
