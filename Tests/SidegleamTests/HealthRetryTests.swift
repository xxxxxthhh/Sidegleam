import Foundation
import Testing
@testable import Sidegleam

/// Data health per-symbol retry rows: daily and current-session intraday faults stay independent, each with its own
/// cooldown on this Mac's clock, and a symbol with both still counts once. All requests go to an in-process script.
@MainActor @Suite struct HealthRetryTests {
    private func at(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

    @Test func waitShowsTimeOnSameLocalDayAndFullStampAcrossDays() {
        let local = TimeZone(identifier: "Asia/Singapore")!
        let now = at("2026-12-14T15:32:00Z")
        #expect(HealthQuoteTimes.retryWait(now + 30, now: now, chinese: true, local: local) == "本机 23:32:30 后可重试")
        #expect(HealthQuoteTimes.retryWait(now + 30, now: now, chinese: false, local: local) == "Retry after 23:32:30 local")
        // 00:02:00 the next local day: date, zone and the local mark, never the bare time.
        #expect(HealthQuoteTimes.retryWait(now + 1800, now: now, chinese: true, local: local) == "2026-12-15 00:02:00 GMT+8 · 本机时间 后可重试")
        #expect(HealthQuoteTimes.retryWait(now + 1800, now: now, chinese: false, local: local) == "Retry after 2026-12-15 00:02:00 GMT+8 · local time")
    }

    @Test func fixtureKeepsTwoIndependentFaultsAndCountsSymbolOnce() async {
        let (model, now) = await PreviewPages.healthRetryModel()
        let dual = HealthRetry.rows("DUAL", list: model, busy: false, at: now)
        #expect(dual == [HealthRetry(kind: .daily, failure: .unavailable, until: now + 30, enabled: false),
                         HealthRetry(kind: .intraday, failure: .unavailable, until: nil, enabled: true)])
        #expect(HealthRetry.rows("READY", list: model, busy: false, at: now) == [HealthRetry(kind: .daily, failure: .unavailable, until: nil, enabled: true)])
        #expect(HealthRetry.rows("CALM", list: model, busy: false, at: now).isEmpty)
        #expect(HealthRetry.rows("GONE", list: model, busy: false, at: now).isEmpty)
        #expect(WorkspaceHealthIssues(list: model, at: now).symbols == 2)
        // The daily cooldown opens on its own; a Health retry in flight holds every row.
        #expect(HealthRetry.rows("DUAL", list: model, busy: false, at: now + 30).map(\.enabled) == [true, true])
        #expect(HealthRetry.rows("DUAL", list: model, busy: true, at: now + 30).allSatisfy { !$0.enabled })
        // An intraday failure from a closed session is no longer offered.
        #expect(HealthRetry.rows("DUAL", list: model, busy: false, at: now + 8 * 3600).map(\.kind) == [.daily])
    }

    @Test func intradayRetryLeavesDailyFaultAndCooldownAlone() async {
        let (model, now) = await PreviewPages.healthRetryModel()
        // The fixture clock stays at `now`: DUAL's daily cooldown still holds, its intraday retry succeeds.
        #expect(await model.retryFailedDaily("DUAL", authorized: true) == false)
        await model.retryFailedTick("DUAL", authorized: false)
        #expect(model.currentTickFailure("DUAL", at: now) != nil)
        await model.retryFailedTick("DUAL", authorized: true)
        #expect(model.currentTickFailure("DUAL", at: now) == nil)
        #expect(HealthRetry.rows("DUAL", list: model, busy: false, at: now) == [HealthRetry(kind: .daily, failure: .unavailable, until: now + 30, enabled: false)])
        #expect(WorkspaceHealthIssues(list: model, at: now).symbols == 2)
        #expect(await model.retryFailedDaily("READY", authorized: true))
        #expect(WorkspaceHealthIssues(list: model, at: now).symbols == 1)
    }

    /// The page checks its own states in both locales; the render-demo run builds the same fixture through `view`.
    @Test func previewPageHoldsInBothLocales() async throws {
        #expect(PreviewPages.names.contains("health-retry"))
        for chinese in [false, true] {
            let (model, now) = await PreviewPages.healthRetryModel()
            let dir = FileManager.default.temporaryDirectory.appending(path: "sidegleam-health-retry-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: dir) }
            _ = try PreviewPages(folder: dir, chinese: chinese).healthRetryPage(model, now: now)
        }
    }
}
