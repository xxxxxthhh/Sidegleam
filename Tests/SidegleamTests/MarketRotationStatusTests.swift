import Foundation
import Testing
@testable import Sidegleam

/// Rotation status against the synthetic MarketRotationSample: the named symbol must be the one the rotation task would
/// pick at the same instant, the session prefix must come from that symbol's own valid quote, and expired, cross-day and
/// lunch-break quotes must not appear as candidates.
struct MarketRotationStatusTests {
    @Test func rotationDoesNotImplyAutomaticRefresh() {
        var timer = MarketRotation(enabled: true)
        #expect(timer.refreshLabel(automatic: false, chinese: true) == "自动刷新已关")
        #expect(timer.refreshLabel(automatic: true, chinese: false) == "Auto-refresh on")
        timer.hovering = true
        #expect(timer.refreshLabel(automatic: false, chinese: false) == "Auto-refresh off")
        timer.enabled = false
        #expect(timer.refreshLabel(automatic: true, chinese: true) == nil)
    }

    private let positions = MarketRotationSample.positions
    private let quotes = MarketRotationSample.quotes
    private let ticks = MarketRotationSample.ticks
    private func at(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }
    private func status(_ timer: MarketRotation, at now: Date, current: String?, running: Bool = true) -> MarketRotation.Status {
        timer.status(at: now, running: running, current: current, members: positions, quotes: quotes, ticks: ticks)
    }
    private func candidates(_ now: Date) -> [String] {
        MarketSelection.rotation(positions, quotes: quotes, ticks: ticks, now: now)
    }
    private func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

    @Test func regularCountdownNamesTheSymbolRotationPicksWithProgress() {
        let now = MarketRotationSample.regular
        #expect(candidates(now) == ["QZAA", "QZBB", "^QZX"])
        let timer = MarketRotation(enabled: true, started: now - 4)
        let shown = status(timer, at: now, current: "QZAA")
        #expect(shown.state == .next(symbol: "QZBB", session: nil, seconds: 6) && close(shown.progress, 0.4))
        #expect(shown.label(chinese: false) == "6s → QZBB" && shown.label(chinese: true) == "6 秒 → QZBB")
        #expect(shown.detail(chinese: false, names: MarketRotationSample.names).contains("QZBB · Quartz Synthetic Semiconductor Holdings"))
        let start = status(timer, at: now - 4, current: "QZAA")
        #expect(start.state == .next(symbol: "QZBB", session: nil, seconds: 10) && start.progress == 0)
        let end = status(timer, at: now + 6, current: "QZAA")
        #expect(end.state == .next(symbol: "QZBB", session: nil, seconds: 0) && end.progress == 1)
        let late = status(timer, at: now + 6.5, current: "QZAA")
        #expect(late.state == .next(symbol: "QZBB", session: nil, seconds: 0) && late.progress == 1)
        #expect(status(timer, at: now + 5.2, current: "QZAA").state == .next(symbol: "QZBB", session: nil, seconds: 1))
        // The rotation task at its deadline picks the same symbol, and wraps from the last candidate.
        var selection = MarketSelection()
        selection.focus("QZAA")
        selection.rotate(in: candidates(now + 6), current: "QZAA")
        #expect(selection.selected == "QZBB")
        #expect(status(timer, at: now, current: "^QZX").state == .next(symbol: "QZAA", session: nil, seconds: 6))
    }

    @Test func sessionBoundaryMovesToTheNextSymbolsOwnAfterHoursQuote() {
        let timer = MarketRotation(enabled: true, started: at("2026-12-11T20:59:50Z"))
        // 15:59:59 New York: still regular, no prefix.
        let regular = status(timer, at: at("2026-12-11T20:59:59Z"), current: "QZAA")
        #expect(regular.state == .next(symbol: "QZBB", session: nil, seconds: 1))
        // 16:00: the after-hours quote does not exist yet and the close is unconfirmed. Nothing qualifies, which is not
        // reported as a closed market.
        let gap = status(timer, at: at("2026-12-11T21:00:00Z"), current: "QZAA")
        #expect(gap.state == .none && candidates(at("2026-12-11T21:00:00Z")).isEmpty)
        #expect(!gap.label(chinese: false).lowercased().contains("closed") && !gap.label(chinese: true).contains("休市"))
        #expect(gap.detail(chinese: false).contains("does not mean the market is closed") && gap.detail(chinese: true).contains("不代表休市"))
        let now = MarketRotationSample.afterHours
        let after = status(MarketRotation(enabled: true, started: now - 7), at: now, current: "QZAA")
        #expect(candidates(now) == ["QZBB"])
        #expect(after.state == .next(symbol: "QZBB", session: .afterHours, seconds: 3) && close(after.progress, 0.7))
        #expect(after.label(chinese: false) == "After-hours · 3s → QZBB" && after.label(chinese: true) == "盘后 · 3 秒 → QZBB")
        #expect(after.detail(chinese: false).contains("(after-hours quote)") && after.detail(chinese: true).contains("（盘后报价）"))
    }

    @Test func onlyCurrentAndInspectedIndicatorFollowRotate() {
        let now = MarketRotationSample.afterHours
        let timer = MarketRotation(enabled: true, started: now - 7)
        let only = status(timer, at: now, current: "QZBB")
        #expect(only.state == .onlyCurrent(session: .afterHours) && only.progress == 0)
        #expect(only.label(chinese: false) == "After-hours · Only current eligible" && only.label(chinese: true) == "盘后 · 仅当前符合")
        // Availability comes before hover and pin, like DeskBoard.
        #expect(status(MarketRotation(enabled: true, hovering: true), at: now, current: "QZBB").state == .onlyCurrent(session: .afterHours))
        var selection = MarketSelection()
        selection.focus("QZBB")
        selection.rotate(in: candidates(now), current: "QZBB")
        #expect(selection.selected == "QZBB")
        // An inspected indicator outside the candidates names the first candidate; rotate exits it there.
        #expect(status(timer, at: now, current: "EUR/USD").state == .next(symbol: "QZBB", session: .afterHours, seconds: 3))
        selection.focus("QZAA")
        selection.inspect("EUR/USD")
        selection.rotate(in: candidates(now), current: "EUR/USD")
        #expect(selection.indicator == nil && selection.selected == "QZBB")
        // Hong Kong morning: a regular candidate shows no session prefix.
        let morning = status(timer, at: MarketRotationSample.hongKongMorning, current: "QZHK")
        #expect(morning.state == .onlyCurrent(session: nil) && morning.label(chinese: false) == "Only current eligible")
    }

    @Test func expiredCrossDayAndLunchQuotesAreNotCandidates() {
        let timer = MarketRotation(enabled: true)
        // Twenty minutes after the 16:04 quote it still counts; one second later it has expired.
        #expect(candidates(at("2026-12-11T21:24:00Z")) == ["QZBB"])
        #expect(status(timer, at: at("2026-12-11T21:24:01Z"), current: "QZAA").state == .none)
        // Friday evening after 20:00 and Monday after-hours do not reuse Friday's after-hours quote.
        #expect(candidates(at("2026-12-12T01:05:00Z")).isEmpty)
        #expect(candidates(at("2026-12-14T21:05:00Z")).isEmpty)
        #expect(MarketSelection.rotationSession("QZBB", quotes: quotes, ticks: ticks, now: at("2026-12-14T21:05:00Z")) == nil)
        // The Hong Kong morning quote qualifies until noon, never during lunch.
        #expect(candidates(MarketRotationSample.hongKongMorning) == ["QZHK"])
        #expect(candidates(MarketRotationSample.lunch).isEmpty)
        #expect(status(timer, at: MarketRotationSample.lunch, current: "QZHK").state == .none)
        // A digital pair without bars, FX and spot gold never rotate, whatever the time.
        #expect(!candidates(MarketRotationSample.regular).contains { $0.contains("/") })
    }

    @Test func hoverPausePinAndResumeKeepTheTenSecondStep() {
        let now = MarketRotationSample.regular
        var timer = MarketRotation(enabled: true, started: now - 4)
        timer.hovering = true
        let hover = status(timer, at: now, current: "QZAA")
        #expect(hover.state == .hovering(symbol: "QZBB", session: nil) && hover.progress == 0)
        #expect(hover.detail(chinese: true, names: MarketRotationSample.names).contains("QZBB · Quartz Synthetic"))
        timer.hovering = false
        #expect(status(timer, at: now, current: "QZAA", running: false).state == .paused)
        timer.pin(at: now)
        #expect(timer.pinnedUntil == now + 60)
        let pinned = status(timer, at: now + 18, current: "QZAA")
        #expect(pinned.state == .pinned(seconds: 42) && pinned.progress == 0)
        #expect(pinned.label(chinese: false) == "Pinned · 42s" && pinned.label(chinese: true) == "已固定 · 42 秒")
        #expect(status(timer, at: now + 59.5, current: "QZAA").state == .pinned(seconds: 1))
        // After the pin a full ten-second step runs before advancing, matching `due`.
        let resumed = status(timer, at: now + 65, current: "QZAA")
        #expect(resumed.state == .next(symbol: "QZBB", session: nil, seconds: 5) && close(resumed.progress, 0.5))
        #expect(!timer.due(at: now + 69.99, visible: true) && timer.due(at: now + 70, visible: true))
        #expect(status(timer, at: now + 70, current: "QZAA").state == .next(symbol: "QZBB", session: nil, seconds: 0))
    }
}
