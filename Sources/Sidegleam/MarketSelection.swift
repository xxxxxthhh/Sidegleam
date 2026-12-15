import Foundation

/// Session selection follows the configured symbol order. The all-markets view always
/// includes unpriced symbols, so a new holding can be edited before its first fetch.
struct MarketSelection: Equatable {
    enum Group: String, CaseIterable, Identifiable {
        case all, stocks, indices, crypto, fx, commodities, pending
        var id: Self { self }
        func label(_ chinese: Bool) -> String {
            switch self {
            case .all: chinese ? "全部" : "All"
            case .stocks: chinese ? "股票与基金" : "Stocks & funds"
            case .indices: chinese ? "指数" : "Indices"
            case .crypto: chinese ? "加密资产" : "Crypto"
            case .fx: chinese ? "外汇" : "FX"
            case .commodities: chinese ? "商品现货" : "Spot commodities"
            case .pending: chinese ? "待分类" : "Unclassified"
            }
        }
        var global: Bool { self == .crypto || self == .fx || self == .commodities || self == .pending }
        static func of(_ p: Position, quote: QuoteHistory?) -> Self {
            if p.symbol.hasPrefix("^") || quote?.isIndex == true { return .indices }
            guard p.symbol.contains("/") else { return .stocks }
            guard let quote, quote.symbol == p.symbol, quote.validPairMetadata else { return .pending }
            if p.symbol == CurrencyPair.gold { return .commodities }
            return quote.instrumentType?.lowercased() == "digital currency" ? .crypto : .fx
        }
    }
    /// The market a listing is filtered by: its exchange city (`MarketCity(listing:)`, so `US/Eastern` is New York and
    /// `Canada/Eastern` or a New York-zone `:TSX` listing is Toronto), otherwise its raw stored zone. Only a key: the
    /// stored history and its time zone are never rewritten.
    enum Market: Hashable {
        case city(MarketCity), zone(String)
        init(_ history: QuoteHistory) { self = MarketCity(listing: history).map { .city($0) } ?? .zone(history.timezone) }
        func name(chinese: Bool) -> String {
            switch self {
            case .city(let city): city.name(chinese: chinese)
            case .zone(let zone): zone
            }
        }
    }
    private struct Scope: Hashable { let group: Group; let market: Market? }
    private(set) var group = Group.all
    private var selections: [Scope: String] = [:]
    private var scope: Scope { Scope(group: group, market: group.global || showAll ? nil : current) }
    var selected: String? { selections[scope] }
    private(set) var indicator: String?
    mutating func inspect(_ symbol: String?) { indicator = symbol }
    mutating func focus(_ symbol: String) { indicator = nil; selections[scope] = symbol }
    mutating func show(_ group: Group) { indicator = nil; self.group = group }
    private(set) var marketJump: UUID?
    private var consumedJump: UUID?

    /// True once per explicit jump, so only the pane that first sees it pins. `marketJump` itself is never cleared.
    mutating func consumeJump() -> Bool {
        guard let marketJump, marketJump != consumedJump else { return false }
        consumedJump = marketJump
        return true
    }

    static func canReveal(_ verdict: ResearchVerdict, positions: [Position]) -> Bool {
        !verdict.sample && positions.contains { $0.symbol == verdict.symbol }
    }

    mutating func revealResearch(_ verdict: ResearchVerdict, positions: [Position]) -> Bool {
        guard Self.canReveal(verdict, positions: positions) else { return false }
        return jump(to: verdict.symbol)
    }

    mutating func revealPrice(_ alert: AlertEvent, positions: [Position], quotes: [String: QuoteHistory]) -> Bool {
        guard alert.target(positions: positions, quotes: quotes) == .available else { return false }
        return jump(to: alert.symbol)
    }

    /// An earnings entry (report or standalone call) can open its chart only through `EarningsEvent.companyTarget`
    /// (non-sample, canonical code) when that exact code is in the watchlist, zero shares included. `DEMO.A` and
    /// `DEMO.A:TSX` never stand in for each other.
    static func canReveal(_ event: EarningsEvent, symbols: [String]) -> Bool {
        guard let symbol = event.companyTarget else { return false }
        return symbols.contains(symbol)
    }

    /// Pass the latest `positions` at the moment of the click; a removed listing leaves the selection untouched.
    mutating func revealEarnings(_ event: EarningsEvent, positions: [Position]) -> Bool {
        guard Self.canReveal(event, symbols: positions.map(\.symbol)), let symbol = event.companyTarget else { return false }
        return jump(to: symbol)
    }

    /// A news company code (`NewsCompany.symbols`: original titles only, never summaries or model labels) opens its chart
    /// only when that exact canonical code is in the watchlist, zero shares included. `ABC` and `ABC:TSX` never stand in
    /// for each other.
    static func canReveal(news symbol: String, positions: [Position]) -> Bool {
        EarningsCodec.cleanSymbol(symbol) == symbol && positions.contains { $0.symbol == symbol }
    }

    /// Pass the latest `positions` at the moment of the click; a removed listing leaves the selection untouched.
    mutating func revealNews(_ symbol: String, positions: [Position]) -> Bool {
        guard Self.canReveal(news: symbol, positions: positions) else { return false }
        return jump(to: symbol)
    }

    @discardableResult
    mutating func jump(to symbol: String) -> Bool {
        reveal(symbol)
        marketJump = UUID()
        return true
    }

    mutating func reveal(_ symbol: String) {
        showAll = true
        current = nil
        chosenAt = nil
        automaticAtSelection = nil
        group = .all
        focus(symbol)
    }

    static func counts(_ positions: [Position], quotes: [String: QuoteHistory]) -> [Group: Int] {
        var totals: [Group: Int] = [.all: positions.count]
        for p in positions { totals[Group.of(p, quote: quotes[p.symbol]), default: 0] += 1 }
        return totals
    }

    func visibleCounts(_ positions: [Position], quotes: [String: QuoteHistory]) -> [Group: Int] {
        var totals = Self.counts(positions, quotes: quotes)
        guard !showAll, let current else { return totals }
        for p in positions where quotes[p.symbol].map(Market.init) != current {
            totals[.all, default: 0] -= 1
            let category = Group.of(p, quote: quotes[p.symbol])
            if !category.global { totals[category, default: 0] -= 1 }
        }
        return totals
    }

    /// A filtered market with no listing left falls back to all markets after a manual choice; while following
    /// automatically it moves to the market `automatic` picks from the remaining listings.
    mutating func reconcile(_ positions: [Position], quotes: [String: QuoteHistory], now: Date = .now) {
        let valid = Set(positions.map(\.symbol))
        selections = selections.filter { valid.contains($0.value) }
        if let indicator, !valid.contains(indicator) { self.indicator = nil }
        if Self.counts(positions, quotes: quotes)[group] == nil { group = .all }
        if let current, !positions.contains(where: { quotes[$0.symbol].map(Market.init) == current }) {
            let auto = manual ? nil : Self.automatic(Self.representatives(positions, quotes), now: now)
            if auto != nil && !group.global { indicator = nil }
            showAll = auto == nil
            self.current = auto
            chosenAt = nil
            automaticAtSelection = auto
        }
    }

    private(set) var showAll = true
    /// The filtered market; nil when showing all markets.
    private(set) var current: Market?
    private var automaticAtSelection: Market?
    private var chosenAt: Date?
    var manual: Bool { chosenAt != nil }

    /// One original history per market, in the order each market first appears in the list. Within a market a scheduled
    /// listing with extended hours beats other equities, which beat indices, which beat unscheduled codes; ties keep the
    /// first, so an index listed first never hides an equity's evening session.
    static func representatives(_ positions: [Position], _ quotes: [String: QuoteHistory]) -> [QuoteHistory] {
        func rank(_ history: QuoteHistory) -> Int {
            guard TradingSchedule.hasExchangeSessions(history) else { return 0 }
            return history.supportsExtended ? 3 : history.isIndex ? 1 : 2
        }
        var representatives: [QuoteHistory] = []
        var offsets: [Market: Int] = [:]
        for p in positions {
            guard let history = quotes[p.symbol] else { continue }
            let market = Market(history)
            if let i = offsets[market] {
                if rank(history) > rank(representatives[i]) { representatives[i] = history }
            } else {
                offsets[market] = representatives.count
                representatives.append(history)
            }
        }
        return representatives
    }

    /// The first market in regular trading, else the one opening soonest (DeskBoard `QuoteStore.active`).
    static func automatic(_ markets: [QuoteHistory], now: Date) -> Market? {
        if let open = markets.first(where: { TradingSchedule.current($0, at: now).phase == .regular }) { return Market(open) }
        return markets.compactMap { history in
            TradingSchedule.nextOpen(history, after: now).map { (Market(history), $0) }
        }.min { $0.1 < $1.1 }?.0
    }

    mutating func select(_ market: Market?, markets: [QuoteHistory], now: Date, all: Bool = false) {
        indicator = nil
        let auto = Self.automatic(markets, now: now)
        current = all ? nil : market ?? auto
        showAll = current == nil
        automaticAtSelection = auto
        chosenAt = all || current == auto ? nil : now
    }

    mutating func update(_ markets: [QuoteHistory], now: Date) {
        guard !showAll else { return }
        let auto = Self.automatic(markets, now: now)
        if let chosenAt, let selected = markets.first(where: { Market($0) == current }), auto == automaticAtSelection {
            let phase = TradingSchedule.current(selected, at: now).phase
            let extended = phase == .preMarket || phase == .afterHours || phase == .overnight
            let open = markets.contains { Market($0) == auto && TradingSchedule.current($0, at: now).phase == .regular }
            if extended || !open || now.timeIntervalSince(chosenAt) < 1800 { return }
        }
        // A timer tick should only dismiss an inspected indicator when its group changes market.
        if current != auto && !group.global { indicator = nil }
        current = auto
        showAll = auto == nil
        chosenAt = nil
        automaticAtSelection = auto
    }

    func members(_ positions: [Position], quotes: [String: QuoteHistory]) -> [Position] {
        positions.filter { p in
            let quote = quotes[p.symbol]
            guard group == .all || Group.of(p, quote: quote) == group else { return false }
            return group.global || showAll || current == nil || quote.map(Market.init) == current
        }
    }

    /// Changes when a listing's market changes without changing any group count (a holding swapped for one in another
    /// market, or a refreshed zone), so the pane can reconcile a filter that no longer matches anything.
    static func marketKeys(_ positions: [Position], quotes: [String: QuoteHistory]) -> [Market?] {
        positions.map { quotes[$0.symbol].map(Market.init) }
    }

    mutating func rotate(in candidates: [String], current: String?) {
        if let next = Self.next(in: candidates, current: current) { focus(next) }
        else { indicator = nil }
    }

    /// Moves a row one step up (-1) or down (+1) in the current group's visible order by swapping it with that
    /// neighbour's slot in the full watchlist, so hidden entries keep their places. Nil at either end. Pass the
    /// latest `positions`, never displayed rows, so quantities saved in the meantime survive. A row focused only as
    /// the default first row is kept explicitly first; the inspected indicator, group and zone are untouched.
    mutating func reorder(_ symbol: String, by step: Int, in positions: [Position], quotes: [String: QuoteHistory]) -> [Position]? {
        let visible = members(positions, quotes: quotes).map(\.symbol)
        guard abs(step) == 1, let row = visible.firstIndex(of: symbol), visible.indices.contains(row + step),
              let from = positions.firstIndex(where: { $0.symbol == symbol }),
              let to = positions.firstIndex(where: { $0.symbol == visible[row + step] }) else { return nil }
        if let first = visible.first, !visible.contains(selected ?? "") { selections[scope] = first }
        var next = positions
        next.swapAt(from, to)
        return next
    }

    static func next(in symbols: [String], current: String?) -> String? {
        guard !symbols.isEmpty else { return nil }
        let offset = symbols.firstIndex(of: current ?? "") ?? -1
        let next = symbols[(offset + 1) % symbols.count]
        return next == current ? nil : next
    }

    static func rotation(_ positions: [Position], quotes: [String: QuoteHistory], ticks: [String: IntradayQuote], now: Date) -> [String] {
        let symbols = positions.map(\.symbol)
        let regular = symbols.filter { symbol in
            guard let history = quotes[symbol] else { return false }
            if history.isPair {
                return history.validPairMetadata && history.instrumentType?.lowercased() == "digital currency" && !history.bars.isEmpty
            }
            return TradingSchedule.current(history, at: now).phase == .regular
        }
        if !regular.isEmpty { return regular }
        return symbols.filter { symbol in
            guard let history = quotes[symbol], let tick = ticks[symbol] else { return false }
            return tick.valid(for: history, at: now)
        }
    }
}
