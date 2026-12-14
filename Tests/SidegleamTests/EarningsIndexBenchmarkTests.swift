import Foundation
import Testing
@testable import Sidegleam

// Synthetic fixtures only: invented listings and closes, no network. Asia/Tokyo (JPX) 2026: 4/29 (Showa Day) is a
// listed closure and the first day of Golden Week, so a report published then reads 4/28 close → 4/30 close. ^N225
// is a stored Markets series in index points with a confirmed index type; its JPY label is the provider's, not a price.
private let zone = "Asia/Tokyo"
private let fetched = EarningsMoment(day: "2026-04-30", time: "15:45", zone: zone).instant!
private let now = EarningsMoment(day: "2026-04-30", time: "16:00", zone: zone).instant!
private let window = EarningsImpact.Window(baseDay: "2026-04-28", endDay: "2026-04-30", timezone: zone)
private let days = ["2026-04-27", "2026-04-28", "2026-04-29", "2026-04-30"]

private func series(_ symbol: String, _ closes: [Double], type: String? = nil, key: String? = nil) -> QuoteHistory {
    QuoteHistory(symbol: key ?? symbol, currency: "JPY", timezone: zone,
                 bars: zip(days, closes).map { DailyPrice(day: $0, close: $1) }, fetchedAt: fetched, instrumentType: type)
}
private let report = EarningsEvent(symbol: "DEMO.T", day: "2026-04-29", reportedTime: EarningsMoment(day: "2026-04-29", time: "10:00", zone: zone),
                                   currency: "JPY", epsEstimate: 85, epsActual: 92, updatedAt: now)
private let listings = ["DEMO.T": series("DEMO.T", [1980, 2000, 2000, 2120]), "PEER.T": series("PEER.T", [1490, 1500, 1500, 1530]),
                        "PEER2.T": series("PEER2.T", [805, 800, 800, 788])]
private let nikkei = series("^N225", [37_900, 38_000, 38_000, 38_380], type: "Index")

private func book(_ benchmark: String?) -> EarningsImpactBook {
    var book = EarningsImpactBook()
    book.addGroup(name: "Tokyo makers", id: "tokyo")
    for symbol in ["DEMO.T", "PEER.T", "PEER2.T"] { book.add(symbol: symbol, to: "tokyo") }
    book.setBenchmark(benchmark)
    return book
}

private func observe(_ quotes: [String: QuoteHistory], _ book: EarningsImpactBook) -> EarningsImpact.Observation? {
    guard case let .observation(o) = EarningsImpact.observation(for: report, events: [report], quotes: quotes, book: book, now: now) else { return nil }
    return o
}

struct EarningsIndexBenchmarkTests {
    @Test func benchmarkRuleAcceptsOnlySavableIndexCodes() {
        for (raw, expected) in [(" ^n225 ", "^N225"), ("^GSPC", "^GSPC"), ("^n225:jpx", "^N225:JPX"), ("^STOXX50E", "^STOXX50E"),
                                (" bench ", "BENCH"), ("7203.t", "7203.T")] {
            #expect(EarningsImpactBook.cleanBenchmark(raw) == expected, "\(raw)")
        }
        for raw in ["", "  ", "^", "^^N225", "^N^225", "^ N225", "^EUR/USD", "EUR/USD", "^N225=F", "^-N225", "no good!"] {
            #expect(EarningsImpactBook.cleanBenchmark(raw) == nil, "\(raw)")
        }
        // The calendar and group rule is unchanged: an index is never a company or a peer member.
        #expect(EarningsCodec.cleanSymbol("^N225") == nil)
        var peers = book(nil)
        let added = peers.add(symbol: "^N225", to: "tokyo")
        #expect(!added)
        peers.setRelated("tokyo", for: "^N225", on: true)
        #expect(peers.related.isEmpty)
        #expect(EarningsImpact.keyed(["^N225": nikkei, "PEER.T": listings["PEER.T"]!]).keys.sorted() == ["PEER.T"])
    }

    @MainActor @Test func chosenIndexIsSavedReloadedAndComparedInTheSameWindow() throws {
        // Menu candidates: exact ^ codes with a confirmed index type only. A same-code listing, an unclassified or
        // relabelled series and a lower-case key are not offered.
        let stored = listings.merging(["^N225": nikkei, "N225": series("N225", [1, 1, 1, 1]),
                                       "^TOPX": series("^TOPX", [1, 1, 1, 1], type: "Common Stock"),
                                       "^HSI": series("^HSI", [1, 1, 1, 1], type: "Index", key: "HSI"),
                                       "^n100": series("^n100", [1, 1, 1, 1], type: "Index")]) { a, _ in a }
        let indices = EarningsImpact.indexBenchmarks(stored)
        #expect(indices.keys.sorted() == ["^N225"])

        let dir = FileManager.default.temporaryDirectory.appending(path: "sidegleam-index-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = EarningsImpactStore.fileURL(beside: dir.appending(path: "earnings.json"))
        let store = EarningsImpactStore(fileURL: url)
        store.load()
        store.update { $0 = book(nil) }
        let choice = try #require(indices.keys.first)
        store.update { $0.setBenchmark(choice) }
        #expect(!store.storageFailed)
        #expect(String(decoding: try Data(contentsOf: url), as: UTF8.self).contains("\"benchmark\" : \"^N225\""))
        let reloaded = EarningsImpactStore(fileURL: url)
        reloaded.load()
        #expect(reloaded.book == store.book)
        #expect(reloaded.book.benchmark == "^N225")
        #expect(try EarningsImpactBook.decode(reloaded.book.encoded()).benchmark == "^N225")

        let quotes = EarningsImpact.keyed(stored).merging(indices) { a, _ in a }
        let o = try #require(observe(quotes, reloaded.book))
        #expect(o.window == window)
        #expect(o.benchmarkSymbol == "^N225")
        #expect(o.benchmarkIssue == nil)
        #expect(o.benchmark == .value(baseDay: "2026-04-28", base: 38_000, endDay: "2026-04-30", end: 38_380))
        let group = try #require(o.groups.first)
        #expect(group.members.map(\.symbol) == ["DEMO.T", "PEER.T", "PEER2.T"])
        let excess = group.members.compactMap(\.excess)
        #expect(excess.count == 3)
        for (value, expected) in zip(excess, [5.0, 1.0, -2.5]) { #expect(abs(value - expected) < 1e-9) }
        #expect(abs((group.all.excessMedian ?? 0) - 1) < 1e-9)
        #expect(EarningsImpact.points(group.all.excessMedian, chinese: true) == "+1.0 个百分点")
        #expect(EarningsImpact.percent(o.benchmark?.change) == "+1.0%")
        let windows = EarningsImpact.peerWindows([report], quotes: quotes, book: reloaded.book, now: now)
        #expect(windows.first?.label(chinese: false) == "2026-04-28 → 2026-04-30 · Asia/Tokyo")
        #expect(nikkei.displayUnit(chinese: false) == "pts")
    }

    @Test func missingOrMismatchedIndexIsExplainedAndKeepsTheOwnReturn() throws {
        let saved = book("^N225")
        let own = EarningsImpact.reaction(report, history: listings["DEMO.T"], now: now)
        #expect(own == .value(baseDay: "2026-04-28", base: 2000, endDay: "2026-04-30", end: 2120))
        let cases: [(String, [String: QuoteHistory], EarningsImpact.BenchmarkIssue)] = [
            ("missing", [:], .missing),
            ("same-code listing", ["N225": series("N225", [1, 1, 1, 1])], .missing),
            ("unclassified", ["^N225": series("^N225", [37_900, 38_000, 38_000, 38_380])], .notIndex),
            ("relabelled", ["^N225": series("^N225", [37_900, 38_000, 38_000, 38_380], type: "Index", key: "N225")], .wrongListing),
        ]
        for (label, extra, issue) in cases {
            let o = try #require(observe(listings.merging(extra) { a, _ in a }, saved), "\(label)")
            #expect(o.benchmarkIssue == issue, "\(label)")
            #expect(o.benchmarkSymbol == nil && o.benchmark == nil, "\(label)")
            #expect(o.window == window, "\(label)")
            #expect(o.groups.first?.members.first?.move == own, "\(label)")
            #expect(o.groups.first?.members.allSatisfy { $0.excess == nil } == true, "\(label)")
        }
        // A confirmed index that lacks the 4/30 close blocks only the comparison; the reporter's return stays shown.
        let short = series("^N225", [37_900, 38_000, 38_000], type: "Index")
        let quotes = listings.merging(["^N225": short]) { a, _ in a }
        guard case let .unavailable(reason) = EarningsImpact.observation(for: report, events: [report], quotes: quotes, book: saved, now: now) else {
            Issue.record("expected the index to block the window"); return
        }
        #expect(reason == .needsRefresh)
        #expect(EarningsImpact.blockedBenchmark(report, quotes: quotes, benchmark: saved.benchmark, now: now, reason: reason) == "^N225")
        #expect(EarningsImpact.reaction(report, history: quotes["DEMO.T"], now: now) == own)
    }

    @MainActor @Test func indexBenchmarkStaysOutOfRequestScopes() {
        let saved = book("^N225")
        let watch: Set<String> = ["^N225", "DEMO.T", "PEER.T", "PEER2.T"]
        // The index alone needs a refresh: no review list, no request offer. Markets remains the place to refresh it.
        let short = series("^N225", [37_900, 38_000, 38_000], type: "Index")
        #expect(EarningsPeerPrices.plan(report, book: saved, watch: watch, quotes: listings.merging(["^N225": short]) { a, _ in a }, now: now) == nil)
        // With the index complete, only a missing listing is offered; the index never becomes a request item.
        var quotes = listings.merging(["^N225": nikkei]) { a, _ in a }
        quotes["PEER2.T"] = nil
        let plan = EarningsPeerPrices.plan(report, book: saved, watch: watch, quotes: quotes, now: now)
        #expect(plan?.window == window)
        #expect(plan?.items.map(\.id) == ["PEER2.T"])
        #expect(plan?.items.contains { $0.benchmark } == false)
        var indexReport = report
        indexReport.symbol = "^N225"
        #expect(!EarningsCloseRefresh.eligible(indexReport, history: nikkei, now: now))
    }

    /// The earnings-index preview checks its own fixture (4/28 → 4/30, +6.0%, ^N225 +1.0%, +1.0 pp) when built.
    @MainActor @Test func indexPreviewFixtureHolds() throws {
        for chinese in [false, true] {
            let dir = FileManager.default.temporaryDirectory.appending(path: "sidegleam-index-preview-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: dir) }
            #expect(PreviewPages.names.contains("earnings-index"))
            _ = try PreviewPages(folder: dir, chinese: chinese).view("earnings-index")
        }
    }

    @Test func listingBenchmarkKeepsItsRule() throws {
        let bench = series("BENCH.T", [990, 1000, 1000, 1010])
        var saved = book(" bench.t ")
        #expect(saved.benchmark == "BENCH.T")
        // A listing needs no index type; its comparison is unchanged.
        #expect(EarningsImpact.benchmarkHistory(["BENCH.T": bench], "BENCH.T", now: now) != nil)
        let o = try #require(observe(listings.merging(["BENCH.T": bench]) { a, _ in a }, saved))
        #expect(o.benchmarkSymbol == "BENCH.T")
        #expect(abs((o.benchmark?.change ?? 0) - 0.01) < 1e-9)
        saved.setBenchmark(nil)
        #expect(saved.benchmark == nil)
        saved.setBenchmark("^^N225")
        #expect(saved.benchmark == nil)
    }
}
