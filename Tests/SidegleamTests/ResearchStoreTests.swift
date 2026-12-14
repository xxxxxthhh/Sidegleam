import XCTest
@testable import Sidegleam

@MainActor
final class ResearchStoreTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("sidegleam-research-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private var file: URL { dir.appendingPathComponent("research.json") }

    private func verdict(_ symbol: String, id: String = "") -> ResearchVerdict {
        ResearchVerdict(id: id, symbol: symbol, company: "Co \(symbol)", stance: .constructive, conviction: .high, stanceDay: "2026-01-02",
                        priceAtStance: 10, lastPrice: nil, currency: "usd", thesis: "t", archived: false, sample: false, evidence: [], monitoring: [])
    }

    func testDefaultLocationIsSeparateFromEarningsAndLegacy() {
        let path = ResearchStore.defaultFileURL().path
        XCTAssertTrue(path.hasSuffix("Sidegleam/Research/research.json"))
        XCTAssertFalse(path.contains("DeskBoard"))
        XCTAssertNotEqual(ResearchStore.defaultFileURL(), EarningsStore.defaultFileURL())
    }

    func testOpeningMissingFileWritesNothing() {
        let s = ResearchStore(fileURL: file)
        s.load()
        XCTAssertTrue(s.verdicts.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }

    func testSavePersistsAndReloads() throws {
        let s = ResearchStore(fileURL: file)
        s.load()
        let saved = try XCTUnwrap(s.save(verdict("smpl.a"), replacing: nil))
        XCTAssertEqual(saved.id, "smpl.a-2026-01-02")
        XCTAssertEqual(saved.currency, "USD")
        // A second verdict that would collide gets a suffix instead of overwriting.
        let twin = try XCTUnwrap(s.save(verdict("SMPL.A"), replacing: nil))
        XCTAssertEqual(twin.id, "smpl.a-2026-01-02-2")
        XCTAssertNil(s.save(verdict("bad symbol"), replacing: nil))
        s.setBenchmark("smh")
        _ = try XCTUnwrap(s.save(ResearchIndicator(id: "", name: "Rate", symbol: nil, unit: .bp, decimals: 2, note: "", sample: false, observations: []), replacing: nil))
        XCTAssertTrue(s.addObservation(ResearchObservation(day: "2026-02-01", value: 4.2), to: "rate"))
        XCTAssertTrue(s.addObservation(ResearchObservation(day: "2026-02-01", value: 4.3), to: "rate"))
        XCTAssertFalse(s.addObservation(ResearchObservation(day: "2026-02-31", value: 1), to: "rate"))
        s.setReading(.within, item: "none", in: saved.id, day: "2026-02-01") // unknown item: no crash, no change

        let again = ResearchStore(fileURL: file)
        again.load()
        XCTAssertEqual(again.verdicts.count, 2)
        XCTAssertEqual(again.benchmark, "SMH")
        XCTAssertEqual(again.indicator(id: "rate")?.observations, [ResearchObservation(day: "2026-02-01", value: 4.3)])
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    func testEditMovesEntryAndReadingAndArchive() throws {
        let s = ResearchStore(fileURL: file)
        s.load()
        var v = try XCTUnwrap(s.save(verdict("AAA"), replacing: nil))
        v.monitoring = [ResearchMonitorItem(id: "m1", thesis: .bull, theme: "", metric: "M", trigger: "", latest: "", nextCheck: nil, reading: nil, readingAsOf: nil)]
        v.id = "renamed"
        let moved = try XCTUnwrap(s.save(v, replacing: "aaa-2026-01-02"))
        XCTAssertEqual(moved.id, "renamed")
        XCTAssertEqual(s.verdicts.count, 1)
        s.setReading(.breached, item: "m1", in: "renamed", day: "2026-03-01")
        XCTAssertEqual(s.verdict(id: "renamed")?.monitoring.first?.readingAsOf, "2026-03-01")
        s.setReading(nil, item: "m1", in: "renamed", day: "2026-03-01")
        XCTAssertNil(s.verdict(id: "renamed")?.monitoring.first?.readingAsOf)
        s.setArchived(true, id: "renamed")
        XCTAssertEqual(s.verdict(id: "renamed")?.archived, true)
        s.deleteVerdict(id: "renamed")
        XCTAssertTrue(s.verdicts.isEmpty)
    }

    func testCorruptFileIsKeptAndNotOverwritten() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{ not research".utf8).write(to: file)
        let s = ResearchStore(fileURL: file)
        s.load()
        XCTAssertTrue(s.storageFailed)
        XCTAssertTrue(s.recoveredCorruptFile)
        XCTAssertTrue(s.verdicts.isEmpty)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("research.corrupt.json")), Data("{ not research".utf8))
        XCTAssertNotNil(s.save(verdict("AAA"), replacing: nil))
        XCTAssertFalse(s.storageFailed)

        // A second corrupt file does not replace the first copy.
        try Data("{ again".utf8).write(to: file)
        let t = ResearchStore(fileURL: file)
        t.load()
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("research.corrupt.json")), Data("{ not research".utf8))
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("research.corrupt-2.json")), Data("{ again".utf8))
    }

    func testForeignJSONIsTreatedAsCorrupt() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{\"format\":\"sidegleam.earnings\",\"events\":[]}".utf8).write(to: file)
        let s = ResearchStore(fileURL: file)
        s.load()
        XCTAssertTrue(s.recoveredCorruptFile)
    }

    func testMergeReplacesByIdAndKeepsOtherObservationDays() throws {
        let s = ResearchStore(fileURL: file)
        s.load()
        _ = s.save(verdict("AAA", id: "a"), replacing: nil)
        _ = s.save(ResearchIndicator(id: "r", name: "Rate", symbol: nil, unit: .bp, decimals: 2, note: "old", sample: false,
                                     observations: [ResearchObservation(day: "2026-01-01", value: 1), ResearchObservation(day: "2026-01-02", value: 2)]), replacing: nil)
        var updated = verdict("AAA", id: "a")
        updated.thesis = "new"
        let incoming = ResearchImport(
            verdicts: [updated, verdict("BBB", id: "b")],
            indicators: [ResearchIndicator(id: "r", name: "Rate", symbol: nil, unit: .bp, decimals: 2, note: "new", sample: false,
                                           observations: [ResearchObservation(day: "2026-01-02", value: 9), ResearchObservation(day: "2026-01-03", value: 3)])],
            benchmark: "SMH", skipped: 0)
        let sum = s.merge(incoming)
        XCTAssertEqual(sum, ResearchMergeSummary(verdictsAdded: 1, verdictsUpdated: 1, indicatorsAdded: 0, indicatorsUpdated: 1))
        XCTAssertEqual(s.verdict(id: "a")?.thesis, "new")
        XCTAssertEqual(s.indicator(id: "r")?.note, "new")
        XCTAssertEqual(s.indicator(id: "r")?.observations.map(\.value), [1, 9, 3])
        XCTAssertEqual(s.benchmark, "SMH")
    }

    func testSampleCollisionPreservesImportedTemplate() throws {
        let store = ResearchStore(fileURL: file)
        store.load()
        let rows = ResearchSample.verdicts(today: "2026-03-10")
        let series = ResearchSample.indicators(today: "2026-03-10")
        let data = try ResearchCodec.encode(verdicts: rows, indicators: series, benchmark: "", now: .now)
        store.merge(try ResearchCodec.decode(data, markAsSample: false))
        store.merge(ResearchImport(verdicts: rows, indicators: series, benchmark: nil, skipped: 0))
        store.removeSamples()
        XCTAssertEqual(store.verdicts.count, rows.count)
        XCTAssertEqual(store.indicators.count, series.count)
    }

    func testCombinedImportCannotExceedReaderCapacity() throws {
        let store = ResearchStore(fileURL: file)
        store.load()
        for batch in 0...1 {
            let rows = (0...100).map { index in
                ResearchIndicator(id: "s-\(batch)-\(index)", name: "Rate", symbol: nil, unit: .bp,
                                  decimals: 2, note: "", sample: false, observations: [])
            }
            store.merge(ResearchImport(verdicts: [], indicators: rows, benchmark: nil, skipped: 0))
        }
        XCTAssertTrue(store.capacityExceeded)
        XCTAssertEqual(store.indicators.count, 101)
        let reopened = ResearchStore(fileURL: file)
        reopened.load()
        XCTAssertFalse(reopened.recoveredCorruptFile)
        XCTAssertEqual(reopened.indicators.count, 101)
    }

    func testSamplesCanBeRemovedWithoutTouchingUserEntries() throws {
        let s = ResearchStore(fileURL: file)
        s.load()
        _ = s.save(verdict("MINE", id: "mine"), replacing: nil)
        let sample = ResearchImport(verdicts: ResearchSample.verdicts(today: "2026-03-10"), indicators: ResearchSample.indicators(today: "2026-03-10"), benchmark: nil, skipped: 0)
        s.merge(sample)
        XCTAssertTrue(s.hasSamples)
        s.removeSamples()
        XCTAssertFalse(s.hasSamples)
        XCTAssertEqual(s.verdicts.map(\.id), ["mine"])
        XCTAssertTrue(s.indicators.isEmpty)
        s.removeAll()
        XCTAssertTrue(s.verdicts.isEmpty)
        let reopened = ResearchStore(fileURL: file)
        reopened.load()
        XCTAssertTrue(reopened.verdicts.isEmpty)
    }

    func testExportImportRoundTripThroughFile() throws {
        let s = ResearchStore(fileURL: file)
        s.load()
        s.merge(ResearchImport(verdicts: ResearchSample.verdicts(today: "2026-03-10"), indicators: ResearchSample.indicators(today: "2026-03-10"), benchmark: "SMH", skipped: 0))
        let out = dir.appendingPathComponent("export.json")
        try s.exportData(now: Date(timeIntervalSince1970: 1_772_000_000)).write(to: out)
        let fresh = ResearchStore(fileURL: dir.appendingPathComponent("other/research.json"))
        fresh.load()
        fresh.merge(try ResearchCodec.decode(Data(contentsOf: out)))
        XCTAssertEqual(fresh.verdicts, s.verdicts)
        XCTAssertEqual(fresh.indicators, s.indicators)
    }
}
