import Foundation
import Testing
@testable import Sidegleam

struct NewsCompanyTests {
    @Test func routesOnlyExplicitSupportedSymbols() {
        #expect(NewsCompany.symbols("[ABC] $ABC (TSX: ABC) [ABC:TSX] $XYZ.B.") == ["ABC", "ABC:TSX", "XYZ.B"])
        #expect(NewsCompany.symbols("ABC Inc. reported growth of $125. IT and AI") == [])
        #expect(NewsCompany.symbols("[ABCDEFGHIJKLMNOPQRSTU] [ABC:TS_X] $ABC:TSX:OTHER") == [])
    }

    @Test func originalMembersOnlyEvenAfterFeedEviction() {
        func item(_ id: String, _ title: String) -> NewsItem {
            NewsItem(id: id, sourceID: "feed", sourceTitle: "[FAKE]", title: title, link: nil, published: nil, snippet: "$BODY")
        }
        let items = [item("1", "[DEMO.A] and $B"), item("2", "$DEMO.A (TSX: B)")]
        let event = NewsRankedEvent(id: "e", batchID: "1", title: "[MODEL]", importance: .high,
                                    members: items.map(NewsRankedMember.init), rankedAt: .now, model: "mock")
        #expect(NewsCompany.symbols(event) == ["B", "B:TSX", "DEMO.A"])
        let saved = SavedNewsItem(item: items[0], savedAt: .now)
        #expect(NewsCompany.symbols(saved.title) == ["B", "DEMO.A"])
    }

    @Test func nonWatchlistRouteKeepsLocalCoverageWithoutInventingPrice() {
        let event = EarningsEvent(symbol: "B:TSX", day: "2026-10-01", epsActual: 0, updatedAt: .now)
        let data = CompanySnapshot(symbol: "B:TSX", positions: [], quotes: [:], context: CompanyContext(events: [event]), news: [], now: Date(timeIntervalSince1970: 1_792_800_000))
        #expect(data.last == event && data.position == nil && data.history == nil)
    }
}
