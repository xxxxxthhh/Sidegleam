import SwiftUI

/// Display metadata stays outside events, calendar exports and fetch targets.
struct EarningsNames {
    private let names: [String: String]

    init(symbols: [String], lookup: (String) -> String?) {
        var values: [String: String] = [:]
        for symbol in Set(symbols) where EarningsCodec.cleanSymbol(symbol) == symbol {
            guard let raw = lookup(symbol), let name = try? Watchlist.checkedName(raw), name != symbol else { continue }
            values[symbol] = name
        }
        names = values
    }

    subscript(_ event: EarningsEvent) -> String? {
        event.source == .sample ? nil : names[event.symbol]
    }

    func peerName(_ symbol: String, for report: EarningsEvent) -> String? {
        report.source == .sample ? nil : names[symbol]
    }

    /// Local watchlist name for an exact listing, for display only.
    func local(_ symbol: String) -> String? { names[symbol] }
}
