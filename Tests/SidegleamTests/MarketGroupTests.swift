import Foundation
import Testing
@testable import Sidegleam

@MainActor struct MarketGroupTests {
    private let now = ISO8601DateFormatter().date(from: "2026-12-12T16:00:00Z")!

    @Test func jumpToNewUnpricedSymbolLeavesFiltersAndPinsOnce() throws {
        let list = try Watchlist.syntheticGroups()
        var view = MarketSelection()
        view.show(.stocks)
        view.select(.city(.newYork), markets: MarketSelection.representatives(list.positions, list.quotes), now: now)
        view.inspect("AAPL")
        let added = Position(symbol: "NEW:TSX", shares: 0)
        let positions = list.positions + [added]
        view.reconcile(positions, quotes: list.quotes, now: now)
        view.jump(to: added.symbol)
        #expect(view.selected == added.symbol && view.indicator == nil && view.showAll && view.group == .all)
        #expect(view.members(positions, quotes: list.quotes).contains(added))
        let first = view.consumeJump()
        let second = view.consumeJump()
        #expect(first && !second)
    }

    @Test func groupsRememberFocusWithoutLeakingTheEquityZone() throws {
        let list = try Watchlist.syntheticGroups()
        let positions = list.positions, quotes = list.quotes
        let markets = MarketSelection.representatives(positions, quotes)
        var view = MarketSelection()
        func visible() -> [String] { view.members(positions, quotes: quotes).map(\.symbol) }
        #expect(visible().count == positions.count)
        view.show(.stocks)
        view.focus("MSFT")
        view.select(.city(.newYork), markets: markets, now: now)
        #expect(view.selected == nil)
        view.focus("AAPL")
        let counts = view.visibleCounts(positions, quotes: quotes)
        #expect(counts[.all] == 7)
        #expect(counts[.crypto] == 2)
        #expect(counts[.stocks] == visible().count)
        #expect(visible().contains("AAPL"))
        #expect(!visible().contains("^SAMPLE"))
        view.show(.indices)
        #expect(visible() == ["^SAMPLE"])
        view.focus("^SAMPLE")
        view.show(.crypto)
        #expect(visible() == ["BTC/USD", "ETH/USD"])
        view.focus("ETH/USD")
        view.show(.fx)
        #expect(visible() == ["EUR/USD"])
        view.show(.pending)
        #expect(visible() == ["ABC/USD"])
        view.show(.stocks)
        #expect(view.selected == "AAPL")
        view.select(nil, markets: markets, now: now, all: true)
        #expect(view.selected == "MSFT")
        view.show(.crypto)
        #expect(view.selected == "ETH/USD")
        view.reveal("AAPL")
        #expect(view.showAll && view.group == .all && view.selected == "AAPL")
        view.show(.crypto)
        #expect(view.selected == "ETH/USD")
    }

    @Test func metadataArrivalAndRemovalRecoverFromEmptyGroups() throws {
        let list = try Watchlist.syntheticGroups()
        var quotes = list.quotes
        var view = MarketSelection()
        view.show(.pending)
        view.focus("ABC/USD")
        quotes["ABC/USD"] = QuoteHistory(symbol: "ABC/USD", currency: "USD", timezone: "UTC", bars: [],
                                         fetchedAt: now, instrumentType: "Physical Currency")
        view.reconcile(list.positions, quotes: quotes)
        #expect(view.group == .all)
        view.show(.fx)
        #expect(view.members(list.positions, quotes: quotes).map(\.symbol) == ["EUR/USD", "ABC/USD"])
        view.focus("EUR/USD")
        view.reconcile(list.positions.filter { $0.symbol != "EUR/USD" }, quotes: quotes)
        #expect(view.selected == nil)
        view.reconcile([], quotes: [:])
        #expect(view.showAll && view.group == .all)
    }

    @Test func reorderSwapsVisibleNeighboursAndKeepsTheFocus() throws {
        let list = try Watchlist.syntheticGroups()
        var quotes = list.quotes
        quotes["ABC/USD"] = QuoteHistory(symbol: "ABC/USD", currency: "USD", timezone: "UTC", bars: [],
                                         fetchedAt: now, instrumentType: "Physical Currency")
        let positions = list.positions
        var view = MarketSelection()
        view.show(.fx)
        view.inspect("^SAMPLE")
        // BTC/USD and ETH/USD sit between the two FX rows and keep their slots.
        #expect(view.reorder("EUR/USD", by: -1, in: positions, quotes: quotes) == nil)
        #expect(view.reorder("ABC/USD", by: 1, in: positions, quotes: quotes) == nil)
        #expect(view.selected == nil)
        let moved = view.reorder("EUR/USD", by: 1, in: positions, quotes: quotes)
        let next = try #require(moved)
        var expected = positions.map(\.symbol)
        expected.swapAt(try #require(expected.firstIndex(of: "EUR/USD")), try #require(expected.firstIndex(of: "ABC/USD")))
        #expect(next.map(\.symbol) == expected)
        #expect(view.members(next, quotes: quotes).map(\.symbol) == ["ABC/USD", "EUR/USD"])
        // The default first row stays focused after moving down; the inspected indicator and group stay.
        #expect(view.selected == "EUR/USD" && view.indicator == "^SAMPLE" && view.group == .fx)
        let markets = MarketSelection.representatives(next, quotes)
        view.select(nil, markets: markets, now: now)
        view.inspect("^SAMPLE")
        view.update(markets, now: now + 30)
        #expect(view.indicator == "^SAMPLE" && view.selected == "EUR/USD")
    }

    @Test func reorderPersistsAcrossRestartWithLatestQuantities() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let list = Watchlist(file: file, key: { nil })
        try list.replace([Position(symbol: "AAPL", shares: 0), Position(symbol: "^IDX", shares: 0), Position(symbol: "MSFT", shares: 2)])
        try list.setIndicator("AAPL", unit: .percent)
        try list.setIndicator("MSFT", unit: .points)
        var view = MarketSelection()
        view.show(.stocks)
        view.focus("MSFT")
        // A quantity saved after the rows were drawn survives the move.
        let edited = Position(symbol: "AAPL", shares: 5, cost: 100)
        try list.replace([edited] + list.positions.dropFirst())
        let moved = view.reorder("MSFT", by: -1, in: list.positions, quotes: list.quotes)
        try list.replace(try #require(moved))
        #expect(view.selected == "MSFT" && list.indicators == ["MSFT", "AAPL"])
        let reopened = Watchlist(file: file, key: { nil })
        #expect(reopened.positions == [Position(symbol: "MSFT", shares: 2), Position(symbol: "^IDX", shares: 0), edited])
        #expect(reopened.indicatorUnits == ["MSFT": .points, "AAPL": .percent])
    }

    @Test func weekendCryptoRotationDoesNotTreatForexAsOpen() throws {
        let list = try Watchlist.syntheticGroups()
        let eligible = MarketSelection.rotation(list.positions, quotes: list.quotes, ticks: [:], now: now)
        #expect(eligible == ["BTC/USD", "ETH/USD"])
        #expect(MarketSelection.next(in: eligible, current: "ETH/USD") == "BTC/USD")
        #expect(MarketSelection.next(in: eligible, current: "AAPL") == "BTC/USD")
        #expect(MarketSelection.next(in: ["ABC"], current: "ABC") == nil)
        #expect(MarketSelection.next(in: [], current: nil) == nil)
    }

    // Synthetic North American listings stored under both zone aliases, a New York-zone :TSX code, a pair and an
    // unscheduled London code. Thanksgiving differs: 2026-10-12 closes only Toronto, 2026-11-26 only New York.
    private func northAmerica(torontoFirst: Bool = false) -> (positions: [Position], quotes: [String: QuoteHistory]) {
        let rows: [(String, String, String, String?)] = [
            ("^QZI", "America/New_York", "USD", "Index"), ("QZAL", "US/Eastern", "USD", nil),
            ("QZEN.TO", "America/Toronto", "CAD", nil), ("QZRY:TSX", "America/New_York", "CAD", nil),
            ("QZCE", "Canada/Eastern", "CAD", nil), ("BTC/USD", "UTC", "USD", "Digital Currency"),
            ("QZLN", "Europe/London", "GBP", nil),
        ]
        var quotes: [String: QuoteHistory] = [:]
        for (symbol, zone, currency, type) in rows {
            quotes[symbol] = QuoteHistory(symbol: symbol, currency: currency, timezone: zone,
                                          bars: [DailyPrice(day: "2026-10-09", close: 10)], fetchedAt: now, instrumentType: type)
        }
        var symbols = rows.map(\.0)
        if torontoFirst { symbols = ["QZEN.TO", "QZRY:TSX", "QZCE", "^QZI", "QZAL", "BTC/USD", "QZLN"] }
        return (symbols.map { Position(symbol: $0, shares: 1) }, quotes)
    }

    private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    @Test func aliasesAndTSXListingsShareOneMarketWithOriginalHistories() {
        let (positions, quotes) = northAmerica()
        let markets = MarketSelection.representatives(positions, quotes)
        #expect(markets.map(MarketSelection.Market.init) == [.city(.newYork), .city(.toronto), .zone("UTC"), .zone("Europe/London")])
        // The equity with extended hours represents New York over the index listed first; zones are not rewritten.
        #expect(markets.map(\.symbol) == ["QZAL", "QZEN.TO", "BTC/USD", "QZLN"])
        #expect(markets[0].timezone == "US/Eastern" && quotes["QZRY:TSX"]?.timezone == "America/New_York")
        #expect(MarketSelection.Market(quotes["QZRY:TSX"]!) == .city(.toronto) && MarketSelection.Market(quotes["QZCE"]!) == .city(.toronto))
        #expect(MarketSelection.Market.city(.toronto).name(chinese: true) == "多伦多")
        #expect(MarketSelection.Market.zone("Europe/London").name(chinese: true) == "Europe/London")
    }

    @Test func automaticFollowsEachCalendarsHolidays() {
        let usThanksgiving = at("2026-11-26T15:00:00Z"), canadianThanksgiving = at("2026-10-12T14:00:00Z")
        let monday = at("2026-12-14T15:00:00Z")
        let newYorkFirst = MarketSelection.representatives(northAmerica().positions, northAmerica().quotes)
        let torontoFirst = MarketSelection.representatives(northAmerica(torontoFirst: true).positions, northAmerica(torontoFirst: true).quotes)
        // Both open: the first market in the list wins.
        #expect(MarketSelection.automatic(newYorkFirst, now: monday) == .city(.newYork))
        #expect(MarketSelection.automatic(torontoFirst, now: monday) == .city(.toronto))
        // Each Thanksgiving closes only its own exchange, so the other open market is followed.
        #expect(MarketSelection.automatic(newYorkFirst, now: usThanksgiving) == .city(.toronto))
        #expect(MarketSelection.automatic(torontoFirst, now: canadianThanksgiving) == .city(.newYork))
        // Nothing open (Saturday): the earliest next open, Monday's shared 09:30, keeps list order.
        #expect(MarketSelection.automatic(torontoFirst, now: at("2026-12-12T16:00:00Z")) == .city(.toronto))
    }

    @Test func automaticKeepsAllRowsWhenNoMarketHasAnOpeningTime() {
        let markets = northAmerica().quotes.values.filter { !TradingSchedule.hasExchangeSessions($0) }
        var view = MarketSelection()
        view.select(nil, markets: markets, now: now)
        #expect(view.showAll && view.current == nil)
        view.select(.zone("Europe/London"), markets: markets, now: now)
        #expect(view.manual && view.current == .zone("Europe/London"))
        view.select(nil, markets: Array(northAmerica().quotes.values), now: now)
        view.update(markets, now: now)
        #expect(view.showAll && view.current == nil)
    }

    @Test func followedMarketFiltersCountsAndRestoresEachMarketsFocus() {
        let (positions, quotes) = northAmerica()
        let markets = MarketSelection.representatives(positions, quotes)
        var view = MarketSelection()
        func visible() -> [String] { view.members(positions, quotes: quotes).map(\.symbol) }
        view.select(nil, markets: markets, now: at("2026-11-26T15:00:00Z"))
        #expect(!view.manual && view.current == .city(.toronto))
        #expect(visible() == ["QZEN.TO", "QZRY:TSX", "QZCE"])
        let counts = view.visibleCounts(positions, quotes: quotes)
        #expect(counts[.all] == 3 && counts[.stocks] == 3 && counts[.indices] == 0 && counts[.crypto] == 1)
        view.focus("QZCE")
        // The pair group ignores the stock market.
        view.show(.crypto)
        #expect(visible() == ["BTC/USD"])
        view.show(.all)
        // The next timer tick on a normal Monday follows New York, folding US/Eastern in.
        view.update(markets, now: at("2026-12-14T15:00:00Z"))
        #expect(view.current == .city(.newYork) && visible() == ["^QZI", "QZAL"])
        #expect(view.selected == nil)
        view.focus("QZAL")
        view.select(.city(.toronto), markets: markets, now: at("2026-12-14T15:00:00Z"))
        #expect(view.manual && view.selected == "QZCE")
        // An unknown zone stays reachable by hand under its raw identifier.
        view.select(.zone("Europe/London"), markets: markets, now: at("2026-12-14T15:00:00Z"))
        #expect(visible() == ["QZLN"])
        view.select(.city(.newYork), markets: markets, now: at("2026-12-14T15:00:00Z"))
        #expect(!view.manual && view.selected == "QZAL")
    }

    @Test func swappedHoldingWithSameCountsLeavesAVanishedMarket() {
        let thanksgiving = at("2026-11-26T15:00:00Z")
        var quotes = northAmerica().quotes
        quotes["QZHK"] = QuoteHistory(symbol: "QZHK", currency: "HKD", timezone: "Asia/Hong_Kong", bars: [], fetchedAt: now)
        let before = [Position(symbol: "QZAL", shares: 1), Position(symbol: "QZRY:TSX", shares: 1)]
        let after = [Position(symbol: "QZAL", shares: 1), Position(symbol: "QZHK", shares: 1)]
        #expect(MarketSelection.counts(before, quotes: quotes) == MarketSelection.counts(after, quotes: quotes))
        #expect(MarketSelection.marketKeys(before, quotes: quotes) != MarketSelection.marketKeys(after, quotes: quotes))
        var view = MarketSelection()
        view.select(nil, markets: MarketSelection.representatives(before, quotes), now: thanksgiving)
        #expect(view.current == .city(.toronto))
        // Following automatically: move to the market that now opens first (Hong Kong, before New York's Friday).
        view.reconcile(after, quotes: quotes, now: thanksgiving)
        #expect(!view.showAll && !view.manual && view.current == .city(.hongKong))
        #expect(view.members(after, quotes: quotes).map(\.symbol) == ["QZHK"])
        // A manual choice that vanishes falls back to all markets, as before.
        view.select(.city(.newYork), markets: MarketSelection.representatives(after, quotes), now: thanksgiving)
        #expect(view.manual)
        view.reconcile([Position(symbol: "QZHK", shares: 1), Position(symbol: "QZRY:TSX", shares: 1)], quotes: quotes, now: thanksgiving)
        #expect(view.showAll && view.current == nil)
        // A refreshed zone that moves the listing changes the key too, while the stored value is kept as received.
        var moved = quotes
        moved["QZRY:TSX"] = QuoteHistory(symbol: "QZRY:TSX", currency: "CAD", timezone: "America/Toronto", bars: [], fetchedAt: now)
        #expect(MarketSelection.marketKeys(before, quotes: moved) == MarketSelection.marketKeys(before, quotes: quotes))
        moved["QZAL"] = QuoteHistory(symbol: "QZAL", currency: "USD", timezone: "Asia/Tokyo", bars: [], fetchedAt: now)
        #expect(MarketSelection.marketKeys(before, quotes: moved) != MarketSelection.marketKeys(before, quotes: quotes))
    }

    @Test func marketZonesPreviewFollowsNewYorkWithItsAlias() throws {
        let fixture = try Watchlist.syntheticMarketZones(overnight: false)
        var view = MarketSelection()
        view.select(nil, markets: MarketSelection.representatives(fixture.list.positions, fixture.list.quotes), now: fixture.now)
        #expect(view.current == .city(.newYork))
        #expect(view.members(fixture.list.positions, quotes: fixture.list.quotes).map(\.symbol) == ["QZEN", "QZAL"])
    }

    @Test func rotationRespectsPinHoverAndWindow() {
        var timer = MarketRotation()
        timer.pin(at: now)
        #expect(timer.pinnedUntil == .distantPast)
        timer.enabled = true
        timer.started = now
        #expect(!timer.due(at: now + 9.99, visible: true))
        #expect(timer.due(at: now + 10, visible: true))
        timer.pin(at: now + 11)
        #expect(!timer.due(at: now + 80, visible: true))
        #expect(timer.due(at: now + 81, visible: true))
        #expect(!timer.due(at: now + 81, visible: false))
        timer.hovering = true
        #expect(!timer.due(at: now + 99, visible: true))
        timer.hovering = false
        timer.started = now + 100
        #expect(!timer.due(at: now + 109, visible: true))
        #expect(timer.due(at: now + 110, visible: true))
    }

    @Test func rememberedRotateSwitchStepsAfterTenSecondsAndNilPreferencesStayOff() throws {
        let suite = "sidegleam.tests.rotate.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // Never chosen: off, nothing written by restoring.
        #expect(!MarketRotation.restored(from: defaults).enabled)
        #expect(defaults.object(forKey: MarketRotation.preferenceKey) == nil)
        // On is remembered and comes back unpinned: the rotation task (started = mount) steps after ten seconds.
        MarketRotation.remember(true, in: defaults)
        var back = MarketRotation.restored(from: defaults)
        #expect(back.enabled && !back.hovering && back.pinnedUntil == .distantPast)
        back.started = now
        #expect(!back.due(at: now + 9.99, visible: true) && back.due(at: now + 10, visible: true))
        // Off is remembered too.
        MarketRotation.remember(false, in: defaults)
        #expect(defaults.object(forKey: MarketRotation.preferenceKey) as? Bool == false)
        #expect(MarketRotation.restored(from: defaults) == MarketRotation())
        // Demo and previews pass nil: never on, and remembering writes nothing.
        MarketRotation.remember(true, in: nil)
        #expect(MarketRotation.restored(from: nil) == MarketRotation())
    }

    @Test func onlyAnExplicitJumpIsConsumedOnceToPinTheRestoredRotation() {
        let watch = [Position(symbol: "QZAA", shares: 0, cost: nil)]
        var market = MarketSelection()
        let plain = market.consumeJump()
        #expect(!plain)
        let revealed = market.revealNews("QZAA", positions: watch)
        let first = market.consumeJump()
        let again = market.consumeJump()
        #expect(revealed && first && !again)
        let repeated = market.revealNews("QZAA", positions: watch)
        let next = market.consumeJump()
        #expect(repeated && next)
    }
}
