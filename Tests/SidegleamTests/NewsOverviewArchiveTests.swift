import Foundation
import Testing
@testable import Sidegleam

@MainActor struct NewsOverviewArchiveTests {
    @Test func overviewCoverageSurvivesReloadAndDistinguishesEqualText() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = NewsOverviewArchive(newsURL: folder.appendingPathComponent("news.json"))
        let now = Date()
        func input(_ ids: [String]) -> NewsOverview {
            let events = ids.map { id in
                NewsRankedEvent(id: id, batchID: "b", title: id, importance: id == "low" ? .low : .high,
                                members: [], rankedAt: id == "expired" ? now - 86401 : now, model: "demo")
            }
            return NewsOverview(events: events, settings: .init(enabled: true), chinese: true, now: now)
        }
        let current = input(["new", "old", "expired", "low"])
        #expect(archive.save("Legacy", at: now))
        let legacy = try #require(archive.entries.first)
        #expect(current.missing(from: legacy) == nil)
        #expect(!archive.save("Empty", overview: input([]), at: now))
        #expect(archive.save("Stable", overview: input(["old"]), at: now))
        #expect(archive.save("Stable", overview: current, at: now))
        #expect(archive.save("Stable", overview: input(["old", "new"]), at: now))
        archive.reload()
        #expect(archive.entries.count == 3)
        let latest = try #require(archive.entries.first)
        #expect(current.missing(from: latest)?.isEmpty == true)
        let prior = try #require(archive.entries.dropFirst().first)
        #expect(current.missing(from: prior)?.map(\.id) == ["new"])
        #expect(input([]).missing(from: prior)?.isEmpty == true)
        #expect(archive.save("Stable", overview: input(["old"]), at: now))
        #expect(archive.entries.first?.id == prior.id)
        #expect(archive.entries.count == 3)
    }

    @Test func localDaysAndVersionsSurviveReloadAndStaleDeletion() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("news.json")
        let file = folder.appendingPathComponent("news.overviews.json")
        let archive = NewsOverviewArchive(newsURL: url)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Singapore"))
        let now = try Date("2026-12-12T15:59:00Z", strategy: .iso8601)
        #expect(archive.save("One", at: now, calendar: calendar))
        #expect(archive.save(" One ", at: now + 1, calendar: calendar))
        #expect(archive.save("Two", at: now + 2, calendar: calendar))
        #expect(archive.save("One", at: now + 60, calendar: calendar))
        let restored = NewsOverviewArchive(newsURL: url)
        restored.reload()
        #expect(restored.entries.map(\.text) == ["One", "Two", "One"])
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect(attrs[.posixPermissions] as? Int == 0o600)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        let reviewed = try #require(restored.entries.first)
        #expect(restored.remove(reviewed))
        #expect(!archive.remove(reviewed))
        #expect(archive.failure == .changed)
        archive.reload()
        #expect(archive.entries.count == 2)
        #expect(!archive.save(String(repeating: "x", count: 16385)))
        #expect(archive.entries.count == 2)
    }

    @Test func briefsStaySeparateAndPreserveEarlierVersions() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("news.json")
        let archive = NewsOverviewArchive(newsURL: url, briefs: true)
        let overview = NewsOverviewArchive(newsURL: url)
        let endpoint = try #require(URL(string: "https://example.invalid/news"))
        func request(_ id: String, _ body: String) -> NewsSummaryRequest {
            NewsSummaryRequest(endpoint: endpoint, model: "demo", itemID: id, body: Data(body.utf8))
        }
        let first = request("e1", "PRIVATE_PAYLOAD")
        let revised = request("e1", "updated")
        let now = Date()
        #expect(archive.saveBrief("original", request: first, at: now))
        #expect(archive.saveBrief("original", request: first, at: now + 1))
        #expect(!overview.saveBrief("wrong", request: first))
        #expect(!archive.save("wrong"))
        #expect(archive.saveBrief("other", request: request("e2", "PRIVATE_PAYLOAD"), at: now + 2))
        #expect(archive.saveBrief("updated result", request: revised, at: now + 3))
        #expect(!archive.saveBrief(String(repeating: "x", count: 16385), request: revised))
        let restored = NewsOverviewArchive(newsURL: url, briefs: true)
        restored.reload()
        overview.reload()
        #expect(overview.entries.isEmpty)
        #expect(restored.entries.map(\.text) == ["updated result", "other", "original"])
        let latest = try #require(restored.entries.first)
        #expect(latest.fingerprint == revised.briefFingerprint && latest.fingerprint != first.briefFingerprint)
        let json = try String(contentsOf: folder.appendingPathComponent("news.briefs.json"), encoding: .utf8)
        #expect(!json.contains("PRIVATE_PAYLOAD") && !json.contains("example.invalid"))
        #expect(restored.remove(latest))
        #expect(restored.entries.first { $0.eventID == "e1" }?.text == "original")
    }

    @Test func blockedParentDoesNotPublishUnsavedResults() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("blocked".utf8).write(to: file)
        let archive = NewsOverviewArchive(newsURL: file.appendingPathComponent("news.json"))
        #expect(!archive.save("unsaved"))
        #expect(archive.entries.isEmpty && archive.failure == .invalid)
        let bytes = try Data(contentsOf: file)
        #expect(bytes == Data("blocked".utf8))
    }

    @Test func damagedOrNewerArchiveRemainsUntouched() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = NewsOverviewArchive(newsURL: folder.appendingPathComponent("news.json"))
        let file = folder.appendingPathComponent("news.overviews.json")
        #expect(archive.save("original"))
        let entry = try #require(archive.entries.first)
        for bytes in [Data("broken".utf8), Data(#"{"version":2,"entries":[]}"#.utf8), Data(repeating: 32, count: 2_000_001)] {
            try bytes.write(to: file)
            archive.reload()
            #expect(archive.failure == .invalid)
            #expect(!archive.save("replacement"))
            #expect(!archive.remove(entry))
            #expect(archive.entries == [entry])
            let preserved = try Data(contentsOf: file)
            #expect(preserved == bytes)
        }
    }
}
