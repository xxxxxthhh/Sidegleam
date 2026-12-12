struct Instrument: Identifiable, Sendable {
    let symbol: String
    let name: String
    /// Daily USD prices ordered from oldest to newest.
    let prices: [Double]
    let previousClose: Double
    let yearBase: Double?
    /// Negative shares represent a short position.
    let shares: Double
    /// Cost basis in USD per share.
    let cost: Double?

    var id: String { symbol }
    /// Latest USD quote, or zero when the latest quote is unavailable.
    var price: Double { latestPrice ?? 0 }
    /// Change from a valid previous close, in percentage points.
    var dayPercent: Double? { percentChange(from: previousClose) }
    /// Change from a valid year base, in percentage points.
    var ytdPercent: Double? { percentChange(from: yearBase) }
    var marketValue: Double? {
        guard shares != 0 else { return 0 }
        guard let latestPrice else { return nil }
        let value = shares * latestPrice
        return value.isFinite ? value : nil
    }

    /// Unrealized gain in USD, if the position has a valid cost basis and quote.
    var gain: Double? {
        guard shares != 0 else { return 0 }
        guard let cost, cost.isFinite, cost > 0, let latestPrice else { return nil }
        let result = (latestPrice - cost) * shares
        return result.isFinite ? result : nil
    }

    private var latestPrice: Double? {
        guard let last = prices.last, last.isFinite, last >= 0 else { return nil }
        return last
    }

    private func percentChange(from basis: Double?) -> Double? {
        guard let basis, basis.isFinite, basis > 0, let latestPrice else { return nil }
        let percent = (latestPrice - basis) / basis * 100
        return percent.isFinite ? percent : nil
    }
}

enum Portfolio {
    static func totalValue(_ items: [Instrument]) -> Double? {
        var total = 0.0
        for item in items {
            guard let value = item.marketValue else { return nil }
            total += value
        }
        return total.isFinite ? total : nil
    }

    static func totalGain(_ items: [Instrument]) -> Double? {
        var total = 0.0
        for item in items {
            guard let gain = item.gain else { return nil }
            total += gain
        }
        return total.isFinite ? total : nil
    }
}

enum DemoMarket {
    static let instruments: [Instrument] = [
        instrument(
            "NVDA", "Nvidia", checkpoints: [142, 154, 145, 168, 160, 185, 173, 194, 184.62],
            price: 188.49, shares: 16, cost: 146.25
        ),
        instrument(
            "AAPL", "Apple", checkpoints: [231, 243, 222, 230, 211, 222, 205, 226, 219.45],
            price: 216.48, shares: 12, cost: 224.35
        ),
        instrument(
            "MSFT", "Microsoft", checkpoints: [415, 431, 423, 461, 447, 478, 462, 491, 485.14],
            price: 489.82, shares: 8, cost: 428.60
        ),
        instrument(
            "AMZN", "Amazon", checkpoints: [198, 212, 203, 227, 211, 234, 221, 245, 232.88],
            price: 229.87, shares: 20, cost: 205.40
        ),
        instrument(
            "GOOGL", "Alphabet", checkpoints: [177, 170, 186, 179, 193, 186, 208, 195, 202.33],
            price: 205.71, shares: 0, cost: nil
        ),
        instrument(
            "TSLA", "Tesla", checkpoints: [318, 347, 283, 322, 272, 302, 264, 319, 302.05],
            price: 296.21, shares: 0, cost: nil
        ),
    ]

    private static func instrument(
        _ symbol: String,
        _ name: String,
        checkpoints: [Double],
        price: Double,
        shares: Double,
        cost: Double?
    ) -> Instrument {
        let previousCloseIndex = 250
        let lastCheckpoint = checkpoints.count - 1
        var prices = [checkpoints[0]]
        var state = symbol.utf8.reduce(UInt32.zero) { $0 &* 31 &+ UInt32($1) }
        var noise = 0.0

        // Interpolate the trend and add seeded daily moves that gradually fade at the endpoints.
        for day in 1..<previousCloseIndex {
            let position = Double(day * lastCheckpoint) / Double(previousCloseIndex)
            let segment = Int(position)
            let start = checkpoints[segment]
            let trend = start + (checkpoints[segment + 1] - start) * (position - Double(segment))

            state = state &* 1_664_525 &+ 1_013_904_223
            let move = Double(state) / Double(UInt32.max) * 2 - 1
            noise = noise * 0.72 + move * 0.013
            let fade = min(1, Double(min(day, previousCloseIndex - day)) / 10)
            let quote = trend * (1 + noise * fade)
            prices.append((quote * 100).rounded() / 100)
        }

        let previousClose = checkpoints[lastCheckpoint]
        prices.append(previousClose)
        prices.append(price)
        return Instrument(
            symbol: symbol,
            name: name,
            prices: prices,
            previousClose: previousClose,
            yearBase: checkpoints[0],
            shares: shares,
            cost: cost
        )
    }
}
