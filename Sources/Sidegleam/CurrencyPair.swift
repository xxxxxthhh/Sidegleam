import Foundation

/// Explicit provider pair notation only. The base is the quantity unit, the quote
/// is the valuation currency. Do not infer a pair from a stock ticker or Yahoo alias.
struct CurrencyPair {
    let base: String
    let quote: String

    init?(_ symbol: String) {
        let parts = symbol.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, (2...12).contains(parts[0].utf8.count), parts[1].utf8.count == 3,
              parts[0] != parts[1], parts.allSatisfy({ part in part.utf8.allSatisfy { (65...90).contains($0) } }) else { return nil }
        base = String(parts[0])
        quote = String(parts[1])
    }

    static let gold = "XAU/USD"
    var isGold: Bool { base == "XAU" && quote == "USD" }

    func matches(_ type: String?) -> Bool {
        if isGold { return type?.lowercased() == "commodity" }
        return Self.accepts(type)
    }

    static func accepts(_ type: String?) -> Bool {
        ["digital currency", "physical currency"].contains(type?.lowercased() ?? "")
    }
}

extension QuoteHistory {
    var isPair: Bool { symbol.contains("/") }
    var validPairMetadata: Bool {
        guard let pair = CurrencyPair(symbol) else { return false }
        return pair.quote == currency && pair.matches(instrumentType) && ["UTC", "GMT", "Etc/UTC"].contains(timezone)
    }

    func pairLabel(chinese: Bool) -> String {
        if symbol == CurrencyPair.gold { return chinese ? "黄金现货 · 美元/金衡盎司 · UTC 日线" : "Spot gold · USD/troy oz · UTC daily" }
        return instrumentType?.lowercased() == "digital currency" ? (chinese ? "加密资产 · UTC 日线" : "Crypto · UTC daily")
            : (chinese ? "外汇 · UTC 日线" : "FX · UTC daily")
    }
}
