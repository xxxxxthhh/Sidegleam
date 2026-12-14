import Foundation
import Testing
@testable import Sidegleam

@MainActor struct IndicatorTests {
    @Test func manualFormatSurvivesReloadAndQuickUnitChanges() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let list = Watchlist(file: file, key: { nil })
        try list.replace([Position(symbol: "^SAMPLE", shares: 0)])
        let format = try #require(IndicatorFormat(name: "  Local yield  ", unit: .basisPoints, decimals: 3))
        try list.setIndicator("^SAMPLE", unit: .basisPoints, format: format)
        let restored = Watchlist(file: file, key: { nil })
        #expect(restored.indicatorFormats["^SAMPLE"] == format)
        #expect(restored.indicators == ["^SAMPLE"])
        try restored.setIndicator("^SAMPLE", unit: .points)
        let changed = try #require(restored.indicatorFormats["^SAMPLE"])
        #expect(changed.name == "Local yield" && changed.unit == .points && changed.decimals == 3)
        #expect(IndicatorFormat(name: "x\u{202e}", unit: .percent, decimals: 2) == nil)
        #expect(IndicatorFormat(name: "", unit: .points, decimals: 9) == nil)
        #expect(throws: PositionFile.Issue.invalid) { try restored.setIndicator("^SAMPLE", unit: .percent, format: format) }
        try restored.replace([])
        #expect(throws: PositionFile.Issue.invalid) { try restored.setIndicator("^SAMPLE", unit: .basisPoints, format: format) }
        #expect(restored.indicators.isEmpty && restored.indicatorFormats.isEmpty)
    }

    @Test func indicatorMetadataSurvivesReloadAndDeletionPrunesIt() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = Watchlist(file: file, key: { nil })
        let items = [Position(symbol: "ABC", shares: -1, cost: 11), Position(symbol: "^SAMPLE", shares: 0)]
        try model.replace(items)
        try model.setIndicator("^SAMPLE", unit: .points)
        try model.setIndicator("ABC", unit: .percent)
        let restored = Watchlist(file: file, key: { nil })
        #expect(restored.indicators == ["ABC", "^SAMPLE"])
        #expect(restored.positions == items)
        #expect(restored.indicatorUnits["^SAMPLE"] == .points)
        #expect(throws: PositionFile.Issue.invalid) { try restored.setIndicator("OTHER", unit: .points) }
        try restored.replace([items[1]])
        #expect(restored.indicators == ["^SAMPLE"])
        try restored.setIndicator("^SAMPLE", unit: nil)
        #expect(Watchlist(file: file, key: { nil }).indicators.isEmpty)
    }
}
