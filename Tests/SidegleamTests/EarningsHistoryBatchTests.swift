import Foundation
import Testing
@testable import Sidegleam

@MainActor struct EarningsHistoryBatchTests {
    typealias Window = EarningsAfterHoursHistory
    let fixture = EarningsHistoryArchiveTests()
    func setup(_ body: (EarningsStore, [String: QuoteHistory], [Window]) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = EarningsStore(fileURL: directory.appending(path: "events.json"))
        store.load()
        var quotes: [String: QuoteHistory] = [:]
        for symbol in ["ABC", "DEF", "GHI"] {
            var event = fixture.row
            event.symbol = symbol
            #expect(store.save(edited: event, replacing: nil, now: fixture.now))
            let h = fixture.prices()
            quotes[symbol] = QuoteHistory(symbol: symbol, currency: h.currency, timezone: h.timezone, bars: h.bars, fetchedAt: h.fetchedAt)
        }
        let windows = EarningsHistoryBatch.missing(store, quotes: quotes, now: fixture.now)
        try #require(windows.count == 3)
        try await body(store, quotes, windows)
    }
    func reading(_ w: Window) -> Window.Observation {
        .init(price: 105, ended: w.end - 1800, complete: false, change: 0.05)
    }
    @Test func exactScopeAndNoRepeat() async throws {
        try await setup { store, quotes, rows in
            let batch = EarningsHistoryBatch()
            var calls: [String] = []
            await batch.run([rows[1], rows[2]], store: store, current: { quotes[$0] }, clock: { fixture.now }, allowed: { true }, readKey: { "fake" }) { item, _ in
                calls.append(item.symbol)
                return reading(item)
            }
            #expect(calls == [rows[1].symbol, rows[2].symbol])
            #expect(batch.results[rows[1].eventID] == .partial)
            #expect(EarningsHistoryBatch.missing(store, quotes: quotes, now: fixture.now) == [rows[0]])
            let invalid = EarningsHistoryBatch()
            await invalid.run([rows[0], rows[0]], store: store, current: { quotes[$0] }, clock: { fixture.now }, allowed: { true }, readKey: { Issue.record("Duplicate batch read the key"); return nil }) { _, _ in throw MarketFailure.invalidData }
            #expect(!invalid.started)
        }
    }
    @Test func cancellationAndLateChanges() async throws {
        try await setup { store, quotes, rows in
            let batch = EarningsHistoryBatch()
            var current = quotes
            await batch.run(rows, store: store, current: { current[$0] }, clock: { fixture.now }, allowed: { true }, readKey: { "fake" }) { item, _ in
                if item == rows[0] { current.removeValue(forKey: item.symbol) }
                if item == rows[1] { store.delete(id: item.eventID) }
                if item == rows[2] { batch.cancel() }
                return reading(item)
            }
            #expect(batch.results.count == 2 && batch.stop == .cancelled)
            #expect(store.historyArchive.count == 0)
        }
    }
    @Test func providerThrottlePreservesProgress() async throws {
        try await setup { store, quotes, rows in
            let batch = EarningsHistoryBatch()
            var count = 0
            await batch.run(rows, store: store, current: { quotes[$0] }, clock: { fixture.now }, allowed: { true }, readKey: { "fake" }) { item, key in
                count += 1
                if count == 1 { return reading(item) }
                return try await item.fetch(key: key, client: WebClient { request in
                    (Data(#"{"status":"error","code":429}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                })
            }
            #expect(count == 2 && batch.stop == .provider)
            #expect(store.historyArchive.count == 1)
        }
    }
}
