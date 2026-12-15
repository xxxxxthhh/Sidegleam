import XCTest
@testable import Sidegleam

// Consensus parity: supplied EPS trend checks, local pre-report snapshots, freezing at the report day,
// per-metric currency, revision counts, merge safety and store write checks. Fixtures are synthetic.
final class EarningsConsensusTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_796_000_000) // 2026-11-29 UTC
    private let day: TimeInterval = 86_400
    private let utc = TimeZone(identifier: "UTC")!

    private func snap(_ at: Date, eps: Double? = nil, epsCcy: String? = "USD", rev: Double? = nil, revCcy: String? = "USD",
                      trend: EarningsEpsTrend? = nil, analysts: Int? = nil) -> EarningsConsensusSnapshot {
        EarningsConsensusSnapshot(takenAt: at, epsEstimate: eps, epsCurrency: eps == nil ? nil : epsCcy,
                                  revenueEstimate: rev, revenueCurrency: rev == nil ? nil : revCcy, epsAnalysts: analysts, epsTrend: trend)
    }

    private func entry(_ day: String = "2027-01-28", eps: Double? = nil, rev: Double? = nil, currency: String = "USD",
                       snaps: [EarningsConsensusSnapshot] = [], trend: EarningsEpsTrend? = nil, at: Date? = nil,
                       source: EarningsSource = .manual) -> EarningsEvent {
        EarningsEvent(symbol: "SMPL.A", day: day, session: .afterClose, fiscalPeriod: nil, currency: currency, epsEstimate: eps,
                      revenueEstimate: rev, source: source, updatedAt: at ?? t0, epsTrend: trend, consensus: snaps)
    }

    private func summary(_ e: EarningsEvent, now: Date? = nil) throws -> EarningsConsensusSummary {
        try XCTUnwrap(EarningsConsensus.summary(for: e, now: now ?? t0.addingTimeInterval(day)))
    }

    private func tempDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("sidegleam-consensus-\(UUID().uuidString)")
    }

    // MARK: Import and codec (legacy parsesEpsTrendAndAnalystCountsFor0qOnly, parsesResultsWithPerMetricCurrency)

    func testImportReadsTrendCoverageCountsSnapshotsAndPerMetricCurrency() throws {
        let fixture = """
        {"format": "sidegleam.earnings", "version": 1, "events": [
          {"symbol": "SMPL.T", "day": "2027-01-14", "currency": "twd", "epsCurrency": "usd", "epsEstimate": 1.25, "revenueEstimate": 5.0e10,
           "epsTrend": {"current": 1.25, "7daysAgo": 1.2, "30daysAgo": 1.1, "90daysAgo": 1.0, "currency": "USD"},
           "epsAnalysts": 31, "revenueAnalysts": 0, "revisionCounts": {"upLast7Days": 3, "downLast7Days": 1, "upLast30Days": -2},
           "consensus": [
             {"takenAt": "2026-12-01", "epsEstimate": 1.2, "epsCurrency": "USD", "revenueEstimate": 4.9e10, "revenueCurrency": "TWD"},
             {"takenAt": "2026-12-05T08:00:00Z", "epsEstimate": 1.25, "epsCurrency": "USD"},
             {"takenAt": "nope", "epsEstimate": 9},
             {"takenAt": "2026-12-06", "epsCurrency": "USD"}
           ]},
          {"symbol": "SMPL.U", "day": "2027-01-15", "epsCurrency": "dollars"},
          {"symbol": "SMPL.V", "day": "2027-01-16", "epsTrend": {"7daysAgo": 1}, "epsAnalysts": "many", "revisionCounts": [1]}
        ]}
        """
        let result = try EarningsCodec.decode(Data(fixture.utf8), markAs: .imported)
        XCTAssertEqual(result.skipped, 1, "an invalid per-metric currency rejects the row like the main currency")
        let t = try XCTUnwrap(result.events.first { $0.symbol == "SMPL.T" })
        XCTAssertEqual(t.currency, "TWD")
        XCTAssertEqual(t.epsCurrencyCode, "USD")
        XCTAssertEqual(t.revenueCurrencyCode, "TWD")
        XCTAssertNil(t.revenueCurrency, "the entry currency is implied")
        XCTAssertEqual(t.epsTrend, EarningsEpsTrend(current: 1.25, d7: 1.2, d30: 1.1, d60: nil, d90: 1.0, currency: "USD"))
        XCTAssertEqual(t.epsAnalysts, 31)
        XCTAssertNil(t.revenueAnalysts, "zero analysts means unknown")
        XCTAssertEqual(t.revisionCounts, EarningsRevisionCounts(upLast7Days: 3, downLast7Days: 1, upLast30Days: nil, downLast30Days: nil))
        XCTAssertEqual(t.consensus.count, 2, "bad and empty snapshots are dropped, not the row")
        XCTAssertEqual(t.consensus[0].takenAt, EarningsDay.date("2026-12-01"))
        XCTAssertEqual(t.consensus[0].revenueCurrency, "TWD")
        let v = try XCTUnwrap(result.events.first { $0.symbol == "SMPL.V" })
        XCTAssertNil(v.epsTrend)
        XCTAssertNil(v.epsAnalysts)
        XCTAssertNil(v.revisionCounts)
        XCTAssertEqual(result.currencyOmitted, ["SMPL.V|2027-01-16"])
    }

    // MARK: Older files and round trip (legacy legacyCache…, newCacheFieldsRoundTrip)

    func testFilesWithoutConsensusStillLoadAndNewFieldsRoundTrip() throws {
        let old = #"{"format":"sidegleam.earnings","version":1,"events":[{"symbol":"SMPL.A","day":"2026-03-20","currency":"USD","epsEstimate":1.0,"revisions":[],"source":"manual","updatedAt":"2026-02-25T00:00:00Z"}]}"#
        let loaded = try XCTUnwrap(EarningsCodec.decode(Data(old.utf8)).events.first)
        XCTAssertTrue(loaded.consensus.isEmpty)
        XCTAssertNil(loaded.epsTrend)
        XCTAssertEqual(loaded.epsCurrencyCode, "USD")
        let plain = try XCTUnwrap(String(data: EarningsCodec.encode([loaded], now: t0), encoding: .utf8))
        XCTAssertFalse(plain.contains("consensus"), "empty consensus detail adds no keys")
        XCTAssertFalse(plain.contains("epsCurrency"))

        var rich = entry(eps: 1.25, rev: 5e10, currency: "TWD", snaps: [snap(t0, eps: 1.25, rev: 5e10, revCcy: "TWD", analysts: 4)],
                         trend: EarningsEpsTrend(current: 1.25, d7: 1.2))
        rich.epsCurrency = "USD"
        rich.epsAnalysts = 31
        rich.revisionCounts = EarningsRevisionCounts(upLast7Days: 2, downLast7Days: 0)
        let data = try EarningsCodec.encode([rich], now: t0)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("7daysAgo"))
        XCTAssertEqual(try EarningsCodec.decode(data).events, [rich])
    }

    // MARK: Trend check (legacy epsTrendMustAgreeWithAvg)

    func testTrendMustAgreeWithEstimateAndCurrency() {
        let trend = EarningsEpsTrend(current: 1.25, d7: 1.2)
        XCTAssertEqual(EarningsConsensus.check(trend, estimate: 1.25, currency: "USD"), .success(trend))
        XCTAssertEqual(EarningsConsensus.check(EarningsEpsTrend(current: 1.2504, d7: 1.2), estimate: 1.25, currency: "USD")?.map(\.current), .success(1.2504))
        XCTAssertEqual(EarningsConsensus.check(EarningsEpsTrend(current: 1.31, d7: 1.2), estimate: 1.25, currency: "USD"), .failure(.mismatch))
        XCTAssertEqual(EarningsConsensus.check(trend, estimate: nil, currency: "USD"), .failure(.noEstimate))
        XCTAssertEqual(EarningsConsensus.check(EarningsEpsTrend(current: 1.25, d7: 1.2, currency: "TWD"), estimate: 1.25, currency: "USD"), .failure(.currency))
        XCTAssertNil(EarningsConsensus.check(nil, estimate: 1.25, currency: "USD"), "no trend is not a rejection")
        XCTAssertNil(EarningsConsensus.cleanTrend(EarningsEpsTrend(current: .nan, d7: 1)))
        XCTAssertNil(EarningsConsensus.cleanTrend(EarningsEpsTrend(current: 1, d7: 1, currency: "dollars")))
        XCTAssertNil(EarningsConsensus.cleanAnalysts(0))
    }

    // MARK: Changes (legacy yahooTrendGivesNominalSpans…, localHistory…, lessThanSevenDays…)

    func testCompanyRevisionsUseSeparateEndpointsAndIgnoreFutureOrPostReportInputs() throws {
        let trend = EarningsEpsTrend(current: 1.25, d7: 1.2, d30: 1.1)
        let pts = [snap(t0 - 10 * day, rev: 200), snap(t0 - day, rev: 150), snap(t0 + day, rev: 900)]
        var event = entry(eps: 1.25, snaps: pts, trend: trend)
        let rows = EarningsConsensus.companyRevisions(event, now: t0)
        XCTAssertEqual(rows.map(\.metric), [.eps, .revenue])
        XCTAssertEqual(rows.map(\.asOf), [t0, t0 - day])
        XCTAssertEqual(rows.first?.changes.map(\.window), [7, 30])
        XCTAssertEqual(rows.last?.changes.first?.direction, .down)
        XCTAssertEqual(rows.last?.changes.first?.spanDays, 9)
        event.updatedAt = t0 + 1
        XCTAssertEqual(EarningsConsensus.companyRevisions(event, now: t0).map(\.metric), [.revenue])
        event.updatedAt = try XCTUnwrap(EarningsConsensus.reportCutoff(event.day))
        event.epsActual = 1.35
        XCTAssertEqual(EarningsConsensus.companyRevisions(event, now: event.updatedAt).map(\.metric), [.revenue])
        event.consensus = [snap(t0 - 10 * day, rev: 200), snap(t0, rev: 150, revCcy: "CAD")]
        XCTAssertTrue(EarningsConsensus.companyRevisions(event, now: event.updatedAt).isEmpty)
        event.consensus = [snap(t0, rev: 150)]
        XCTAssertTrue(EarningsConsensus.companyRevisions(event, now: event.updatedAt).isEmpty)
    }

    func testHistoryAndCompanyShareViewingTimeAndReportCutoff() throws {
        let cutoff = try XCTUnwrap(EarningsConsensus.reportCutoff("2027-01-28"))
        let pts = [snap(t0 - 8 * day, eps: 1), snap(t0, eps: 1.1), snap(t0 + 1, eps: 1.2), snap(cutoff, eps: 2)]
        let event = entry(eps: 1.2, snaps: pts, trend: EarningsEpsTrend(current: 1.2, d7: 0.8), at: t0 + 1)
        let history = try summary(event, now: t0)
        XCTAssertEqual(history.snapshots, Array(pts.prefix(2)))
        XCTAssertEqual(history.asOf, t0)
        XCTAssertFalse(history.epsFromTrend)
        XCTAssertTrue(history.notes.contains(.ignoredFuture(1)))
        XCTAssertTrue(history.notes.contains(.ignoredAfterReport(1)))
        XCTAssertTrue(history.notes.contains(.trendOutsideWindow))
        XCTAssertEqual(history.eps.compactMap(\.change), EarningsConsensus.companyRevisions(event, now: t0).first?.changes)
        let advanced = try summary(event, now: t0 + 1)
        XCTAssertTrue(advanced.epsFromTrend)
        XCTAssertEqual(advanced.snapshots.count, 3)
        XCTAssertEqual(event.consensus, pts)
        var reported = event
        reported.updatedAt = cutoff
        reported.epsActual = 1.3
        let frozen = try summary(reported, now: cutoff)
        XCTAssertFalse(frozen.epsFromTrend)
        XCTAssertEqual(frozen.snapshots.last?.takenAt, t0 + 1)
        XCTAssertTrue(frozen.notes.contains(.trendOutsideWindow))
        let excluded = entry(snaps: [snap(cutoff, eps: 2)])
        let explanation = try summary(excluded, now: cutoff)
        XCTAssertEqual(explanation.notes, [.ignoredAfterReport(1)])
        XCTAssertTrue(explanation.snapshots.isEmpty)
        XCTAssertTrue(EarningsConsensus.companyRevisions(excluded, now: cutoff).isEmpty)
    }

    func testSuppliedTrendGivesNominalSpans() throws {
        let s = try summary(entry(eps: 1.25, trend: EarningsEpsTrend(current: 1.25, d7: 1.2, d30: 1.1)))
        XCTAssertTrue(s.epsFromTrend)
        XCTAssertNil(s.frozenAt)
        let changes = s.eps.compactMap(\.change)
        XCTAssertEqual(changes.map(\.window), [7, 30], "windows that were not supplied are not written")
        XCTAssertEqual(changes[0].source, .trend)
        XCTAssertEqual(changes[0].direction, .up)
        XCTAssertEqual(try XCTUnwrap(changes[0].ratio), 0.041667, accuracy: 1e-5)
        XCTAssertEqual(EarningsConsensusText.line(s.eps, .eps, chinese: true), "近 7 天 1.20→1.25 USD +4.2% · 近 30 天 +13.6%")
        XCTAssertEqual(EarningsConsensusText.line(s.eps, .eps, chinese: false), "Last 7 days 1.20→1.25 USD +4.2% · Last 30 days +13.6%")
        XCTAssertEqual(s.revenue, [.unavailable(.noSnapshot)])
        // A trend without a 7-day value says so before the windows it has.
        let partial = try summary(entry(eps: 1.25, trend: EarningsEpsTrend(current: 1.25, d30: 1.1)))
        XCTAssertEqual(partial.eps.first, .unavailable(.trendMissing7))
    }

    func testLocalHistoryShowsActualSpanAndSkipsDuplicateStart() throws {
        let pts = [snap(t0 - 40 * day, rev: 4.6e10), snap(t0 - 9 * day, rev: 4.8e10), snap(t0 - 3 * day, rev: 4.9e10), snap(t0, eps: 1.25, rev: 5.0e10)]
        let s = try summary(entry(eps: 1.25, snaps: pts))
        let changes = s.revenue.compactMap(\.change)
        XCTAssertEqual(changes.map(\.spanDays), [9, 40])
        XCTAssertEqual(changes.map(\.from), [4.8e10, 4.6e10])
        XCTAssertTrue(changes.allSatisfy { $0.source == .local && $0.direction == .up })
        XCTAssertTrue(EarningsConsensusText.line(s.revenue, .revenue, chinese: true).hasPrefix("本机 9 天 480.00亿→500.00亿 USD +4.2%"))
        XCTAssertTrue(EarningsConsensusText.line(s.revenue, .revenue, chinese: false).hasPrefix("Local 9 days 48.00B→50.00B USD +4.2%"))
        let short = try summary(entry(eps: 1.25, snaps: Array(pts.dropFirst())))
        XCTAssertEqual(short.revenue.count, 1, "a 30-day start equal to the 7-day start is not repeated")
        XCTAssertEqual(s.eps, [.unavailable(.shortHistory(span: 0, window: 7))])
        XCTAssertEqual(EarningsConsensusText.line(s.eps, .eps, chinese: true), "本机只有不到 1 天的发布前快照，不足 7 天")
    }

    func testLessThanSevenDaysIsNotCompared() throws {
        let s = try summary(entry(snaps: [snap(t0 - 3 * day, rev: 4.9e10), snap(t0, rev: 5.0e10)]))
        XCTAssertEqual(EarningsConsensusText.line(s.revenue, .revenue, chinese: true), "本机快照只跨 3 天，不足 7 天")
        XCTAssertEqual(EarningsConsensusText.line(s.revenue, .revenue, chinese: false), "Snapshots span only 3 days, 7 needed")
        let edge = try summary(entry(snaps: [snap(t0 - 6.6 * day, rev: 4.9e10), snap(t0, rev: 5.0e10)]))
        XCTAssertEqual(edge.revenue.first?.change?.spanDays, 7, "6.6 days is within the 12-hour slack")
    }

    func testCurrencyMismatchOrUnknownIsNotCompared() throws {
        let switched = try summary(entry(snaps: [snap(t0 - 10 * day, rev: 1.6e12, revCcy: "TWD"), snap(t0, rev: 5.0e10)]))
        XCTAssertEqual(switched.revenue, [.unavailable(.currencyMismatch(from: "TWD", to: "USD"))])
        XCTAssertEqual(EarningsConsensusText.line(switched.revenue, .revenue, chinese: true), "营收预期币种不一致（TWD → USD），不比较")
        let unknown = try summary(entry(snaps: [snap(t0 - 10 * day, rev: 4.8e10), snap(t0, rev: 5.0e10, revCcy: nil)]))
        XCTAssertEqual(unknown.revenue, [.unavailable(.currencyUnknown)])
        let oldUnknown = try summary(entry(snaps: [snap(t0 - 10 * day, rev: 4.8e10, revCcy: nil), snap(t0, rev: 5.0e10)]))
        XCTAssertNil(oldUnknown.revenue.first?.change)
    }

    func testLossEstimatesOnlyShowDifference() throws {
        let s = try summary(entry(eps: -0.15, snaps: [snap(t0 - 8 * day, eps: -0.20), snap(t0, eps: -0.15)]))
        let c = try XCTUnwrap(s.eps.first?.change)
        XCTAssertNil(c.ratio)
        XCTAssertEqual(c.direction, .up, "a smaller loss is a raise")
        XCTAssertEqual(EarningsConsensusText.line(s.eps, .eps, chinese: true), "本机 8 天 -0.20→-0.15 USD 差 +0.05")
        XCTAssertEqual(EarningsConsensusText.line(s.eps, .eps, chinese: false), "Local 8 days -0.20→-0.15 USD diff +0.05")
        XCTAssertTrue(s.notes.contains(.lossOnlyDifference))
        let flip = try summary(entry(snaps: [snap(t0 - 8 * day, eps: 0.05), snap(t0, eps: -0.02)]))
        XCTAssertNil(flip.eps.first?.change?.ratio)
    }

    func testThinCoverageAndRejectedTrendAreNoted() throws {
        var e = entry(eps: 1.25, snaps: [snap(t0 - 8 * day, eps: 1.2), snap(t0, eps: 1.25)], trend: EarningsEpsTrend(current: 1.31, d7: 1.2))
        e.epsAnalysts = 2
        let s = try summary(e)
        XCTAssertFalse(s.epsFromTrend)
        XCTAssertEqual(s.eps.first?.change?.source, .local)
        XCTAssertTrue(s.notes.contains(.trendRejected(.mismatch)))
        XCTAssertTrue(s.notes.contains(.thinCoverage(2)))
        XCTAssertTrue(EarningsConsensusText.note(.trendRejected(.mismatch), chinese: true).contains("未采用"))
        // Coverage or counts alone still make a summary; nothing at all does not.
        var counted = entry()
        counted.revisionCounts = EarningsRevisionCounts(upLast30Days: 4, downLast30Days: 1)
        XCTAssertEqual(try summary(counted).counts?.upLast30Days, 4)
        XCTAssertEqual(EarningsConsensusText.counts(try XCTUnwrap(counted.revisionCounts), window: 30, chinese: false), "Last 30 days: 4 raised · 1 cut")
        XCTAssertNil(EarningsConsensusText.counts(try XCTUnwrap(counted.revisionCounts), window: 7, chinese: false))
        XCTAssertNil(EarningsConsensus.summary(for: entry(), now: t0))
    }

    // MARK: Freezing and recording (legacy publishedQuarterIsFrozen…, historyNotRecorded…, historyDedupes…, reportedQuarterIsNotSnapshotted…)

    func testActualPublicationRecoversSameDayConsensusOnlyBeforeTheInstant() throws {
        let moment = EarningsMoment(day: "2027-01-28", time: "16:05", zone: "America/New_York")
        let at = try XCTUnwrap(moment.instant)
        let fallback = try XCTUnwrap(EarningsConsensus.reportCutoff(moment.day))
        let pts = [snap(at - 8 * day, eps: 1), snap(at - 1, eps: 1.2), snap(at, eps: 2), snap(at + 1, eps: 3)]
        var result = entry(moment.day, snaps: pts, at: at)
        result.releaseTime = moment
        result.callTime = moment
        result.epsActual = 0
        XCTAssertEqual(try summary(result, now: at).frozenAt, fallback)
        XCTAssertEqual(EarningsConsensus.attached(result, now: at).epsEstimate, 1)
        result.reportedTime = moment
        XCTAssertEqual(try summary(result, now: at - 1).frozenAt, fallback)
        let frozen = try summary(result, now: at)
        XCTAssertEqual(frozen.frozenAt, at)
        XCTAssertEqual(frozen.snapshots, Array(pts.prefix(2)))
        XCTAssertTrue(frozen.notes.contains(.ignoredAfterReport(2)))
        XCTAssertTrue(frozen.notes.contains(.estimateFromSnapshot(.eps, at - 1)))
        XCTAssertEqual(EarningsConsensus.attached(result, now: at + day).epsEstimate, 1.2)
        XCTAssertEqual(EarningsConsensus.companyRevisions(result, now: at).first?.asOf, at - 1)
        XCTAssertNil(result.epsEstimate)
        result.epsEstimate = 1.3
        XCTAssertEqual(EarningsConsensus.record(result, at: at - 2).outcome, .reported)
        result.epsActual = nil
        XCTAssertEqual(EarningsConsensus.comparisonCutoff(result, now: at), fallback)
        XCTAssertEqual(EarningsConsensus.record(result, at: at - 2).outcome, .afterReport)
    }

    func testReportDayFreezesSnapshots() throws {
        let cutoff = try XCTUnwrap(EarningsConsensus.reportCutoff("2027-01-28"))
        XCTAssertEqual(cutoff, EarningsDay.date("2027-01-28")?.addingTimeInterval(-14 * 3600))
        let pts = [snap(cutoff - 10 * day, rev: 4.8e10), snap(cutoff - day, rev: 4.9e10), snap(cutoff + 3600, rev: 9.9e10)]
        let s = try summary(entry(rev: 9.9e10, snaps: pts), now: cutoff + 2 * day)
        XCTAssertEqual(s.frozenAt, cutoff)
        XCTAssertEqual(s.asOf, cutoff - day)
        XCTAssertEqual(s.revenue.first?.change?.to, 4.9e10)
        XCTAssertTrue(s.notes.contains(.ignoredAfterReport(1)))

        let tracking = entry(eps: 1.0, at: cutoff - 3600)
        XCTAssertEqual(EarningsConsensus.record(tracking, at: cutoff - 3600).outcome, .recorded)
        XCTAssertEqual(EarningsConsensus.record(tracking, at: cutoff).outcome, .afterReport)
        var reported = tracking
        reported.epsActual = 1.1
        XCTAssertEqual(EarningsConsensus.record(reported, at: cutoff - day).outcome, .reported)
        XCTAssertEqual(EarningsConsensus.record(entry(), at: cutoff - day).outcome, .noEstimate)
        XCTAssertEqual(EarningsConsensus.captured(reported, now: cutoff - day), reported)
        // An entry without a plausible update time is never dated by guesswork.
        let undated = entry(eps: 1.0, at: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(EarningsConsensus.captured(undated, now: t0), undated)
        let future = entry(eps: 1.0, at: t0 + day)
        XCTAssertEqual(EarningsConsensus.captured(future, now: t0), future)
    }

    func testHistoryDedupesUnchangedValuesWithinCadence() {
        var h = EarningsConsensus.recorded([], snap(t0, rev: 5e10), cutoff: nil)
        h = EarningsConsensus.recorded(h, snap(t0 + 6 * 3600, rev: 5e10), cutoff: nil)
        XCTAssertEqual(h.count, 1)
        h = EarningsConsensus.recorded(h, snap(t0 + 7 * 3600, rev: 5.1e10), cutoff: nil)
        XCTAssertEqual(h.count, 2)
        h = EarningsConsensus.recorded(h, snap(t0 + 30 * 3600, rev: 5.1e10), cutoff: nil)
        XCTAssertEqual(h.count, 3)
        XCTAssertEqual(EarningsConsensus.recorded(h, snap(t0 - day, rev: 1), cutoff: nil), h, "older than the latest is not recorded")
        XCTAssertEqual(EarningsConsensus.recorded(h, snap(t0 + 40 * 3600, rev: 1), cutoff: t0 + 40 * 3600), h)
    }

    // MARK: Pruning (legacy pruningFrozenQuarterKeepsRevisionIdentical, tracking branch)

    func testDenseHistoryPreservesRevisionBasesAndSparseEstimateAcrossMergeAndReload() throws {
        let moment = EarningsMoment(day: "2026-11-27", time: "16:01", zone: "America/New_York")
        let at = try XCTUnwrap(moment.instant)
        let prior = [snap(at - 41 * day, eps: 0.8), snap(at - 31 * day, eps: 0.9),
                     snap(at - 8 * day, eps: 1), snap(at - 3600, rev: 100), snap(at - 1, eps: 1.2)]
        var event = entry(moment.day, snaps: prior, at: at)
        event.reportedTime = moment
        event.revenueActual = 110
        let after = (0..<250).map { snap(at + Double($0), eps: 8, rev: 900) }
        let incoming = entry(moment.day, snaps: after, at: at + 300)
        let merged = try XCTUnwrap(EarningsMath.merge(existing: [event], incoming: [incoming]).events.first)
        var full = event
        full.consensus += after
        let archive = try EarningsCodec.encode([full], now: t0)
        let decoded = try XCTUnwrap(EarningsCodec.decode(archive, now: t0).events.first)
        let saved = try EarningsCodec.encode([decoded], now: t0)
        let reopened = try XCTUnwrap(EarningsCodec.decode(saved, now: t0).events.first)
        XCTAssertEqual(decoded.consensus, reopened.consensus)
        let reference = try summary(event, now: t0)
        XCTAssertEqual(reference.eps.compactMap(\.change).map(\.window), [7, 30])
        for row in [merged, decoded, reopened] {
            XCTAssertEqual(row.consensus.count, EarningsConsensus.maxSnapshots)
            XCTAssertEqual(row.consensus.last?.takenAt, after.last?.takenAt)
            XCTAssertEqual(try summary(row, now: t0).eps, reference.eps)
            XCTAssertEqual(EarningsConsensus.attached(row, now: t0).revenueEstimate, 100)
        }
    }

    func testTrackingCapPreservesWindowsWithMoreThanTwoHundredRecentUpdates() {
        var pts = [snap(t0 - 61 * day, eps: 0.6), snap(t0 - 31 * day, eps: 0.8), snap(t0 - 8 * day, eps: 1)]
        pts += (0..<240).map { snap(t0 - Double(239 - $0), eps: 1.1 + Double($0) / 1000) }
        let kept = EarningsConsensus.pruned(pts)
        XCTAssertEqual(kept.count, EarningsConsensus.maxSnapshots)
        XCTAssertEqual(EarningsConsensus.localLines(kept, .eps), EarningsConsensus.localLines(pts, .eps))
        XCTAssertEqual(EarningsConsensus.pruned(kept), kept)
    }

    func testPruningKeepsChangesIdentical() throws {
        var pts: [EarningsConsensusSnapshot] = []
        for i in stride(from: 60, through: 0, by: -1) {
            pts.append(snap(t0 - Double(i) * day, eps: 1 + Double(60 - i) * 0.001, rev: 4.0e10 + Double(60 - i) * 1e8))
        }
        let kept = EarningsConsensus.pruned(pts)
        XCTAssertLessThan(kept.count, pts.count)
        XCTAssertGreaterThanOrEqual(kept.count, 41)
        let full = try summary(entry(eps: 1.06, snaps: pts))
        let trimmed = try summary(entry(eps: 1.06, snaps: kept))
        XCTAssertEqual(trimmed.eps, full.eps)
        XCTAssertEqual(trimmed.revenue, full.revenue)
        XCTAssertEqual(full.revenue.compactMap(\.change).map(\.spanDays), [7, 30])
        XCTAssertEqual(EarningsConsensus.essential(pts).count, 4, "first, the 7- and 30-day starts, and latest")
    }

    // MARK: Estimate from a pre-report snapshot (legacy revenueEstimateOnlyFromPreReportSnapshotOfSameQuarter, unknownCurrencyIsNotCompared)

    func testMissingEstimateComesOnlyFromSameCurrencyPreReportSnapshot() throws {
        let cutoff = try XCTUnwrap(EarningsConsensus.reportCutoff("2026-10-27"))
        func reported(_ snaps: [EarningsConsensusSnapshot]) -> EarningsEvent {
            var e = entry("2026-10-27", currency: "KRW", snaps: snaps)
            e.revenueActual = 95e12
            return e
        }
        let before = reported([snap(cutoff - day, rev: 99.68e12, revCcy: "KRW")])
        let attached = EarningsConsensus.attached(before)
        XCTAssertEqual(attached.revenueEstimate, 99.68e12)
        XCTAssertEqual(attached.revenueVerdict, .miss)
        XCTAssertNil(before.revenueEstimate, "stored data is unchanged")
        XCTAssertTrue(try summary(before, now: t0).notes.contains(.estimateFromSnapshot(.revenue, cutoff - day)))
        XCTAssertNil(EarningsConsensus.preReportEstimate(reported([snap(cutoff + 60, rev: 99.68e12, revCcy: "KRW")]), .revenue))
        XCTAssertNil(EarningsConsensus.preReportEstimate(reported([snap(cutoff - day, rev: 99.68e12, revCcy: "USD")]), .revenue))
        XCTAssertNil(EarningsConsensus.preReportEstimate(reported([snap(cutoff - day, rev: 99.68e12, revCcy: nil)]), .revenue))
        var withEstimate = before
        withEstimate.revenueEstimate = 100e12
        XCTAssertNil(EarningsConsensus.preReportEstimate(withEstimate, .revenue), "a supplied estimate is never replaced")
    }

    // MARK: Merge (legacy metricMergeKeepsEstimateAndCurrencyUnlessCurrencyChanges, mergeKeepsOldQuarters…)

    func testMergeKeepsPerMetricCurrencyUnlessItChanges() throws {
        var old = entry("2027-01-14", eps: 4.5, currency: "TWD")
        old.symbol = "SMPL.T"
        old.epsCurrency = "USD"
        old.epsActual = 4.8
        old.revenueActual = 1.49e12
        old.epsAnalysts = 20
        // A provider row priced in USD that supplies EPS only.
        var provider = EarningsEvent(symbol: "SMPL.T", day: "2027-01-14", currency: "USD", epsActual: 4.81, source: .twelveData, updatedAt: t0 + day)
        var merged = try XCTUnwrap(EarningsMath.merge(existing: [old], incoming: [provider]).events.first)
        XCTAssertEqual(merged.epsActual, 4.81)
        XCTAssertEqual(merged.epsEstimate, 4.5)
        XCTAssertEqual(merged.epsCurrencyCode, "USD")
        XCTAssertEqual(merged.revenueActual, 1.49e12)
        XCTAssertEqual(merged.revenueCurrencyCode, "TWD", "revenue was not supplied, so its currency stays")
        XCTAssertEqual(merged.epsAnalysts, 20)
        XCTAssertEqual(merged.source, .manual)
        // An explicit EPS currency change does not splice the old estimate under the new label.
        provider.epsCurrency = "TWD"
        provider.epsActual = 150
        merged = try XCTUnwrap(EarningsMath.merge(existing: [old], incoming: [provider]).events.first)
        XCTAssertEqual(merged.epsCurrencyCode, "TWD")
        XCTAssertEqual(merged.epsActual, 150)
        XCTAssertNil(merged.epsEstimate)
        // Snapshots merge by instant; incoming wins at the same instant.
        var a = old
        a.consensus = [snap(t0, eps: 4.4), snap(t0 + day, eps: 4.5)]
        var b = provider
        b.consensus = [snap(t0 + day, eps: 4.55), snap(t0 + 2 * day, eps: 4.6)]
        XCTAssertEqual(try XCTUnwrap(EarningsMath.merge(existing: [a], incoming: [b]).events.first).consensus.map(\.epsEstimate), [4.4, 4.55, 4.6])
    }

    // MARK: P1 data safety

    func testProviderRefreshNeverTakesOverOrDropsUserRows() throws {
        let today = "2026-03-10"
        var manual = EarningsEvent(symbol: "SMPL.A", day: "2026-03-27", currency: "CAD", epsEstimate: 0.5, revenueEstimate: 5e8,
                                   source: .manual, updatedAt: t0)
        manual.fiscalPeriod = "Q1"
        let fetched = EarningsEvent(symbol: "SMPL.A", day: "2026-03-27", currency: "USD", epsEstimate: 0.55, source: .twelveData, updatedAt: t0 + day)
        let refreshed = EarningsMath.reconcile(existing: [manual], fetched: [fetched], symbol: "SMPL.A", today: today)
        let row = try XCTUnwrap(refreshed.events.first)
        XCTAssertEqual(row.source, .manual, "a provider refresh does not relabel a user row")
        XCTAssertEqual(row.revenueEstimate, 5e8)
        XCTAssertEqual(row.revenueCurrencyCode, "CAD")
        XCTAssertEqual(row.epsEstimate, 0.55)
        // The provider reschedules: the user row stays.
        let moved = EarningsEvent(symbol: "SMPL.A", day: "2026-04-03", currency: "USD", epsEstimate: 0.55, source: .twelveData, updatedAt: t0 + day)
        let rescheduled = EarningsMath.reconcile(existing: refreshed.events, fetched: [moved], symbol: "SMPL.A", today: today)
        XCTAssertEqual(rescheduled.events.map(\.id), ["SMPL.A|2026-03-27", "SMPL.A|2026-04-03"])
        XCTAssertEqual(rescheduled.summary.removed, 0)
        // A provider row the user enriched (revenue, period or consensus) is not dropped either.
        var enriched = fetched
        enriched.revenueEstimate = 4e8
        XCTAssertFalse(EarningsMath.providerOnly(enriched))
        XCTAssertEqual(EarningsMath.reconcile(existing: [enriched], fetched: [moved], symbol: "SMPL.A", today: today).summary.removed, 0)
        XCTAssertEqual(EarningsMath.reconcile(existing: [fetched], fetched: [moved], symbol: "SMPL.A", today: today).summary.removed, 1)
    }

    func testSparseImportKeepsStoredCurrency() throws {
        var stored = EarningsEvent(symbol: "SMPL.A", day: "2026-03-27", currency: "CAD", epsEstimate: 1.0, revenueEstimate: 5e8, source: .manual, updatedAt: t0)
        stored.epsCurrency = "USD"
        let sparse = #"{"events":[{"symbol":"SMPL.A","day":"2026-03-27","epsEstimate":1.1}]}"#
        let file = try EarningsCodec.decode(Data(sparse.utf8), markAs: .imported)
        XCTAssertEqual(file.currencyOmitted, ["SMPL.A|2026-03-27"])
        let merged = try XCTUnwrap(EarningsMath.merge(existing: [stored], incoming: file.events, currencyOmitted: file.currencyOmitted).events.first)
        XCTAssertEqual(merged.currency, "CAD")
        XCTAssertEqual(merged.epsCurrencyCode, "USD")
        XCTAssertEqual(merged.revenueCurrencyCode, "CAD")
        XCTAssertEqual(merged.epsEstimate, 1.1)
        XCTAssertEqual(merged.revenueEstimate, 5e8)
        XCTAssertEqual(merged.source, .manual)
        // An explicit currency is respected, and only the metrics it supplies move to it.
        let explicit = try EarningsCodec.decode(Data(#"{"events":[{"symbol":"SMPL.A","day":"2026-03-27","currency":"USD","epsEstimate":1.1}]}"#.utf8))
        XCTAssertTrue(explicit.currencyOmitted.isEmpty)
        let moved = try XCTUnwrap(EarningsMath.merge(existing: [stored], incoming: explicit.events).events.first)
        XCTAssertEqual(moved.currency, "USD")
        XCTAssertEqual(moved.revenueCurrencyCode, "CAD")
        XCTAssertEqual(moved.revenueEstimate, 5e8)
    }

    @MainActor
    func testStoreRefusesChangesThatCouldNotBeReadBack() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("earnings.json")
        let store = EarningsStore(fileURL: url)
        store.load()
        func batch(_ prefix: String) -> [EarningsEvent] {
            (0..<2501).map { EarningsEvent(symbol: "\(prefix)\($0)", day: "2026-05-01", updatedAt: t0) }
        }
        XCTAssertEqual(store.merge(batch("A")).added, 2501)
        XCTAssertNil(store.lastRejection)
        XCTAssertEqual(store.merge(batch("B")), EarningsMergeSummary())
        XCTAssertEqual(store.lastRejection, .tooManyEvents)
        XCTAssertEqual(store.events.count, 2501, "the refused change is not applied")
        let reopened = EarningsStore(fileURL: url)
        reopened.load()
        XCTAssertFalse(reopened.storageFailed, "the saved calendar is still readable")
        XCTAssertEqual(reopened.events.count, 2501)
        store.delete(id: "A0|2026-05-01")
        XCTAssertNil(store.lastRejection)
        XCTAssertEqual(store.events.count, 2500)
        XCTAssertNotEqual(EarningsCodecError.tooManyEvents.storeMessage(chinese: true), EarningsCodecError.tooManyEvents.storeMessage(chinese: false))
    }

    @MainActor
    func testCorruptBackupsAreNeverReplaced() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("earnings.json")
        try Data("{first".utf8).write(to: url)
        let first = EarningsStore(fileURL: url)
        first.load()
        XCTAssertEqual(first.corruptBackupName, "earnings.corrupt.json")
        try Data("{second".utf8).write(to: url)
        let second = EarningsStore(fileURL: url)
        second.load()
        XCTAssertTrue(second.recoveredCorruptFile)
        XCTAssertEqual(second.corruptBackupName, "earnings.corrupt-2.json")
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("earnings.corrupt.json"), encoding: .utf8), "{first")
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("earnings.corrupt-2.json"), encoding: .utf8), "{second")
        XCTAssertTrue(second.save(edited: EarningsEvent(symbol: "SMPL.A", day: "2026-05-01", updatedAt: t0), replacing: nil))
        XCTAssertFalse(second.storageFailed)
    }

    // MARK: Store capture and manual record

    @MainActor
    func testQuarterConflictCannotAttachAnotherPeriodsResultsOrDenseHistory() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("earnings.json")
        let store = EarningsStore(fileURL: url)
        store.load()
        var old = entry(eps: 1.2)
        old.fiscalPeriod = "Q3 FY2026"
        old.dateStatus = .confirmed
        XCTAssertTrue(store.save(edited: old, replacing: nil, now: t0))
        let original = try XCTUnwrap(store.event(id: old.id))
        let bytes = try Data(contentsOf: url)
        var incoming = entry(snaps: (0...205).map { snap(t0 - Double($0), eps: 30) })
        incoming.epsActual = 30
        func imported(_ rows: [EarningsEvent]) throws -> EarningsMergeSummary {
            let data = try EarningsCodec.encode(rows, now: t0)
            return store.merge(import: try EarningsCodec.decode(data, markAs: .imported, now: t0), now: t0)
        }
        for period in ["Q4", "4Q2026", "FY2027 Q3", "2027-Q3"] {
            incoming.fiscalPeriod = period
            let result = try imported([incoming])
            XCTAssertEqual(result.periodConflicts, [old.symbol + " · " + old.day])
            XCTAssertEqual(result.added + result.updated + result.revised, 0)
            XCTAssertEqual(try Data(contentsOf: url), bytes)
        }
        var other = incoming
        other.symbol = "SMPL.A:TSX"
        let mixed = try imported([incoming, other])
        XCTAssertEqual(mixed.added, 1)
        XCTAssertEqual(mixed.periodConflicts.count, 1)
        let reopened = EarningsStore(fileURL: url)
        reopened.load()
        XCTAssertEqual(reopened.event(id: old.id), original)
        XCTAssertEqual(reopened.event(id: other.id)?.epsActual, 30)
    }

    @MainActor
    func testEquivalentOrSparseQuarterImportsRetainStoredLabelAndConfirmation() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = EarningsStore(fileURL: dir.appendingPathComponent("earnings.json"))
        store.load()
        var old = entry(eps: 1)
        old.fiscalPeriod = "Q3 FY2026"
        old.dateStatus = .confirmed
        XCTAssertTrue(store.save(edited: old, replacing: nil, now: t0))
        for (index, period) in ["3Q2026", "2026-Q3", "Q3", nil].enumerated() {
            var incoming = entry(eps: Double(index + 2))
            incoming.fiscalPeriod = period
            let data = try EarningsCodec.encode([incoming], now: t0)
            let file = try EarningsCodec.decode(data, markAs: .imported, now: t0)
            let result = store.merge(import: file, now: t0)
            XCTAssertTrue(result.periodConflicts.isEmpty)
            XCTAssertEqual(store.event(id: old.id)?.epsEstimate, incoming.epsEstimate)
            XCTAssertEqual(store.event(id: old.id)?.fiscalPeriod, old.fiscalPeriod)
            XCTAssertEqual(store.event(id: old.id)?.dateStatus, .confirmed)
        }
    }

    @MainActor
    func testDenseSnapshotOnlyImportUsesStoredPublicationBeforeCapping() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("earnings.json")
        let store = EarningsStore(fileURL: url)
        store.load()
        let release = EarningsMoment(day: "2026-11-27", time: "16:01", zone: "America/New_York")
        let at = try XCTUnwrap(release.instant)
        var stored = entry(release.day, at: at)
        stored.epsActual = 1.3
        stored.reportedTime = release
        XCTAssertTrue(store.save(edited: stored, replacing: nil, now: t0))
        let prior = [snap(at - 9 * day, eps: 1), snap(at - 1, eps: 1.2)]
        let later = (0..<250).map { snap(at + Double($0), eps: 99) }
        let sparse = entry(release.day, snaps: prior + later, at: at + 300)
        var other = sparse
        other.symbol = "SMPL.A:TSX"
        let bytes = try EarningsCodec.encode([sparse, other], now: t0)
        let file = try EarningsCodec.decode(bytes, markAs: .imported, now: t0)
        XCTAssertEqual(file.events.map { $0.consensus.count }, [200, 200])
        XCTAssertFalse(file.events[0].consensus.contains(prior[1]))
        store.merge(import: file, now: t0)
        let reopened = EarningsStore(fileURL: url)
        reopened.load()
        XCTAssertEqual(reopened.events, store.events)
        let result = try XCTUnwrap(reopened.event(id: stored.id))
        XCTAssertEqual(result.consensus.count, 200)
        XCTAssertEqual(result.reportedTime, release)
        XCTAssertEqual(EarningsConsensus.attached(result, now: t0).epsEstimate, 1.2)
        XCTAssertEqual(try summary(result, now: t0).eps.first?.change?.from, 1)
        let separate = try XCTUnwrap(reopened.event(id: other.id))
        XCTAssertNil(separate.reportedTime)
        XCTAssertEqual(separate.consensus.count, 200)
        XCTAssertFalse(separate.consensus.contains(prior[1]))
    }

    @MainActor
    func testLastValidImportRowClearsStagedDenseHistory() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = EarningsStore(fileURL: dir.appendingPathComponent("earnings.json"))
        store.load()
        XCTAssertTrue(store.save(edited: entry(), replacing: nil, now: t0))
        let dense = entry(snaps: (0...200).map { snap(t0 - Double($0), eps: 90) })
        let replacement = entry(snaps: [snap(t0, eps: 1.1)])
        let bytes = try EarningsCodec.encode([dense, replacement], now: t0)
        let file = try EarningsCodec.decode(bytes, markAs: .imported, now: t0)
        store.merge(import: file, now: t0)
        XCTAssertEqual(store.event(id: replacement.id)?.consensus, replacement.consensus)
    }

    @MainActor
    func testStoreCapturesSnapshotsOnEditAndRecord() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("earnings.json")
        let store = EarningsStore(fileURL: url)
        store.load()
        XCTAssertTrue(store.save(edited: entry(eps: 1.0, at: t0), replacing: nil, now: t0 + 60))
        let id = "SMPL.A|2027-01-28"
        XCTAssertEqual(store.event(id: id)?.consensus.map(\.takenAt), [t0])
        XCTAssertEqual(store.recordSnapshot(id: id, now: t0 + 3600), .unchanged)
        XCTAssertEqual(store.recordSnapshot(id: id, now: t0 + 21 * 3600), .recorded)
        var edited = try XCTUnwrap(store.event(id: id))
        edited.epsEstimate = 1.1
        edited.updatedAt = t0 + 2 * day
        XCTAssertTrue(store.save(edited: edited, replacing: id, now: t0 + 2 * day))
        XCTAssertEqual(store.event(id: id)?.consensus.map(\.epsEstimate), [1.0, 1.0, 1.1])
        let reopened = EarningsStore(fileURL: url)
        reopened.load()
        XCTAssertEqual(reopened.events, store.events)
        XCTAssertEqual(store.recordSnapshot(id: "missing", now: t0), .noEstimate)
        for outcome in [EarningsSnapshotOutcome.recorded, .unchanged, .notNewer, .afterReport, .reported, .noEstimate] {
            XCTAssertNotEqual(outcome.message(chinese: true), outcome.message(chinese: false))
        }
    }

    // MARK: Editor draft

    func testDraftEditsConsensusDetail() throws {
        var source = entry(eps: 1.25, rev: 5e10, currency: "TWD", snaps: [snap(t0, eps: 1.25, rev: 5e10, revCcy: "TWD", analysts: 9)],
                           trend: EarningsEpsTrend(current: 1.31, d7: 1.2))
        source.epsCurrency = "USD"
        source.epsAnalysts = 31
        source.revisionCounts = EarningsRevisionCounts(upLast7Days: 3, downLast7Days: 0)
        let draft = EarningsDraft(event: source, zone: utc)
        XCTAssertEqual(draft.epsCurrency, "USD")
        XCTAssertEqual(draft.revenueCurrency, "")
        XCTAssertTrue(draft.hasConsensusDetail)
        guard case .success(let same) = draft.build(now: t0, zone: utc) else { return XCTFail("build failed") }
        XCTAssertEqual(same.epsTrend, source.epsTrend, "an untouched trend is not re-anchored to the estimate")
        XCTAssertEqual(same.consensus, source.consensus)
        XCTAssertEqual(same.revisionCounts, source.revisionCounts)
        XCTAssertEqual(same.epsAnalysts, 31)
        XCTAssertEqual(same.epsCurrencyCode, "USD")
        XCTAssertEqual(same.revenueCurrencyCode, "TWD")

        var edit = draft
        edit.trend7 = "1.21"
        guard case .success(let retrended) = edit.build(now: t0, zone: utc) else { return XCTFail("build failed") }
        XCTAssertEqual(retrended.epsTrend, EarningsEpsTrend(current: 1.25, d7: 1.21))
        edit.epsEstimate = ""
        XCTAssertEqual(edit.build(now: t0, zone: utc), .failure(.trendWithoutEstimate))
        edit = draft
        edit.upLast7Days = "-1"
        XCTAssertEqual(edit.build(now: t0, zone: utc), .failure(.count))
        edit = draft
        edit.epsCurrency = "US"
        XCTAssertEqual(edit.build(now: t0, zone: utc), .failure(.currency))
        edit = draft
        edit.epsAnalysts = "0"
        edit.snapshots[0].eps = "1.3"
        edit.snapshots.append(EarningsSnapshotDraft(takenAt: t0 + day, eps: "", revenue: "100"))
        edit.snapshots.append(EarningsSnapshotDraft(takenAt: t0 + 2 * day))
        edit.snapshots[1].eps = "x"
        XCTAssertEqual(edit.build(now: t0, zone: utc), .failure(.number))
        edit.snapshots[1].eps = ""
        guard case .success(let rows) = edit.build(now: t0, zone: utc) else { return XCTFail("build failed") }
        XCTAssertNil(rows.epsAnalysts, "zero analysts means unknown")
        XCTAssertEqual(rows.consensus.count, 2, "an empty row is dropped")
        XCTAssertEqual(rows.consensus[0].epsEstimate, 1.3)
        XCTAssertEqual(rows.consensus[0].epsCurrency, "USD")
        XCTAssertEqual(rows.consensus[0].revenueCurrency, "TWD", "the untouched value keeps its recorded currency")
        XCTAssertEqual(rows.consensus[0].epsAnalysts, 9)
        XCTAssertEqual(rows.consensus[1].revenueEstimate, 1e8)
        XCTAssertEqual(rows.consensus[1].revenueCurrency, "TWD")
        for issue in [EarningsDraftIssue.count, .trendWithoutEstimate] {
            XCTAssertNotEqual(issue.message(chinese: true), issue.message(chinese: false))
        }
    }

    // MARK: Synthetic sample and text

    func testSyntheticSampleShowsEachConsensusCase() throws {
        let today = "2026-03-10"
        let now = try XCTUnwrap(EarningsDay.date(today))
        let sample = EarningsSample.events(today: today)
        func event(_ id: String) throws -> EarningsEvent { try XCTUnwrap(sample.first { $0.id == id }) }
        let a = try summary(try event("SMPL.A|2026-03-19"), now: now)
        XCTAssertTrue(a.epsFromTrend)
        XCTAssertEqual(a.eps.compactMap(\.change).map(\.window), [7, 30, 60, 90])
        XCTAssertEqual(a.revenue.compactMap(\.change).map(\.spanDays), [7, 58])
        XCTAssertEqual(a.epsAnalysts, 24)
        XCTAssertNotNil(a.counts)
        let b = try summary(try event("SMPL.B|2026-04-02"), now: now)
        XCTAssertTrue(b.notes.contains(.thinCoverage(2)))
        XCTAssertTrue(b.notes.contains(.lossOnlyDifference))
        let oldB = try event("SMPL.B|2025-10-02")
        XCTAssertEqual(EarningsConsensus.attached(oldB).revenueEstimate, 3.45e8)
        let c = try event("SMPL.C|2026-03-07")
        XCTAssertEqual(c.epsCurrencyCode, "USD")
        XCTAssertEqual(c.revenueCurrencyCode, "EUR")
    }

    func testEveryTextHasBothLocales() {
        let gaps: [EarningsConsensusGap] = [.noSnapshot, .noLatestValue, .currencyUnknown, .currencyMismatch(from: nil, to: "USD"),
                                            .shortHistory(span: 3600, window: 7), .shortHistory(span: 5 * day, window: 7), .trendMissing7]
        for gap in gaps {
            XCTAssertNotEqual(EarningsConsensusText.gap(gap, .eps, chinese: true), EarningsConsensusText.gap(gap, .eps, chinese: false))
        }
        let notes: [EarningsConsensusNote] = [.trendRejected(.mismatch), .trendRejected(.noEstimate), .trendRejected(.currency), .lossOnlyDifference,
                                              .thinCoverage(1), .ignoredAfterReport(2), .ignoredFuture(1), .trendOutsideWindow, .estimateFromSnapshot(.revenue, t0)]
        for note in notes {
            XCTAssertNotEqual(EarningsConsensusText.note(note, chinese: true, zone: utc), EarningsConsensusText.note(note, chinese: false, zone: utc))
        }
        XCTAssertEqual(EarningsConsensusText.analysts(eps: 31, revenue: nil, chinese: false), "Analysts: EPS 31")
        XCTAssertEqual(EarningsConsensusText.analysts(eps: nil, revenue: nil, chinese: true), "分析师数未知")
        XCTAssertEqual(EarningsConsensusText.value(-2.1e8, .revenue, chinese: false), "-210.00M")
        XCTAssertEqual(EarningsConsensusText.value(0.004, .eps, chinese: false), "0.004")
    }
}
