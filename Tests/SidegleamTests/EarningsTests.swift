import XCTest
@testable import Sidegleam

final class EarningsTests: XCTestCase {
    private let today = "2026-03-10"
    private let stamp = Date(timeIntervalSince1970: 1_772_000_000) // 2026-02-25 UTC

    private func event(_ symbol: String = "SMPL.A", _ day: String = "2026-03-20", est: Double? = nil, act: Double? = nil,
                       revEst: Double? = nil, revAct: Double? = nil, source: EarningsSource = .manual, at: Date? = nil) -> EarningsEvent {
        EarningsEvent(symbol: symbol, day: day, session: .afterClose, fiscalPeriod: "Q1", currency: "USD", epsEstimate: est, epsActual: act,
                      revenueEstimate: revEst, revenueActual: revAct, revisions: [], source: source, updatedAt: at ?? stamp)
    }

    // MARK: Math

    func testSurpriseAndVerdicts() throws {
        let beat = event("SMPL.A", "2026-02-01", est: 1.00, act: 1.10, revEst: 1000, revAct: 990)
        XCTAssertEqual(try XCTUnwrap(beat.epsSurprise), 0.10, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(beat.epsSurprisePercent), 10, accuracy: 1e-9)
        XCTAssertEqual(beat.outcome(today: today), .beat)
        XCTAssertEqual(beat.revenueVerdict, .miss)
        XCTAssertEqual(try XCTUnwrap(beat.revenueSurprisePercent), -1, accuracy: 1e-9)

        // A negative estimate still measures against its absolute value.
        let loss = event("SMPL.A", "2026-02-01", est: -0.20, act: -0.30)
        XCTAssertEqual(try XCTUnwrap(loss.epsSurprisePercent), -50, accuracy: 1e-9)
        XCTAssertEqual(loss.outcome(today: today), .miss)

        XCTAssertEqual(event("SMPL.A", "2026-02-01", est: 1.05, act: 1.052).outcome(today: today), .inline)
        XCTAssertEqual(event("SMPL.A", "2026-02-01", est: nil, act: 1.0).outcome(today: today), .noEstimate)
        XCTAssertNil(event("SMPL.A", "2026-02-01", est: 0, act: 0.1).epsSurprisePercent)
        XCTAssertEqual(event("SMPL.A", "2026-02-01", est: 0, act: 0.1).outcome(today: today), .beat)
    }

    func testUpcomingAwaitingAndMissingValues() {
        XCTAssertEqual(event("SMPL.A", today, est: 1).outcome(today: today), .upcoming)
        XCTAssertEqual(event("SMPL.A", "2026-03-09", est: 1).outcome(today: today), .awaiting)
        let empty = event("SMPL.A", "2026-04-01")
        XCTAssertNil(empty.epsSurprise)
        XCTAssertNil(empty.revenueVerdict)
        XCTAssertTrue(empty.estimateHistory().isEmpty)
        XCTAssertEqual(EarningsFormat.eps(nil, currency: "USD"), "—")
        XCTAssertEqual(EarningsFormat.percent(nil), "—")
        XCTAssertEqual(EarningsFormat.amount(nil, currency: "USD", chinese: true), "—")
        // Revenue alone can settle the outcome when EPS was never supplied.
        XCTAssertEqual(event("SMPL.A", "2026-02-01", revEst: 100, revAct: 120).outcome(today: today), .beat)
    }

    func testDayParsingIsStrict() {
        XCTAssertNotNil(EarningsDay.date("2024-02-29"))
        for bad in ["2025-02-29", "2026-13-01", "2026-1-01", "20260101", "2026-01-01T00", "+026-01-01", "2026-01-+1", ""] {
            XCTAssertNil(EarningsDay.date(bad), bad)
        }
        XCTAssertEqual(EarningsDay.shifted("2026-02-27", by: 3), "2026-03-02")
        XCTAssertEqual(EarningsDay.distance(from: "2026-03-10", to: "2026-03-01"), -9)
        let zone = TimeZone(identifier: "Asia/Shanghai")!
        XCTAssertEqual(EarningsDay.string(Date(timeIntervalSince1970: 1_772_000_000 + 10 * 3600), in: zone), "2026-02-26")
    }

    func testEPSStatsExcludeRevenueFallbackAndSeparateZeroBases() throws {
        let revenue = event("REV", revEst: 100, revAct: 120)
        XCTAssertEqual(revenue.outcome(today: today), .beat)
        let empty = EarningsMath.stats([revenue], today: today)
        XCTAssertEqual(empty.compared, 0)
        XCTAssertNil(empty.beatRate)
        XCTAssertNil(empty.averageSurprisePercent)
        let rows = [revenue, event("MISS", est: 2, act: 1, revEst: 10, revAct: 20),
                    event("ZERO", est: 0, act: 1), event("FLAT", est: 0, act: 0),
                    event("UNKNOWN", act: 4), event("NEG", est: -2, act: -1)]
        let stats = EarningsMath.stats(rows, today: today)
        XCTAssertEqual([stats.beats, stats.misses, stats.inline], [2, 1, 1])
        XCTAssertEqual(stats.compared, 4)
        XCTAssertEqual(stats.beatRate, 50)
        XCTAssertEqual(stats.surpriseCount, 2)
        XCTAssertEqual(stats.averageSurprisePercent, 0)
    }

    func testStatsOnSyntheticSample() throws {
        let sample = EarningsSample.events(today: today)
        let stats = EarningsMath.stats(sample, today: today)
        XCTAssertEqual(stats.upcoming, 3)
        XCTAssertEqual(stats.upcomingSoon, 1)
        XCTAssertEqual(stats.next?.id, "SMPL.A|2026-03-19")
        XCTAssertEqual(stats.awaiting, 1)
        XCTAssertEqual([stats.beats, stats.misses, stats.inline], [3, 2, 1])
        XCTAssertEqual(try XCTUnwrap(stats.beatRate), 50, accuracy: 1e-9)
        XCTAssertNotNil(stats.averageSurprisePercent)
        XCTAssertTrue(sample.allSatisfy { $0.source == .sample && $0.symbol.hasPrefix("SMPL.") })
        XCTAssertEqual(sample, sample.compactMap(EarningsCodec.normalized))
        XCTAssertEqual(sample.first { $0.id == "SMPL.A|2026-03-19" }?.estimateHistory().count, 3)
    }

    // MARK: Merge and revisions

    func testMergeRecordsRevisionAndNeverErasesWithMissingValues() throws {
        let old = event(est: 1.00, revEst: 500)
        let later = stamp.addingTimeInterval(86_400 * 5)
        var incoming = event(est: 1.10, at: later)
        incoming.session = .unknown
        incoming.fiscalPeriod = nil
        let result = EarningsMath.merge(existing: [old], incoming: [incoming, event("SMPL.B", "2026-04-02", est: 2)])
        XCTAssertEqual(result.summary, EarningsMergeSummary(added: 1, updated: 1, revised: 1, removed: 0))
        let merged = try XCTUnwrap(result.events.first { $0.symbol == "SMPL.A" })
        XCTAssertEqual(merged.epsEstimate, 1.10)
        XCTAssertEqual(merged.revenueEstimate, 500)
        XCTAssertEqual(merged.session, .afterClose)
        XCTAssertEqual(merged.fiscalPeriod, "Q1")
        XCTAssertEqual(merged.revisions, [EarningsRevision(asOf: "2026-02-25", epsEstimate: 1.00, revenueEstimate: 500)])
        XCTAssertEqual(merged.estimateHistory().map(\.epsEstimate), [1.00, 1.10])
        XCTAssertEqual(merged.estimateHistory().last?.asOf, "2026-03-02")

        // Merging the same payload again changes nothing.
        let again = EarningsMath.merge(existing: result.events, incoming: [incoming])
        XCTAssertEqual(again.summary, EarningsMergeSummary())
        XCTAssertEqual(again.events, result.events)
    }

    func testEditCanClearValuesAndKeepsHistory() {
        let old = event(est: 1.00, act: 1.2)
        var edited = old
        edited.epsEstimate = nil
        edited.epsActual = nil
        let out = EarningsMath.applyEdit(edited, over: old)
        XCTAssertNil(out.epsEstimate)
        XCTAssertNil(out.epsActual)
        XCTAssertEqual(out.revisions.map(\.epsEstimate), [1.00])
        XCTAssertEqual(EarningsMath.applyEdit(old, over: old).revisions, [])
        XCTAssertEqual(EarningsMath.applyEdit(old, over: nil), old)
    }

    func testReconcileDropsRescheduledProviderRowOnly() {
        // Twelve Data rows carry no fiscal period or revenue (see TwelveDataEarnings.parse), so the stale row
        // is shaped like one. Rows with user-supplied detail are covered in EarningsConsensusTests.
        var stale = event("SMPL.A", "2026-03-20", est: 1, source: .twelveData)
        stale.fiscalPeriod = nil
        let manual = event("SMPL.A", "2026-03-21", est: 1, source: .manual)
        let past = event("SMPL.A", "2025-12-20", est: 1, source: .twelveData)
        let other = event("SMPL.B", "2026-03-20", est: 1, source: .twelveData)
        let moved = event("SMPL.A", "2026-03-27", est: 1.05, source: .twelveData)
        let result = EarningsMath.reconcile(existing: [stale, manual, past, other], fetched: [moved], symbol: "SMPL.A", today: today)
        XCTAssertEqual(result.events.map(\.id), ["SMPL.A|2025-12-20", "SMPL.B|2026-03-20", "SMPL.A|2026-03-21", "SMPL.A|2026-03-27"])
        XCTAssertEqual(result.summary, EarningsMergeSummary(added: 1, updated: 0, revised: 0, removed: 1))
    }

    // MARK: JSON document

    func testDocumentRoundTrip() throws {
        let sample = EarningsSample.events(today: today)
        let data = try EarningsCodec.encode(sample, now: stamp)
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(text.contains("\"format\" : \"sidegleam.earnings\""))
        XCTAssertTrue(text.contains("\"version\" : 1"))
        let back = try EarningsCodec.decode(data)
        XCTAssertEqual(back.skipped, 0)
        XCTAssertEqual(back.events, sample)
    }

    func testImportFixtureNormalizesAndSkipsBadRows() throws {
        let fixture = """
        {"version": 1, "events": [
          {"symbol": " smpl.a ", "day": "2026-04-30", "session": "afterClose", "currency": "usd", "epsEstimate": 1.5,
           "epsActual": null, "revisions": [{"asOf": "2026-03-01", "epsEstimate": 1.4}, {"asOf": "nope", "epsEstimate": 9}, {"asOf": "2026-03-02"}]},
          {"symbol": "SMPL.B", "day": "2026-05-02", "session": "midnight", "source": "elsewhere", "fiscalPeriod": "  "},
          {"symbol": "SMPL.B", "day": "2026-05-02", "epsEstimate": 0.7},
          {"symbol": "BAD SYMBOL!", "day": "2026-05-02"},
          {"symbol": "SMPL.C", "day": "2026-02-30"},
          {"symbol": "SMPL.C", "day": "2026-05-03", "currency": "DOLLARS"},
          {"symbol": "SMPL.C", "day": "2026-05-04", "epsEstimate": "1.2"},
          {"day": "2026-05-05"}
        ]}
        """
        let result = try EarningsCodec.decode(Data(fixture.utf8), markAs: .imported)
        XCTAssertEqual(result.skipped, 5)
        XCTAssertEqual(result.events.map(\.id), ["SMPL.A|2026-04-30", "SMPL.B|2026-05-02"])
        let a = result.events[0]
        XCTAssertEqual(a.currency, "USD")
        XCTAssertEqual(a.session, .afterClose)
        XCTAssertNil(a.epsActual)
        XCTAssertEqual(a.revisions, [EarningsRevision(asOf: "2026-03-01", epsEstimate: 1.4, revenueEstimate: nil)])
        let b = result.events[1]
        XCTAssertEqual(b.epsEstimate, 0.7) // the last duplicate wins
        XCTAssertEqual(b.session, .unknown)
        XCTAssertEqual(b.source, .imported)
        XCTAssertNil(b.fiscalPeriod)
    }

    func testImportRejectsForeignOrOversizedDocuments() {
        func failure(_ json: String) -> EarningsCodecError? {
            do { _ = try EarningsCodec.decode(Data(json.utf8)); return nil } catch { return error as? EarningsCodecError }
        }
        XCTAssertEqual(failure("[1,2,3]"), .notEarningsDocument)
        XCTAssertEqual(failure("not json"), .notEarningsDocument)
        XCTAssertEqual(failure(#"{"format":"other.app","version":1,"events":[]}"#), .notEarningsDocument)
        XCTAssertEqual(failure(#"{"format":"sidegleam.earnings","version":2,"events":[]}"#), .unsupportedVersion(2))
        XCTAssertNil(failure(#"{"events":[]}"#))
        XCTAssertThrowsError(try EarningsCodec.decode(Data(count: EarningsCodec.maxBytes + 1))) {
            XCTAssertEqual($0 as? EarningsCodecError, .tooLarge)
        }
        let many = "{\"events\":[" + Array(repeating: #"{"symbol":"X","day":"2026-01-01"}"#, count: EarningsCodec.maxEvents + 1).joined(separator: ",") + "]}"
        XCTAssertEqual(failure(many), .tooManyEvents)
        for error in [EarningsCodecError.tooLarge, .notEarningsDocument, .unsupportedVersion(2), .tooManyEvents] {
            XCTAssertNotEqual(error.message(chinese: true), error.message(chinese: false))
        }
    }

    // MARK: Store

    @MainActor
    func testStoreTouchesDiskOnlyAfterUserChangeAndPersists() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sidegleam-earnings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("nested/earnings.json")
        let store = EarningsStore(fileURL: url)
        store.load()
        XCTAssertTrue(store.events.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path), "opening the calendar must not create files")

        XCTAssertTrue(store.save(edited: event(" smpl.a ", "2026-03-20", est: 1.0), replacing: nil))
        XCTAssertFalse(store.save(edited: event("bad symbol", "2026-03-20"), replacing: nil))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        // Moving the date replaces the entry; changing the estimate keeps the old one as a revision.
        var moved = try XCTUnwrap(store.event(id: "SMPL.A|2026-03-20"))
        moved.day = "2026-03-24"
        moved.epsEstimate = 1.2
        XCTAssertTrue(store.save(edited: moved, replacing: "SMPL.A|2026-03-20"))
        XCTAssertEqual(store.events.map(\.id), ["SMPL.A|2026-03-24"])
        XCTAssertEqual(store.events[0].revisions.map(\.epsEstimate), [1.0])

        store.merge(EarningsSample.events(today: today))
        let reopened = EarningsStore(fileURL: url)
        XCTAssertTrue(reopened.events.isEmpty, "init must not read")
        reopened.load()
        XCTAssertEqual(reopened.events, store.events)
        XCTAssertFalse(reopened.storageFailed)

        reopened.remove(source: .sample)
        XCTAssertEqual(reopened.events.map(\.id), ["SMPL.A|2026-03-24"])
        reopened.delete(id: "SMPL.A|2026-03-24")
        let last = EarningsStore(fileURL: url)
        last.load()
        XCTAssertTrue(last.events.isEmpty)
    }

    @MainActor
    func testCorruptFileIsSetAsideNotOverwritten() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sidegleam-earnings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("earnings.json")
        try Data("{broken".utf8).write(to: url)
        let store = EarningsStore(fileURL: url)
        store.load()
        XCTAssertTrue(store.storageFailed)
        XCTAssertTrue(store.recoveredCorruptFile)
        XCTAssertTrue(store.events.isEmpty)
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("earnings.corrupt.json"), encoding: .utf8), "{broken")
        store.save(edited: event(est: 1), replacing: nil)
        XCTAssertFalse(store.storageFailed)
        XCTAssertEqual(store.events.count, 1)
    }

    // MARK: Twelve Data

    private let providerFixture = """
    {"meta": {"symbol": "SMPL.A", "name": "Sample Co", "currency": "usd", "exchange": "TEST", "exchange_timezone": "America/New_York"},
     "earnings": [
       {"date": "2026-04-28", "time": "After Hours", "eps_estimate": 1.42, "eps_actual": null, "difference": null, "surprise_prc": null},
       {"date": "2026-01-27", "time": "Pre Market", "eps_estimate": "1.25", "eps_actual": 1.36, "difference": 0.11, "surprise_prc": 8.8},
       {"date": "2025-10-28", "time": "Time Not Supplied", "eps_estimate": null, "eps_actual": 1.12},
       {"date": "not-a-date", "time": "After Hours", "eps_estimate": 1, "eps_actual": 1},
       {"time": "After Hours"}
     ], "status": "ok"}
    """

    func testRejectsMismatchedProviderSymbol() {
        XCTAssertThrowsError(try TwelveDataEarnings.parse(Data(providerFixture.utf8), status: 200, symbol: "OTHER", now: stamp))
    }

    func testRequestKeepsKeyOutOfURL() throws {
        let request = try TwelveDataEarnings.request(symbol: " smpl.a ", key: " fixture-key \n")
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "api.twelvedata.com")
        XCTAssertEqual(url.path, "/earnings")
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems, [URLQueryItem(name: "symbol", value: "SMPL.A"), URLQueryItem(name: "outputsize", value: "40")])
        XCTAssertFalse(url.absoluteString.contains("fixture-key"))
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "apikey fixture-key")
        XCTAssertThrowsError(try TwelveDataEarnings.request(symbol: "A&apikey=x", key: "k")) { XCTAssertEqual($0 as? EarningsFetchError, .invalidSymbol) }
        for key in ["", "   ", "line\nbreak", "sp ace"] {
            XCTAssertThrowsError(try TwelveDataEarnings.request(symbol: "SMPL.A", key: key)) { XCTAssertEqual($0 as? EarningsFetchError, .missingKey) }
        }
    }

    func testParseProviderFixture() throws {
        let events = try TwelveDataEarnings.parse(Data(providerFixture.utf8), status: 200, symbol: "smpl.a", now: stamp)
        XCTAssertEqual(events.map(\.day), ["2025-10-28", "2026-01-27", "2026-04-28"])
        XCTAssertTrue(events.allSatisfy { $0.symbol == "SMPL.A" && $0.currency == "USD" && $0.source == .twelveData && $0.revenueActual == nil })
        XCTAssertEqual(events.map(\.session), [.unknown, .beforeOpen, .afterClose])
        XCTAssertNil(events[0].epsEstimate)
        XCTAssertEqual(events[1].epsEstimate, 1.25)
        XCTAssertEqual(events[1].outcome(today: today), .beat)
        XCTAssertEqual(events[2].outcome(today: today), .upcoming)
        XCTAssertEqual(try TwelveDataEarnings.parse(Data(#"{"earnings":[],"status":"ok"}"#.utf8), status: 200, symbol: "SMPL.A", now: stamp), [])
    }

    func testProviderErrorsIncludingUnavailablePlan() {
        func failure(_ body: String, status: Int = 200) -> EarningsFetchError? {
            do { _ = try TwelveDataEarnings.parse(Data(body.utf8), status: status, symbol: "SMPL.A", now: stamp); return nil } catch { return error as? EarningsFetchError }
        }
        XCTAssertEqual(failure(#"{"code":403,"message":"This endpoint is not available on your tier.","status":"error"}"#), .planUnavailable)
        XCTAssertEqual(failure(#"{"code":400,"message":"/earnings is available exclusively with a higher plan. Consider upgrading.","status":"error"}"#), .planUnavailable)
        XCTAssertEqual(failure(#"{"code":429,"message":"You have run out of API credits. Upgrade your plan.","status":"error"}"#), .rateLimited)
        XCTAssertEqual(failure(#"{"code":401,"message":"apikey is incorrect","status":"error"}"#), .unauthorized)
        XCTAssertEqual(failure(#"{"code":404,"message":"symbol not found","status":"error"}"#), .notFound)
        XCTAssertEqual(failure(#"{"code":500,"message":"oops","status":"error"}"#), .server(500))
        XCTAssertEqual(failure("<html>", status: 403), .planUnavailable)
        XCTAssertEqual(failure("<html>", status: 502), .server(502))
        XCTAssertEqual(failure("<html>"), .malformed)
        XCTAssertEqual(failure(#"{"status":"ok"}"#), .malformed)
        XCTAssertTrue(EarningsFetchError.planUnavailable.stopsBatch)
        XCTAssertFalse(EarningsFetchError.notFound.stopsBatch)
        for error in [EarningsFetchError.missingKey, .invalidSymbol, .unauthorized, .planUnavailable, .rateLimited, .notFound, .malformed, .network, .server(500)] {
            XCTAssertNotEqual(error.message(chinese: true), error.message(chinese: false))
        }
    }

    @MainActor
    func testManualBatchSkipsEmptyCalendarCommit() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        var commits = 0
        let store = EarningsStore(fileURL: file) { _, _ in commits += 1 }
        store.load()
        store.merge([event("EMPTY", est: 2, source: .twelveData)], now: stamp)
        let before = store.events
        commits = 0
        let bytes = try Data(contentsOf: file)
        let provider = TwelveDataEarnings(client: WebClient { request in
            let url = try XCTUnwrap(request.url)
            let symbol = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
            let status: Int
            switch symbol {
            case "EMPTY": status = 200
            case "ABSENT": status = 404
            case "LIMIT": status = 429
            default: XCTFail("Unexpected request"); status = 500
            }
            let body = status == 200 ? #"{"earnings":[]}"# : "{}"
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        })
        let report = await EarningsFetchBatch.run(["EMPTY", "ABSENT", "LIMIT", "LATER"], store: store,
                                                  today: today, now: stamp, allowed: { true }) { symbol in
            try await provider.fetch(symbol: symbol, key: "fixture")
        }
        XCTAssertEqual(report.items.map { $0.result }, [.empty, .failed(.notFound), .failed(.rateLimited)])
        XCTAssertEqual(report.unrequested, ["LATER"])
        XCTAssertTrue(report.saved.isEmpty)
        XCTAssertEqual(commits, 0)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(store.events, before)

        let watch = ["NEW", "LATER", "LIMIT", "EMPTY"]
        let candidates = report.retryTargets(watch: watch)
        XCTAssertEqual(candidates, ["LIMIT", "LATER"])
        let choice = EarningsFetchSelection(watch: watch, retry: candidates)
        XCTAssertNil(choice.confirmed(watch: ["NEW", "LATER"], authorized: true))
        let targets = try XCTUnwrap(choice.confirmed(watch: watch, authorized: true))
        let fixture = providerFixture
        let recovered = TwelveDataEarnings(client: WebClient { request in
            let url = try XCTUnwrap(request.url)
            let code = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value)
            let body = fixture.replacingOccurrences(of: "SMPL.A", with: code)
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
        var sent: [String] = []
        let retry = await EarningsFetchBatch.run(targets, store: store, today: today, now: stamp, allowed: { true }) { code in
            sent.append(code)
            return try await recovered.fetch(symbol: code, key: "fixture", now: self.stamp)
        }
        XCTAssertEqual(sent, ["LIMIT", "LATER"])
        XCTAssertEqual(retry.saved, sent)
        XCTAssertEqual(commits, 2)
        XCTAssertTrue(retry.retryTargets(watch: watch).isEmpty)
        var finished = EarningsFetchSelection(watch: watch, retry: retry.retryTargets(watch: watch))
        finished.update(watch: watch + ["EXTRA"])
        finished.restoreDefault()
        XCTAssertTrue(finished.options.isEmpty)
        XCTAssertNil(finished.confirmed(watch: watch + ["EXTRA"], authorized: true))
        XCTAssertTrue(store.events.contains { $0.symbol == "EMPTY" && $0.epsEstimate == 2 })
    }

    func testFetchUsesInjectedClientOnly() async throws {
        let body = Data(providerFixture.utf8)
        let ok = TwelveDataEarnings(client: WebClient { request in
            XCTAssertEqual(request.url?.host, "api.twelvedata.com")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "apikey fixture-key")
            return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
        let events = try await ok.fetch(symbol: "SMPL.A", key: "fixture-key", now: stamp)
        XCTAssertEqual(events.count, 3)

        let offline = TwelveDataEarnings(client: WebClient { _ in throw URLError(.notConnectedToInternet) })
        do {
            _ = try await offline.fetch(symbol: "SMPL.A", key: "fixture-key", now: stamp)
            XCTFail("expected a network error")
        } catch {
            XCTAssertEqual(error as? EarningsFetchError, .network)
        }
    }

    // MARK: Formatting

    func testBilingualFormatting() {
        XCTAssertEqual(EarningsFormat.eps(1.234, currency: "USD"), "$1.23")
        XCTAssertEqual(EarningsFormat.signedEps(0.1, currency: "USD"), "+$0.10")
        XCTAssertEqual(EarningsFormat.signedEps(-0.1, currency: "USD"), "-$0.10")
        XCTAssertEqual(EarningsFormat.percent(8.84), "+8.8%")
        XCTAssertEqual(EarningsFormat.amount(8.65e9, currency: "USD", chinese: false), "USD 8.65B")
        XCTAssertEqual(EarningsFormat.amount(8.65e9, currency: "USD", chinese: true), "USD 86.50亿")
        XCTAssertEqual(EarningsFormat.amount(-2.1e8, currency: "USD", chinese: false, signed: true), "-USD 210.00M")
        XCTAssertEqual(EarningsFormat.amount(2.1e8, currency: "CNY", chinese: true, signed: true), "+CNY 2.10亿")
        XCTAssertEqual(EarningsFormat.amount(950, currency: "USD", chinese: true), "USD 950")
        XCTAssertEqual(EarningsFormat.relative(today, today: today, chinese: false), "Today")
        XCTAssertEqual(EarningsFormat.relative("2026-03-11", today: today, chinese: true), "明天")
        XCTAssertEqual(EarningsFormat.relative("2026-03-19", today: today, chinese: false), "in 9 days")
        XCTAssertEqual(EarningsFormat.relative("2026-03-01", today: today, chinese: true), "9 天前")
        XCTAssertEqual(EarningsFormat.relative("bad", today: today, chinese: true), "")
        XCTAssertTrue(EarningsFormat.dayLong("2026-03-19", chinese: false).contains("2026"))
        XCTAssertEqual(EarningsFormat.dayShort("bad", chinese: false), "bad")
        for session in EarningsSession.allCases { XCTAssertNotEqual(session.label(chinese: true), session.label(chinese: false)) }
        for outcome in [EarningsOutcome.beat, .miss, .inline, .upcoming, .awaiting, .noEstimate] {
            XCTAssertNotEqual(outcome.label(chinese: true), outcome.label(chinese: false))
        }
    }

    func testDraftBuildsAndValidates() throws {
        let zone = TimeZone(identifier: "Asia/Shanghai")!
        var draft = EarningsDraft(symbol: "smpl.a", today: today, zone: zone)
        XCTAssertEqual(EarningsDay.string(draft.date, in: zone), today)
        draft.epsEstimate = " 1,234.5 "
        draft.epsActual = ""
        draft.revenueEstimate = "8650"
        draft.revenueActual = "abc"
        XCTAssertEqual(draft.build(now: stamp, zone: zone), .failure(.number))
        draft.revenueActual = "−12.5"
        let built = try draft.build(now: stamp, zone: zone).get()
        XCTAssertEqual(built.id, "SMPL.A|2026-03-10")
        XCTAssertEqual(built.epsEstimate, 1234.5)
        XCTAssertNil(built.epsActual)
        XCTAssertEqual(built.revenueEstimate, 8.65e9)
        XCTAssertEqual(built.revenueActual, -12.5e6)
        XCTAssertEqual(built.source, .manual)

        // Editing keeps source and history, and shows revenue in millions.
        var existing = event(est: 1, revEst: 8.65e9, source: .twelveData)
        existing.revisions = [EarningsRevision(asOf: "2026-01-01", epsEstimate: 0.9, revenueEstimate: nil)]
        var edit = EarningsDraft(event: existing, zone: zone)
        XCTAssertEqual(edit.originalID, existing.id)
        XCTAssertEqual(edit.revenueEstimate, "8650")
        XCTAssertEqual(edit.epsActual, "")
        edit.symbol = "bad symbol"
        XCTAssertEqual(edit.build(now: stamp, zone: zone), .failure(.symbol))
        edit.symbol = "SMPL.A"
        edit.currency = "US"
        XCTAssertEqual(edit.build(now: stamp, zone: zone), .failure(.currency))
        edit.currency = "usd"
        let rebuilt = try edit.build(now: stamp, zone: zone).get()
        XCTAssertEqual(rebuilt.source, .twelveData)
        XCTAssertEqual(rebuilt.revisions, existing.revisions)
        XCTAssertEqual(rebuilt.day, existing.day)
    }
}
