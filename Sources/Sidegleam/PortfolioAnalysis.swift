import Foundation

struct PortfolioAnalysis {
    struct Holding: Identifiable {
        let id: Int
        let position: Position
        let lastDay: String?
        let marketValue: Double?
        let hasCost: Bool
        let gain: Double?
    }

    struct Unassigned: Identifiable {
        enum Reason { case invalidPosition, missingQuote, missingCurrency }

        let id: Int
        let position: Position
        let reason: Reason
    }

    struct Segment: Identifiable {
        var id: String { currency }
        let currency: String
        let holdings: [Holding]
        let netValue: Double?
        let grossValue: Double?
        let gain: Double?
        let history: History

        var pricedCount: Int { holdings.count { $0.marketValue != nil } }
        var costCount: Int { holdings.count { $0.hasCost } }
        var latestDays: [String] { Set(holdings.compactMap(\.lastDay)).sorted() }

        /// Share of gross marked value, in percentage points.
        func weight(for holding: Holding) -> Double? {
            guard let grossValue, grossValue > 0, let value = holding.marketValue else { return nil }
            return (abs(value) / grossValue) * 100
        }
    }

    enum History {
        case available(Simulation)
        case insufficientDates
        case nonPositiveBase
        case invalidValue
    }

    struct Simulation {
        struct Point: Identifiable {
            var id: String { day }
            let day: String
            /// UTC representation of the exchange-local date label for chart formatting only.
            let date: Date
            let index: Double
        }

        let points: [Point]
        /// Each lot's share of the ending period return, in percentage points.
        let contributions: [Holding.ID: Double]

        var returnPercent: Double { (points.last?.index ?? 100) - 100 }
    }

    let segments: [Segment]
    let unassigned: [Unassigned]

    init(positions: [Position], quotes: [String: QuoteHistory]) {
        var unassigned: [Unassigned] = []
        var groups: [String: [PricedHolding]] = [:]
        for (id, position) in positions.enumerated() where position.shares != 0 {
            let symbol = Self.normalized(position.symbol)
            guard !symbol.isEmpty, position.shares.isFinite else {
                unassigned.append(Unassigned(id: id, position: position, reason: .invalidPosition))
                continue
            }
            guard let quote = quotes[symbol] ?? quotes[position.symbol], Self.normalized(quote.symbol) == symbol else {
                unassigned.append(Unassigned(id: id, position: position, reason: .missingQuote))
                continue
            }
            // Preserve denomination case. For example, GBp quotes are not GBP quotes.
            let currency = quote.currency.trimmingCharacters(in: .whitespacesAndNewlines)
            guard currency.utf8.count == 3, currency.utf8.allSatisfy({ (65...90).contains($0) }) else {
                unassigned.append(Unassigned(id: id, position: position, reason: .missingCurrency))
                continue
            }
            groups[currency, default: []].append(Self.makeHolding(id: id, position: position, quote: quote))
        }
        self.unassigned = unassigned
        segments = groups.map { currency, group in
            let holdings = group.map(\.holding)
            return Segment(
                currency: currency,
                holdings: holdings,
                netValue: Self.total(holdings.map(\.marketValue)),
                grossValue: Self.total(holdings.map { $0.marketValue.map(abs) }),
                gain: Self.total(holdings.map(\.gain)),
                history: Self.simulate(group)
            )
        }.sorted { $0.currency < $1.currency }
    }

    private struct Price {
        let date: Date
        let close: Double
    }

    private struct PricedHolding {
        let holding: Holding
        let prices: [String: Price]
    }

    private static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private static func finite(_ value: Double) -> Double? { value.isFinite ? value : nil }

    private static func total(_ values: [Double?]) -> Double? {
        var sum = 0.0
        for value in values {
            guard let value else { return nil }
            sum += value
        }
        return finite(sum)
    }

    private static func makeHolding(id: Int, position: Position, quote: QuoteHistory) -> PricedHolding {
        let style = Date.ISO8601FormatStyle().year().month().day().dateSeparator(.dash)
        var prices: [String: Price] = [:]
        var seen: Set<String> = []
        for bar in quote.bars {
            guard seen.insert(bar.day).inserted else {
                prices.removeValue(forKey: bar.day)
                continue
            }
            guard bar.close.isFinite, bar.close > 0,
                  let date = try? style.parse(bar.day), style.format(date) == bar.day else { continue }
            prices[bar.day] = Price(date: date, close: bar.close)
        }
        let latestBarDay = quote.bars.last?.day
        let last = latestBarDay.flatMap { prices[$0] }
        let cost = position.cost.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let value = last.flatMap { finite(position.shares * $0.close) }
        let gain = last.flatMap { price in cost.flatMap { finite(position.shares * (price.close - $0)) } }
        return PricedHolding(holding: Holding(id: id, position: position,
            lastDay: value == nil ? nil : latestBarDay, marketValue: value, hasCost: cost != nil, gain: gain), prices: prices)
    }

    private static func simulate(_ group: [PricedHolding]) -> History {
        guard let first = group.first else { return .insufficientDates }
        let sharedDays = group.dropFirst().reduce(into: Set(first.prices.keys)) { days, item in
            days.formIntersection(item.prices.keys)
        }.sorted()
        guard sharedDays.count >= 2, let start = sharedDays.first, let end = sharedDays.last else {
            return .insufficientDates
        }
        func netValue(on day: String) -> Double? {
            total(group.map { item in
                item.prices[day].flatMap { finite(item.holding.position.shares * $0.close) }
            })
        }
        guard let base = netValue(on: start) else { return .invalidValue }
        guard base > 0 else { return .nonPositiveBase }
        var points: [Simulation.Point] = []
        for day in sharedDays {
            guard let date = first.prices[day]?.date, let net = netValue(on: day),
                  let index = finite((net / base) * 100) else { return .invalidValue }
            points.append(Simulation.Point(day: day, date: date, index: index))
        }
        var contributions: [Holding.ID: Double] = [:]
        for item in group {
            guard let startPrice = item.prices[start], let endPrice = item.prices[end],
                  let contribution = finite((item.holding.position.shares * (endPrice.close - startPrice.close) / base) * 100)
            else { return .invalidValue }
            contributions[item.holding.id] = contribution
        }
        return .available(Simulation(points: points, contributions: contributions))
    }
}
