import XCTest
@testable import Sidegleam

/// Synthetic New York week 2026-10-14 (Wed) to 2026-10-20 (Tue) with invented symbols; 10/17-18 is a weekend.
/// Covers the local re-check that follows a saved single-listing daily refresh. No request is made.
@MainActor
final class EarningsDailyPriceCheckTests: XCTestCase {
    private let days = ["2026-10-14", "2026-10-15", "2026-10-16", "2026-10-19", "2026-10-20"]
    private let closes: [Double] = [100, 110, 121, 130, 117]

    private func at(_ day: String, _ hour: Int, _ minute: Int) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let p = day.split(separator: "-").map { Int($0)! }
        return cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: hour, minute: minute))!
    }

    private var now: Date { at("2026-10-25", 12, 0) }

    private func hist(days custom: [String]? = nil, closes values: [Double]? = nil, symbol: String = "DEMO.A", fetched: Date? = nil) -> QuoteHistory {
        QuoteHistory(symbol: symbol, currency: "USD", timezone: "America/New_York",
                     bars: zip(custom ?? days, values ?? closes).map { DailyPrice(day: $0, close: $1) },
                     fetchedAt: fetched ?? at("2026-10-21", 9, 0))
    }

    private var event: EarningsEvent {
        EarningsEvent(symbol: "DEMO.A", day: "2026-10-15", session: .afterClose, fiscalPeriod: "Q3", currency: "USD", epsEstimate: nil, epsActual: nil,
                      revenueEstimate: nil, revenueActual: nil, revisions: [], source: .manual, updatedAt: Date(timeIntervalSince1970: 0))
    }

    private func check(_ quotes: [String: QuoteHistory]) -> EarningsDailyPriceView.Check {
        EarningsDailyPriceView.check(event, quotes: quotes, now: now)
    }

    func testSavedSeriesThatMeasuresTheFirstDayIsReported() throws {
        let result = check(["DEMO.A": hist()])
        guard case let .measured(base, end, change) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(base, "2026-10-15")
        XCTAssertEqual(end, "2026-10-16")
        XCTAssertEqual(change, 0.10, accuracy: 1e-9)
        // Same value as the panel line computed by EarningsImpact.reaction.
        XCTAssertEqual(EarningsImpact.reaction(event, history: hist(), now: now).change ?? .nan, change, accuracy: 1e-12)
        let en = EarningsDailyPriceView.message(.saved, check: result, symbol: "DEMO.A", chinese: false)
        let zh = EarningsDailyPriceView.message(.saved, check: result, symbol: "DEMO.A", chinese: true)
        XCTAssertEqual(en, "Saved and checked on this Mac · First day +10.0% · 10/15 close → 10/16 close")
        XCTAssertEqual(zh, "已保存并在本机复核 · 首日 +10.0% · 10/15 收盘 → 10/16 收盘")
    }

    func testCanonicalKeyIsUsedLikeThePanel() {
        guard case .measured = check(["demo.a": hist()]) else { return XCTFail("lower-case key should resolve to DEMO.A") }
    }

    func testWrongListingIsRejected() {
        let result = check(["DEMO.A": hist(symbol: "DEMO.A:TSX")])
        XCTAssertEqual(result, .wrongListing("DEMO.A:TSX"))
        XCTAssertEqual(EarningsDailyPriceView.message(.saved, check: result, symbol: "DEMO.A", chinese: true), "已存日线属于 DEMO.A:TSX，不是 DEMO.A，未用于计算。")
        XCTAssertTrue(EarningsDailyPriceView.message(.saved, check: result, symbol: "DEMO.A", chinese: false).contains("not DEMO.A"))
    }

    func testFutureReceiptIsRejected() {
        let result = check(["DEMO.A": hist(fetched: now.addingTimeInterval(1))])
        XCTAssertEqual(result, .futureReceipt)
        XCTAssertTrue(EarningsDailyPriceView.message(.saved, check: result, symbol: "DEMO.A", chinese: true).contains("晚于当前时间"))
        XCTAssertTrue(EarningsDailyPriceView.message(.saved, check: result, symbol: "DEMO.A", chinese: false).contains("later than now"))
        // Exactly now is accepted.
        guard case .measured = check(["DEMO.A": hist(fetched: now)]) else { return XCTFail("fetch at now should be usable") }
    }

    func testMissingWeekdayIsNotSkipped() {
        let gap = hist(days: ["2026-10-14", "2026-10-15", "2026-10-19", "2026-10-20"], closes: [100, 110, 130, 117])
        let result = check(["DEMO.A": gap])
        XCTAssertEqual(result, .unavailable(.missingPrices))
        XCTAssertEqual(EarningsDailyPriceView.message(.saved, check: result, symbol: "DEMO.A", chinese: true), "已保存，但区间内仍有工作日缺日线，不做跳日计算。")
        XCTAssertTrue(EarningsDailyPriceView.message(.saved, check: result, symbol: "DEMO.A", chinese: false).hasPrefix("Saved, but a weekday"))
    }

    func testStillMissingCloseAndNoHistory() {
        let short = hist(days: ["2026-10-14", "2026-10-15"], closes: [100, 110])
        let result = check(["DEMO.A": short])
        XCTAssertEqual(result, .unavailable(.needsRefresh))
        XCTAssertTrue(EarningsDailyPriceView.message(.saved, check: result, symbol: "DEMO.A", chinese: true).contains("所需收盘价仍缺失"))
        XCTAssertEqual(check([:]), .unavailable(.awaitingPrices))
        XCTAssertEqual(check(["OTHER": hist(symbol: "OTHER")]), .unavailable(.awaitingPrices))
    }

    func testMessagesWithoutRecheckOrSave() {
        XCTAssertEqual(EarningsDailyPriceView.message(.saved, check: nil, symbol: "DEMO.A", chinese: true), "日线已保存，此处未复核首日反应。")
        XCTAssertEqual(EarningsDailyPriceView.message(.saved, check: .entryChanged, symbol: "DEMO.A", chinese: false), "The entry changed while refreshing. Review it again.")
        // A failed refresh never shows a re-check result.
        let measured = EarningsDailyPriceView.Check.measured(baseDay: "2026-10-15", endDay: "2026-10-16", change: 0.1)
        XCTAssertEqual(EarningsDailyPriceView.message(.rateLimited, check: measured, symbol: "DEMO.A", chinese: true), "请求受限，请在行情中查看冷却时间。")
        XCTAssertEqual(EarningsDailyPriceView.message(.idle, check: measured, symbol: "DEMO.A", chinese: false), "Market refresh busy or listing unavailable.")
    }

    // MARK: Run state

    private typealias Daily = EarningsDailyPriceView

    private var revised: EarningsEvent {
        var e = event
        e.reportedTime = EarningsMoment(day: "2026-10-15", time: "16:10", zone: "America/New_York")
        e.epsActual = 1.5
        return e
    }

    private var measuredLive: EarningsImpact.Move { EarningsImpact.reaction(event, history: hist(), now: now) }
    private var correctedLive: EarningsImpact.Move { EarningsImpact.reaction(event, history: hist(closes: [100, 110, 132, 130, 117]), now: now) }

    private func run(_ status: Watchlist.Status?, _ check: Daily.Check?, for entry: EarningsEvent? = nil) -> Daily.Run {
        Daily.Run(event: entry ?? event, feedback: Daily.Feedback(status: status, check: check))
    }

    func testInProgressRunSurvivesQuoteChangeAndRevision() {
        let busy = Daily.Run(event: event, feedback: nil)
        XCTAssertEqual(revised.id, event.id)
        XCTAssertNotEqual(revised, event)
        for live in [EarningsImpact.Move.unavailable(.missingPrices), measuredLive, correctedLive] {
            XCTAssertTrue(Daily.visible(busy, event: event, live: live))
            XCTAssertTrue(Daily.visible(busy, event: revised, live: live))
            XCTAssertTrue(Daily.entry(busy, event: event, live: live))
        }
        var other = event
        other.day = "2026-10-16"
        XCTAssertFalse(Daily.visible(busy, event: other, live: .unavailable(.missingPrices)))
        XCTAssertFalse(Daily.visible(nil, event: event, live: .unavailable(.missingPrices)))
    }

    func testSuccessIsShownOnlyWhileEntryAndQuotesAgree() {
        let success = run(.saved, check(["DEMO.A": hist()]))
        XCTAssertTrue(Daily.visible(success, event: event, live: measuredLive))
        XCTAssertTrue(Daily.entry(success, event: event, live: measuredLive))
        // Entry revised with the same id: stale success hidden, and a measurable reaction needs no entry.
        XCTAssertFalse(Daily.visible(success, event: revised, live: measuredLive))
        XCTAssertFalse(Daily.entry(success, event: revised, live: measuredLive))
        // Later quote correction to another value: stale success hidden.
        XCTAssertNotEqual(correctedLive, measuredLive)
        XCTAssertFalse(Daily.visible(success, event: event, live: correctedLive))
        XCTAssertFalse(Daily.entry(success, event: event, live: correctedLive))
        // Quotes regress to a gap: success hidden and the refresh entry comes back.
        for reason in [EarningsImpact.Reason.missingPrices, .needsRefresh, .awaitingPrices] {
            XCTAssertFalse(Daily.visible(success, event: event, live: .unavailable(reason)))
            XCTAssertTrue(Daily.entry(success, event: event, live: .unavailable(reason)))
        }
        XCTAssertFalse(Daily.entry(success, event: event, live: .unavailable(.awaitingClose)))
    }

    func testFailedChecksFollowTheLiveReaction() {
        let gap = run(.saved, .unavailable(.missingPrices))
        XCTAssertTrue(Daily.visible(gap, event: event, live: .unavailable(.missingPrices)))
        XCTAssertFalse(Daily.visible(gap, event: event, live: .unavailable(.needsRefresh)))
        XCTAssertFalse(Daily.visible(gap, event: event, live: measuredLive))
        XCTAssertFalse(Daily.visible(gap, event: revised, live: .unavailable(.missingPrices)))
        for rejected in [Daily.Check.wrongListing("DEMO.A:TSX"), .futureReceipt] {
            XCTAssertTrue(Daily.visible(run(.saved, rejected), event: event, live: .unavailable(.awaitingPrices)))
            XCTAssertFalse(Daily.visible(run(.saved, rejected), event: event, live: measuredLive))
        }
        let limited = run(.rateLimited, nil)
        XCTAssertTrue(Daily.visible(limited, event: event, live: .unavailable(.needsRefresh)))
        XCTAssertFalse(Daily.visible(limited, event: event, live: measuredLive))
    }

    func testEntryChangedResultsStayUntilMeasurable() {
        let refused = run(nil, nil)
        XCTAssertTrue(Daily.visible(refused, event: revised, live: .unavailable(.needsRefresh)))
        XCTAssertFalse(Daily.visible(refused, event: revised, live: measuredLive))
        XCTAssertEqual(Daily.message(refused.feedback!, symbol: "DEMO.A", chinese: true), "条目已变化，未发送请求，请重新核对。")
        XCTAssertEqual(Daily.message(refused.feedback!, symbol: "DEMO.A", chinese: false), "The entry changed before sending. Nothing was requested; review it again.")
        let during = run(.saved, .entryChanged)
        XCTAssertTrue(Daily.visible(during, event: revised, live: .unavailable(.missingPrices)))
        XCTAssertEqual(Daily.message(during.feedback!, symbol: "DEMO.A", chinese: true), "刷新期间条目已变化，请重新核对。")
    }

    // MARK: Perform

    private final class Box {
        var now: Date
        var quotes: [String: QuoteHistory] = [:]
        var calls: [String] = []
        var current = true
        init(now: Date) { self.now = now }
    }

    func testEntryGoneBeforeSendingIsRefusedWithoutRequest() async {
        let box = Box(now: now)
        box.current = false
        let feedback = await Daily.perform(event, current: { _ in box.current }, quotes: { box.quotes },
                                          refresh: { box.calls.append($0); return .saved }, clock: { box.now })
        XCTAssertEqual(feedback, Daily.Feedback(status: nil, check: nil))
        XCTAssertTrue(box.calls.isEmpty)
    }

    func testSavedSeriesIsCheckedAtCompletionTime() async throws {
        let started = now
        let finished = now.addingTimeInterval(60)
        let box = Box(now: started)
        let feedback = await Daily.perform(event, current: { $0 == self.event && box.current }, quotes: { box.quotes }, refresh: { symbol in
            box.calls.append(symbol)
            box.now = finished
            box.quotes = ["DEMO.A": self.hist(fetched: finished)]
            return .saved
        }, clock: { box.now })
        XCTAssertEqual(box.calls, ["DEMO.A"])
        let result = try XCTUnwrap(feedback)
        XCTAssertEqual(result.status, .saved)
        guard case .measured = result.check else { return XCTFail("\(String(describing: result.check))") }
        // The pre-request time would wrongly reject the new receipt as future.
        XCTAssertEqual(Daily.check(event, quotes: box.quotes, now: started), .futureReceipt)
    }

    func testRevisionDuringSaveAndFailuresSkipTheCheck() async {
        let box = Box(now: now)
        let changed = await Daily.perform(event, current: { _ in box.current }, quotes: { ["DEMO.A": self.hist()] }, refresh: { _ in
            box.current = false
            return .saved
        }, clock: { box.now })
        XCTAssertEqual(changed, Daily.Feedback(status: .saved, check: .entryChanged))
        let limited = await Daily.perform(event, current: nil, quotes: { ["DEMO.A": self.hist()] }, refresh: { _ in .rateLimited }, clock: { box.now })
        XCTAssertEqual(limited, Daily.Feedback(status: .rateLimited, check: nil))
        let unchecked = await Daily.perform(event, current: nil, quotes: nil, refresh: { _ in .saved }, clock: { box.now })
        XCTAssertEqual(unchecked, Daily.Feedback(status: .saved, check: nil))
    }
}
