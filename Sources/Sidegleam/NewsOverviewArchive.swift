import CryptoKit
import Darwin
import Foundation
import Observation

extension NewsRankedEvent {
    // Match news.json timestamp precision across relaunches. The digest stays local.
    var snapshotDigest: Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(self) else { return nil }
        return Data(SHA256.hash(data: data))
    }
}

@MainActor @Observable
final class NewsOverviewArchive {
    struct Entry: Codable, Equatable, Identifiable {
        let id: UUID
        let savedAt: Date
        let text: String
        var eventID: String? = nil
        var fingerprint: Data? = nil
        var eventDigest: Data? = nil
        var overviewKeys: [Data]? = nil
        var evidence: NewsBriefEvidence? = nil
        var searchCitations: [NewsBriefSearch.Result.Citation]? = nil
    }
    private struct File: Codable {
        var version = 1
        var entries: [Entry]
    }
    enum Failure: Error { case invalid, full, changed }
    private let url: URL
    let briefs: Bool
    private(set) var entries: [Entry] = []
    private(set) var failure: Failure?

    init(newsURL: URL, briefs: Bool = false) {
        self.briefs = briefs
        url = newsURL.deletingPathExtension().appendingPathExtension(briefs ? "briefs.json" : "overviews.json")
    }

    private func read() throws -> [Entry] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: 2_000_001), data.count <= 2_000_000 else { throw Failure.invalid }
        let file = try JSONDecoder().decode(File.self, from: data)
        guard file.version == 1, file.entries.count <= 365, Set(file.entries.map(\.id)).count == file.entries.count,
              file.entries.allSatisfy({ row in
                  guard row.eventDigest.map({ briefs && $0.count == 32 }) ?? true else { return false }
                  guard row.overviewKeys.map({ !briefs && (1...40).contains($0.count) && $0.allSatisfy { $0.count == 32 } }) ?? true else { return false }
                  return briefs ? (row.eventID?.isEmpty == false && row.fingerprint?.count == 32) : (row.eventID == nil && row.fingerprint == nil && row.searchCitations == nil)
              }),
              file.entries.allSatisfy({ !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.text.utf8.count <= 16_384 }) else { throw Failure.invalid }
        return file.entries.sorted { $0.savedAt > $1.savedAt }
    }

    func matchingBrief(for event: NewsRankedEvent, allowLegacy: Bool = false) -> Entry? {
        guard briefs, failure != .invalid, let digest = event.snapshotDigest else { return nil }
        return entries.first { $0.eventID == event.id && ($0.eventDigest == digest || (allowLegacy && $0.eventDigest == nil)) }
    }

    func companyBriefs() -> [Entry]? { briefs ? try? read() : nil }

    func reload() {
        do { entries = try read(); failure = nil }
        catch { failure = .invalid }
    }

    @discardableResult func save(_ text: String, overview: NewsOverview? = nil, at now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard !briefs, overview?.events.isEmpty != true else { failure = .invalid; return false }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 16_384 else { failure = .full; return false }
        return update { rows in
            let keys = overview?.coverageKeys
            if let index = rows.firstIndex(where: { $0.text == value && $0.overviewKeys == keys && calendar.isDate($0.savedAt, inSameDayAs: now) }) {
                guard index > 0, keys != nil else { return }
                let existing = rows.remove(at: index)
                rows.insert(Entry(id: existing.id, savedAt: now, text: value, overviewKeys: keys), at: 0)
            } else {
                rows.insert(Entry(id: UUID(), savedAt: now, text: value, overviewKeys: keys), at: 0)
            }
        }
    }

    @discardableResult func saveBrief(_ text: String, request: NewsSummaryRequest, event: NewsRankedEvent? = nil, evidence: NewsBriefEvidence? = nil, searchCitations: [NewsBriefSearch.Result.Citation]? = nil, at now: Date = .now) -> Bool {
        let digest = event?.snapshotDigest
        guard briefs, !request.itemID.isEmpty, event == nil || (event?.id == request.itemID && digest != nil && (request.eventDigest == nil || request.eventDigest == digest)) else { failure = .invalid; return false }
        // Preserve whitespace because search citation offsets refer to the original reply.
        let value = searchCitations == nil ? text.trimmingCharacters(in: .whitespacesAndNewlines) : text
        guard !value.isEmpty, value.utf8.count <= 16_384 else { failure = .full; return false }
        let fingerprint = request.briefFingerprint
        return update { rows in
            if let latest = rows.first(where: { $0.eventID == request.itemID }),
               latest.eventDigest == digest, latest.fingerprint == fingerprint, latest.text == value, latest.evidence == evidence, latest.searchCitations == searchCitations { return }
            rows.insert(Entry(id: UUID(), savedAt: now, text: value, eventID: request.itemID, fingerprint: fingerprint, eventDigest: digest, evidence: evidence, searchCitations: searchCitations), at: 0)
        }
    }

    @discardableResult func remove(_ reviewed: Entry) -> Bool {
        update { rows in
            guard let index = rows.firstIndex(of: reviewed) else { throw Failure.changed }
            rows.remove(at: index)
        }
    }

    private func update(_ edit: (inout [Entry]) throws -> Void) -> Bool {
        do {
            let original = try read()
            var rows = original
            try edit(&rows)
            if rows != original {
                let data = try JSONEncoder().encode(File(entries: rows))
                guard rows.count <= 365, data.count <= 2_000_000 else { throw Failure.full }
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let temporary = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
                let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
                guard descriptor >= 0 else { throw Failure.invalid }
                let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
                do {
                    try handle.write(contentsOf: data)
                    try handle.close()
                    guard rename(temporary.path, url.path) == 0 else { throw Failure.invalid }
                } catch {
                    try? FileManager.default.removeItem(at: temporary)
                    throw error
                }
            }
            entries = rows.sorted { $0.savedAt > $1.savedAt }
            failure = nil
            return true
        } catch { failure = (error as? Failure) ?? .invalid; return false }
    }
}
