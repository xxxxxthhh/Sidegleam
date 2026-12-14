import Darwin
import Foundation
import Observation

/// Personal, local-only observations. Never serialized into an earnings export.
@MainActor @Observable
final class EarningsHistoryArchive {
    fileprivate struct Record: Codable, Equatable {
        let period: String?
        let publication: Date
        let base: Double
        let ended: Date
        let price: Double
    }
    private struct Document: Codable {
        let version: Int
        let records: [String: Record]
    }
    let url: URL
    private var records: [String: Record] = [:]
    private(set) var failed = false
    private(set) var blocked = false
    private var loaded = false
    private(set) var conflict = false
    private(set) var lockBusy = false
    private var generation = 0
    @ObservationIgnored private var baseline: Data?
    var count: Int { records.count }

    init(calendar: URL) {
        url = calendar.deletingPathExtension().appendingPathExtension("after-hours.json")
    }

    private func diskData() throws -> Data? {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw MarketFailure.invalidData
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= 2_000_000 else {
            throw MarketFailure.invalidData
        }
        return try file.read(upToCount: 2_000_001) ?? Data()
    }

    func reload() {
        generation += 1
        loaded = false
        blocked = false
        failed = false
        conflict = false
        lockBusy = false
        baseline = nil
        records = [:]
        load()
    }

    func load() {
        guard !loaded else { return }
        loaded = true
        do {
            guard let data = try diskData() else { return }
            guard data.count <= 2_000_000 else { throw MarketFailure.invalidData }
            let doc = try JSONDecoder().decode(Document.self, from: data)
            guard doc.version == 1, doc.records.count <= EarningsCodec.maxEvents else { throw MarketFailure.invalidData }
            baseline = data
            records = doc.records
        } catch { blocked = true; failed = true }
    }

    func contains(_ id: String) -> Bool { records[id] != nil }

    func reading(_ window: EarningsAfterHoursHistory) -> EarningsAfterHoursHistory.Observation? {
        guard let row = records[window.eventID], row.period == window.period,
              row.publication == window.publication, row.base == window.base,
              row.price.isFinite, row.price > 0, (row.price / window.base).isFinite,
              row.ended.timeIntervalSince1970.truncatingRemainder(dividingBy: 300) == 0,
              row.ended - 300 >= window.publication, row.ended <= window.end else { return nil }
        return .init(price: row.price, ended: row.ended, complete: window.end.timeIntervalSince(row.ended) <= 900,
                     change: row.price / window.base - 1)
    }

    func save(_ value: EarningsAfterHoursHistory.Observation, for window: EarningsAfterHoursHistory) {
        load()
        guard value.price.isFinite, value.price > 0, value.ended - 300 >= window.publication,
              value.ended <= window.end, value.ended.timeIntervalSince1970.truncatingRemainder(dividingBy: 300) == 0 else { return }
        var updated = records
        updated[window.eventID] = Record(period: window.period, publication: window.publication, base: window.base,
                                          ended: value.ended, price: value.price)
        write(updated)
    }

    struct Lookup: Equatable {
        fileprivate let window: EarningsAfterHoursHistory
        fileprivate let original: Record?
        fileprivate let generation: Int
    }

    func beginLookup(_ window: EarningsAfterHoursHistory) -> Lookup {
        load()
        return Lookup(window: window, original: records[window.eventID], generation: generation)
    }

    func accepts(_ value: EarningsAfterHoursHistory.Observation, for window: EarningsAfterHoursHistory,
                 lookup: Lookup, enabled: Bool) -> Bool {
        guard enabled, !conflict, generation == lookup.generation, lookup.window == window, records[window.eventID] == lookup.original else { return false }
        return reading(window).map { value.ended >= $0.ended } ?? true
    }

    func saveLookup(_ value: EarningsAfterHoursHistory.Observation, for window: EarningsAfterHoursHistory,
                    lookup: Lookup, enabled: Bool) -> Bool {
        guard !blocked, accepts(value, for: window, lookup: lookup, enabled: enabled) else { return false }
        save(value, for: window)
        return !failed && reading(window) == value
    }

    struct Mismatch: Equatable {
        fileprivate let window: EarningsAfterHoursHistory
        fileprivate let record: Record
        fileprivate let generation: Int
        var changedClose: Bool { record.base != window.base }
    }

    func mismatch(_ window: EarningsAfterHoursHistory) -> Mismatch? {
        guard let record = records[window.eventID], reading(window) == nil else { return nil }
        return Mismatch(window: window, record: record, generation: generation)
    }

    func removeMismatch(_ reviewed: Mismatch, for window: EarningsAfterHoursHistory) {
        guard mismatch(window) == reviewed else { return }
        remove(window.eventID)
    }

    func remove(_ id: String) {
        var updated = records
        updated[id] = nil
        write(updated)
    }

    func retain(_ events: [EarningsEvent]) {
        guard !records.isEmpty else { return }
        var remaining: [String: Record] = [:]
        for event in events where event.isReported && event.source != .sample {
            if let row = records[event.id], event.fiscalPeriod == row.period, event.reportedTime?.instant == row.publication {
                remaining[event.id] = row
            }
        }
        if remaining.count != records.count { write(remaining) }
    }

    func clear() { write([:]) }

    private func write(_ updated: [String: Record]) {
        guard loaded, !blocked else { return }
        lockBusy = false
        do {
            let data = try JSONEncoder().encode(Document(version: 1, records: updated))
            guard data.count <= 2_000_000, updated.count <= EarningsCodec.maxEvents else { throw MarketFailure.invalidData }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            // Lock a stable sibling because atomic replacement changes the archive inode.
            let lock = Darwin.open(url.path + ".lock", O_WRONLY | O_CREAT | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK, 0o600)
            guard lock >= 0 else {
                lockBusy = errno == EWOULDBLOCK
                failed = true
                return
            }
            defer { Darwin.close(lock) }
            guard try diskData() == baseline else {
                conflict = true
                blocked = true
                failed = true
                return
            }
            try data.write(to: url, options: .atomic)
            baseline = data
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            records = updated
            failed = false
        } catch { failed = true }
    }
}
