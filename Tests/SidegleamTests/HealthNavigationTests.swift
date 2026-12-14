import Foundation
import Testing
@testable import Sidegleam

/// Data health direct entries: which entries real stopped checks present, that revoked access removes them, and that a
/// reason drops its text hint only when an entry replaces it. Synthetic fetches only; nothing is sent or saved.
@MainActor struct HealthNavigationTests {
    @MainActor private final class Access { var allowed = true }

    private func pausedResearch(_ access: Access) async -> ResearchPolling {
        let opened = Date(timeIntervalSince1970: 1_800_000_000)
        let polling = ResearchPolling(authorized: { access.allowed }, fetch: { _ in throw ResearchSnapshot.Failure.invalid })
        polling.start(address: "https://example.org/research.json",
                      reviewed: ResearchSnapshot(exportedAt: opened, content: ResearchImport(verdicts: [], indicators: [], benchmark: nil, skipped: 0)),
                      now: opened)
        polling.tick(opened + ResearchPolling.Cadence.hourly.interval)
        await polling.currentCheck?.value
        return polling
    }

    private func stoppedCalendar(_ access: Access, error: EarningsFetchError = .rateLimited) async -> EarningsPolling {
        let folder = FileManager.default.temporaryDirectory.appending(path: "health-navigation-" + UUID().uuidString)
        let calendar = EarningsStore(fileURL: folder.appending(path: "earnings.json"))
        calendar.load()
        let polling = EarningsPolling(watched: { ["DEMO.A"] }, authorized: { access.allowed }, readKey: { "fixture" },
                                      fetch: { _, _ in throw error })
        polling.start(["DEMO.A"], calendar: calendar, now: .now)
        await polling.waitForBatch()
        return polling
    }

    @Test func quietSessionOffersNoEntry() {
        #expect(WorkspaceHealthIssues(list: Watchlist(file: nil, key: { nil }), at: .now).destinations.isEmpty)
    }

    @Test func stoppedChecksOfferOneEntryEach() async {
        let access = Access()
        let research = await pausedResearch(access)
        let earnings = await stoppedCalendar(access)
        #expect(research.paused == .failed && earnings.halt == .provider(.rateLimited))
        #expect(WorkspaceHealthIssues(research: research, at: .now).destinations == [.research])
        #expect(WorkspaceHealthIssues(earnings: earnings, at: .now).destinations == [.earnings])
        let both = WorkspaceHealthIssues(research: research, earnings: earnings, at: .now)
        #expect(both.destinations == [.research, .earnings] && both.total == 2)
    }

    @Test func calendarHaltAndTasksShareOneEarningsEntry() async {
        let access = Access()
        var issues = WorkspaceHealthIssues(earnings: await stoppedCalendar(access), at: .now)
        issues.earningsTasks = [.retry(basisMismatch: true), .daily(failed: false, conflicts: true, running: true), .close(peers: true)]
        #expect(issues.total == 4 && issues.destinations == [.earnings])
        var tasksOnly = WorkspaceHealthIssues(at: .now)
        tasksOnly.earningsTasks = [.close(peers: false)]
        #expect(tasksOnly.destinations == [.earnings])
    }

    @Test func withoutAccessNoEntryAppears() async {
        let denied = Access()
        denied.allowed = false
        let research = await pausedResearch(denied)
        let earnings = await stoppedCalendar(denied)
        #expect(research.paused == nil && earnings.halt == nil && !earnings.active)
        #expect(WorkspaceHealthIssues(research: research, earnings: earnings, at: .now).destinations.isEmpty)
    }

    @Test func revokedAccessRemovesTheResearchEntry() async {
        let access = Access()
        let research = await pausedResearch(access)
        #expect(WorkspaceHealthIssues(research: research, at: .now).destinations == [.research])
        access.allowed = false
        research.tick(.now)
        #expect(research.paused == nil && WorkspaceHealthIssues(research: research, at: .now).destinations.isEmpty)
    }

    @Test func removedTargetOffersNoEarningsEntry() {
        let folder = FileManager.default.temporaryDirectory.appending(path: "health-navigation-" + UUID().uuidString)
        let calendar = EarningsStore(fileURL: folder.appending(path: "earnings.json"))
        calendar.load()
        let removed = EarningsPolling(watched: { [] }, authorized: { true }, readKey: { "fixture" }, fetch: { _, _ in [] })
        removed.start(["DEMO.A"], calendar: calendar, now: .now)
        #expect(removed.halt == .removed && !removed.active)
        #expect(WorkspaceHealthIssues(earnings: removed, at: .now).destinations.isEmpty)
    }

    @Test func entryReplacesTheTextHintButKeepsTheReason() {
        for chinese in [false, true] {
            let hinted = [HealthCheckLines.research(.failed, chinese: chinese, pointer: true),
                          HealthCheckLines.research(.inconsistent, chinese: chinese, pointer: true),
                          HealthCheckLines.earnings(.provider(.rateLimited), chinese: chinese, pointer: true),
                          HealthCheckLines.task(.retry(basisMismatch: false), chinese: chinese, pointer: true),
                          HealthCheckLines.task(.daily(failed: true, conflicts: true, running: false), chinese: chinese, pointer: true),
                          HealthCheckLines.task(.close(peers: true), chinese: chinese, pointer: true)]
            let bare = [HealthCheckLines.research(.failed, chinese: chinese, pointer: false),
                        HealthCheckLines.research(.inconsistent, chinese: chinese, pointer: false),
                        HealthCheckLines.earnings(.provider(.rateLimited), chinese: chinese, pointer: false),
                        HealthCheckLines.task(.retry(basisMismatch: false), chinese: chinese, pointer: false),
                        HealthCheckLines.task(.daily(failed: true, conflicts: true, running: false), chinese: chinese, pointer: false),
                        HealthCheckLines.task(.close(peers: true), chinese: chinese, pointer: false)]
            let hints = chinese ? ["请到", "请检查行情状态"] : [" · see ", " · review in ", " · check Markets"]
            for (with, without) in zip(hinted, bare) {
                #expect(with.hasPrefix(without) && with != without)
                #expect(hints.contains { with.contains($0) } && !hints.contains { without.contains($0) })
            }
            #expect(bare[2].contains(chinese ? "已限流" : "rate limited"))
            #expect(bare[4].contains(chinese ? "已跳过" : "sessions skipped"))
        }
        #expect(HealthCheckLines.research(.failed, chinese: false, pointer: true)
                == "Research · automatic check paused this session after a failed fetch · see Research & macro")
        #expect(HealthCheckLines.earnings(.storage, chinese: true, pointer: true) == "财报日历 · 本次每小时更新已停止（日历存储需要检查）· 请到财报页处理")
    }
}
