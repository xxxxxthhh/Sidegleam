import Foundation

struct PortfolioAnalysis {
    enum Period: String, CaseIterable {
        case month, quarter, halfYear, yearToDate, year, all

        fileprivate func firstDay(endingOn date: Date) -> String? {
            let months: Int
            switch self {
            case .month: months = 1
            case .quarter: months = 3
            case .halfYear: months = 6
            case .year: months = 12
            case .yearToDate, .all: return nil
            }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            return calendar.date(byAdding: .month, value: -months, to: date).map { PortfolioAnalysis.dayStyle.format($0) }
        }
    }

    enum BenchmarkIssue: Equatable {
        case missingHistory, currencyMismatch, insufficientDates, invalidScale
    }

    struct Holding: Identifiable {
        let id: Int
        let position: Position
        let lastDay: String?
        let marketValue: Double?
        let hasCost: Bool
        let gain: Double?
        fileprivate let grossCost: Double?
    }

    struct Unassigned: Identifiable {
        enum Reason { case invalidPosition, missingQuote, missingCurrency }

        let id: Int
        let position: Position
        let reason: Reason
    }

    struct Instrument: Identifiable {
        var id: String { symbol }
        let symbol: String
        let shares: Double?
        let marketValue: Double?
        let weightedCost: Double?
        let gain: Double?
        let contribution: Double?
        /// The intraday quote the current valuation already accepted (`valid(for:at:)` in `init`) for every lot of this
        /// symbol; nil without ticks, when the tick expired or its base changed, or when any lot fell back to daily bars.
        /// Display only (session, trade time, overnight dates): it adds no check and never feeds NAV or contributions.
        var tick: IntradayQuote? = nil
    }

    struct Segment: Identifiable {
        var id: String { currency }
        let currency: String
        let holdings: [Holding]
        let instruments: [Instrument]
        let netValue: Double?
        let grossValue: Double?
        let gain: Double?
        let costBasis: Double?
        let costReturnPercent: Double?
        let history: History

        /// The displayed start can move when a period or benchmark changes.
        var simulatedBeforeEntry: [String] {
            guard case .available(let simulation) = history, let start = simulation.points.first?.day else { return [] }
            let active = Set(instruments.compactMap { item in
                item.shares.map { $0 != 0 } == true ? item.symbol : nil
            })
            var symbols = Set<String>()
            for holding in holdings {
                let symbol = PortfolioAnalysis.normalized(holding.position.symbol)
                if active.contains(symbol), let day = holding.position.since, Position.validStart(day), day > start {
                    symbols.insert(symbol)
                }
            }
            return symbols.sorted()
        }

        var pricedCount: Int { holdings.count { $0.marketValue != nil } }
        var costCount: Int { holdings.count { $0.hasCost } }
        var gainCount: Int { holdings.count { $0.gain != nil } }
        var latestDays: [String] { Set(holdings.compactMap(\.lastDay)).sorted() }

        /// Share of gross marked exposure after netting lots by symbol, in percentage points.
        func weight(for instrument: Instrument) -> Double? {
            guard let grossValue, grossValue > 0, let value = instrument.marketValue else { return nil }
            return (abs(value) / grossValue) * 100
        }

        func weight(for holding: Holding) -> Double? {
            instruments.first { $0.symbol == PortfolioAnalysis.normalized(holding.position.symbol) }.flatMap { weight(for: $0) }
        }
    }

    enum History {
        case available(Simulation)
        case noNetPositions
        case missingHistory(symbols: [String])
        case insufficientDates
        case missingYearBase
        case nonPositiveBase
        case nonPositiveValue(day: String)
        case invalidValue
    }

    struct Simulation {
        struct Point: Identifiable {
            var id: String { day }
            let day: String
            /// UTC representation of the exchange-local date label for chart formatting only.
            let date: Date
            let index: Double
            let benchmarkIndex: Double?
            var returnPercent: Double { index - 100 }
            var benchmarkReturnPercent: Double? { benchmarkIndex.map { $0 - 100 } }
            var excessPercentagePoints: Double? { benchmarkIndex.map { index - $0 } }
        }

        func nearest(to date: Date) -> Point? {
            points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
        }

        func step(from day: String?, forward: Bool) -> String? {
            guard let day, let i = points.firstIndex(where: { $0.day == day }) else {
                return forward ? points.first?.day : points.last?.day
            }
            return points[min(points.count - 1, max(0, i + (forward ? 1 : -1)))].day
        }

        let points: [Point]
        /// Each active lot's share of the ending period return, in percentage points.
        let contributions: [Holding.ID: Double]
        let benchmarkIssue: BenchmarkIssue?
        let candidateDays: Int
        struct ComparisonCoverage {
            let first: String
            let last: String
            let omitted: Int
        }
        var comparisonCoverage: ComparisonCoverage? = nil

        var returnPercent: Double { (points.last?.index ?? 100) - 100 }
        var benchmarkReturnPercent: Double? { points.last?.benchmarkIndex.map { $0 - 100 } }
        var excessPercentagePoints: Double? { benchmarkReturnPercent.map { returnPercent - $0 } }
        var omittedDays: Int { candidateDays - points.count }
    }

    let segments: [Segment]
    let unassigned: [Unassigned]

    /// Count lots, including holdings without a currency or a usable price. Watch-only symbols are excluded.
    var valuationCoverage: (priced: Int, total: Int) {
        let priced = segments.reduce(0) { $0 + $1.pricedCount }
        let total = segments.reduce(unassigned.count) { $0 + $1.holdings.count }
        return (priced, total)
    }

    init(positions: [Position], quotes: [String: QuoteHistory]) {
        self.init(positions: positions, quotes: quotes, period: .all, benchmarkSymbol: nil)
    }

    init(positions: [Position], quotes: [String: QuoteHistory], period: Period, benchmarkSymbol: String?,
         ticks: [String: IntradayQuote] = [:], now: Date = .now) {
        let benchmark = benchmarkSymbol.map(Self.normalized).flatMap { selected in
            Self.watchlistSymbols(positions).contains(selected) ? selected : nil
        }
        // Shanghai and Seoul 2026 and Tokyo, Hong Kong and Taipei 2026–2027 equities (`SessionDaily`) value and simulate from the
        // displayed series: placeholder rows and rows after the exchange-local today never price a lot, a NAV day or a
        // stock benchmark.
        // Earlier years, indices and every other market pass through unchanged.
        let benchmarkQuote = benchmark.flatMap { Self.quote(for: $0, original: $0, in: quotes) }
            .map { MarketData.displayHistory($0, at: now) }
        let benchmarkPrices = benchmarkQuote.map(Self.closes) ?? [:]
        var unassigned: [Unassigned] = []
        var groups: [String: [PricedHolding]] = [:]
        for (id, position) in positions.enumerated() where position.shares != 0 {
            let symbol = Self.normalized(position.symbol)
            guard !symbol.isEmpty, position.shares.isFinite else {
                unassigned.append(Unassigned(id: id, position: position, reason: .invalidPosition))
                continue
            }
            guard let quote = Self.quote(for: symbol, original: position.symbol, in: quotes) else {
                unassigned.append(Unassigned(id: id, position: position, reason: .missingQuote))
                continue
            }
            guard !quote.isIndex else {
                unassigned.append(Unassigned(id: id, position: position, reason: .invalidPosition))
                continue
            }
            guard let currency = Self.currency(of: quote) else {
                unassigned.append(Unassigned(id: id, position: position, reason: .missingCurrency))
                continue
            }
            let tick = ticks[symbol].flatMap { $0.valid(for: quote, at: now) ? $0 : nil }
            groups[currency, default: []].append(Self.makeHolding(id: id, position: position,
                                                                  quote: MarketData.displayHistory(quote, at: now), tick: tick))
        }
        self.unassigned = unassigned
        segments = groups.map { currency, group in
            let holdings = group.map(\.holding)
            let positions = Dictionary(grouping: group, by: { Self.normalized($0.holding.position.symbol) })
            let netPositions = positions.keys.sorted().compactMap { symbol in
                positions[symbol].map { NetPosition(symbol: symbol, lots: $0) }
            }
            let benchmarkIssue: BenchmarkIssue? = if benchmark == nil { nil }
                else if let benchmarkQuote { Self.currency(of: benchmarkQuote) == currency ? nil : .currencyMismatch }
                else { .missingHistory }
            let history = Self.simulate(netPositions, period: period, benchmarkSelected: benchmark != nil,
                                        benchmarkPrices: benchmarkPrices, benchmarkIssue: benchmarkIssue)
            let contributions: [Holding.ID: Double]
            if case let .available(simulation) = history { contributions = simulation.contributions }
            else { contributions = [:] }
            let instruments = netPositions.map { position in
                let offset = position.shares == 0 && !contributions.isEmpty
                return Instrument(symbol: position.symbol, shares: position.shares, marketValue: position.marketValue,
                                  weightedCost: position.weightedCost, gain: Self.coveredTotal(position.lots.map(\.holding.gain)),
                                  contribution: offset ? 0 : Self.total(position.lots.map { contributions[$0.holding.id] }),
                                  tick: position.lots.allSatisfy { $0.tick != nil } ? position.lots.first?.tick : nil)
            }
            let gain = Self.coveredTotal(holdings.map(\.gain))
            // The numerator and denominator use exactly the same marked, costed lots.
            let costed = holdings.filter { $0.gain != nil }
            let costBasis = Self.total(costed.map(\.grossCost))
            let costReturnPercent: Double? = if let gain, let costBasis, costBasis > 0 {
                Self.finite((gain / costBasis) * 100)
            } else { nil }
            return Segment(currency: currency, holdings: holdings, instruments: instruments,
                           netValue: Self.coveredTotal(holdings.map(\.marketValue)),
                           grossValue: Self.coveredTotal(instruments.map { $0.marketValue.map(abs) }),
                           gain: gain, costBasis: costBasis, costReturnPercent: costReturnPercent, history: history)
        }.sorted { $0.currency < $1.currency }
    }

    /// Overview never plots historical NAV. Bound work to one daily mark per symbol (two when a tick needs its reference).
    /// Session-calendar equities (`SessionDaily`) take that tail from the displayed series, scanning back past
    /// placeholders and rows after today, so a trailing placeholder never becomes the mark. No daily-issue gate applies.
    static func snapshot(positions: [Position], quotes: [String: QuoteHistory], ticks: [String: IntradayQuote] = [:], now: Date = .now) -> Self {
        let marks = quotes.mapValues { history in
            let count = ticks[history.symbol] == nil ? 1 : 2
            let bars = SessionDaily(history, at: now).map { $0.tail(history, count: count) } ?? Array(history.bars.suffix(count))
            return QuoteHistory(symbol: history.symbol, currency: history.currency, timezone: history.timezone,
                                bars: bars, fetchedAt: history.fetchedAt, instrumentType: history.instrumentType)
        }
        return Self(positions: positions, quotes: marks, period: .all, benchmarkSymbol: nil, ticks: ticks, now: now)
    }

    enum ContributionBenchmark: Hashable {
        case automatic, disabled, selected(String)

        static func marketIndex(_ currency: String) -> (symbol: String, zone: String)? {
            let index: (symbol: String, zone: String)
            switch currency {
            case "USD": index = ("^GSPC", "America/New_York")
            case "HKD": index = ("^HSI", "Asia/Hong_Kong")
            case "JPY": index = ("^N225", "Asia/Tokyo")
            case "KRW": index = ("^KS11", "Asia/Seoul")
            case "TWD": index = ("^TWII", "Asia/Taipei")
            case "CNY": index = ("^000001.SS", "Asia/Shanghai")
            default: return nil
            }
            return index
        }

        func resolve(currency: String, positions: [Position], quotes: [String: QuoteHistory]) -> String? {
            switch self {
            case .disabled: return nil
            case .selected(let symbol):
                guard positions.contains(where: { $0.symbol == symbol }), let q = quotes[symbol],
                      q.symbol == symbol, q.currency == currency else { return nil }
                return symbol
            case .automatic:
                guard let index = Self.marketIndex(currency) else { return nil }
                guard positions.contains(where: { $0.symbol == index.symbol && $0.shares == 0 }),
                      let q = quotes[index.symbol], q.symbol == index.symbol, q.currency == currency,
                      q.timezone == index.zone, QuoteHistory.indexType(q.instrumentType),
                      q.bars.count >= 2 else { return nil }
                return index.symbol
            }
        }
    }

    /// Limit the simulated holdings to exactly the priced rows shown in this currency table.
    static func contributionPositions(_ group: MarketBoard.Segment, from positions: [Position],
                                      quotes: [String: QuoteHistory]) -> [Position] {
        let symbols = Set(group.items.map(\.id))
        return positions.filter { position in
            guard let quote = quotes[position.symbol], quote.symbol == position.symbol,
                  quote.currency == group.id else { return false }
            return symbols.contains(position.symbol) || (position.shares == 0 && !quote.bars.isEmpty)
        }
    }

    static func watchlistSymbols(_ positions: [Position]) -> [String] {
        Set(positions.map { normalized($0.symbol) }).filter { !$0.isEmpty }.sorted()
    }

    private struct Price {
        let date: Date
        let close: Double
    }

    private struct PricedHolding {
        let holding: Holding
        let prices: [String: Price]
        /// The validated tick that priced this lot, if any.
        let tick: IntradayQuote?
    }

    private struct NetPosition {
        let symbol: String
        let lots: [PricedHolding]
        let shares: Double?
        let marketValue: Double?
        let prices: [String: Price]

        init(symbol: String, lots: [PricedHolding]) {
            self.symbol = symbol
            self.lots = lots
            shares = PortfolioAnalysis.total(lots.map { $0.holding.position.shares })
            marketValue = PortfolioAnalysis.total(lots.map(\.holding.marketValue))
            if let first = lots.first {
                // A grouped instrument can only use closes on which every supplied lot quote agrees.
                prices = lots.dropFirst().reduce(first.prices) { common, lot in
                    common.filter { lot.prices[$0.key]?.close == $0.value.close }
                }
            } else {
                prices = [:]
            }
        }

        var weightedCost: Double? {
            guard let shares, shares != 0,
                  let signedCost = PortfolioAnalysis.total(lots.map({ lot in
                      lot.holding.grossCost.map { lot.holding.position.shares < 0 ? -$0 : $0 }
                  })), let average = PortfolioAnalysis.finite(signedCost / shares), average > 0 else { return nil }
            return average
        }
    }

    private static let dayStyle = Date.ISO8601FormatStyle().year().month().day().dateSeparator(.dash)

    private static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private static func quote(for symbol: String, original: String, in quotes: [String: QuoteHistory]) -> QuoteHistory? {
        guard let quote = quotes[symbol] ?? quotes[original], normalized(quote.symbol) == symbol else { return nil }
        return quote
    }

    private static func currency(of quote: QuoteHistory) -> String? {
        // Preserve denomination case. For example, GBp quotes are not GBP quotes.
        let currency = quote.currency.trimmingCharacters(in: .whitespacesAndNewlines)
        return currency.utf8.count == 3 && currency.utf8.allSatisfy({ (65...90).contains($0) }) ? currency : nil
    }

    private static func finite(_ value: Double) -> Double? { value.isFinite ? value : nil }

    private static func total(_ values: [Double?]) -> Double? {
        guard !values.isEmpty else { return nil }
        var sum = 0.0
        for value in values {
            guard let value else { return nil }
            sum += value
        }
        return finite(sum)
    }

    private static func coveredTotal(_ values: [Double?]) -> Double? {
        total(values.filter { $0 != nil })
    }

    private static func closes(in quote: QuoteHistory) -> [String: Price] {
        var prices: [String: Price] = [:]
        var seen: Set<String> = []
        for bar in quote.bars {
            guard seen.insert(bar.day).inserted else {
                prices.removeValue(forKey: bar.day)
                continue
            }
            guard bar.close.isFinite, bar.close > 0,
                  let date = try? dayStyle.parse(bar.day), dayStyle.format(date) == bar.day else { continue }
            prices[bar.day] = Price(date: date, close: bar.close)
        }
        return prices
    }

    private static func makeHolding(id: Int, position: Position, quote: QuoteHistory, tick: IntradayQuote?) -> PricedHolding {
        let prices = closes(in: quote)
        let latestBarDay = quote.bars.last?.day
        let last = latestBarDay.flatMap { prices[$0] }
        let cost = position.cost.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let grossCost = cost.flatMap { finite(abs(position.shares) * $0) }
        let mark = tick?.price ?? last?.close
        let value = mark.flatMap { finite(position.shares * $0) }
        let gain = value.flatMap { _ in
            guard let mark, let cost else { return nil as Double? }
            return finite(position.shares * (mark - cost))
        }
        return PricedHolding(holding: Holding(id: id, position: position, lastDay: value == nil ? nil : latestBarDay,
                                             marketValue: value, hasCost: cost != nil, gain: gain, grossCost: grossCost),
                             prices: prices, tick: tick)
    }

    private static func simulate(_ positions: [NetPosition], period: Period, benchmarkSelected: Bool,
                                 benchmarkPrices: [String: Price], benchmarkIssue: BenchmarkIssue?) -> History {
        guard positions.allSatisfy({ $0.shares != nil }) else { return .invalidValue }
        let active = positions.filter { $0.shares != 0 }
        guard let first = active.first else { return .noNetPositions }
        let missingHistory = active.filter { $0.prices.isEmpty }.map(\.symbol)
        guard missingHistory.isEmpty else { return .missingHistory(symbols: missingHistory) }
        let shared = active.dropFirst().reduce(into: Set(first.prices.keys)) { days, item in
            days.formIntersection(item.prices.keys)
        }.sorted()
        guard shared.count >= 2, let latest = shared.last, let latestDate = first.prices[latest]?.date else {
            return .insufficientDates
        }

        let earliest: String?
        let yearPrefix = String(latest.prefix(4))
        if period == .yearToDate {
            // A true YTD price return includes the last available close from before this year.
            guard let previous = shared.last(where: { !$0.hasPrefix(yearPrefix) }) else { return .missingYearBase }
            earliest = previous
        } else {
            earliest = period.firstDay(endingOn: latestDate)
        }
        let inPeriod: (String) -> Bool = { day in day <= latest && (earliest.map { day >= $0 } ?? true) }
        let portfolioDays = shared.filter(inPeriod)
        guard portfolioDays.count >= 2 else { return .insufficientDates }

        let comparisonDays = portfolioDays.filter { benchmarkPrices[$0] != nil }
        var issue = benchmarkIssue
        var benchmarkLevels: [String: Double] = [:]
        if benchmarkSelected, issue == nil {
            if benchmarkPrices.isEmpty {
                issue = .missingHistory
            } else if comparisonDays.count < 2 || (period == .yearToDate && comparisonDays.first != earliest) {
                issue = .insufficientDates
            } else if let firstDay = comparisonDays.first, let base = benchmarkPrices[firstDay]?.close {
                for day in comparisonDays {
                    guard let close = benchmarkPrices[day]?.close, let level = index(close, base: base) else {
                        issue = .invalidScale
                        benchmarkLevels = [:]
                        break
                    }
                    benchmarkLevels[day] = level
                }
            }
        }

        let displayed = benchmarkLevels.isEmpty ? portfolioDays : comparisonDays
        guard let start = displayed.first, let end = displayed.last else { return .insufficientDates }
        var netValues: [String: Double] = [:]
        for day in portfolioDays where (start...end).contains(day) {
            guard let net = total(active.map { item in
                guard let shares = item.shares, let close = item.prices[day]?.close else { return nil }
                return finite(shares * close)
            }) else { return .invalidValue }
            guard net > 0 else { return day == start ? .nonPositiveBase : .nonPositiveValue(day: day) }
            netValues[day] = net
        }
        guard let base = netValues[start] else { return .invalidValue }
        var points: [Simulation.Point] = []
        for day in displayed {
            guard let date = first.prices[day]?.date, let net = netValues[day],
                  let level = index(net, base: base) else { return .invalidValue }
            points.append(Simulation.Point(day: day, date: date, index: level, benchmarkIndex: benchmarkLevels[day]))
        }

        var contributions: [Holding.ID: Double] = [:]
        for item in active {
            guard let startPrice = item.prices[start]?.close, let endPrice = item.prices[end]?.close else { continue }
            for lot in item.lots {
                contributions[lot.holding.id] = finite((lot.holding.position.shares * (endPrice - startPrice) / base) * 100)
            }
        }
        var candidates = Set<String>()
        let inCoverageWindow: (String) -> Bool = { day in period == .all || inPeriod(day) }
        for item in active { candidates.formUnion(item.prices.keys.filter(inCoverageWindow)) }
        if !benchmarkLevels.isEmpty { candidates.formUnion(benchmarkPrices.keys.filter(inCoverageWindow)) }
        var simulation = Simulation(points: points, contributions: contributions, benchmarkIssue: issue,
                                    candidateDays: candidates.count)
        if displayed.count < portfolioDays.count, let firstDay = portfolioDays.first, let lastDay = portfolioDays.last {
            simulation.comparisonCoverage = .init(first: firstDay, last: lastDay, omitted: portfolioDays.count - displayed.count)
        }
        return .available(simulation)
    }

    private static func index(_ value: Double, base: Double) -> Double? {
        let level = (value / base) * 100
        return level.isFinite && level > 0 ? level : nil
    }
}
