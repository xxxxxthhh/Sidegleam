import Foundation
import Testing
@testable import Sidegleam

/// Earnings → Markets chart jump: exact watched code only, through `companyTarget` and `MarketSelection.jump`.
struct EarningsMarketTests {
    private let now = Date(timeIntervalSince1970: 1_797_024_600)

    @Test func exactWatchedCodeOpensIncludingZeroSharesAndStandaloneCalls() throws {
        let report = EarningsEvent(symbol: "DEMO.A:TSX", day: "2026-12-10", updatedAt: now)
        let call = EarningsEvent(symbol: "DEMO.A:TSX", day: "2026-12-11", callOnly: true, callStatus: .confirmed, updatedAt: now)
        let positions = [Position(symbol: "OTHER", shares: 3), Position(symbol: "DEMO.A:TSX", shares: 0)]
        for event in [report, call] {
            #expect(MarketSelection.canReveal(event, symbols: positions.map(\.symbol)))
            var market = MarketSelection()
            market.show(.indices)
            market.inspect("^SAMPLE")
            let opened = market.revealEarnings(event, positions: positions)
            #expect(opened)
            #expect(market.marketJump != nil)
            // Explicit choice, not the first-row fallback; indicator cleared; All markets.
            #expect(market.selected == "DEMO.A:TSX" && market.indicator == nil)
            #expect(market.group == .all && market.showAll && market.current == nil)
            #expect(market.members(positions, quotes: [:]).first?.symbol == "OTHER")
        }
    }

    @Test func torontoAndUSListingsNeverStandInForEachOther() {
        let tsx = EarningsEvent(symbol: "DEMO.A:TSX", day: "2026-12-10", updatedAt: now)
        let us = EarningsEvent(symbol: "DEMO.A", day: "2026-12-10", updatedAt: now)
        var market = MarketSelection()
        market.show(.stocks)
        let initial = market
        let tsxAgainstUS = market.revealEarnings(tsx, positions: [Position(symbol: "DEMO.A", shares: 5)])
        let usAgainstTSX = market.revealEarnings(us, positions: [Position(symbol: "DEMO.A:TSX", shares: 5)])
        #expect(!tsxAgainstUS && !usAgainstTSX)
        #expect(market == initial)
        #expect(!MarketSelection.canReveal(tsx, symbols: ["DEMO.A", "DEMO.A:NYSE", "demo.a:tsx"]))
        #expect(MarketSelection.canReveal(us, symbols: ["DEMO.A:TSX", "DEMO.A"]))
    }

    @Test func sampleAndNonCanonicalEntriesAreExcluded() {
        var sample = EarningsEvent(symbol: "DEMO.A", day: "2026-12-10", updatedAt: now)
        sample.source = .sample
        let lowercase = EarningsEvent(symbol: "demo.a", day: "2026-12-10", updatedAt: now)
        let padded = EarningsEvent(symbol: " DEMO.A", day: "2026-12-10", updatedAt: now)
        let positions = [Position(symbol: "DEMO.A", shares: 1), Position(symbol: "demo.a", shares: 1), Position(symbol: " DEMO.A", shares: 1)]
        var market = MarketSelection()
        let initial = market
        for event in [sample, lowercase, padded] {
            #expect(event.companyTarget == nil)
            #expect(!MarketSelection.canReveal(event, symbols: positions.map(\.symbol)))
            let opened = market.revealEarnings(event, positions: positions)
            #expect(!opened)
        }
        #expect(market == initial && market.marketJump == nil)
    }

    @Test func removedListingLeavesSelectionAndRepeatsIssueNewJumps() throws {
        let event = EarningsEvent(symbol: "DEMO.A:TSX", day: "2026-12-10", updatedAt: now)
        let positions = [Position(symbol: "OTHER", shares: 1), Position(symbol: event.symbol, shares: 0)]
        var market = MarketSelection()
        let first = market.revealEarnings(event, positions: positions)
        #expect(first)
        let token = try #require(market.marketJump)
        // The user moves on in Markets; the same entry chosen again re-selects it explicitly with a new jump.
        market.focus("OTHER")
        market.inspect("^SAMPLE")
        let again = market.revealEarnings(event, positions: positions)
        #expect(again && market.marketJump != token)
        #expect(market.selected == event.symbol && market.indicator == nil)
        let second = try #require(market.marketJump)
        let repeated = market.revealEarnings(event, positions: positions)
        #expect(repeated && market.marketJump != second && market.selected == event.symbol)
        // Removed since the calendar was drawn: the click is rechecked against the latest list and changes nothing.
        let before = market
        let removed = market.revealEarnings(event, positions: [positions[0]])
        #expect(!removed && market == before)
    }

    @Test func freshMarketPaneRotationStartsOffSoNoPinIsNeeded() {
        // Earnings → Markets always mounts a new MarketPane, whose onChange(marketJump) does not fire. Its fresh
        // rotation is off, so the jumped symbol cannot rotate away; a running rotation (already mounted pane) pins 60 s.
        var fresh = MarketRotation()
        #expect(!fresh.enabled)
        fresh.pin(at: now)
        #expect(fresh.pinnedUntil == .distantPast && !fresh.due(at: now.addingTimeInterval(3600), visible: true))
        var running = MarketRotation()
        running.enabled = true
        running.pin(at: now)
        #expect(running.pinnedUntil == now.addingTimeInterval(60))
    }
}
