import Foundation
import Testing
@testable import Sidegleam

@MainActor struct EarningsMonthsTests {
    @Test func reviewedCoverageForecastCannotConsumeAChangedMonthOrAnotherListing() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("calendar.json")
        let store = EarningsStore(fileURL: file)
        store.load()
        #expect(store.setMonth("2028-02", symbol: "ABC:TSX"))
        #expect(store.setMonth("2028-02", symbol: "ABC"))
        let original = try Data(contentsOf: file)
        let list = EarningsScheduleCoverage(symbols: ["ABC:TSX"], events: [], quotes: [:], today: "2028-01-01", now: .now, months: store.months)
        let row = try #require(list.rows.first)
        let review = try #require(list.forecast(for: row))
        #expect(review.symbol == "ABC:TSX" && review.accepts("2028-02-29"))
        #expect(!review.accepts("2028-02-30") && !review.accepts("2028-03-01"))
        #expect(try Data(contentsOf: file) == original)
        #expect(store.setMonth("2028-03", symbol: review.symbol))
        #expect(!store.resolveMonth(review.month, symbol: review.symbol, day: "2028-02-29", now: .now))
        #expect(store.events.isEmpty && store.months[review.symbol] == "2028-03")
        #expect(store.resolveMonth("2028-03", symbol: review.symbol, day: "2028-03-01", now: .now))
        let reopened = EarningsStore(fileURL: file)
        reopened.load()
        #expect(reopened.months == ["ABC": "2028-02"])
        #expect(reopened.events.map(\.symbol) == ["ABC:TSX"])
    }

    @Test func failedMonthConversionKeepsForecastAndDoesNotPublish() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("calendar.json")
        var callbacks = 0
        let store = EarningsStore(fileURL: file) { _, _ in callbacks += 1 }
        store.load()
        #expect(store.setMonth("2028-02", symbol: "ABC"))
        let backup = root.appendingPathComponent("saved.json")
        try FileManager.default.moveItem(at: file, to: backup)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(!store.resolveMonth("2028-02", symbol: "ABC", day: "2028-02-29", now: .now))
        #expect(store.storageFailed && store.months["ABC"] == "2028-02")
        #expect(store.events.isEmpty && callbacks == 0)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: backup, to: file)
        #expect(store.resolveMonth("2028-02", symbol: "ABC", day: "2028-02-29", now: .now))
        #expect(!store.storageFailed && store.months.isEmpty && callbacks == 1)
    }

    @Test func unknownMonthRoundTripAndPromotion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("calendar.json")
        var callbacks = 0
        let store = EarningsStore(fileURL: file) { _, _ in callbacks += 1 }
        store.load()
        #expect(store.addUndated("ABC:TSX"))
        #expect(store.addUndated("ABC"))
        #expect(!store.addUndated("^INDEX"))
        #expect(!store.addUndated("ABC"))
        let data = try Data(contentsOf: file)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["months"] == nil && json["undated"] as? [String] == ["ABC", "ABC:TSX"])
        let decoded = try EarningsCodec.decode(data, markAs: .imported)
        #expect(decoded.events.isEmpty && decoded.skipped == 0 && callbacks == 0)
        let reopened = EarningsStore(fileURL: file)
        reopened.load()
        #expect(reopened.months == decoded.months && reopened.events.isEmpty)
        let coverage = EarningsScheduleCoverage(symbols: ["ABC:TSX", "DEF"], events: [], quotes: [:], today: "2028-01-01", now: .now, months: reopened.months)
        let row = try #require(coverage.rows.first)
        #expect(row.state == .unknown && coverage.rows.last?.state == .empty && coverage.missing == 2)
        let forecast = try #require(coverage.forecast(for: row))
        #expect(forecast.accepts("2028-02-29") && !forecast.accepts("2028-02-30"))
        #expect(reopened.setMonth("2028-02", symbol: "ABC"))
        #expect(!reopened.addUndated("ABC"))
        #expect(!reopened.resolveMonth(forecast.month, symbol: "ABC", day: "2028-02-29", now: .now))
        #expect(reopened.resolveMonth(forecast.month, symbol: forecast.symbol, day: "2028-02-29", now: .now))
        #expect(reopened.months == ["ABC": "2028-02"] && reopened.events.map(\.symbol) == ["ABC:TSX"])
    }

    @Test func unknownImportsRespectSpecificMonthsAndRejectInvalidDuplicates() throws {
        let data = Data(#"{"events":[],"months":{"ABC":"2028-03"},"undated":["ABC","XYZ","XYZ","^INDEX","BAD SYMBOL"]}"#.utf8)
        let decoded = try EarningsCodec.decode(data)
        #expect(decoded.months == ["ABC": "2028-03", "XYZ": EarningsCodec.unknownMonth])
        #expect(decoded.skipped == 4)
    }

    @Test func isolatedUntilPreciseDay() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("calendar.json")
        var callbacks = 0
        let store = EarningsStore(fileURL: file) { _, _ in callbacks += 1 }
        store.load()
        for bad in ["2028-00", "2028-13", "2028-2", "2028-02-01", " 2028-02"] {
            #expect(!store.setMonth(bad, symbol: "ABC"))
        }
        #expect(store.setMonth("2028-02", symbol: "ABC"))
        #expect(callbacks == 0 && store.events.isEmpty)
        let reloaded = EarningsStore(fileURL: file)
        reloaded.load()
        let coverage = EarningsScheduleCoverage(symbols: ["ABC"], events: reloaded.events, quotes: [:], today: "2028-01-01", now: .now, months: reloaded.months)
        #expect(coverage.missing == 1 && coverage.rows.first?.state == .month)
        #expect(!reloaded.resolveMonth("2028-02", symbol: "ABC", day: "2028-02-30", now: .now))
        #expect(!reloaded.resolveMonth("2028-02", symbol: "ABC", day: "2028-03-01", now: .now))
        #expect(reloaded.resolveMonth("2028-02", symbol: "ABC", day: "2028-02-29", now: .now))
        let final = EarningsStore(fileURL: file)
        final.load()
        #expect(final.months.isEmpty && final.events.map(\.day) == ["2028-02-29"])
        #expect(final.setMonth("2028-02", symbol: "ABC"))
        #expect(!final.resolveMonth("2028-02", symbol: "ABC", day: "2028-02-29", now: .now))
        #expect(final.months.count == 1 && final.events.count == 1)
        final.removeAll()
        #expect(final.months.isEmpty && final.events.isEmpty)
    }

    @Test func importRetainsExistingMonthsAndFiltersInvalidValues() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = EarningsStore(fileURL: dir.appendingPathComponent("calendar.json"))
        store.load()
        #expect(store.setMonth("2027-02", symbol: "ABC"))
        let bytes = try EarningsCodec.encode([], now: .now, months: ["ABC": "2027-03", "ABC:TSX": "2027-04", "DEF": "2027-14", "^IDX": "2027-01"])
        let decoded = try EarningsCodec.decode(bytes, markAs: .imported)
        #expect(decoded.skipped == 2)
        store.merge(import: decoded)
        #expect(store.months == ["ABC": "2027-02", "ABC:TSX": "2027-04"])
        #expect(store.setMonth(nil, symbol: "ABC"))
        #expect(store.months == ["ABC:TSX": "2027-04"])
    }
}
