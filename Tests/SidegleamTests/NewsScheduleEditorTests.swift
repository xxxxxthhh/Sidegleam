import Foundation
import Testing
@testable import Sidegleam

/// Input validation for the auto-refresh interval editor. Pure draft values and an offline preview only; the store's
/// `updateSchedule` clock and reopen behavior are covered in NewsRankingTests.
struct NewsScheduleEditorTests {
    @Test func defaultsKeepEachFieldOnItsOwnProperty() {
        var draft = NewsScheduleDraft(NewsScheduleSettings(openMinutes: 15, closedMinutes: 90, nightOpenMinutes: 45))
        #expect(draft.open == "15" && draft.closed == "90" && draft.nightOpen == "45")
        #expect(draft.settings == NewsScheduleSettings(openMinutes: 15, closedMinutes: 90, nightOpenMinutes: 45))
        draft.restoreDefaults()
        #expect(draft.open == "30" && draft.closed == "120" && draft.nightOpen == "60")
        let settings = draft.settings
        #expect(settings?.openMinutes == 30 && settings?.closedMinutes == 120 && settings?.nightOpenMinutes == 60)
        #expect(settings == NewsScheduleSettings())
        #expect(NewsScheduleDraft.Field.allCases.map(\.defaultMinutes) == [30, 120, 60])
    }

    @Test func acceptsOnlyWholeMinutesFromOneTo1440() {
        for (text, value) in [("1", 1), ("1440", 1440), (" 45 ", 45), ("030", 30)] {
            #expect(NewsScheduleDraft.minutes(text) == value, "\(text)")
        }
        for text in ["", "  ", "0", "1441", "-5", "+5", "2.5", "1e2", "abc", "30 min", "３０", "٣٠", "99999999999999999999"] {
            #expect(NewsScheduleDraft.minutes(text) == nil, "\(text)")
        }
    }

    @Test func anyInvalidFieldBlocksApplyWithoutFallingBackToTheSavedValue() {
        var draft = NewsScheduleDraft(NewsScheduleSettings(openMinutes: 20, closedMinutes: 100, nightOpenMinutes: 50))
        draft.closed = ""
        #expect(draft.settings == nil)
        #expect(draft.invalidFields == [.closed])
        draft.closed = "1441"
        draft.nightOpen = "x"
        #expect(draft.settings == nil)
        #expect(draft.invalidFields == [.closed, .nightOpen])
        draft.closed = "240"
        draft.nightOpen = "1"
        #expect(draft.invalidFields.isEmpty)
        #expect(draft.settings == NewsScheduleSettings(openMinutes: 20, closedMinutes: 240, nightOpenMinutes: 1))
    }

    @MainActor @Test func bilingualPreviewBuildsOffline() throws {
        #expect(PreviewPages.names.contains("news-schedule"))
        for chinese in [false, true] {
            let dir = FileManager.default.temporaryDirectory.appending(path: "sidegleam-news-schedule-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: dir) }
            _ = try PreviewPages(folder: dir, chinese: chinese).view("news-schedule")
        }
    }
}
