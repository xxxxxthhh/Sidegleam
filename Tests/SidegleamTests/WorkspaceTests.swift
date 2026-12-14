import Foundation
import SwiftUI
import XCTest
@testable import Sidegleam

private actor QuoteProbe {
    var calls = 0
    var symbols: [String] = []
    func respond(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        calls += 1
        symbols.append(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "symbol" }?.value ?? "")
        let payload = #"{"status":"ok","meta":{"symbol":"AAPL","currency":"USD","exchange_timezone":"America/New_York"},"values":[{"datetime":"2025-01-02","close":"125.00"}]}"#
        let status = calls == 1 ? 200 : 429
        return (Data(payload.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Retry-After":"120"])!)
    }
}

final class WorkspaceTests: XCTestCase {
    func testLegacyPreviewIsAllowlistedAndNeverExecutesFields() throws {
        let data = Data(#"{"sessions":[{"stocks":[{"symbol":" aapl ","shares":-2,"cost":110},{"symbol":"SHOP:TSX"}]}],"digest":{"command":"ignored","geminiApiKey":"discard"}}"#.utf8)
        let positions = try PositionFile.preview(data)
        XCTAssertEqual(positions.map(\.symbol), ["AAPL", "SHOP:TSX"])
        XCTAssertEqual(positions.map(\.shares), [-2, 0])
        XCTAssertNil(positions.last?.cost)
        let exported = try JSONEncoder().encode(positions)
        XCTAssertFalse(String(decoding: exported, as: UTF8.self).contains("discard"))
        XCTAssertEqual(try PositionFile.preview(exported), positions)
    }

    func testRejectsAmbiguousAndIncompleteImports() {
        for sample in [#"[{"symbol":"AAPL"},{"symbol":"aapl"}]"#, #"[{"symbol":"BAD?x"}]"#, #"[{"symbol":"ABC","cost":0}]"#, "[]", "{}"] {
            XCTAssertThrowsError(try PositionFile.preview(Data(sample.utf8)))
        }
    }

    func testKeysAreScopedToTheExactAIEndpoint() throws {
        let a = try NewsAISettings.validatedEndpoint("https://a.example/chat")
        let b = try NewsAISettings.validatedEndpoint("https://b.example/chat")
        XCTAssertNotEqual(NewsAISettings.account(for: a), NewsAISettings.account(for: b))
        XCTAssertThrowsError(try NewsAISettings.validatedEndpoint("https://a.example/chat?key=secret"))
    }

    @MainActor func testOfflineGuardPreventsCredentialAndTransportAccess() async throws {
        let probe = QuoteProbe()
        let list = Watchlist(file: nil, client: WebClient(send: { try await probe.respond($0) }), key: {
            XCTFail("No Keychain request in Demo"); return nil
        })
        try list.replace([Position(symbol: "AAPL", shares: 0)])
        await list.refresh(authorized: false)
        let count = await probe.calls
        XCTAssertEqual(count, 0)
        XCTAssertFalse(WorkspaceAccess.shared.enabled)
        do {
            _ = try await WebClient.live.send(URLRequest(url: URL(string: "https://example.invalid")!))
            XCTFail("Live transport must be closed before switching to Personal")
        } catch { XCTAssertEqual((error as? URLError)?.code, .userAuthenticationRequired) }
    }

    @MainActor func testEarningsRequestsOnlyOneDailySeriesAndPreservesResume() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let probe = QuoteProbe()
        let transport = WebClient { try await probe.respond($0) }
        let list = Watchlist(file: file, client: transport, key: { "test" })
        try list.replace([Position(symbol: "AAPL", shares: 0), Position(symbol: "MSFT", shares: 0)])
        await list.refresh(authorized: true)
        XCTAssertEqual(list.status, .rateLimited)
        let blocked = await list.refreshDaily("AAPL", authorized: true)
        XCTAssertEqual(blocked, .rateLimited)
        let single = QuoteProbe()
        let now = EarningsMoment(day: "2026-10-20", time: "17:15", zone: "America/New_York").instant!
        let afterCooldown = max(now, Date() + 180)
        let next = Watchlist(file: file, client: WebClient { request in
            let fields = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            XCTAssertEqual(fields.first { $0.name == "interval" }?.value, "1day")
            XCTAssertFalse(fields.contains { $0.name == "prepost" })
            return try await single.respond(request)
        }, clock: { afterCooldown }, key: { "test" })
        next.configure(RefreshOptions(regular: true, extended: true, night: .overnight))
        let success = await next.refreshDaily("AAPL", authorized: true)
        XCTAssertEqual(success, .saved)
        let requested = await single.symbols
        XCTAssertEqual(requested, ["AAPL"])
        let resumed = Watchlist(file: file, client: transport, clock: { afterCooldown + 120 }, key: { "test" })
        XCTAssertEqual(resumed.quotes["AAPL"]?.fetchedAt.timeIntervalSince1970 ?? 0, afterCooldown.timeIntervalSince1970, accuracy: 1)
        await resumed.refresh(authorized: true)
        let order = await probe.symbols
        XCTAssertEqual(order, ["AAPL", "MSFT", "MSFT"])
    }

    @MainActor func testEarningsDailyRejectsUnauthorizedMissingAndCancelledReads() async throws {
        let probe = QuoteProbe()
        let list = Watchlist(file: nil, client: WebClient { try await probe.respond($0) }, key: { XCTFail("Unexpected credential read"); return nil })
        try list.replace([Position(symbol: "AAPL", shares: 0)])
        _ = await list.refreshDaily("AAPL", authorized: false)
        _ = await list.refreshDaily("MSFT", authorized: true)
        let job = Task { @MainActor in await list.refreshDaily("AAPL", authorized: true) }
        job.cancel()
        let result = await job.value
        XCTAssertEqual(result, .idle)
        let calls = await probe.calls
        XCTAssertEqual(calls, 0)
    }

    @MainActor func testWatchlistRefreshPagesAndUnavailableStates() async throws {
        XCTAssertEqual(SectionID.allCases.filter(\.showsWatchlistRefresh), [.overview, .portfolio, .alerts])
        let list = Watchlist(file: nil, key: { nil })
        func button(preview: Bool = false, access: Bool = true, modal: Bool = false) -> WatchlistRefresh {
            WatchlistRefresh(list: list, chinese: true, preview: preview, authorized: access, modal: modal, action: {})
        }
        XCTAssertFalse(button().enabled)
        try list.replace([Position(symbol: "AAPL", shares: 1), Position(symbol: "MSFT", shares: 0)])
        XCTAssertTrue(button().enabled)
        XCTAssertFalse(button(preview: true).enabled)
        XCTAssertFalse(button(access: false).enabled)
        XCTAssertFalse(button(modal: true).enabled)
        XCTAssertFalse(WatchlistRefresh.allowed(preview: false, authorized: true, modal: false, empty: false, refreshing: true))
        await list.refresh(authorized: true)
        XCTAssertTrue(button().failing)
        XCTAssertTrue(button().help.hasPrefix("请先设置 Twelve Data 密钥"))
        XCTAssertTrue(button().help.contains("全部 2 个自选"))
    }

    @MainActor func testPortfolioRefreshPrioritizesHoldingsAndIncludesWatchOnlySymbols() async throws {
        let probe = QuoteProbe()
        let list = Watchlist(file: nil, client: WebClient { try await probe.respond($0) }, key: { "test" })
        try list.replace([Position(symbol: "MSFT", shares: 0), Position(symbol: "AAPL", shares: 1)])
        let wake = RefreshWake()
        await wake.repeatChecks(interval: .seconds(15)) { dueOnly in
            await list.refresh(authorized: true, dueOnly: dueOnly, visible: ["AAPL"])
            return false
        }
        XCTAssertEqual(list.quotes["AAPL"]?.bars.last?.close, 125)
        XCTAssertEqual(list.status, .rateLimited)
        await list.refresh(authorized: true, visible: ["AAPL"])
        let requests = await probe.symbols
        XCTAssertEqual(requests, ["AAPL", "MSFT"])
    }

    @MainActor func testRateLimitResumesAtDeferredSymbol() async throws {
        let probe = QuoteProbe()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let transport = WebClient(send: { try await probe.respond($0) })
        let list = Watchlist(file: file, client: transport, key: { "demo" })
        try list.replace([Position(symbol: "AAPL", shares: 1), Position(symbol: "MSFT", shares: 0)])
        await list.refresh(authorized: true)
        let next = Watchlist(file: file, client: transport, clock: { Date().addingTimeInterval(121) }, key: { "demo" })
        await next.refresh(authorized: true)
        let requests = await probe.symbols
        XCTAssertEqual(requests, ["AAPL", "MSFT", "MSFT"])
    }

    @MainActor func testRateLimitRetainsDataAndSurvivesRelaunch() async throws {
        let probe = QuoteProbe()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let transport = WebClient(send: { try await probe.respond($0) })
        let list = Watchlist(file: file, client: transport, key: { "demo" })
        try list.replace([Position(symbol: "AAPL", shares: 1)])
        await list.refresh(authorized: true)
        XCTAssertEqual(list.quotes["AAPL"]?.bars.last?.close, 125)
        await list.refresh(authorized: true)
        XCTAssertEqual(list.status, .rateLimited)
        let next = Watchlist(file: file, client: transport, key: { XCTFail("cooldown"); return nil })
        await next.refresh(authorized: true)
        XCTAssertEqual(next.status, .rateLimited)
        XCTAssertEqual(next.quotes["AAPL"]?.bars.last?.close, 125)
        let count = await probe.calls
        XCTAssertEqual(count, 2)
    }

    @MainActor func testCorruptArchivesAreNotOverwritten() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let data = Data("invalid archive".utf8)
        try data.write(to: file)
        let list = Watchlist(file: file)
        XCTAssertThrowsError(try list.replace([]))
        let news = NewsStore(persistence: NewsPersistence(fileURL: file), client: .live)
        news.loadIfNeeded()
        XCTAssertThrowsError(try news.addSource("https://example.invalid/news"))
        XCTAssertTrue(news.sources.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), data)
    }

    func testAppearanceShortcutFollowsSystemLightDarkThenSystem() {
        XCTAssertEqual(AppearanceCycle.next(after: nil), .light)
        XCTAssertEqual(AppearanceCycle.next(after: .light), .dark)
        XCTAssertNil(AppearanceCycle.next(after: .dark))
    }

    // Synthetic display IDs only; nothing here touches NSScreen or a window.
    private let builtIn = DisplayChoice(id: 1, name: "Sample Built-in")
    private let external = DisplayChoice(id: 2, name: "Sample External")

    func testDisplayReturnFallsBackToMainAndReturnsOnSameID() {
        var rule = DisplayReturn()
        rule.choose(external, screens: [1, 2])
        XCTAssertEqual(rule.screensChanged([1], main: 1, fullScreen: false), 1)
        XCTAssertTrue(rule.away)
        XCTAssertNil(rule.screensChanged([1, 5], main: 1, fullScreen: false), "Another display with a new ID is not the target")
        XCTAssertEqual(rule.screensChanged([1, 2, 5], main: 1, fullScreen: false), 2)
        XCTAssertFalse(rule.away)
        XCTAssertEqual(rule.target, external)
        XCTAssertNil(rule.screensChanged([], main: nil, fullScreen: false), "No display to fill while none is attached")
        XCTAssertEqual(rule.screensChanged([1, 2], main: 1, fullScreen: false), 2)
    }

    func testDisplayReturnIgnoresDockArrangementAndUnrelatedDisplays() {
        var rule = DisplayReturn()
        rule.choose(external, screens: [1, 2])
        XCTAssertNil(rule.screensChanged([1, 2], main: 1, fullScreen: false), "Dock, menu bar or arrangement change")
        XCTAssertNil(rule.screensChanged([1, 2, 3], main: 1, fullScreen: false))
        XCTAssertNil(rule.screensChanged([2, 3], main: 2, fullScreen: false), "Primary changed, target still attached")
        XCTAssertNil(rule.screensChanged([1, 2], main: 1, fullScreen: false))
        XCTAssertEqual(rule.screensChanged([1], main: 1, fullScreen: false), 1)
        XCTAssertNil(rule.screensChanged([1, 3], main: 1, fullScreen: false), "No refill while away")
        XCTAssertNil(rule.screensChanged([1], main: 1, fullScreen: false))
        XCTAssertTrue(rule.away)
    }

    func testDisplayReturnRespectsManualDragAndOtherChoice() {
        var dragged = DisplayReturn()
        dragged.choose(external, screens: [1, 2])
        XCTAssertEqual(dragged.screensChanged([1], main: 1, fullScreen: false), 1)
        dragged.forget()
        XCTAssertNil(dragged.target)
        XCTAssertNil(dragged.screensChanged([1, 2], main: 1, fullScreen: false))
        XCTAssertNil(dragged.screensChanged([1], main: 1, fullScreen: false))

        var other = DisplayReturn()
        other.choose(external, screens: [1, 2])
        XCTAssertEqual(other.screensChanged([1], main: 1, fullScreen: false), 1)
        other.choose(builtIn, screens: [1])
        XCTAssertFalse(other.away)
        XCTAssertNil(other.screensChanged([1, 2], main: 1, fullScreen: false), "The old target reconnecting is ignored")
        XCTAssertEqual(other.screensChanged([2], main: 2, fullScreen: false), 2)
        XCTAssertEqual(other.screensChanged([1, 2], main: 1, fullScreen: false), 1)
    }

    func testDisplayReturnNeverMovesInFullScreenOrWithoutChoice() {
        var none = DisplayReturn()
        XCTAssertNil(none.screensChanged([1, 2], main: 1, fullScreen: false))
        XCTAssertNil(none.screensChanged([1], main: 1, fullScreen: false))
        XCTAssertNil(none.target)

        var rule = DisplayReturn()
        rule.choose(external, screens: [1, 2])
        XCTAssertNil(rule.screensChanged([1], main: 1, fullScreen: true))
        XCTAssertTrue(rule.away)
        XCTAssertNil(rule.screensChanged([1, 2], main: 1, fullScreen: true))
        XCTAssertFalse(rule.away)
        XCTAssertEqual(rule.screensChanged([1], main: 1, fullScreen: false), 1)
        XCTAssertNil(rule.screensChanged([1, 3], main: 1, fullScreen: true))
        XCTAssertEqual(rule.screensChanged([1, 2, 3], main: 1, fullScreen: false), 2, "Back in a window after full screen")
    }

    func testDisplayChoicesKeepIDsAndSeparateRepeatedNames() {
        let choices = DisplayChoice.list([(id: 7, name: "Sample Monitor"), (id: 3, name: "Sample Built-in"), (id: 9, name: "Sample Monitor")])
        XCTAssertEqual(choices.map(\.id), [7, 3, 9])
        XCTAssertEqual(choices.map(\.name), ["Sample Monitor (1)", "Sample Built-in", "Sample Monitor (2)"])
    }
}
