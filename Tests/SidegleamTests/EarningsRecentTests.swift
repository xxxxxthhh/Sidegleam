import Foundation
import Testing
@testable import Sidegleam

struct EarningsRecentTests {
    let result = EarningsMoment(day: "2026-11-01", time: "16:00", zone: "America/New_York")

    @Test func recentReportOnlyShowsItsOwnFutureCallUntilTheExactInstant() throws {
        let at = try #require(result.instant)
        let call = EarningsMoment(day: "2026-11-02", time: "06:00", zone: "Asia/Singapore")
        let meeting = try #require(call.instant)
        var report = EarningsEvent(symbol: "ABC", day: result.day, reportedTime: result, epsActual: 0, updatedAt: at)
        let standalone = EarningsEvent(symbol: "ABC", day: call.day, callOnly: true, callTime: call, updatedAt: at)
        let separate = RecentEarnings.within48Hours([report, standalone], now: at)
        #expect(separate.count == 1 && separate.first?.pendingCall == nil)
        report.callTime = call
        report.callStatus = .confirmed
        let before = try #require(RecentEarnings.within48Hours([report], now: meeting - 1).first)
        #expect(before.pendingCall?.local(in: TimeZone(identifier: "America/New_York")!) == "2026-11-01 17:00")
        let started = try #require(RecentEarnings.within48Hours([report], now: meeting).first)
        #expect(started.pendingCall == nil && started.published == at)
        report.callStatus = .stale
        #expect(RecentEarnings.within48Hours([report], now: at).first?.pendingCall == nil)
    }

    @Test func resultSummaryKeepsMixedOutcomesAndSnapshotProvenance() throws {
        let at = try #require(result.instant)
        var row = EarningsEvent(symbol: "ABC", day: result.day, reportedTime: result, epsActual: 0, updatedAt: at)
        row.revenueActual = 450_000_000
        row.revenueEstimate = 500_000_000
        row.consensus = [EarningsConsensusSnapshot(takenAt: at - 3 * 86400, epsEstimate: -0.05, epsCurrency: "USD",
                                                   revenueEstimate: nil, revenueCurrency: nil, epsAnalysts: nil, epsTrend: nil)]
        let lines = EarningsResultSummary.lines(row, chinese: false)
        #expect(lines.count == 2)
        #expect(lines.first?.contains("Beat +100.0% (snapshot)") == true)
        #expect(lines.last?.hasSuffix("Miss -10.0%") == true)
        #expect(row.epsEstimate == nil)
        row.epsActual = nil
        row.revenueActual = 0
        row.revenueEstimate = 0
        #expect(row.revenueVerdict == .inline && row.revenueSurprisePercent == nil)
        let zero = EarningsResultSummary.lines(row, chinese: true)
        #expect(zero.count == 1 && zero.first?.hasSuffix("符合预期") == true)
        row.revenueEstimate = nil
        #expect(EarningsResultSummary.lines(row, chinese: false).first?.hasSuffix("No estimate") == true)
    }

    @Test func strictElapsedWindowAndEvidence() throws {
        let at = try #require(result.instant)
        var e = EarningsEvent(symbol: "AAA", day: result.day, releaseTime: result, epsActual: 0, updatedAt: at)
        #expect(RecentEarnings.within48Hours([e], now: at).isEmpty)
        e.reportedTime = result
        #expect(RecentEarnings.within48Hours([e], now: at - 1).isEmpty)
        #expect(RecentEarnings.within48Hours([e], now: at).first?.event == e)
        #expect(RecentEarnings.within48Hours([e], now: at + 172799).count == 1)
        #expect(RecentEarnings.within48Hours([e], now: at + 172800).isEmpty)
        e.source = .sample
        #expect(RecentEarnings.within48Hours([e], now: at).isEmpty)
        e.source = .manual
        e.epsActual = nil
        #expect(EarningsCodec.normalized(e) == nil)
        #expect(RecentEarnings.within48Hours([e], now: at).isEmpty)
    }

    @Test func newestFirstDespiteLaterEditsAndTieOrder() throws {
        let at = try #require(result.instant)
        let a = EarningsEvent(symbol: "AAA", day: result.day, reportedTime: result, revenueActual: 0, updatedAt: at)
        var b = a
        b.symbol = "BBB"
        var old = a
        old.symbol = "OLD"
        old.reportedTime = EarningsMoment(day: "2026-10-31", time: "16:00", zone: result.zone)
        old.updatedAt = at + 3600
        #expect(RecentEarnings.within48Hours([old,b,a], now: at + 3600).map(\.id) == [a.id,b.id,old.id])
        #expect(RecentEarnings.within48Hours([old], now: at + 23 * 3600).isEmpty)
    }

    @Test func editRoundTripAndRefreshPreserveActualPublication() throws {
        let at = try #require(result.instant)
        var e = EarningsEvent(symbol: "AAA", day: result.day, reportedTime: result, epsActual: 1.2, updatedAt: at)
        let draft = EarningsDraft(event: e)
        #expect(draft.build(now: at - 1) == .failure(.reportedTime))
        let edited = try draft.build(now: at).get()
        let data = try EarningsCodec.encode([edited], now: at)
        let future = try EarningsCodec.decode(data, markAs: .imported, now: at - 1)
        #expect(future.events.isEmpty && future.skipped == 1)
        #expect(try EarningsCodec.decode(data, markAs: .imported, now: at).events.count == 1)
        let saved = try #require(EarningsCodec.decode(data).events.first)
        #expect(saved.reportedTime == result)
        e.reportedTime = nil
        e.source = .twelveData
        #expect(EarningsMath.merge(existing: [saved], incoming: [e]).events.first?.reportedTime == result)
    }
}
