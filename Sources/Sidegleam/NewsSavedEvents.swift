import Foundation
import Observation

/// Ranked members contain source metadata only. No feed text, holdings or brief bodies.
@MainActor @Observable final class NewsSavedEvents {
    struct Entry: Codable, Identifiable, Equatable {
        let event: NewsRankedEvent
        let savedAt: Date
        var id: String { event.id }

        func matches(_ ranked: NewsRankedEvent) -> Bool {
            guard id == ranked.id, let digest = event.snapshotDigest else { return false }
            return digest == ranked.snapshotDigest
        }
    }
    private struct Archive: Codable {
        let version: Int
        let entries: [Entry]
    }
    enum Failure: Error {
        case invalid, conflict, full, busy

        func label(_ zh: Bool) -> String {
            switch self {
            case .busy: zh ? "其他窗口正在保存事件，请稍后重试。" : "Another writer is saving events. Try again shortly."
            case .conflict: zh ? "收藏事件已在其他窗口更改，请重新加载后再试。" : "Saved events changed elsewhere. Reload before retrying."
            case .invalid: zh ? "请检查事件收藏文件，变更未保存。" : "Check the saved events file. Changes were not saved."
            case .full: zh ? "事件收藏已满（4 MB），请先移除旧事件。" : "Saved events full (4 MB). Remove an event to save another."
            }
        }
    }
    private(set) var entries: [Entry] = []
    private(set) var failure: Failure?
    private let url: URL
    private var baseline: Data?
    private var loaded = false
    private let limit = 4_000_000

    init(newsURL: URL) {
        url = newsURL.deletingPathExtension().appendingPathExtension("events.json")
    }

    private func read() throws -> Data? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw Failure.invalid
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= limit,
              let data = try file.read(upToCount: limit + 1), data.count == info.st_size else { throw Failure.invalid }
        return data
    }

    func reload() {
        do {
            let data = try read()
            let archive = try data.map { try JSONDecoder().decode(Archive.self, from: $0) } ?? Archive(version: 1, entries: [])
            guard archive.version == 1, Set(archive.entries.map(\.id)).count == archive.entries.count,
                  archive.entries.allSatisfy({ Self.valid($0.event) }) else { throw Failure.invalid }
            baseline = data
            entries = archive.entries
            loaded = true
            failure = nil
        } catch { loaded = false; failure = .invalid }
    }

    private static func valid(_ event: NewsRankedEvent) -> Bool {
        !event.id.isEmpty && (1...60).contains(event.members.count) &&
            Set(event.members.map(\.itemID)).count == event.members.count
    }

    func entry(_ id: String) -> Entry? { entries.first { $0.id == id } }

    @discardableResult func save(_ event: NewsRankedEvent, at date: Date) -> Bool {
        guard loaded, Self.valid(event), entry(event.id) == nil else { return false }
        return commit([Entry(event: event, savedAt: date)] + entries)
    }

    @discardableResult func remove(_ reviewed: Entry) -> Bool {
        guard loaded, entry(reviewed.id) == reviewed else { return false }
        return commit(entries.filter { $0.id != reviewed.id })
    }

    private func commit(_ next: [Entry]) -> Bool {
        do {
            let data = try JSONEncoder().encode(Archive(version: 1, entries: next))
            guard data.count <= limit else { throw Failure.full }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Serialize the baseline check and rename on a stable sibling across processes.
            let lock = open(url.path + ".lock", O_WRONLY | O_CREAT | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK, 0o600)
            guard lock >= 0 else { throw errno == EWOULDBLOCK ? Failure.busy : Failure.invalid }
            defer { close(lock) }
            let temp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
            guard fd >= 0 else { throw Failure.invalid }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            do {
                try file.write(contentsOf: data)
                try file.close()
                guard try read() == baseline else { throw Failure.conflict }
                guard rename(temp.path, url.path) == 0 else { throw Failure.invalid }
            } catch {
                try? FileManager.default.removeItem(at: temp)
                throw error
            }
            baseline = data
            entries = next
            failure = nil
            return true
        } catch { failure = error as? Failure ?? .invalid; return false }
    }
}
