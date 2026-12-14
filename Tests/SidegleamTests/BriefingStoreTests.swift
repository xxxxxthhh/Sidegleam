import XCTest
@testable import Sidegleam

/// Synthetic fixtures only: invented symbols, invented headlines, in-memory storage and a scripted client.
/// US regular hours in December 2026 are 14:30-21:00 UTC. 2026-12-14 is a Monday.
private final class BriefingBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storedBytes: Data?
    private var storedItems: [NewsItem] = []
    private var sent: [URLRequest] = []
    private var counts: [String: Int] = [:]
    private var responder: @Sendable (String) -> String = { _ in "" }

    var bytes: Data? {
        get { lock.withLock { storedBytes } }
        set { lock.withLock { storedBytes = newValue } }
    }
    var items: [NewsItem] {
        get { lock.withLock { storedItems } }
        set { lock.withLock { storedItems = newValue } }
    }
    var requests: [URLRequest] { lock.withLock { sent } }
    var reply: @Sendable (String) -> String {
        get { lock.withLock { responder } }
        set { lock.withLock { responder = newValue } }
    }
    func count(_ name: String) -> Int { lock.withLock { counts[name, default: 0] } }
    func bump(_ name: String) { lock.withLock { counts[name, default: 0] += 1 } }
    func record(_ request: URLRequest) { lock.withLock { sent.append(request) } }

    var persistence: BriefingPersistence {
        BriefingPersistence(load: { self.bump("load"); return self.bytes }, save: { self.bump("save"); self.bytes = $0 })
    }

    /// Replies with whatever reply returns for the user message of the request.
    var client: WebClient {
        WebClient { request in
            self.record(request)
            let body = request.httpBody ?? Data()
            let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            let messages = json?["messages"] as? [[String: Any]]
            let user = messages?.last?["content"] as? String ?? ""
            let content = self.reply(user)
            let data = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]])
            return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }
}

private func utc(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

private let held = [Position(symbol: "ZNTH", shares: 54321.125, cost: 98765.5)]

private func history(_ bars: [(String, Double)], symbol: String = "ZNTH", fetched: String,
                     zone: String = "America/New_York") -> QuoteHistory {
    QuoteHistory(symbol: symbol, currency: "USD", timezone: zone,
                 bars: bars.map { DailyPrice(day: $0.0, close: $0.1) }, fetchedAt: utc(fetched))
}

private func story(_ id: String, _ title: String, _ published: String?, snippet: String = "") -> NewsItem {
    NewsItem(id: id, sourceID: "s", sourceTitle: "Example Wire", title: title, link: "https://example.com/" + id,
             published: published.map(utc), snippet: snippet)
}

@MainActor
private func makeStore(_ box: BriefingBox, access: Bool = true) -> BriefingStore {
    BriefingStore(persistence: box.persistence, news: { box.bump("news"); return box.items }, client: box.client,
                  readKey: { _ in box.bump("key"); return "sk-briefing-test" },
                  writeKey: { _, _ in box.bump("writeKey") }, access: { access })
}

final class BriefingStoreTests: XCTestCase {
    // MARK: Archive

    @MainActor
    func testCorruptOrNewerArchiveIsNeverOverwritten() {
        let box = BriefingBox()
        box.bytes = Data("partial".utf8)
        let store = makeStore(box)
        store.setAutomatic(true)
        XCTAssertEqual(store.storageError, .unreadable)
        XCTAssertTrue(store.isAutomatic)
        XCTAssertEqual(box.count("save"), 0)
        XCTAssertEqual(box.bytes, Data("partial".utf8))

        var newer = BriefingArchive()
        newer.version = BriefingArchive.currentVersion + 1
        let other = BriefingBox()
        other.bytes = try? JSONEncoder().encode(newer)
        let second = makeStore(other)
        second.setAutomatic(true)
        XCTAssertEqual(second.storageError, .unsupportedVersion(newer.version))
        XCTAssertEqual(other.count("save"), 0)
    }

    @MainActor
    func testFileArchiveRoundTripsEntriesAndSettings() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("briefing-tests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = BriefingPersistence.file(directory.appendingPathComponent("nested/briefings.json"))
        let box = BriefingBox()
        box.items = [story("a", "ZNTH opens a plant", "2026-12-12T15:00:00Z")]
        let make = { BriefingStore(persistence: file, news: { box.items }, client: box.client, readKey: { _ in nil }) }
        let store = make()
        store.setAutomatic(true)
        let quotes = ["ZNTH": history([("2026-12-11", 100)], fetched: "2026-12-11T21:05:00Z")]
        let entry = try XCTUnwrap(store.generate(market: "US", kind: .preMarket, now: utc("2026-12-12T16:00:00Z").addingTimeInterval(0.25),
                                                 positions: held, quotes: quotes, chinese: false))
        let restarted = make()
        restarted.loadIfNeeded()
        XCTAssertTrue(restarted.isAutomatic)
        XCTAssertEqual(restarted.entries, [entry])
    }

    // MARK: Windows

    @MainActor
    func testHolidayAndEarlyCloseUseTheExchangeDate() throws {
        let box = BriefingBox()
        let store = makeStore(box)
        store.setAutomatic(true)
        let quotes = ["ZNTH": history([("2026-11-25", 95), ("2026-11-27", 100)], fetched: "2026-11-27T18:05:00Z")]
        // Thanksgiving, 09:00 in New York: no session, so no preview window.
        store.tick(now: utc("2026-11-26T14:00:00Z"), positions: held, quotes: quotes, chinese: false)
        XCTAssertTrue(store.entries.isEmpty)
        // The Friday after closes at 13:00. The recap window opens ten minutes later.
        store.tick(now: utc("2026-11-27T18:09:59Z"), positions: held, quotes: quotes, chinese: false)
        XCTAssertTrue(store.entries.isEmpty)
        store.tick(now: utc("2026-11-27T18:10:00Z"), positions: held, quotes: quotes, chinese: false)
        let recap = try XCTUnwrap(store.entries.first)
        XCTAssertEqual(recap.id, .init(market: "US", tradingDay: "2026-11-27", kind: .afterHours))
        XCTAssertEqual(recap.timeZone, "America/New_York")
        XCTAssertEqual(recap.origin, .automatic)
        // Wednesday is the directly preceding session, so the change is shown across the holiday.
        XCTAssertTrue(recap.digest.contains("ZNTH · close 100.00 USD on 2026-11-27, +5.26% vs prior close"))
        store.tick(now: utc("2026-11-27T21:11:00Z"), positions: held, quotes: quotes, chinese: false)
        store.tick(now: utc("2026-11-28T14:00:00Z"), positions: held, quotes: quotes, chinese: false)
        XCTAssertEqual(store.entries.count, 1)
    }

    @MainActor
    func testMarketsFollowQuoteCalendarsAndSkipWeekends() throws {
        let positions = held + [Position(symbol: "mapl:tsx", shares: 1, cost: nil),
                                Position(symbol: "FARX", shares: 1, cost: nil), Position(symbol: "NOQT", shares: 1, cost: nil)]
        let quotes = ["ZNTH": history([("2026-12-11", 100)], fetched: "2026-12-11T21:05:00Z"),
                      "MAPL:TSX": history([("2026-12-11", 20)], symbol: "MAPL:TSX", fetched: "2026-12-11T21:05:00Z", zone: "America/Toronto"),
                      "FARX": history([("2026-12-11", 5)], symbol: "FARX", fetched: "2026-12-11T21:05:00Z", zone: "Asia/Taipei")]
        let markets = BriefingMarket.markets(positions: positions, quotes: quotes)
        XCTAssertEqual(markets.map(\.id), ["US", "CA"])
        XCTAssertEqual(markets.map(\.symbols), [["ZNTH"], ["MAPL:TSX"]])
        XCTAssertEqual(BriefingMarket.unscheduled(positions: positions, quotes: quotes), ["FARX", "NOQT"])
        XCTAssertNil(markets[0].session(on: utc("2026-12-12T17:00:00Z")))
        XCTAssertEqual(markets[0].session(on: utc("2026-12-14T17:00:00Z")),
                       BriefingSession(open: utc("2026-12-14T14:30:00Z"), close: utc("2026-12-14T21:00:00Z")))

        let box = BriefingBox()
        let store = makeStore(box)
        store.setAutomatic(true)
        store.tick(now: utc("2026-12-13T14:00:00Z"), positions: positions, quotes: quotes, chinese: false)
        XCTAssertTrue(store.entries.isEmpty)
        store.tick(now: utc("2026-12-14T13:30:00Z"), positions: positions, quotes: quotes, chinese: false)
        XCTAssertEqual(store.entries.first?.id, .init(market: "CA", tradingDay: "2026-12-14", kind: .preMarket))
        XCTAssertEqual(store.entries.first?.digest.contains("MAPL:TSX · close 20.00 USD on 2026-12-11"), true)
        XCTAssertEqual(store.entries.first?.digest.contains("ZNTH"), false)
    }

    @MainActor
    func testClosedWindowsExpireAndEmptyWindowsWriteNothing() {
        let box = BriefingBox()
        let store = makeStore(box)
        store.setAutomatic(true)
        let saved = box.bytes
        store.tick(now: utc("2026-12-14T14:29:00Z"), positions: held, quotes: ["ZNTH": history([], fetched: "2026-12-14T14:00:00Z")], chinese: false)
        XCTAssertTrue(store.entries.isEmpty)
        box.items = [story("late", "Late story", "2026-12-14T14:29:30Z")]
        let quotes = ["ZNTH": history([("2026-12-14", 100)], fetched: "2026-12-14T21:01:00Z")]
        store.tick(now: utc("2026-12-14T14:30:00Z"), positions: held, quotes: quotes, chinese: false)
        store.tick(now: utc("2026-12-15T01:00:00Z"), positions: held, quotes: quotes, chinese: false) // exactly four hours after the close
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertEqual(box.bytes, saved)
        XCTAssertTrue(box.requests.isEmpty)
    }

    @MainActor
    func testRecapWaitsForAPostCloseFetchAndNeverShowsAnOlderBar() throws {
        let box = BriefingBox()
        box.items = [story("close", "Closing story", "2026-12-14T20:59:59Z")]
        let store = makeStore(box)
        store.setAutomatic(true)
        let saved = box.bytes
        let now = utc("2026-12-14T21:15:00Z")
        let early = ["ZNTH": history([("2026-12-11", 95), ("2026-12-14", 100)], fetched: "2026-12-14T20:59:59Z")]
        store.tick(now: now, positions: held, quotes: early, chinese: false)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertEqual(box.bytes, saved)

        let prior = ["ZNTH": history([("2026-12-10", 90), ("2026-12-11", 95)], fetched: "2026-12-14T21:00:00Z")]
        store.tick(now: now, positions: held, quotes: prior, chinese: false)
        XCTAssertTrue(store.entries.isEmpty, "Friday's bar is not Monday's close")

        let final = ["ZNTH": history([("2026-12-11", 95), ("2026-12-14", 110)], fetched: "2026-12-14T21:00:00Z")]
        store.tick(now: now, positions: held, quotes: final, chinese: false)
        let recap = try XCTUnwrap(store.entries.first)
        XCTAssertTrue(recap.digest.contains("ZNTH · close 110.00 USD on 2026-12-14, +15.79% vs prior close (daily close · fetched 2026-12-14 21:00:00 UTC)"))
        XCTAssertFalse(recap.digest.contains("100.00"))
        XCTAssertTrue(recap.digest.contains("Closing story (Example Wire · published 2026-12-14 20:59:59 UTC)"))
        XCTAssertTrue(box.requests.isEmpty)
    }

    @MainActor
    func testPreviewQuotesOnlyTheConfirmedPreviousClose() throws {
        let box = BriefingBox()
        box.items = [story("pre", "Morning story", "2026-12-14T13:00:00Z")]
        let store = makeStore(box)
        store.setAutomatic(true)
        let now = utc("2026-12-14T13:45:00Z")
        store.tick(now: now, positions: held, quotes: ["ZNTH": history([("2026-12-09", 90), ("2026-12-11", 100)], fetched: "2026-12-11T20:59:59Z")], chinese: false)
        XCTAssertTrue(store.entries.isEmpty)
        // A gap in the series: the close is shown, the percent change is not.
        store.tick(now: now, positions: held, quotes: ["ZNTH": history([("2026-12-09", 90), ("2026-12-11", 100)], fetched: "2026-12-11T21:00:00Z")], chinese: false)
        let preview = try XCTUnwrap(store.entries.first)
        XCTAssertEqual(preview.id, .init(market: "US", tradingDay: "2026-12-14", kind: .preMarket))
        XCTAssertTrue(preview.digest.contains("ZNTH · close 100.00 USD on 2026-12-11 (daily close · fetched 2026-12-11 21:00:00 UTC)"))
        XCTAssertFalse(preview.digest.contains("%"))
    }

    @MainActor
    func testNearWindowEndFallsBackToNewsAndStillOmitsStalePrices() throws {
        let box = BriefingBox()
        box.items = [story("fallback", "Arrived story", "2026-12-14T20:00:00Z")]
        let store = makeStore(box)
        store.setAutomatic(true)
        let stale = ["ZNTH": history([("2026-12-11", 95), ("2026-12-14", 100)], fetched: "2026-12-14T20:00:00Z")]
        store.tick(now: utc("2026-12-15T00:44:59Z"), positions: held, quotes: stale, chinese: false)
        XCTAssertTrue(store.entries.isEmpty)
        store.tick(now: utc("2026-12-15T00:45:00Z"), positions: held, quotes: stale, chinese: false)
        let recap = try XCTUnwrap(store.entries.first)
        XCTAssertTrue(recap.digest.contains("Arrived story"))
        XCTAssertTrue(recap.digest.contains("No confirmed closing prices are available for this period."))
        XCTAssertFalse(recap.digest.contains("100.00"))
    }

    // MARK: Manual runs and R5

    @MainActor
    func testManualWeekendUsesNextAndPreviousTradingDayWithAutomaticOff() throws {
        let box = BriefingBox()
        box.items = [story("fri", "Friday story", "2026-12-11T20:00:00Z"), story("sat", "Weekend story", "2026-12-12T15:00:00Z")]
        let store = makeStore(box)
        let now = utc("2026-12-12T16:00:00Z")
        let quotes = ["ZNTH": history([("2026-12-10", 95), ("2026-12-11", 100)], fetched: "2026-12-11T21:05:00Z")]
        XCTAssertFalse(store.isAutomatic)
        let preview = try XCTUnwrap(store.generate(market: "US", kind: .preMarket, now: now, positions: held, quotes: quotes, chinese: false))
        XCTAssertEqual(preview.id.tradingDay, "2026-12-14")
        XCTAssertEqual(preview.origin, .manual)
        XCTAssertTrue(preview.digest.contains("Weekend story"))
        XCTAssertFalse(preview.digest.contains("Friday story"))
        let recap = try XCTUnwrap(store.generate(market: "US", kind: .afterHours, now: now, positions: held, quotes: quotes, chinese: false))
        XCTAssertEqual(recap.id.tradingDay, "2026-12-11")
        XCTAssertTrue(recap.digest.contains("Friday story"))
        XCTAssertFalse(recap.digest.contains("Weekend story"))
        XCTAssertEqual(store.entries.count, 2)
        let again = try XCTUnwrap(store.generate(market: "US", kind: .afterHours, now: now, positions: held, quotes: quotes, chinese: false))
        XCTAssertEqual(store.entries.count, 2)
        XCTAssertEqual(again.revision, 2)
        XCTAssertNil(store.generate(market: "CA", kind: .afterHours, now: now, positions: held, quotes: quotes, chinese: false))
        store.tick(now: now, positions: held, quotes: quotes, chinese: false)
        XCTAssertTrue(store.archive.automaticDone.isEmpty)
    }

    /// R5: a weekend manual preview must not stand in for Monday's automatic briefing.
    @MainActor
    func testWeekendPreviewIsUpdatedOnceByMondayWindowAcrossRestart() throws {
        let box = BriefingBox()
        box.items = [story("sat", "Weekend story", "2026-12-12T15:00:00Z")]
        let quotes = ["ZNTH": history([("2026-12-10", 95), ("2026-12-11", 100)], fetched: "2026-12-11T21:05:00Z")]
        let id = BriefingEntry.ID(market: "US", tradingDay: "2026-12-14", kind: .preMarket)
        let weekend = makeStore(box)
        weekend.setAutomatic(true)
        let manual = try XCTUnwrap(weekend.generate(market: "US", kind: .preMarket, now: utc("2026-12-12T16:00:00Z"),
                                                    positions: held, quotes: quotes, chinese: false))
        XCTAssertEqual(manual.id, id)
        XCTAssertFalse(manual.digest.contains("Monday story"))

        box.items.append(story("mon", "Monday story", "2026-12-14T13:00:00Z"))
        let monday = makeStore(box)
        monday.tick(now: utc("2026-12-14T13:29:59Z"), positions: held, quotes: quotes, chinese: false)
        XCTAssertEqual(monday.entries, [manual], "before the window the weekend text is untouched")
        let opened = utc("2026-12-14T13:40:00Z")
        monday.tick(now: opened, positions: held, quotes: quotes, chinese: false)
        let updated = try XCTUnwrap(monday.entries.first)
        XCTAssertEqual(monday.entries.count, 1)
        XCTAssertEqual(updated.id, id)
        XCTAssertEqual(updated.origin, .automatic)
        XCTAssertEqual(updated.revision, 2)
        XCTAssertEqual(updated.generatedAt, opened)
        XCTAssertTrue(updated.digest.contains("Monday story"))
        XCTAssertTrue(updated.digest.contains("Weekend story"))

        // After the cooldown the same window does not run again, also after a restart.
        monday.tick(now: utc("2026-12-14T13:56:00Z"), positions: held, quotes: quotes, chinese: false)
        XCTAssertEqual(monday.entries, [updated])
        let restarted = makeStore(box)
        restarted.tick(now: utc("2026-12-14T14:00:00Z"), positions: held, quotes: quotes, chinese: false)
        XCTAssertEqual(restarted.entries, [updated])
        XCTAssertEqual(restarted.archive.automaticDone, [id])

        // A later manual run replaces the text but does not re-arm the automatic run.
        let manualAgain = try XCTUnwrap(restarted.generate(market: "US", kind: .preMarket, now: utc("2026-12-14T14:05:00Z"),
                                                           positions: held, quotes: quotes, chinese: false))
        XCTAssertEqual(manualAgain.revision, 3)
        restarted.tick(now: utc("2026-12-14T14:25:00Z"), positions: held, quotes: quotes, chinese: false)
        XCTAssertEqual(restarted.entries, [manualAgain])
    }

    @MainActor
    func testGenerationMarketTracksArchiveUnlessExplicitlyChanged() throws {
        let box = BriefingBox()
        let positions = held + [Position(symbol: "MAPL:TSX", shares: 0)]
        let quotes = ["ZNTH": history([("2026-12-11", 100)], fetched: "2026-12-11T21:05:00Z"),
                      "MAPL:TSX": history([("2026-12-11", 20)], symbol: "MAPL:TSX", fetched: "2026-12-11T21:05:00Z", zone: "America/Toronto")]
        let markets = BriefingMarket.markets(positions: positions, quotes: quotes)
        let store = makeStore(box)
        func generate(_ target: String?) throws -> BriefingEntry {
            try XCTUnwrap(store.generate(market: try XCTUnwrap(target), kind: .preMarket, now: utc("2026-12-14T14:00:00Z"),
                                         positions: positions, quotes: quotes, chinese: false))
        }
        let us = try generate("US")
        let ca = try generate("CA")
        XCTAssertEqual(store.entries.first, ca)
        let ids = markets.map(\.id)
        var target = BriefingGenerateTarget()
        XCTAssertEqual(ids, ["US", "CA"])
        let updated = try generate(target.market(in: ids, showing: store.entries.first?.id.market))
        XCTAssertEqual(updated.id, ca.id)
        XCTAssertEqual(updated.revision, 2)
        XCTAssertTrue(store.entries.contains(us))

        target.choose("US")
        XCTAssertEqual(target.market(in: ids, showing: ca.id.market), "US")
        target.view()
        XCTAssertEqual(target.market(in: ids, showing: ca.id.market), "CA")
        target.choose("US")
        let switched = try generate(target.market(in: ids, showing: ca.id.market))
        XCTAssertEqual(switched.id, us.id)
        XCTAssertEqual(switched.revision, 2)
        XCTAssertTrue(store.entries.contains(updated))
        store.delete(switched.id)
        target.view()
        XCTAssertEqual(target.market(in: ids, showing: store.entries.first?.id.market), "CA")

        target.choose("US")
        target.prune(["CA"])
        XCTAssertEqual(target.market(in: ids, showing: "CA"), "CA")
        XCTAssertEqual(target.market(in: ["US"], showing: "CA"), "US")
        XCTAssertNil(target.market(in: [], showing: "CA"))
        XCTAssertTrue(box.requests.isEmpty)
    }

    @MainActor
    func testAutomaticDedupeAndGlobalCooldownSurviveRestart() throws {
        let box = BriefingBox()
        let positions = held + [Position(symbol: "MAPL:TSX", shares: 3, cost: 1)]
        let quotes = ["ZNTH": history([("2026-12-11", 100)], fetched: "2026-12-11T21:05:00Z"),
                      "MAPL:TSX": history([("2026-12-11", 20)], symbol: "MAPL:TSX", fetched: "2026-12-11T21:05:00Z", zone: "America/Toronto")]
        let store = makeStore(box)
        store.tick(now: utc("2026-12-14T13:40:00Z"), positions: positions, quotes: quotes, chinese: false)
        XCTAssertTrue(store.entries.isEmpty, "automatic is off by default")
        XCTAssertEqual(box.count("save"), 0)
        store.setAutomatic(true)
        store.tick(now: utc("2026-12-14T13:40:00Z"), positions: positions, quotes: quotes, chinese: false)
        let first = try XCTUnwrap(store.entries.first)
        XCTAssertEqual(store.entries.count, 1)

        let restarted = makeStore(box)
        restarted.tick(now: utc("2026-12-14T13:54:59Z"), positions: positions, quotes: quotes, chinese: false)
        XCTAssertTrue(restarted.isAutomatic)
        XCTAssertEqual(restarted.entries, [first])
        restarted.tick(now: utc("2026-12-14T13:55:00Z"), positions: positions, quotes: quotes, chinese: false)
        XCTAssertEqual(restarted.entries.count, 2)
        XCTAssertNotEqual(restarted.entries.first?.id, first.id)
        XCTAssertEqual(Set(restarted.entries.map(\.id.market)), ["US", "CA"])
        restarted.tick(now: utc("2026-12-14T14:20:00Z"), positions: positions, quotes: quotes, chinese: false)
        XCTAssertEqual(restarted.entries.count, 2)
        XCTAssertTrue(box.requests.isEmpty)
        XCTAssertEqual(box.count("key"), 0)
    }

    // MARK: Digest content and privacy

    @MainActor
    func testDigestIsSourcedDeterministicAndFreeOfPrivateValues() throws {
        let box = BriefingBox()
        box.items = [
            story("b", "Second ZNTH report", "2026-12-14T12:00:00Z"),
            story("a", "Company update", "2026-12-14T12:00:00Z", snippet: "Shares of ZNTH rose."),
            story("other", "Unrelated   story\nwith breaks", "2026-12-14T11:00:00Z"),
            story("future", "Future story ZNTH", "2026-12-14T14:01:00Z"),
            story("undated", "Undated story ZNTH", nil),
            story("old", "Old story ZNTH", "2026-12-11T20:00:00Z"),
        ]
        let now = utc("2026-12-14T14:00:00Z")
        let quotes = ["znth": history([("2026-12-10", 95), ("2026-12-11", 123.456)], fetched: "2026-12-14T13:59:00Z")]
        let store = makeStore(box)
        let first = try XCTUnwrap(store.generate(market: "US", kind: .preMarket, now: now, positions: held, quotes: quotes, chinese: false))
        XCTAssertEqual(first.lines, [
            "ZNTH · Company update (Example Wire · published 2026-12-14 12:00:00 UTC)",
            "ZNTH · Second ZNTH report (Example Wire · published 2026-12-14 12:00:00 UTC)",
            "Unrelated story with breaks (Example Wire · published 2026-12-14 11:00:00 UTC)",
            "ZNTH · close 123.46 USD on 2026-12-11, +29.95% vs prior close (daily close · fetched 2026-12-14 13:59:00 UTC)",
        ])
        XCTAssertTrue(first.digest.hasPrefix("Watchlist news\n• ZNTH · Company update"))
        for excluded in ["54321", "98765", "Future story", "Undated story", "Old story", "https://example.com"] {
            XCTAssertFalse(first.digest.contains(excluded), excluded)
        }
        box.items.reverse()
        let second = try XCTUnwrap(store.generate(market: "US", kind: .preMarket, now: now, positions: held, quotes: quotes, chinese: false))
        XCTAssertEqual(second.digest, first.digest)

        let chinese = try XCTUnwrap(store.generate(market: "US", kind: .preMarket, now: now, positions: held, quotes: quotes, chinese: true))
        XCTAssertTrue(chinese.chinese)
        XCTAssertTrue(chinese.digest.contains("自选相关新闻\n• ZNTH · Company update（Example Wire · 发布 2026-12-14 12:00:00 UTC）"))
        XCTAssertTrue(chinese.digest.contains("ZNTH · 2026-12-11 收盘 123.46 USD，较前收 +29.95%（日线收盘 · 取数 2026-12-14 13:59:00 UTC）"))
    }

    @MainActor
    func testBriefingSeparatesCrossListedWatchlistStories() throws {
        let box = BriefingBox()
        let stamp = "2026-12-14T12:00:00Z"
        box.items = [story("1", "$ABC:TSX Toronto", stamp), story("2", "[ABC] US", stamp),
                     story("3", "ABC ambiguous", stamp), story("4", "Local report", stamp, snippet: "Private text （TSX：ABC）"),
                     story("5", "$ABC.A other class", stamp), story("6", "$ABC and $ABC:TSX", stamp)]
        let store = makeStore(box)
        let symbols = ["ABC", "ABC:TSX"]
        let quotes = Dictionary(uniqueKeysWithValues: symbols.map { symbol in
            (symbol, history([("2026-12-11", 30)], symbol: symbol, fetched: "2026-12-11T21:05:00Z"))
        })
        let positions = [Position(symbol: "ABC", shares: 1), Position(symbol: "ABC:TSX", shares: 0)]
        func matches(_ market: String, _ symbol: String) throws -> [String] {
            let entry = try XCTUnwrap(store.generate(market: market, kind: .preMarket, now: utc("2026-12-14T14:00:00Z"),
                                                    positions: positions, quotes: quotes, chinese: false))
            XCTAssertFalse(entry.digest.contains("Private text"))
            XCTAssertTrue(entry.lines.contains { $0.hasPrefix("ABC ambiguous (") })
            return entry.lines.filter { $0.hasPrefix(symbol + " · ") && $0.contains("Example Wire") }
                .map { String($0.dropFirst(symbol.count + 3).components(separatedBy: " (Example Wire")[0]) }
        }
        XCTAssertEqual(try matches("US", "ABC"), ["[ABC] US", "$ABC and $ABC:TSX"])
        XCTAssertEqual(try matches("CA", "ABC:TSX"), ["$ABC:TSX Toronto", "Local report", "$ABC and $ABC:TSX"])

        // A cached US series no longer on the watchlist cannot make the Toronto listing ambiguous.
        let ca = try XCTUnwrap(store.generate(market: "CA", kind: .preMarket, now: utc("2026-12-14T14:00:00Z"),
                                             positions: [positions[1]], quotes: quotes, chinese: false))
        XCTAssertTrue(ca.lines.contains { $0.hasPrefix("ABC:TSX · ABC ambiguous (") })
    }

    func testTickerMentionsNeedWholeTokens() {
        XCTAssertTrue(BriefingDigest.mentions("ZNTH", in: "Why ZNTH, again?"))
        XCTAssertFalse(BriefingDigest.mentions("ZNTH", in: "znth and ZNTHX and XZNTH"))
        XCTAssertFalse(BriefingDigest.mentions("ZQ", in: "ZQ is a common word here"))
        XCTAssertTrue(BriefingDigest.mentions("ZQ", in: "Maker (ZQ) and $ZQ and NYSE: ZQ"))
        XCTAssertTrue(BriefingDigest.mentions("ZN.B", in: "Class B (ZN.B) shares"))
        XCTAssertEqual(BriefingDigest.ticker("MAPL:TSX"), "MAPL")
    }

    @MainActor
    func testNewsFailureIsReportedAndDigestStillBuilds() throws {
        let box = BriefingBox()
        let store = BriefingStore(persistence: box.persistence, news: { throw CocoaError(.fileReadCorruptFile) },
                                  client: box.client, readKey: { _ in nil })
        let quotes = ["ZNTH": history([("2026-12-11", 100)], fetched: "2026-12-11T21:05:00Z")]
        let entry = try XCTUnwrap(store.generate(market: "US", kind: .afterHours, now: utc("2026-12-12T16:00:00Z"),
                                                 positions: held, quotes: quotes, chinese: false))
        XCTAssertTrue(store.newsUnavailable)
        XCTAssertTrue(entry.digest.contains("No matching stories in this period."))
        XCTAssertTrue(entry.digest.contains("close 100.00 USD on 2026-12-11"))
    }

    // MARK: Model opt-in

    @MainActor
    func testSendRequiresReviewedEntryAndFailureStaysWithIt() async throws {
        let box = BriefingBox()
        let store = BriefingStore(persistence: box.persistence, news: { box.items }, client: box.client,
                                  readKey: { _ in box.bump("key"); return nil })
        var settings = BriefingAISettings()
        settings.enabled = true
        settings.automatic = true
        store.updateAISettings(settings)
        store.setAutomatic(true)
        let quotes = ["ZNTH": history([("2026-12-11", 100)], fetched: "2026-12-11T21:05:00Z")]
        func review(_ kind: BriefingKind) throws -> BriefingModelRequest {
            let entry = try XCTUnwrap(store.generate(market: "US", kind: kind, now: utc("2026-12-14T14:00:00Z"),
                                                     positions: held, quotes: quotes, chinese: false))
            store.prepareHighlights(for: entry.id, chinese: false)
            guard case .preview(let request) = store.phase(for: entry.id) else { throw BriefingModelError.nothingToSend }
            return request
        }
        let preview = try review(.preMarket)
        let recap = try review(.afterHours)
        XCTAssertEqual(preview.body, recap.body, "Both reports use Friday’s daily close")
        XCTAssertNotEqual(preview.entryID, recap.entryID)
        store.sendPrepared(preview, chinese: false)
        XCTAssertNil(store.modelTask)
        XCTAssertEqual(store.phase, .preview(recap))
        box.items = [story("changed", "ZNTH expands", "2026-12-11T20:30:00Z")]
        let revised = try review(.afterHours)
        XCTAssertNotEqual(revised.body, recap.body)
        store.sendPrepared(recap, chinese: false)
        XCTAssertEqual(store.phase, .preview(revised))
        XCTAssertEqual(box.count("key"), 0)
        store.sendPrepared(revised, chinese: false)
        let task = try XCTUnwrap(store.modelTask)
        await task.value
        XCTAssertEqual(box.count("key"), 1)
        XCTAssertTrue(box.requests.isEmpty)
        XCTAssertEqual(store.phase(for: preview.entryID), .idle)
        XCTAssertEqual(store.phase(for: revised.entryID), .failed(revised.entryID, BriefingModelError.missingKey.message(chinese: false)))
        store.tick(now: utc("2026-12-14T14:00:00Z"), positions: held, quotes: quotes, chinese: false)
        XCTAssertEqual(store.entries.first?.origin, .automatic)
        XCTAssertNil(store.modelTask, "A pending manual error must not trigger automatic delivery")
        XCTAssertEqual(box.count("key"), 1)
        store.delete(revised.entryID)
        XCTAssertEqual(store.phase, .idle)
    }

    @MainActor
    func testEvictedBriefingDropsItsPreview() throws {
        let box = BriefingBox()
        let store = makeStore(box)
        var settings = BriefingAISettings()
        settings.enabled = true
        store.updateAISettings(settings)
        let start = utc("2026-12-14T14:00:00Z")
        let quotes = ["ZNTH": history([("2026-12-11", 100)], fetched: "2026-12-11T21:05:00Z")]
        func generate(week: Int) throws -> BriefingEntry {
            try XCTUnwrap(store.generate(market: "US", kind: .preMarket, now: start + Double(week * 7 * 86400),
                                         positions: held, quotes: quotes, chinese: false))
        }
        let first = try generate(week: 0)
        store.prepareHighlights(for: first.id, chinese: false)
        guard case .preview(let request) = store.phase else { return XCTFail("Expected preview") }
        for week in 1...BriefingArchive.historyLimit { _ = try generate(week: week) }
        XCTAssertFalse(store.entries.contains(first))
        XCTAssertEqual(store.phase, .idle)
        store.sendPrepared(request, chinese: false)
        XCTAssertNil(store.modelTask)
        XCTAssertEqual(box.count("key"), 0)
    }

    @MainActor
    func testModelCallNeedsOptInPreviewAndSendAndRejectsInventedText() async throws {
        let box = BriefingBox()
        box.items = [story("a", "Company update ZNTH", "2026-12-14T12:00:00Z"), story("o", "Other story", "2026-12-14T11:00:00Z")]
        let quotes = ["ZNTH": history([("2026-12-10", 95), ("2026-12-11", 100)], fetched: "2026-12-11T21:05:00Z")]
        let store = makeStore(box)
        let entry = try XCTUnwrap(store.generate(market: "US", kind: .preMarket, now: utc("2026-12-14T14:00:00Z"),
                                                 positions: held, quotes: quotes, chinese: false))
        store.prepareHighlights(for: entry.id, chinese: false)
        XCTAssertEqual(store.phase, .failed(entry.id, BriefingModelError.disabled.message(chinese: false)))
        XCTAssertNil(store.modelTask)

        var settings = BriefingAISettings()
        settings.enabled = true
        settings.endpoint = "https://models.example.test/v1/chat/completions"
        settings.model = "fixture-model"
        store.updateAISettings(settings)
        store.prepareHighlights(for: entry.id, chinese: false)
        guard case .preview(let request) = store.phase else { return XCTFail("expected a preview") }
        XCTAssertTrue(box.requests.isEmpty)
        XCTAssertEqual(box.count("key"), 0)
        XCTAssertEqual(request.lines, entry.lines)
        for excluded in ["54321", "98765", "https://example.com"] {
            XCTAssertFalse(request.bodyPreview.contains(excluded), excluded)
        }
        XCTAssertTrue(request.bodyPreview.contains("\"model\" : \"fixture-model\""))

        box.reply = { _ in "ZNTH jumps 99.99%" }
        store.sendPrepared(request, chinese: false)
        await store.modelTask?.value
        XCTAssertEqual(box.requests.count, 1)
        XCTAssertEqual(box.requests[0].url?.absoluteString, "https://models.example.test/v1/chat/completions")
        XCTAssertEqual(box.requests[0].httpBody, request.body, "the previewed bytes are the bytes sent")
        XCTAssertEqual(box.requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer sk-briefing-test")
        XCTAssertEqual(store.phase, .idle)
        var stored = try XCTUnwrap(store.entries.first)
        XCTAssertNil(stored.highlights)
        XCTAssertTrue(stored.highlightsUnavailable)
        XCTAssertFalse(String(decoding: box.bytes ?? Data(), as: UTF8.self).contains("99.99"))

        box.reply = { user in
            let lines = user.split(separator: "\n").map(String.init)
            return [lines.first { $0.contains("close 100.00") }, lines.first { $0.contains("Company update") }]
                .compactMap { $0 }.joined(separator: "\n")
        }
        store.prepareHighlights(for: entry.id, chinese: false)
        store.sendPrepared(request, chinese: false)
        await store.modelTask?.value
        stored = try XCTUnwrap(store.entries.first)
        XCTAssertEqual(stored.highlights, [entry.lines[2], entry.lines[0]].joined(separator: "\n\n"))
        XCTAssertEqual(stored.highlightsModel, "fixture-model")
        XCTAssertFalse(stored.highlightsUnavailable)
        XCTAssertEqual(stored.digest, entry.digest)
        XCTAssertEqual(box.requests.count, 2)

        // Regenerating identical lines keeps the verbatim selection; changed lines drop it.
        let same = try XCTUnwrap(store.generate(market: "US", kind: .preMarket, now: utc("2026-12-14T14:10:00Z"),
                                                positions: held, quotes: quotes, chinese: false))
        XCTAssertEqual(same.highlights, stored.highlights)
        box.items.append(story("n", "New ZNTH story", "2026-12-14T14:11:00Z"))
        let changed = try XCTUnwrap(store.generate(market: "US", kind: .preMarket, now: utc("2026-12-14T14:12:00Z"),
                                                   positions: held, quotes: quotes, chinese: false))
        XCTAssertNil(changed.highlights)
    }

    @MainActor
    func testUnsavedConsentDoesNotFollowAnEditedDestination() async throws {
        let box = BriefingBox()
        let store = makeStore(box)
        store.setAutomatic(true)
        var draft = store.aiSettings
        draft.edit(\.enabled, true)
        draft.edit(\.endpoint, "https://first.example.invalid/v1/chat/completions")
        draft.edit(\.automatic, true)
        draft.edit(\.endpoint, "https://second.example.invalid/v1/chat/completions")
        store.updateAISettings(draft)
        let reopened = makeStore(box)
        reopened.loadIfNeeded()
        XCTAssertFalse(reopened.aiSettings.automatic)
        let quotes = ["ZNTH": history([("2026-12-11", 100)], fetched: "2026-12-11T21:05:00Z")]
        reopened.tick(now: utc("2026-12-14T13:40:00Z"), positions: held, quotes: quotes, chinese: false)
        await reopened.modelTask?.value
        XCTAssertEqual(reopened.entries.count, 1)
        XCTAssertEqual(box.count("key"), 0)
        XCTAssertTrue(box.requests.isEmpty)

        draft.edit(\.model, "offline-v2")
        draft.edit(\.automatic, true)
        draft.edit(\.endpoint, " " + draft.endpoint + " ")
        XCTAssertTrue(draft.automatic)
        draft.edit(\.model, "offline-v3")
        draft.edit(\.model, "offline-v2")
        XCTAssertFalse(draft.automatic)
        draft.edit(\.automatic, true)
        draft.edit(\.enabled, false)
        draft.edit(\.enabled, true)
        XCTAssertFalse(draft.automatic)

        draft.edit(\.endpoint, "https://approved.example.invalid/v1/chat/completions")
        draft.edit(\.automatic, true)
        reopened.updateAISettings(draft)
        let recap = ["ZNTH": history([("2026-12-14", 101)], fetched: "2026-12-14T21:05:00Z")]
        reopened.tick(now: utc("2026-12-14T21:10:00Z"), positions: held, quotes: recap, chinese: false)
        await reopened.modelTask?.value
        XCTAssertEqual(box.requests.map { $0.url?.host }, ["approved.example.invalid"])
        XCTAssertEqual(box.count("key"), 1)
    }

    @MainActor
    func testAutomaticRunsStayLocalUntilSeparatelyConsented() async throws {
        let box = BriefingBox()
        box.reply = { user in String(user.split(separator: "\n").first ?? "") }
        let quotes = ["ZNTH": history([("2026-12-10", 95), ("2026-12-11", 100)], fetched: "2026-12-11T21:05:00Z")]
        let store = makeStore(box)
        store.setAutomatic(true)
        var settings = BriefingAISettings()
        settings.enabled = true
        store.updateAISettings(settings)
        store.tick(now: utc("2026-12-14T13:40:00Z"), positions: held, quotes: quotes, chinese: false)
        await store.modelTask?.value
        XCTAssertEqual(store.entries.count, 1)
        XCTAssertNil(store.entries.first?.highlights)
        XCTAssertTrue(box.requests.isEmpty, "model opt-in alone never covers automatic runs")
        XCTAssertEqual(box.count("key"), 0)

        settings.automatic = true
        store.updateAISettings(settings)
        let recapQuotes = ["ZNTH": history([("2026-12-11", 100), ("2026-12-14", 104)], fetched: "2026-12-14T21:05:00Z")]
        store.tick(now: utc("2026-12-14T21:10:00Z"), positions: held, quotes: recapQuotes, chinese: false)
        let local = try XCTUnwrap(store.entries.first)
        XCTAssertEqual(local.id.kind, .afterHours)
        XCTAssertTrue(local.digest.contains("close 104.00 USD"), "the local digest is stored before the model answers")
        await store.modelTask?.value
        XCTAssertEqual(box.requests.count, 1)
        XCTAssertEqual(store.entries.first?.highlights, local.lines.first)
        XCTAssertEqual(store.phase, .idle)

        // Switching the model off also withdraws the automatic consent.
        settings.enabled = false
        store.updateAISettings(settings)
        XCTAssertFalse(store.aiSettings.automatic)
    }

    @MainActor
    func testStopSessionCancelsTheRequestAndDropsLateResults() async throws {
        let box = BriefingBox()
        let slow = WebClient { request in
            box.record(request)
            try await Task.sleep(for: .seconds(30))
            throw URLError(.timedOut)
        }
        let store = BriefingStore(persistence: box.persistence, news: { box.items }, client: slow, readKey: { _ in "k" })
        var settings = BriefingAISettings()
        settings.enabled = true
        store.updateAISettings(settings)
        let quotes = ["ZNTH": history([("2026-12-11", 100)], fetched: "2026-12-11T21:05:00Z")]
        let entry = try XCTUnwrap(store.generate(market: "US", kind: .afterHours, now: utc("2026-12-12T16:00:00Z"),
                                                 positions: held, quotes: quotes, chinese: false))
        store.prepareHighlights(for: entry.id, chinese: false)
        guard case .preview(let request) = store.phase else { return XCTFail("expected preview") }
        store.sendPrepared(request, chinese: false)
        let task = try XCTUnwrap(store.modelTask)
        guard case .sending = store.phase else { return XCTFail("expected sending") }
        let saved = box.bytes
        store.stopSession()
        await task.value
        XCTAssertEqual(store.phase, .idle)
        XCTAssertTrue(store.entries.isEmpty, "in-memory briefings are dropped on leaving Personal")
        XCTAssertEqual(box.bytes, saved)
        store.loadIfNeeded()
        XCTAssertEqual(store.entries.first?.highlightsUnavailable, false)
        XCTAssertNil(store.entries.first?.highlights)
    }

    @MainActor
    func testNothingHappensOutsideThePersonalWorkspace() {
        let box = BriefingBox()
        var archive = BriefingArchive()
        archive.automatic = true
        box.bytes = try? JSONEncoder().encode(archive)
        box.items = [story("a", "ZNTH story", "2026-12-14T13:00:00Z")]
        let store = makeStore(box, access: false)
        let quotes = ["ZNTH": history([("2026-12-11", 100)], fetched: "2026-12-11T21:05:00Z")]
        store.loadIfNeeded()
        store.tick(now: utc("2026-12-14T13:40:00Z"), positions: held, quotes: quotes, chinese: false)
        XCTAssertNil(store.generate(market: "US", kind: .preMarket, now: utc("2026-12-14T13:40:00Z"), positions: held, quotes: quotes, chinese: false))
        store.setAutomatic(false)
        var settings = BriefingAISettings()
        settings.enabled = true
        store.updateAISettings(settings)
        XCTAssertNoThrow(try store.saveKey("secret", endpoint: settings.endpoint))
        store.stopSession()
        for name in ["load", "save", "news", "key", "writeKey"] { XCTAssertEqual(box.count(name), 0, name) }
        XCTAssertTrue(box.requests.isEmpty)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertFalse(store.aiSettings.enabled)
    }

    // MARK: Request and timeline

    func testRequestValidationEndpointRulesAndKeyScope() throws {
        XCTAssertThrowsError(try BriefingAISettings.validatedEndpoint("http://models.example.test/v1"))
        XCTAssertThrowsError(try BriefingAISettings.validatedEndpoint("https://models.example.test/v1?key=abc"))
        XCTAssertThrowsError(try BriefingAISettings.validatedEndpoint("https://user:pw@models.example.test/v1"))
        let endpoint = try BriefingAISettings.validatedEndpoint(" https://models.example.test/v1/chat/completions ")
        XCTAssertEqual(BriefingAISettings.account(for: endpoint), "briefing.ai.https://models.example.test/v1/chat/completions")
        XCTAssertNotEqual(BriefingAISettings.account(for: endpoint), NewsAISettings.account(for: endpoint))

        var settings = BriefingAISettings()
        settings.enabled = true
        var entry = BriefingEntry(id: .init(market: "US", tradingDay: "2026-12-14", kind: .preMarket), timeZone: "America/New_York",
                                  generatedAt: utc("2026-12-14T14:00:00Z"), origin: .manual, chinese: false, digest: "",
                                  lines: ["one (source)", "two (source)", "three (source)", "four (source)"])
        let request = try BriefingModelRequest.make(entry: entry, settings: settings)
        XCTAssertEqual(request.validate(" two (source) \n\none (source)\n"), "two (source)\n\none (source)")
        XCTAssertNil(request.validate("one (source)\none (source)"))
        XCTAssertNil(request.validate("one (source)\ntwo (source)\nthree (source)\nfour (source)"))
        XCTAssertNil(request.validate("• one (source)"))
        XCTAssertNil(request.validate("one"))
        XCTAssertNil(request.validate(""))
        XCTAssertEqual(try BriefingModelRequest.parse(data: Data(#"{"choices":[{"message":{"content":" ok "}}]}"#.utf8), status: 200), "ok")
        XCTAssertThrowsError(try BriefingModelRequest.parse(data: Data(#"{"error":{"message":"bad key"}}"#.utf8), status: 401)) {
            XCTAssertEqual($0 as? BriefingModelError, .http(401, "bad key"))
        }
        XCTAssertThrowsError(try BriefingModelRequest.parse(data: Data("<html>".utf8), status: 200)) {
            XCTAssertEqual($0 as? BriefingModelError, .invalidReply)
        }
        entry.lines = []
        XCTAssertThrowsError(try BriefingModelRequest.make(entry: entry, settings: settings)) {
            XCTAssertEqual($0 as? BriefingModelError, .nothingToSend)
        }
        settings.model = " "
        XCTAssertThrowsError(try BriefingModelRequest.make(entry: entry, settings: settings)) {
            XCTAssertEqual($0 as? BriefingModelError, .missingModel)
        }
    }

    @MainActor
    func testTimelineTracksUpcomingOpenGeneratedAndMissedWindows() throws {
        let box = BriefingBox()
        let quotes = ["ZNTH": history([("2026-12-10", 95), ("2026-12-11", 100)], fetched: "2026-12-11T21:05:00Z")]
        let markets = BriefingMarket.markets(positions: held, quotes: quotes)
        let store = makeStore(box)
        store.setAutomatic(true)
        let early = utc("2026-12-14T12:00:00Z")
        var rows = BriefingTimelineRow.rows(markets: markets, now: early, archive: store.archive, chinese: false)
        let preview = BriefingEntry.ID(market: "US", tradingDay: "2026-12-14", kind: .preMarket)
        XCTAssertEqual(rows.first?.id, preview)
        XCTAssertEqual(rows.first?.status, .upcoming)
        XCTAssertEqual(rows.first?.window, utc("2026-12-14T13:30:00Z")..<utc("2026-12-14T14:30:00Z"))
        XCTAssertEqual(rows.first?.marketName, "United States")
        XCTAssertEqual(rows.dropFirst().first?.id, .init(market: "US", tradingDay: "2026-12-14", kind: .afterHours))
        XCTAssertEqual(rows.dropFirst().first?.window, utc("2026-12-14T21:10:00Z")..<utc("2026-12-15T01:00:00Z"))

        let open = utc("2026-12-14T13:40:00Z")
        rows = BriefingTimelineRow.rows(markets: markets, now: open, archive: store.archive, chinese: true)
        XCTAssertEqual(rows.first?.status, .open)
        XCTAssertEqual(rows.first?.hasEntry, false)
        XCTAssertEqual(rows.first?.marketName, "美国")
        store.tick(now: open, positions: held, quotes: quotes, chinese: true)
        rows = BriefingTimelineRow.rows(markets: markets, now: open, archive: store.archive, chinese: true)
        XCTAssertEqual(rows.first?.status, .generated)
        XCTAssertEqual(rows.first?.hasEntry, true)

        // An unused window is shown as missed for twelve hours, then drops off.
        rows = BriefingTimelineRow.rows(markets: markets, now: utc("2026-12-15T02:00:00Z"), archive: store.archive, chinese: false)
        XCTAssertEqual(rows.first { $0.id.kind == .afterHours && $0.id.tradingDay == "2026-12-14" }?.status, .missed)
        rows = BriefingTimelineRow.rows(markets: markets, now: utc("2026-12-15T13:00:01Z"), archive: store.archive, chinese: false)
        XCTAssertNil(rows.first { $0.id.tradingDay == "2026-12-14" })
    }
}
