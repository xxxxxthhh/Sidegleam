import XCTest
@testable import Sidegleam

final class BriefingContextTests: XCTestCase {
    private static let symbol = "QZNT"
    private static let holding = Position(symbol: symbol, shares: 54321.125, cost: 98765.5)

    private static func utc(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }

    private static func history(_ symbol: String = symbol, currency: String = "USD", timeZone: String = "America/New_York",
                                session: String = "2026-12-11", fetched: String = "2026-12-14T13:45:00Z") -> QuoteHistory {
        QuoteHistory(symbol: symbol, currency: currency, timezone: timeZone,
                     bars: [DailyPrice(day: session, close: 100)], fetchedAt: utc(fetched))
    }

    private static func event(_ day: String, symbol: String = symbol, actual: Double? = nil,
                              source: EarningsSource = .imported, updated: String = "2026-12-14T12:00:00Z") -> EarningsEvent {
        EarningsEvent(symbol: symbol, day: day, session: .beforeOpen, fiscalPeriod: "Q4", currency: "USD",
                      epsEstimate: 1.10, epsActual: actual, revenueActual: actual.map { _ in 1_250_000_000 },
                      source: source, updatedAt: utc(updated))
    }

    private static func tick(symbol: String = symbol, currency: String = "USD", price: Double = 101.25,
                             timestamp: String = "2026-12-14T13:50:00Z", phase: TradingPhase = .preMarket,
                             base: Double = 100) -> IntradayQuote {
        IntradayQuote(symbol: symbol, currency: currency, price: price, timestamp: utc(timestamp), phase: phase, base: base)
    }

    @MainActor
    private func store(access: Bool = true, earnings: @escaping @Sendable () throws -> [EarningsEvent] = { [] },
                       client: WebClient? = nil, persistence: BriefingPersistence = .disabled) -> BriefingStore {
        BriefingStore(persistence: persistence, news: { [] }, client: client ?? WebClient { _ in
            XCTFail("Unexpected request")
            throw URLError(.cancelled)
        }, readKey: { _ in "synthetic-test-key" }, access: { access }, earnings: earnings)
    }

    @MainActor
    func testReadsCurrentLocalEarningsWithoutWritingOrRecoveringFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("briefing-earnings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let file = url.appendingPathComponent("earnings.json")
        let store = store(earnings: { try BriefingStore.readEarnings(at: file) })
        let now = Self.utc("2026-12-14T14:00:00Z")
        let quotes = [Self.symbol: Self.history()]
        func generate(chinese: Bool = false) throws -> BriefingEntry {
            try XCTUnwrap(store.generate(market: "US", kind: .preMarket, now: now, positions: [Self.holding],
                                         quotes: quotes, chinese: chinese))
        }

        XCTAssertNil(try generate().contextLines)
        XCTAssertFalse(store.earningsUnavailable)
        let earnings = [Self.event("2026-12-14", actual: 1.24, source: .twelveData), Self.event("2026-12-18"),
                        Self.event("2026-12-15", symbol: "QZNT:TSX"), Self.event("2026-12-22"),
                        Self.event("2026-12-16", source: .sample), Self.event("2026-12-13"),
                        Self.event("2026-12-17", updated: "2026-12-14T14:01:00Z"),
                        Self.event("2026-12-19", actual: 9.99)]
        let bytes = try EarningsCodec.encode(earnings, now: now)
        try bytes.write(to: file)
        let entry = try generate()
        let facts = try XCTUnwrap(entry.contextLines)
        XCTAssertEqual(facts.count, 2)
        XCTAssertTrue(facts[0].contains("2026-12-18 · Before open · USD"))
        XCTAssertTrue(facts[0].contains("Estimated EPS $1.10"))
        XCTAssertTrue(facts[0].contains("JSON import · updated 2026-12-14 12:00:00 UTC"))
        XCTAssertTrue(facts[1].contains("Actual EPS $1.24"))
        XCTAssertTrue(facts[1].contains("Actual revenue USD 1.25B"))
        XCTAssertTrue(facts[1].contains("Twelve Data"))
        XCTAssertTrue(try generate(chinese: true).digest.contains("实际营收 USD 12.50亿"))
        XCTAssertFalse(entry.digest.contains("54321"))
        XCTAssertFalse(entry.digest.contains("98765"))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try JSONDecoder().decode(BriefingEntry.self, from: JSONEncoder().encode(entry)), entry)

        var mixed = Self.event("2026-12-14", actual: 1.24, source: .imported)
        mixed.epsCurrency = "USD"
        mixed.revenueCurrency = "EUR"
        try EarningsCodec.encode([mixed], now: now).write(to: file)
        let result = try generate().digest
        XCTAssertTrue(result.contains("Actual EPS $1.24"))
        XCTAssertTrue(result.contains("Actual revenue EUR 1.25B"))
        XCTAssertFalse(result.contains("Actual revenue USD"))
        let corrupt = Data("corrupt earnings fixture".utf8)
        try corrupt.write(to: file)
        XCTAssertNil(try generate().contextLines)
        XCTAssertTrue(store.earningsUnavailable)
        XCTAssertEqual(try Data(contentsOf: file), corrupt)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.appendingPathComponent("earnings.corrupt.json").path))
    }

    @MainActor
    func testEarningsLoadingIsPersonalOnlyAndCanSupportAutomaticFallback() throws {
        let quotes = [Self.symbol: Self.history(session: "2026-12-10")]
        let blocked = store(access: false, earnings: { XCTFail("Unexpected earnings read"); return [] })
        let now = Self.utc("2026-12-14T14:15:00Z")
        blocked.setAutomatic(true)
        blocked.tick(now: now, positions: [Self.holding], quotes: quotes, chinese: false)
        XCTAssertNil(blocked.generate(market: "US", kind: .preMarket, now: now, positions: [Self.holding],
                                      quotes: quotes, chinese: false))

        let allowed = store(earnings: { [Self.event("2026-12-15")] })
        allowed.setAutomatic(true)
        var settings = BriefingAISettings()
        settings.enabled = true
        settings.automatic = true
        allowed.updateAISettings(settings)
        allowed.tick(now: now.addingTimeInterval(-1), positions: [Self.holding], quotes: quotes, chinese: false)
        XCTAssertTrue(allowed.entries.isEmpty)
        allowed.tick(now: now, positions: [Self.holding], quotes: quotes, chinese: false)
        let entry = try XCTUnwrap(allowed.entries.first)
        XCTAssertTrue(entry.lines.isEmpty)
        XCTAssertEqual(entry.contextLines?.count, 1)
        XCTAssertNil(allowed.modelTask)
    }

    @MainActor
    func testPartialUSClosesKeepMissingSymbolsOutOfModelInputs() throws {
        let positions = [Self.holding, Position(symbol: "ZLATE", shares: 0), Position(symbol: "AOLD", shares: -3),
                         Self.holding, Position(symbol: "CA:TSX", shares: 4), Position(symbol: "NOQUOTE", shares: 2)]
        let quotes = [Self.symbol: Self.history(), "ZLATE": Self.history("ZLATE", fetched: "2026-12-11T20:59:59Z"),
                      "AOLD": Self.history("AOLD", session: "2026-12-10"), "CA:TSX": Self.history("CA:TSX")]
        let now = Self.utc("2026-12-14T14:00:00Z")
        let file = BriefingPersistence.file(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let store = store(persistence: file)
        var settings = BriefingAISettings()
        settings.enabled = true
        store.updateAISettings(settings)
        let baseline = try XCTUnwrap(store.generate(market: "US", kind: .preMarket, now: now, positions: [Self.holding],
                                                    quotes: quotes, chinese: false))
        XCTAssertEqual(baseline.lines.count, 1)
        XCTAssertFalse(baseline.digest.contains("Confirmed for"))
        for kind in [BriefingKind.preMarket, .afterHours] {
            let entry = try XCTUnwrap(store.generate(market: "US", kind: kind, now: now, positions: positions,
                                                     quotes: quotes, chinese: false))
            XCTAssertEqual(entry.lines, baseline.lines)
            XCTAssertNil(entry.contextLines)
            XCTAssertFalse(entry.digest.contains("NOQUOTE"))
            XCTAssertFalse(entry.digest.contains("CA:TSX"))
            let reopened = self.store(persistence: file)
            reopened.loadIfNeeded()
            let saved = try XCTUnwrap(reopened.entries.first { $0.id == entry.id })
            XCTAssertTrue(saved.digest.contains("Confirmed for 1 of 3 symbols in this market · not confirmed: ZLATE, AOLD"))
            reopened.prepareHighlights(for: saved.id, chinese: false)
            guard case .preview(let request) = reopened.phase else { return XCTFail("Expected manual preview") }
            XCTAssertEqual(request.lines, baseline.lines)
            XCTAssertFalse(request.bodyPreview.contains("ZLATE"))
            XCTAssertFalse(request.bodyPreview.contains("AOLD"))
        }
    }

    @MainActor
    func testOvernightSnapshotReopensWithoutExpandingModelInputs() throws {
        let list = try Watchlist.syntheticOvernightDates()
        let tick = try XCTUnwrap(list.ticks[Self.symbol])
        let file = BriefingPersistence.file(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let first = store(persistence: file)
        var settings = BriefingAISettings()
        settings.enabled = true
        first.updateAISettings(settings)
        let entry = try XCTUnwrap(first.generate(market: "US", kind: .preMarket, now: tick.timestamp + 900,
                                                positions: list.positions, quotes: list.quotes, chinese: false, intraday: list.ticks))
        let original = "QZNT · 103.40 USD · Overnight (Alpaca delayed 15m · 2026-12-14 04:55:00 UTC)"
        XCTAssertEqual(entry.contextLines, [original])
        XCTAssertFalse(entry.lines.contains { $0.contains("Alpaca") })
        let reopened = store(persistence: file)
        reopened.loadIfNeeded()
        XCTAssertEqual(reopened.entries, [entry])
        let dates = "Traded 2026-12-13 23:55 EST · Trading day 2026-12-14 · Base close 2026-12-11"
        XCTAssertTrue(try XCTUnwrap(reopened.entries.first).digest.hasSuffix(original + " · " + dates))
        reopened.prepareHighlights(for: entry.id, chinese: false)
        guard case .preview(let request) = reopened.phase else { return XCTFail("Expected local preview") }
        XCTAssertEqual(request.lines, entry.lines + [original])
        XCTAssertFalse(request.bodyPreview.contains("23:55 EST"))
        let later = try XCTUnwrap(reopened.generate(market: "US", kind: .preMarket, now: tick.timestamp + 2101,
                                                   positions: list.positions, quotes: list.quotes, chinese: false, intraday: list.ticks))
        XCTAssertEqual(later.id, entry.id)
        XCTAssertNil(later.contextLines)
        XCTAssertFalse(later.digest.contains("Alpaca"))
    }

    @MainActor
    func testCloseCoverageCapsNamesAndPreservesEmptySection() throws {
        let now = Self.utc("2026-12-14T14:00:00Z")
        let missing = (1...11).map { Position(symbol: "MISS\($0)", shares: 1) }
        var quotes = Dictionary(uniqueKeysWithValues: missing.map { ($0.symbol, Self.history($0.symbol, session: "2026-12-10")) })
        quotes[Self.symbol] = Self.history()
        let store = store()
        func digest(_ positions: [Position]) throws -> BriefingEntry {
            try XCTUnwrap(store.generate(market: "US", kind: .preMarket, now: now, positions: positions, quotes: quotes, chinese: true))
        }
        let empty = try digest(missing)
        XCTAssertTrue(empty.digest.contains("收盘价（日线）\n此时段没有可用的已确认收盘价。"))
        XCTAssertTrue(empty.manualModelLines.isEmpty)
        let partial = try digest([Self.holding] + missing)
        XCTAssertTrue(partial.digest.contains("本市场自选已确认 1/12 · 未确认 MISS1、MISS2、MISS3、MISS4、MISS5、MISS6、MISS7、MISS8 及其余 3 个"))
        XCTAssertFalse(partial.digest.contains("MISS9"))
        XCTAssertEqual(partial.manualModelLines, try digest([Self.holding]).manualModelLines)
    }

    @MainActor
    func testIntradaySnapshotsCheckFreshnessIdentityCurrencyPhaseAndValues() throws {
        let now = Self.utc("2026-12-14T14:00:00Z")
        let store = store()
        let quotes = [Self.symbol: Self.history()]
        func generate(_ input: [String: IntradayQuote], chinese: Bool = false) throws -> BriefingEntry {
            try XCTUnwrap(store.generate(market: "US", kind: .preMarket, now: now, positions: [Self.holding],
                                         quotes: quotes, chinese: chinese, intraday: input))
        }
        let entry = try generate([Self.symbol: Self.tick()])
        XCTAssertEqual(entry.contextLines, ["QZNT · 101.25 USD · Pre-market (Twelve Data extended-hours 1-minute bar · 2026-12-14 13:50:00 UTC)"])
        XCTAssertTrue(try generate([Self.symbol: Self.tick()], chinese: true).digest.contains("Twelve Data 延长交易分钟线"))
        XCTAssertNil(try generate([:]).contextLines)
        XCTAssertNil(try generate(["NOTHELD": Self.tick()]).contextLines)
        for invalid in [Self.tick(symbol: "OTHER"), Self.tick(currency: "CAD"), Self.tick(price: .infinity),
                        Self.tick(price: 0), Self.tick(timestamp: "2026-12-14T13:39:59Z"),
                        Self.tick(timestamp: "2026-12-14T14:00:01Z"), Self.tick(phase: .regular), Self.tick(base: 99)] {
            XCTAssertNil(try generate([Self.symbol: invalid]).contextLines)
        }
    }

    @MainActor
    func testAutomaticPayloadRetainsExistingFieldsAndManualPreviewIncludesContext() async throws {
        let client = WebClient { request in
            let payload = try XCTUnwrap(request.httpBody)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
            let messages = try XCTUnwrap(json["messages"] as? [[String: String]])
            let sent = try XCTUnwrap(messages.last?["content"])
            XCTAssertTrue(sent.contains("daily close"))
            for excluded in ["Estimated EPS", "1-minute bar", "54321", "98765"] {
                XCTAssertFalse(sent.contains(excluded), excluded)
            }
            let data = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": sent]]]])
            let response = try XCTUnwrap(HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil))
            return (data, response)
        }
        let store = store(earnings: { [Self.event("2026-12-15")] }, client: client)
        store.setAutomatic(true)
        var settings = BriefingAISettings()
        settings.enabled = true
        settings.automatic = true
        store.updateAISettings(settings)
        store.tick(now: Self.utc("2026-12-14T14:00:00Z"), positions: [Self.holding], quotes: [Self.symbol: Self.history()],
                   chinese: false, intraday: [Self.symbol: Self.tick()])
        let task = try XCTUnwrap(store.modelTask)
        await task.value
        let entry = try XCTUnwrap(store.entries.first)
        XCTAssertEqual(entry.highlights, entry.lines.first)
        store.prepareHighlights(for: entry.id, chinese: false)
        guard case .preview(let request) = store.phase else { return XCTFail("Expected a manual preview") }
        XCTAssertEqual(request.lines, entry.manualModelLines)
        XCTAssertTrue(request.bodyPreview.contains("Estimated EPS"))
        XCTAssertTrue(request.bodyPreview.contains("1-minute bar"))
    }

    @MainActor
    func testEndpointAndModelChangesWithdrawPriorAutomaticConsent() {
        let store = store()
        var settings = BriefingAISettings()
        settings.enabled = true
        settings.automatic = true
        store.updateAISettings(settings)
        XCTAssertTrue(store.aiSettings.automatic)
        settings.endpoint = "https://briefing.example.invalid/v1/chat/completions"
        store.updateAISettings(settings)
        XCTAssertFalse(store.aiSettings.automatic)
        store.setAutomatic(true)
        store.tick(now: Self.utc("2026-12-14T14:00:00Z"), positions: [Self.holding], quotes: [Self.symbol: Self.history()], chinese: false)
        XCTAssertEqual(store.entries.count, 1)
        XCTAssertNil(store.modelTask)
        store.updateAISettings(settings)
        XCTAssertTrue(store.aiSettings.automatic)
        settings.model = "another-model"
        store.updateAISettings(settings)
        XCTAssertFalse(store.aiSettings.automatic)
    }

    @MainActor
    func testAsianMarketsUseSharedFirstOpenAndFinalCloseAndStayLocalAutomatically() throws {
        let markets = [
            ("CN", "QZCN", "Asia/Shanghai", "01:30", "07:00"),
            ("HK", "QZHK", "Asia/Hong_Kong", "01:30", "08:00"),
            ("JP", "QZJP", "Asia/Tokyo", "00:00", "06:30"),
            ("KR", "QZKR", "Asia/Seoul", "00:00", "06:30"),
            ("TW", "QZTW", "Asia/Taipei", "01:00", "05:30"),
        ]
        for (id, symbol, timeZone, open, close) in markets {
            let positions = [Position(symbol: symbol, shares: 1)]
            // 08:11Z is the Hong Kong closing-auction confirmation (16:11 HKT); 16:05 would still be unconfirmed.
            let history = Self.history(symbol, currency: "HKD", timeZone: timeZone,
                                       session: "2026-12-14", fetched: "2026-12-14T08:11:00Z")
            let quotes = [symbol: history]
            let date = Self.utc("2026-12-14T04:00:00Z")
            let market = try XCTUnwrap(BriefingMarket.markets(positions: positions, quotes: quotes, includeAsian: true).first)
            XCTAssertEqual(market.id, id)
            XCTAssertEqual(market.session(on: date), BriefingSession(open: Self.utc("2026-12-14T\(open):00Z"),
                                                                     close: Self.utc("2026-12-14T\(close):00Z")))
            XCTAssertNil(market.session(on: Self.utc("2026-12-13T04:00:00Z")))
            let store = store()
            var settings = BriefingAISettings()
            settings.enabled = true
            settings.automatic = true
            store.updateAISettings(settings)
            store.setAutomatic(true)
            store.tick(now: Self.utc("2026-12-14T04:10:00Z"), positions: positions, quotes: quotes, chinese: false)
            XCTAssertTrue(store.entries.isEmpty)
            store.tick(now: Self.utc("2026-12-14T08:15:00Z"), positions: positions, quotes: quotes, chinese: false)
            let entry = try XCTUnwrap(store.entries.first)
            XCTAssertEqual(entry.id, .init(market: id, tradingDay: "2026-12-14", kind: .afterHours))
            XCTAssertTrue(entry.digest.contains("close 100.00 HKD"))
            XCTAssertNil(store.modelTask)
            store.prepareHighlights(for: entry.id, chinese: false)
            guard case .preview = store.phase else { return XCTFail("Expected a manual preview for \(id)") }
        }
    }
}
