import Foundation
import Testing
@testable import Sidegleam

/// Synthetic Twelve Data stand-in: minutes always fail, DENIED is plan-restricted, AAPL daily fails only when armed.
private actor HealthIssueServer {
    private var failDaily = false
    func armDailyFailure(_ on: Bool) { failDaily = on }
    func handle(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let symbol = fields.first { $0.name == "symbol" }?.value ?? "AAPL"
        func reply(_ text: String, code: Int = 200) -> (Data, HTTPURLResponse) {
            (Data(text.utf8), HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!)
        }
        if fields.contains(where: { $0.name == "interval" && $0.value == "1min" }) { return reply("", code: 503) }
        if symbol == "DENIED" { return reply(#"{"status":"error","code":403}"#) }
        if failDaily { return reply("", code: 503) }
        return reply("""
        {"status":"ok","meta":{"symbol":"\(symbol)","currency":"USD","exchange_timezone":"America/New_York"},"values":[{"datetime":"2026-12-11","close":"100"},{"datetime":"2026-12-10","close":"95"}]}
        """)
    }
}

@MainActor private final class HealthIssueClock {
    var now = ISO8601DateFormatter().date(from: "2026-12-14T15:30:45Z")!
}

@MainActor struct WorkspaceHealthIssuesTests {
    @Test func emptyWorkspaceReportsNothing() {
        let issues = WorkspaceHealthIssues(list: Watchlist(file: nil, key: { nil }), at: .now)
        #expect(issues == WorkspaceHealthIssues(at: .now))
        #expect(issues.total == 0 && issues.summary(true) == nil && issues.summary(false) == nil)
    }

    @Test func symbolFaultsDedupeAndRecover() async throws {
        let server = HealthIssueServer()
        let clock = HealthIssueClock()
        let model = Watchlist(file: nil, client: WebClient { try await server.handle($0) }, clock: { clock.now }, key: { "fixture" })
        try model.replace([Position(symbol: "AAPL", shares: 1), Position(symbol: "DENIED", shares: 0)])
        model.configure(RefreshOptions(minutes: 1, regular: true))
        await model.refresh(authorized: true)
        #expect(model.restricted.contains("DENIED"))
        #expect(model.currentTickFailure("AAPL", at: clock.now) != nil)
        clock.now.addTimeInterval(61)
        await server.armDailyFailure(true)
        _ = await model.refreshDaily("AAPL", authorized: true)
        #expect(model.failures.contains("AAPL"))
        // AAPL has both a daily and an intraday failure but counts once; DENIED counts once for its restriction.
        let both = WorkspaceHealthIssues(list: model, at: clock.now)
        #expect(both.symbols == 2 && both.feeds == 0 && both.archives.isEmpty)
        #expect(both.summary(false) == "2 issues · Symbols 2")
        #expect(both.summary(true) == "2 项异常 · 自选标的 2")
        try model.replace([Position(symbol: "AAPL", shares: 1)])
        #expect(WorkspaceHealthIssues(list: model, at: clock.now).symbols == 1)
        // A recovered daily fetch leaves only the current-session intraday failure, which a later session drops.
        clock.now.addTimeInterval(61)
        await server.armDailyFailure(false)
        _ = await model.refreshDaily("AAPL", authorized: true)
        #expect(model.failures.isEmpty)
        #expect(WorkspaceHealthIssues(list: model, at: clock.now).symbols == 1)
        #expect(WorkspaceHealthIssues(list: model, at: clock.now + 86_400).total == 0)
    }

    private static let reviewed = ResearchSnapshot(exportedAt: Date(timeIntervalSince1970: 1_796_000_000),
                                                   content: ResearchImport(verdicts: [], indicators: [], benchmark: nil, skipped: 0))

    /// A Research session paused by a failed fetch or a conflicting export counts once; an idle, waiting or stopped one adds nothing.
    @Test func researchPauseCountsOnce() async {
        for conflicting in [false, true] {
            let older = ResearchSnapshot(exportedAt: Self.reviewed.exportedAt - 60, content: Self.reviewed.content)
            let session = ResearchPolling(authorized: { true }, fetch: { _ in
                if conflicting { return older }
                throw ResearchSnapshot.Failure.invalid
            })
            let opened = Self.reviewed.exportedAt
            #expect(WorkspaceHealthIssues(research: session, at: opened).total == 0)
            session.start(address: "https://example.org/research.json", reviewed: Self.reviewed, now: opened)
            session.tick(opened + 60)
            #expect(WorkspaceHealthIssues(research: session, at: opened).total == 0, "Waiting for the next check is not a fault")
            session.tick(opened + 3_600)
            await session.currentCheck?.value
            #expect(session.paused == (conflicting ? .inconsistent : .failed))
            let issues = WorkspaceHealthIssues(research: session, at: opened)
            #expect(issues.research == 1 && issues.total == 1 && issues.archives.isEmpty)
            #expect(issues.summary(false) == "1 issue · Research 1")
            #expect(issues.summary(true) == "1 项异常 · 研究 1")
            session.stop()
            #expect(WorkspaceHealthIssues(research: session, at: opened) == WorkspaceHealthIssues(at: opened))
        }
    }

    /// Provider and calendar storage stops count once as the Earnings calendar, never as a local store; a removed target or
    /// a manual stop adds nothing. The calendar file in the temporary folder is never created.
    @Test func earningsHaltCountsOnlyProviderAndStorage() async {
        let file = FileManager.default.temporaryDirectory.appending(path: "sidegleam-health-\(UUID().uuidString)/earnings.json")
        let now = Self.reviewed.exportedAt
        var watched = ["DEMO.A"]
        func session(_ error: EarningsFetchError) -> EarningsPolling {
            EarningsPolling(watched: { watched }, authorized: { true }, readKey: { "fixture" }, fetch: { _, _ in throw error })
        }
        // An unloaded calendar stops the set at once for storage.
        let storage = session(.network)
        storage.start(["DEMO.A"], calendar: EarningsStore(fileURL: file), now: now)
        #expect(storage.halt == .storage)
        let stored = WorkspaceHealthIssues(earnings: storage, at: now)
        #expect(stored.earnings == 1 && stored.total == 1 && stored.archives.isEmpty)
        #expect(stored.summary(false) == "1 issue · Earnings calendar 1")
        #expect(stored.summary(true) == "1 项异常 · 财报日历 1")
        storage.stop()
        #expect(WorkspaceHealthIssues(earnings: storage, at: now).total == 0, "A manual stop is not a fault")

        let calendar = EarningsStore(fileURL: file)
        calendar.load()
        let provider = session(.rateLimited)
        provider.start(["DEMO.A"], calendar: calendar, now: now)
        #expect(provider.active && WorkspaceHealthIssues(earnings: provider, at: now).total == 0, "A running batch is not a fault")
        await provider.waitForBatch()
        #expect(provider.halt == .provider(.rateLimited))
        #expect(WorkspaceHealthIssues(earnings: provider, at: now).earnings == 1)

        let removed = session(.network)
        removed.start(["DEMO.A"], calendar: calendar, now: now)
        watched = []
        removed.validate()
        #expect(removed.halt == .removed)
        #expect(WorkspaceHealthIssues(earnings: removed, at: now).total == 0, "A removed target is not a fault")
        #expect(!FileManager.default.fileExists(atPath: file.path))

        // Both checks together with an unhealthy summary line.
        let research = ResearchPolling(authorized: { true }, fetch: { _ in throw ResearchSnapshot.Failure.invalid })
        research.start(address: "https://example.org/research.json", reviewed: Self.reviewed, now: now)
        research.tick(now + 3_600)
        await research.currentCheck?.value
        let both = WorkspaceHealthIssues(research: research, earnings: provider, at: now)
        #expect(both.summary(false) == "2 issues · Research 1 · Earnings calendar 1")
        #expect(both.summary(true) == "2 项异常 · 研究 1 · 财报日历 1")
    }
}
