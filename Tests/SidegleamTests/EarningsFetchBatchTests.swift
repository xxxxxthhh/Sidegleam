import XCTest
@testable import Sidegleam

/// Manual Twelve Data batch: synthetic replies only, temporary calendar files, no network.
@MainActor
final class EarningsFetchBatchTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_780_000_000)
    private let today = "2026-05-28"

    private func temporary() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent("earnings.json")
    }

    private func row(_ symbol: String, _ day: String, eps: Double, source: EarningsSource = .twelveData) -> EarningsEvent {
        EarningsEvent(symbol: symbol, day: day, session: .afterClose, epsEstimate: eps, source: source, updatedAt: now)
    }

    private nonisolated static func reply(_ symbol: String, rows: String) -> String {
        #"{"status":"ok","meta":{"symbol":"\#(symbol)","currency":"USD"},"earnings":[\#(rows)]}"#
    }

    func testRetryTargetsOfferOnlyFailedAndUnrequestedWatchlistSymbolsInBatchOrder() {
        let targets = ["A", "B", "C", "D", "E", "F", "G"]
        let items: [EarningsFetchReport.Item] = [
            .init(symbol: "A", result: .saved(EarningsMergeSummary())), .init(symbol: "B", result: .failed(.notFound)),
            .init(symbol: "C", result: .empty), .init(symbol: "D", result: .failed(.server(502))), .init(symbol: "E", result: .failed(.rateLimited))
        ]
        let provider = EarningsFetchReport(targets: targets, items: items, stop: .provider, unrequested: ["F", "G"])
        XCTAssertEqual(provider.retryTargets(watch: ["G", "F", "E", "D", "C", "B", "A"]), ["B", "D", "E", "F", "G"], "batch order, not watchlist order")
        XCTAssertEqual(provider.retryTargets(watch: ["A", "B", "c", "E", "G"]), ["B", "E", "G"], "only symbols still watched")
        let finished = EarningsFetchReport(targets: ["A", "B", "C"], items: [.init(symbol: "A", result: .failed(.malformed)),
                                                                          .init(symbol: "B", result: .empty), .init(symbol: "C", result: .saved(EarningsMergeSummary()))])
        XCTAssertEqual(finished.retryTargets(watch: ["A", "B", "C"]), ["A"])
        for stop in [EarningsFetchReport.Stop.access, .cancelled, .storage] {
            let stopped = EarningsFetchReport(targets: ["A", "B", "C"], items: [.init(symbol: "A", result: .failed(.notFound)),
                                                                             .init(symbol: "B", result: stop == .storage ? .unsaved(EarningsMergeSummary()) : .discarded)],
                                              stop: stop, unrequested: ["C"])
            XCTAssertEqual(stopped.retryTargets(watch: ["A", "B", "C"]), [], "\(stop) offers no retry")
        }
    }

    func testEmptyReplyWritesNothingAndContinues() async throws {
        let url = temporary()
        var commits = 0
        let store = EarningsStore(fileURL: url, onCommit: { _, _ in commits += 1 })
        store.load()
        store.merge([row("EMPTY", "2026-06-10", eps: 1.5, source: .manual)], now: now)
        XCTAssertEqual(commits, 1)
        let before = try Data(contentsOf: url)
        // The real provider parser turns `earnings: []` into no rows.
        let provider = TwelveDataEarnings(client: WebClient { request in
            let symbol = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!.first(where: { $0.name == "symbol" })!.value!
            let rows = symbol == "EMPTY" ? "" : #"{"date":"2026-06-12","time":"After Hours","eps_estimate":"2.05","eps_actual":null}"#
            return (Data(Self.reply(symbol, rows: rows).utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
        var calls: [String] = []
        let report = await EarningsFetchBatch.run(["EMPTY"], store: store, today: today, now: now, allowed: { true }) { symbol in
            calls.append(symbol)
            return try await provider.fetch(symbol: symbol, key: "fixture", now: self.now)
        }
        XCTAssertEqual(report.items, [.init(symbol: "EMPTY", result: .empty)])
        XCTAssertEqual(commits, 1, "an empty reply must not commit")
        XCTAssertEqual(try Data(contentsOf: url), before)
        XCTAssertEqual(store.events.map(\.id), ["EMPTY|2026-06-10"])
        XCTAssertFalse(report.isError)
        XCTAssertTrue(report.saved.isEmpty)

        let next = await EarningsFetchBatch.run(["EMPTY", "FULL"], store: store, today: today, now: now, allowed: { true }) { symbol in
            calls.append(symbol)
            return try await provider.fetch(symbol: symbol, key: "fixture", now: self.now)
        }
        XCTAssertEqual(calls, ["EMPTY", "EMPTY", "FULL"])
        XCTAssertEqual(next.saved, ["FULL"])
        XCTAssertEqual(next.empty, ["EMPTY"])
        XCTAssertEqual(next.total.added, 1)
        XCTAssertEqual(commits, 2)
        XCTAssertTrue(next.summary(chinese: false).contains("No data, existing entries kept: EMPTY."))
        XCTAssertTrue(next.summary(chinese: true).contains("无数据（保留原有记录）：EMPTY。"))
    }

    func testSymbolFailuresContinueAndRepeatingErrorStops() async {
        let store = EarningsStore(fileURL: temporary())
        store.load()
        let script: [String: EarningsFetchError] = ["BAD": .notFound, "ODD": .malformed, "SRV": .server(502), "LIMIT": .rateLimited]
        var calls: [String] = []
        let targets = ["OK1", "BAD", "ODD", "SRV", "OK2", "LIMIT", "LATE", "LAST"]
        let report = await EarningsFetchBatch.run(targets, store: store, today: today, now: now, allowed: { true }) { symbol in
            calls.append(symbol)
            if let error = script[symbol] { throw error }
            return [self.row(symbol, "2026-06-15", eps: 1)]
        }
        XCTAssertEqual(calls, Array(targets.prefix(6)))
        XCTAssertEqual(report.saved, ["OK1", "OK2"])
        XCTAssertEqual(report.stop, .provider)
        XCTAssertEqual(report.unrequested, ["LATE", "LAST"])
        XCTAssertEqual(report.items.map(\.symbol), Array(targets.prefix(6)))
        let failures = report.items.compactMap { item -> EarningsFetchError? in
            if case .failed(let error) = item.result { return error }
            return nil
        }
        XCTAssertEqual(failures, [.notFound, .malformed, .server(502), .rateLimited])
        XCTAssertTrue(report.isError)
        for chinese in [false, true] {
            let text = report.summary(chinese: chinese)
            // Every failure, the stop and every unrequested symbol appear; the first error does not hide later ones.
            for symbol in ["BAD", "ODD", "SRV", "LIMIT", "LATE", "LAST"] { XCTAssertTrue(text.contains(symbol), text) }
            for error in [EarningsFetchError.notFound, .malformed, .server(502), .rateLimited] {
                XCTAssertTrue(text.contains(error.message(chinese: chinese)), text)
            }
            XCTAssertLessThanOrEqual(text.split(separator: "\n").count, 8)
        }
        XCTAssertTrue(report.summary(chinese: false).hasPrefix("Twelve Data: saved 2 of 8 symbols (2 new,"))
        XCTAssertTrue(report.summary(chinese: true).hasPrefix("Twelve Data：已保存 2/8 个代码（新增 2，"))
        XCTAssertTrue(report.summary(chinese: false).contains("Not requested: LATE, LAST."))
        XCTAssertTrue(report.summary(chinese: true).contains("未请求：LATE、LAST。"))
    }

    func testUnsavedWriteStopsWithoutCountingAsSaved() async throws {
        // The calendar folder sits under a regular file, so the write fails after the change is applied in memory.
        let blocker = temporary().deletingLastPathComponent()
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: true)
        let file = blocker.appendingPathComponent("not-a-folder")
        try Data("x".utf8).write(to: file)
        var commits = 0
        let store = EarningsStore(fileURL: file.appendingPathComponent("earnings.json"), onCommit: { _, _ in commits += 1 })
        store.load()
        var calls: [String] = []
        let report = await EarningsFetchBatch.run(["ABC", "DEF"], store: store, today: today, now: now, allowed: { true }) { symbol in
            calls.append(symbol)
            return [self.row(symbol, "2026-06-15", eps: 1)]
        }
        XCTAssertEqual(calls, ["ABC"])
        XCTAssertEqual(report.stop, .storage)
        XCTAssertEqual(report.unrequested, ["DEF"])
        XCTAssertTrue(report.saved.isEmpty)
        XCTAssertEqual(report.total, EarningsMergeSummary())
        guard case .unsaved(let summary) = report.items.last?.result else { return XCTFail("expected an unsaved result") }
        XCTAssertEqual(summary.added, 1)
        // Same in-memory semantics as a failed local edit: kept until the app closes, no commit callback.
        XCTAssertTrue(store.storageFailed)
        XCTAssertEqual(store.events.map(\.symbol), ["ABC"])
        XCTAssertEqual(commits, 0)
        XCTAssertTrue(report.summary(chinese: false).contains("Stopped at ABC: the calendar could not be saved to this Mac"))
        XCTAssertTrue(report.summary(chinese: true).contains("在 ABC 停止：日历无法保存到本机"))
    }

    func testAccessAndCancellationBoundaries() async {
        let store = EarningsStore(fileURL: temporary())
        store.load()
        var allowed = true
        var calls: [String] = []
        // Access ends while the first reply is in flight: it is not written and nothing more is sent.
        let report = await EarningsFetchBatch.run(["ABC", "DEF", "GHI"], store: store, today: today, now: now, allowed: { allowed }) { symbol in
            calls.append(symbol)
            allowed = false
            return [self.row(symbol, "2026-06-15", eps: 1)]
        }
        XCTAssertEqual(calls, ["ABC"])
        XCTAssertEqual(report.items, [.init(symbol: "ABC", result: .discarded)])
        XCTAssertEqual(report.stop, .access)
        XCTAssertEqual(report.unrequested, ["DEF", "GHI"])
        XCTAssertTrue(store.events.isEmpty)

        let refused = await EarningsFetchBatch.run(["ABC"], store: store, today: today, now: now, allowed: { false }) { symbol in
            calls.append(symbol)
            return []
        }
        XCTAssertEqual(calls, ["ABC"])
        XCTAssertEqual(refused.unrequested, ["ABC"])
        XCTAssertEqual(refused.summary(chinese: false), "Twelve Data: saved 0 of 1 symbol (0 new, 0 updated, 0 estimate revisions).\nStopped: Personal access ended.\nNot requested: ABC.")

        let day = today, at = now
        let task = Task { @MainActor in
            await EarningsFetchBatch.run(["ABC", "DEF"], store: store, today: day, now: at, allowed: { true }) { symbol in
                withUnsafeCurrentTask { $0?.cancel() }
                return [EarningsEvent(symbol: symbol, day: "2026-06-15", epsEstimate: 1, source: .twelveData, updatedAt: at)]
            }
        }
        let cancelled = await task.value
        XCTAssertEqual(cancelled.items, [.init(symbol: "ABC", result: .discarded)])
        XCTAssertEqual(cancelled.stop, .cancelled)
        XCTAssertEqual(cancelled.unrequested, ["DEF"])
        XCTAssertTrue(store.events.isEmpty)
    }

    func testMismatchedRowsAreNotWritten() async {
        let store = EarningsStore(fileURL: temporary())
        store.load()
        let report = await EarningsFetchBatch.run(["ABC"], store: store, today: today, now: now, allowed: { true }) { _ in
            [self.row("XYZ", "2026-06-15", eps: 1)]
        }
        XCTAssertEqual(report.items, [.init(symbol: "ABC", result: .failed(.malformed))])
        XCTAssertNil(report.stop)
        XCTAssertTrue(store.events.isEmpty)
    }
}
