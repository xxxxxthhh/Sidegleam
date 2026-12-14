import Darwin
import Foundation
import Testing
@testable import Sidegleam

@MainActor struct EarningsHistoryArchiveTests {
    let moment = EarningsMoment(day: "2026-10-15", time: "16:07", zone: "America/New_York")
    var now: Date { moment.instant! + 86400 }
    var row: EarningsEvent {
        EarningsEvent(symbol: "ABC", day: moment.day, fiscalPeriod: "Q3", reportedTime: moment, epsActual: 0, updatedAt: now)
    }
    func prices(_ base: Double = 100) -> QuoteHistory {
        QuoteHistory(symbol: row.symbol, currency: "USD", timezone: moment.zone,
                     bars: [DailyPrice(day: row.day, close: base)], fetchedAt: now)
    }
    func temporary(_ run: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try run(folder.appending(path: "calendar.json"))
    }
    func save(_ url: URL) throws -> EarningsAfterHoursHistory {
        let store = EarningsStore(fileURL: url)
        store.load()
        #expect(store.save(edited: row, replacing: nil, now: now))
        let window = try #require(EarningsAfterHoursHistory(row, history: prices(), now: now))
        let original = try Data(contentsOf: url)
        store.historyArchive.save(.init(price: 103, ended: window.end - 1200, complete: true, change: 7), for: window)
        #expect(try Data(contentsOf: url) == original)
        return window
    }
    @Test func reopensBeyondFetchHorizonAndRechecksBase() throws {
        try temporary { url in
            let window = try save(url)
            let archive = EarningsHistoryArchive(calendar: url)
            archive.load()
            let late = now + 70 * 86400
            #expect(EarningsAfterHoursHistory(row, history: prices(), now: late) == nil)
            let restored = try #require(EarningsAfterHoursHistory(row, history: prices(), now: late, restoring: true))
            let value = try #require(archive.reading(restored))
            #expect(value.price == 103 && !value.complete && abs(value.change - 0.03) < 1e-9)
            let changed = try #require(EarningsAfterHoursHistory(row, history: prices(101), now: now))
            #expect(archive.reading(changed) == nil)
            archive.save(.init(price: 104, ended: window.end, complete: true, change: 0.04), for: window)
            #expect(archive.reading(window)?.complete == true)
            archive.remove(window.eventID)
            let fresh = EarningsHistoryArchive(calendar: url)
            fresh.load()
            #expect(fresh.count == 0)
        }
    }
    @Test func manualLookupChecksAccessWindowAndSavedBarAtCommit() throws {
        try temporary { url in
            let window = try save(url)
            let archive = EarningsHistoryArchive(calendar: url)
            let lookup = archive.beginLookup(window)
            let older = EarningsAfterHoursHistory.Observation(price: 102, ended: window.end - 1500, complete: false, change: 0.02)
            #expect(!archive.saveLookup(older, for: window, lookup: lookup, enabled: true))
            let value = EarningsAfterHoursHistory.Observation(price: 104, ended: window.end, complete: true, change: 104.0 / 100 - 1)
            #expect(archive.accepts(value, for: window, lookup: lookup, enabled: true))
            #expect(!archive.saveLookup(value, for: window, lookup: lookup, enabled: false))
            let changed = try #require(EarningsAfterHoursHistory(row, history: prices(101), now: now))
            #expect(!archive.saveLookup(value, for: changed, lookup: lookup, enabled: true))
            let correction = EarningsAfterHoursHistory.Observation(price: 105, ended: window.end, complete: true, change: 105.0 / 100 - 1)
            archive.save(correction, for: window)
            #expect(!archive.saveLookup(value, for: window, lookup: lookup, enabled: true))
            #expect(archive.reading(window) == correction)
            let updated = archive.beginLookup(window)
            #expect(archive.saveLookup(value, for: window, lookup: updated, enabled: true))
            let beforeDelete = archive.beginLookup(window)
            archive.remove(window.eventID)
            #expect(!archive.saveLookup(correction, for: window, lookup: beforeDelete, enabled: true))
            #expect(archive.count == 0)
        }
    }

    @Test func changedCloseRequiresReviewAndCannotRemoveANewerCopy() throws {
        try temporary { url in
            let original = try save(url)
            let store = EarningsStore(fileURL: url)
            store.load()
            let archive = store.historyArchive
            let revised = try #require(EarningsAfterHoursHistory(row, history: prices(101), now: now))
            let review = try #require(archive.mismatch(revised))
            #expect(review.changedClose && archive.mismatch(original) == nil)
            #expect(EarningsHistoryBatch.missing(store, quotes: [row.symbol: prices(101)], now: now).isEmpty)
            archive.removeMismatch(review, for: original)
            #expect(archive.reading(original) != nil)
            archive.save(.init(price: 104, ended: original.end, complete: true, change: 0.04), for: original)
            archive.removeMismatch(review, for: revised)
            #expect(archive.reading(original)?.price == 104)
            let late = try #require(EarningsAfterHoursHistory(row, history: prices(101), now: now + 70 * 86400, restoring: true))
            let updated = try #require(archive.mismatch(late))
            archive.removeMismatch(updated, for: late)
            #expect(archive.count == 0)
            #expect(EarningsHistoryBatch.missing(store, quotes: [row.symbol: prices(101)], now: now) == [revised])
            #expect(EarningsHistoryBatch.missing(store, quotes: [row.symbol: prices(101)], now: now + 70 * 86400).isEmpty)
        }
    }

    @Test func correctionAndDeletionPruneAssociatedReadings() throws {
        try temporary { url in
            let window = try save(url)
            let store = EarningsStore(fileURL: url)
            store.load()
            var edit = row
            edit.epsActual = 2
            #expect(store.save(edited: edit, replacing: row.id, now: now))
            #expect(store.historyArchive.reading(window) != nil)
            edit.reportedTime = EarningsMoment(day: row.day, time: "16:10", zone: moment.zone)
            #expect(store.save(edited: edit, replacing: row.id, now: now))
            #expect(store.historyArchive.count == 0)
            _ = try save(url)
            let reopened = EarningsStore(fileURL: url)
            reopened.load()
            reopened.delete(id: row.id)
            #expect(reopened.historyArchive.count == 0)
        }
    }
    @Test func independentWriterLocksReplacesAndReleasesArchive() throws {
        try temporary { url in
            let window = try save(url)
            let archive = EarningsHistoryArchive(calendar: url)
            archive.load()
            let original = try Data(contentsOf: archive.url)
            // A second process holds the same advisory lock until the parent finishes
            // its first write attempt. The timeout also bounds a blocking-lock regression.
            let writer = Process()
            let ready = Pipe(), release = Pipe()
            writer.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            writer.arguments = ["-I", "-S", "-c", #"""
            import fcntl, json, os, select, sys
            path, key = sys.argv[1:]
            with open(path + '.lock', 'r+b') as lock:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                with open(path) as src:
                    doc = json.load(src)
                doc['records'][key]['price'] = 109
                print('1', end='', flush=True)
                if not select.select([sys.stdin], [], [], 10)[0] or sys.stdin.read(1) != '1':
                    sys.exit(2)
                with open(path + '.next', 'x') as dest:
                    os.fchmod(dest.fileno(), 0o600)
                    json.dump(doc, dest)
                os.replace(path + '.next', path)
            """#, archive.url.path, window.eventID]
            writer.standardOutput = ready
            writer.standardInput = release
            try writer.run()
            defer {
                try? release.fileHandleForWriting.close()
                writer.waitUntilExit()
            }
            let signal = Data([49])
            let ack = try ready.fileHandleForReading.read(upToCount: 1)
            try #require(ack == signal)
            archive.clear()
            #expect(archive.lockBusy && archive.failed && !archive.blocked && archive.count == 1)
            #expect(try Data(contentsOf: archive.url) == original)
            try release.fileHandleForWriting.write(contentsOf: signal)
            writer.waitUntilExit()
            try #require(writer.terminationStatus == 0)
            archive.remove(window.eventID)
            #expect(archive.conflict && archive.blocked && !archive.lockBusy)
            archive.reload()
            #expect(archive.reading(window)?.price == 109 && !archive.failed)
            archive.remove(window.eventID)
            #expect(!archive.failed && archive.count == 0)
        }
    }

    @Test func busyArchiveLockLeavesOriginalIntactAndAllowsRetry() throws {
        try temporary { url in
            let window = try save(url)
            let archive = EarningsHistoryArchive(calendar: url)
            archive.load()
            let lock = Darwin.open(archive.url.path + ".lock", O_WRONLY | O_EXLOCK | O_NONBLOCK)
            try #require(lock >= 0)
            archive.remove(window.eventID)
            Darwin.close(lock)
            #expect(archive.failed && !archive.blocked && archive.count == 1)
            archive.reload()
            #expect(archive.reading(window)?.price == 103)
            archive.remove(window.eventID)
            #expect(!archive.failed && archive.count == 0)
        }
    }

    @Test func competingArchiveWritesAndExternalDeletionRequireReload() throws {
        try temporary { url in
            let first = EarningsHistoryArchive(calendar: url)
            first.load()
            let window = try save(url)
            first.clear()
            #expect(first.conflict && first.blocked && first.failed)
            first.reload()
            #expect(first.reading(window)?.price == 103 && !first.failed)
            let other = EarningsHistoryArchive(calendar: url)
            other.load()
            let value = EarningsAfterHoursHistory.Observation(price: 108, ended: window.end, complete: true, change: 108.0 / 100 - 1)
            other.save(value, for: window)
            let bytes = try Data(contentsOf: first.url)
            first.remove(window.eventID)
            #expect(first.conflict && first.count == 1)
            #expect(try Data(contentsOf: first.url) == bytes)
            first.reload()
            #expect(first.reading(window) == value && !first.blocked)
            let lookup = first.beginLookup(window)
            first.reload()
            #expect(!first.saveLookup(value, for: window, lookup: lookup, enabled: true))
            try FileManager.default.removeItem(at: first.url)
            first.save(value, for: window)
            #expect(first.conflict && !FileManager.default.fileExists(atPath: first.url.path))
            first.reload()
            #expect(first.count == 0 && !first.conflict)
            first.save(value, for: window)
            #expect(first.reading(window) == value && !first.failed)
        }
    }

    @Test func unreadableOrNewerArchiveCannotBeReplaced() throws {
        try temporary { url in
            let window = try save(url)
            for body in ["bad", #"{"version":2,"records":{}}"#] {
                let archive = EarningsHistoryArchive(calendar: url)
                let bytes = Data(body.utf8)
                try bytes.write(to: archive.url)
                archive.load()
                #expect(archive.blocked && archive.failed)
                archive.save(.init(price: 105, ended: window.end, complete: true, change: 0.05), for: window)
                archive.clear()
                #expect(try Data(contentsOf: archive.url) == bytes)
            }
        }
    }
}
