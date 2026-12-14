import Foundation
import Testing
@testable import Sidegleam

@MainActor struct EarningsPeerRefreshTests {
    let fixture = EarningsCloseRefreshTests()

    @Test(arguments: ["complete", "wrongListing", "window", "group", "access", "throttle", "wake", "stop", "invalid", "gap", "expiry", "beforeConfirmation"])
    func fixedSelection(_ mode: String) async throws {
        try await fixture.setup { state, store, event in
            state.now += 3600
            let peers = EarningsImpactStore(fileURL: EarningsImpactStore.fileURL(beside: store.fileURL))
            peers.load()
            peers.update { book in
                book.addGroup(name: "Industry", id: "g")
                for symbol in [event.symbol, "BBB", "CCC"] { book.add(symbol: symbol, to: "g") }
                book.setBenchmark("ZZZ")
            }
            let at = state.now
            func series(_ symbol: String, _ days: [String] = ["2026-10-15", "2026-10-16"]) -> QuoteHistory {
                QuoteHistory(symbol: symbol, currency: "USD", timezone: "America/New_York",
                             bars: days.map { DailyPrice(day: $0, close: 105) }, fetchedAt: at)
            }
            var quotes = [event.symbol: series(event.symbol)]
            if mode == "gap" { quotes["BBB"] = series("BBB", ["2026-10-16"]) }
            let plan = try #require(EarningsPeerPrices.plan(event, book: peers.book, watch: ["BBB", "CCC", "ZZZ"], quotes: quotes, now: at))
            #expect(plan.window != nil)
            weak var target: EarningsCloseRefresh?
            let session = EarningsCloseRefresh(allowed: { state.allowed && $0 != event.symbol }, history: { quotes[$0] }, clock: { state.now }) { symbol in
                state.calls.append(symbol)
                switch mode {
                case "complete": quotes[symbol] = series(symbol)
                case "wrongListing": quotes[symbol] = series(symbol == "BBB" ? "BBB:TSX" : symbol)
                case "window": quotes[symbol] = series(symbol, ["2026-10-15"])
                case "group": peers.update { $0.setBenchmark(nil) }
                case "access": state.allowed = false
                case "throttle": return .rateLimited
                case "stop": target?.stop()
                default: break
                }
                return .saved
            }
            target = session
            let selected: Set<String> = mode == "invalid" ? ["OTHER"] : mode == "gap" ? ["BBB"] : ["BBB", "ZZZ"]
            if mode == "beforeConfirmation" { peers.update { $0.add(symbol: "NEW", to: "g") } }
            await session.startPeers(plan, selected: selected, event: event, store: store, peers: peers)?.value
            switch mode {
            case "complete":
                #expect(state.calls == ["ZZZ", "BBB"] && session.end == .complete)
                #expect(session.completed == selected && session.budget == 8)
            case "wrongListing":
                #expect(state.calls == ["ZZZ", "BBB"])
                #expect(session.completed == ["ZZZ"] && session.next != nil)
            case "invalid", "beforeConfirmation": #expect(state.calls.isEmpty && session.calendar == nil)
            case "wake":
                #expect(session.peerStore === peers && session.calendar === store)
                state.now += 3 * 86400
                await session.tick(state.now)?.value
                #expect(state.calls == ["ZZZ", "BBB", "ZZZ", "BBB"])
                #expect(session.next == state.now + 3600 && session.tick(state.now) == nil)
            case "gap":
                #expect(state.calls.isEmpty && session.next == at + 21600)
                state.now += 21600
                await session.tick(state.now)?.value
                #expect(state.calls == ["BBB"] && session.next == state.now + 21600)
            case "expiry":
                state.now += 7 * 86400
                #expect(session.tick(state.now) == nil && session.end == .expired)
                #expect(state.calls.count == 2)
            default:
                #expect(state.calls == ["ZZZ"] && session.calendar == nil)
                if mode == "throttle" { #expect(session.end == .failed) }
                else if mode != "stop" { #expect(session.end == .changed) }
            }
            let issues = WorkspaceHealthIssues(closeRefresh: session, at: state.now)
            #expect(issues.earningsTasks == (mode == "throttle" ? [.close(peers: true)] : []))
            session.stop()
            #expect(WorkspaceHealthIssues(closeRefresh: session, at: state.now).total == 0)
        }
    }
}
