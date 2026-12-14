import Foundation
import Testing
@testable import Sidegleam

/// News company codes open Markets only for exact watched listings from original titles.
struct NewsMarketJumpTests {
    private let watch = [Position(symbol: "DEMO.A:TSX", shares: 0), Position(symbol: "DEMO.B", shares: 5), Position(symbol: "^DEMO", shares: 0)]

    private func item(_ id: String, _ title: String) -> NewsItem {
        NewsItem(id: id, sourceID: "feed", sourceTitle: "[FAKE]", title: title, link: nil, published: nil, snippet: "$DEMO.Z")
    }

    private func links(_ positions: [Position]) -> NewsChartLinks { NewsChartLinks(positions: positions) { _ in } }

    @Test func multipleCodesKeepOnlyExactWatchedListings() {
        let codes = NewsCompany.symbols("[DEMO.A] [DEMO.A:TSX] $DEMO.B $DEMO.C quarterly results")
        #expect(codes == ["DEMO.A", "DEMO.A:TSX", "DEMO.B", "DEMO.C"])
        // Zero shares count; the US listing never stands in for the watched TSX one, and unwatched DEMO.C gets nothing.
        #expect(links(watch).symbols(codes) == ["DEMO.A:TSX", "DEMO.B"])
        #expect(links(watch).symbols(NewsCompany.symbols("[DEMO.A] update")).isEmpty)
        #expect(links([Position(symbol: "DEMO.A", shares: 1)]).symbols(NewsCompany.symbols("[DEMO.A:TSX] update")).isEmpty)
        #expect(MarketSelection.canReveal(news: "DEMO.A:TSX", positions: watch))
        #expect(!MarketSelection.canReveal(news: "demo.b", positions: watch) && !MarketSelection.canReveal(news: "^DEMO", positions: watch))
    }

    @Test func modelLabelsSnippetsAndLiveVersionsSupplyNoCodes() {
        let original = item("1", "Quarterly update without tags")
        let event = NewsRankedEvent(id: "e", batchID: "b", title: "[DEMO.B] model headline", importance: .high,
                                    members: [NewsRankedMember(item: original)], rankedAt: .now, model: "DEMO.B")
        #expect(links(watch).symbols(NewsCompany.symbols(event)).isEmpty)
        // A saved story keeps its own title; a later feed revision naming DEMO.B never adds a chart action to it.
        let saved = SavedNewsItem(item: original, savedAt: .now)
        let revised = item("1", "$DEMO.B revised headline")
        #expect(saved.matches(NewsRankedMember(item: revised)) == false)
        #expect(links(watch).symbols(NewsCompany.symbols(saved.title)).isEmpty)
        #expect(links(watch).symbols(NewsCompany.symbols(revised.title)) == ["DEMO.B"])
        // A saved event snapshot uses only its own members, not the current ranking.
        let current = NewsRankedEvent(id: "e", batchID: "b", title: event.title, importance: .high,
                                      members: [NewsRankedMember(item: revised)], rankedAt: .now, model: "mock")
        #expect(links(watch).symbols(NewsCompany.symbols(event)).isEmpty && links(watch).symbols(NewsCompany.symbols(current)) == ["DEMO.B"])
    }

    @Test func jumpUsesLatestWatchlistAndResetsFilters() {
        var market = MarketSelection()
        market.show(.indices)
        market.inspect("DEMO.B")
        let opened = market.revealNews("DEMO.A:TSX", positions: watch)
        #expect(opened)
        #expect(market.selected == "DEMO.A:TSX" && market.group == .all && market.showAll && market.indicator == nil)
        let first = market.marketJump
        #expect(first != nil)
        // Removed after the menu was drawn: no jump, selection untouched, nothing added.
        var positions = watch
        positions.removeAll { $0.symbol == "DEMO.B" }
        let removed = market.revealNews("DEMO.B", positions: positions)
        #expect(!removed)
        #expect(market.selected == "DEMO.A:TSX" && market.marketJump == first && positions.count == 2)
        let american = market.revealNews("DEMO.A", positions: positions)
        #expect(!american && market.marketJump == first)
        // Repeatable for the same code.
        let again = market.revealNews("DEMO.A:TSX", positions: positions)
        #expect(again && market.marketJump != first)
    }
}
