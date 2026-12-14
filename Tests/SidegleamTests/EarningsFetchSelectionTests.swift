import XCTest
@testable import Sidegleam

final class EarningsFetchSelectionTests: XCTestCase {
    private let watch = ["ALTO", "BAY", "alto", "COVE", "DALE:NASDAQ", "EMBR", "FERN", "GLEN", "HARB", "IRIS", "JUNO:NYSE", "KEEL", "LUMA", "BAY"]

    func testDefaultsToFirstEightOfDeduplicatedWatchlist() {
        let selection = EarningsFetchSelection(watch: watch)
        XCTAssertEqual(selection.options.count, 12)
        XCTAssertEqual(selection.targets, ["ALTO", "BAY", "COVE", "DALE:NASDAQ", "EMBR", "FERN", "GLEN", "HARB"])
        XCTAssertTrue(selection.isDefault && selection.full)
    }

    func testLateSymbolsKeepWatchlistOrderAndLimitStillAllowsUnchecking() {
        var selection = EarningsFetchSelection(watch: watch)
        selection.toggle("LUMA")
        XCTAssertFalse(selection.picked.contains("LUMA"), "a ninth symbol is refused")
        selection.toggle("BAY")
        XCTAssertFalse(selection.full)
        selection.toggle("LUMA")
        selection.toggle("ALTO")
        selection.toggle("IRIS")
        XCTAssertEqual(selection.targets, ["COVE", "DALE:NASDAQ", "EMBR", "FERN", "GLEN", "HARB", "IRIS", "LUMA"])
        XCTAssertEqual(selection.confirmed(watch: watch, authorized: true), selection.targets)
        XCTAssertNil(selection.confirmed(watch: watch, authorized: false))
        selection.clear()
        XCTAssertNil(selection.confirmed(watch: watch, authorized: true))
        selection.restoreDefault()
        XCTAssertTrue(selection.isDefault)
    }

    func testRemovedSymbolBlocksUntilUncheckedAndNewSymbolsAreNotAdded() {
        var selection = EarningsFetchSelection(watch: watch, picked: ["BAY", "KEEL", "NOPE"])
        XCTAssertEqual(selection.targets, ["BAY", "KEEL"])
        let shrunk = watch.filter { $0 != "KEEL" } + ["NEWX"]
        XCTAssertNil(selection.confirmed(watch: shrunk, authorized: true))
        selection.update(watch: shrunk)
        XCTAssertEqual(selection.missing, ["KEEL"])
        XCTAssertTrue(selection.canToggle("KEEL"))
        selection.toggle("KEEL")
        XCTAssertEqual(selection.missing, [])
        XCTAssertFalse(selection.picked.contains("NEWX"))
        XCTAssertEqual(selection.confirmed(watch: shrunk, authorized: true), ["BAY"])
    }

    func testReorderNotYetShownIsDetectable() {
        let selection = EarningsFetchSelection(watch: watch, picked: ["BAY", "IRIS"])
        let reordered = ["IRIS"] + watch.filter { $0 != "IRIS" }
        XCTAssertEqual(selection.confirmed(watch: reordered, authorized: true), ["IRIS", "BAY"])
        XCTAssertNotEqual(selection.confirmed(watch: reordered, authorized: true), selection.targets)
    }

    func testRetryKeepsBatchOrderOnlyShrinksAndNeverFallsBackToWatchlist() {
        var selection = EarningsFetchSelection(watch: watch, retry: ["HARB", "NOPE", "DALE:NASDAQ", "BAY"])
        XCTAssertTrue(selection.isRetry)
        XCTAssertEqual(selection.options, ["HARB", "DALE:NASDAQ", "BAY"], "batch order, watchlist members only")
        XCTAssertEqual(selection.confirmed(watch: watch, authorized: true), ["HARB", "DALE:NASDAQ", "BAY"])
        selection.toggle("DALE:NASDAQ")
        selection.toggle("IRIS")
        XCTAssertEqual(selection.targets, ["HARB", "BAY"], "outside symbols cannot be added")
        let without = watch.filter { $0 != "DALE:NASDAQ" && $0 != "HARB" }
        XCTAssertNil(selection.confirmed(watch: without, authorized: true), "a checked symbol that left blocks the retry")
        selection.update(watch: without)
        selection.update(watch: watch)
        XCTAssertEqual(selection.options, ["BAY"], "removed symbols do not return")
        XCTAssertEqual(selection.missing, ["HARB"])
        selection.toggle("HARB")
        XCTAssertEqual(selection.confirmed(watch: watch, authorized: true), ["BAY"])
        XCTAssertFalse(selection.picked.contains("DALE:NASDAQ"), "an unchecked symbol is not checked again")
        var empty = EarningsFetchSelection(watch: watch, retry: [])
        empty.restoreDefault()
        XCTAssertEqual(empty.options, [])
        XCTAssertNil(empty.confirmed(watch: watch, authorized: true))
    }

    func testLocalSearchMatchesSymbolOrName() {
        XCTAssertTrue(EarningsFetchSelection.matches("DALE:NASDAQ", name: nil, query: " dale "))
        XCTAssertTrue(EarningsFetchSelection.matches("IRIS", name: "虹膜医疗", query: "医疗"))
        XCTAssertTrue(EarningsFetchSelection.matches("IRIS", name: nil, query: ""))
        XCTAssertFalse(EarningsFetchSelection.matches("BAY", name: "Bay Foods", query: "luma"))
    }
}
