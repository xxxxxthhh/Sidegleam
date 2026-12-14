import Foundation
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
        _ = try news.addSource("https://example.invalid/news")
        XCTAssertEqual(try Data(contentsOf: file), data)
    }

    func testAppearanceShortcutFollowsSystemLightDarkThenSystem() {
        XCTAssertEqual(AppearanceCycle.next(after: nil), .light)
        XCTAssertEqual(AppearanceCycle.next(after: .light), .dark)
        XCTAssertNil(AppearanceCycle.next(after: .dark))
    }
}
