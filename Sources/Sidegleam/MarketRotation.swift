import SwiftUI

/// Restart the timer when a panel becomes usable again. Reading time in the
/// status view keeps per-second redraws away from the price chart.
struct MarketRotation: Equatable {
    var enabled = false
    var hovering = false
    var pinnedUntil = Date.distantPast
    var started = Date.distantPast
    static let interval: TimeInterval = 10

    func refreshLabel(automatic: Bool, chinese: Bool) -> String? {
        guard enabled else { return nil }
        if chinese { return automatic ? "自动刷新已开" : "自动刷新已关" }
        return automatic ? "Auto-refresh on" : "Auto-refresh off"
    }

    mutating func pin(at now: Date) {
        if enabled { pinnedUntil = now + 60 }
    }

    /// Personal Markets remembers only the Rotate switch, never hover, pins or progress. Demo and previews pass nil and
    /// neither read nor write it. A restored switch steps after the usual ten seconds; only an explicit jump pins.
    static let preferenceKey = "sidegleam.marketRotate"
    static func restored(from preferences: UserDefaults?) -> MarketRotation {
        var timer = MarketRotation()
        timer.enabled = preferences?.bool(forKey: preferenceKey) ?? false
        return timer
    }
    static func remember(_ enabled: Bool, in preferences: UserDefaults?) {
        preferences?.set(enabled, forKey: preferenceKey)
    }
    var deadline: Date { max(started, pinnedUntil) + Self.interval }
    func due(at now: Date, visible: Bool) -> Bool {
        enabled && visible && !hovering && now >= deadline
    }

    /// What the rotation status shows at one instant. It takes the same candidates (`MarketSelection.rotation`) and step
    /// (`MarketSelection.next`) as the rotation task, recomputed for that instant, so the named symbol is the one a
    /// rotation at this moment would show.
    struct Status: Equatable {
        enum State: Equatable {
            /// No member has a regular session, a priced digital pair or a valid extended-hours quote right now.
            /// This is not a market-closed claim: the data may simply be missing or expired.
            case none
            /// Only the shown symbol qualifies. `session` is its own valid extended quote, if any.
            case onlyCurrent(session: TradingPhase?)
            case hovering(symbol: String, session: TradingPhase?)
            /// An editor, overlay, dialog or a hidden window stops the rotation task.
            case paused
            case pinned(seconds: Int)
            /// `session` comes from the next symbol's own valid extended quote; nil in a regular session.
            case next(symbol: String, session: TradingPhase?, seconds: Int)
        }
        let state: State
        /// 0...1 through the current ten-second step; 0 outside a countdown.
        let progress: Double
    }

    /// `running` is whether the rotation task may run apart from hovering (MarketPane.canRotate).
    func status(at now: Date, running: Bool, current: String?, members: [Position],
                quotes: [String: QuoteHistory], ticks: [String: IntradayQuote]) -> Status {
        let candidates = MarketSelection.rotation(members, quotes: quotes, ticks: ticks, now: now)
        let session = { (symbol: String) in MarketSelection.rotationSession(symbol, quotes: quotes, ticks: ticks, now: now) }
        guard !candidates.isEmpty else { return Status(state: .none, progress: 0) }
        guard let next = MarketSelection.next(in: candidates, current: current) else {
            return Status(state: .onlyCurrent(session: current.flatMap(session)), progress: 0)
        }
        if hovering { return Status(state: .hovering(symbol: next, session: session(next)), progress: 0) }
        if !running { return Status(state: .paused, progress: 0) }
        if pinnedUntil > now { return Status(state: .pinned(seconds: Self.wholeSeconds(pinnedUntil.timeIntervalSince(now))), progress: 0) }
        // Millisecond rounding keeps Date arithmetic noise from adding a second or a sliver of progress.
        let remaining = max(0, (deadline.timeIntervalSince(now) * 1000).rounded() / 1000)
        let progress = min(max(1 - remaining / Self.interval, 0), 1)
        return Status(state: .next(symbol: next, session: session(next), seconds: Self.wholeSeconds(remaining)), progress: progress)
    }

    private static func wholeSeconds(_ interval: TimeInterval) -> Int {
        max(0, Int(((interval * 1000).rounded() / 1000).rounded(.up)))
    }
}

extension MarketSelection {
    /// The extended session behind a rotation candidate: its own valid pre-market, after-hours or overnight quote. Nil
    /// for regular sessions and digital pairs, and for expired, cross-day or lunch-break quotes, which `valid` rejects;
    /// morning reviews and regular replays never qualify.
    static func rotationSession(_ symbol: String, quotes: [String: QuoteHistory], ticks: [String: IntradayQuote],
                                now: Date) -> TradingPhase? {
        guard let history = quotes[symbol], let tick = ticks[symbol],
              [.preMarket, .afterHours, .overnight].contains(tick.phase), tick.valid(for: history, at: now) else { return nil }
        return tick.phase
    }
}

extension MarketRotation.Status {
    func label(chinese: Bool) -> String {
        func prefix(_ session: TradingPhase?) -> String { session.map { $0.label(chinese: chinese) + " · " } ?? "" }
        switch state {
        case .none: return chinese ? "暂无可轮播" : "Nothing to rotate"
        case .onlyCurrent(let session): return prefix(session) + (chinese ? "仅当前符合" : "Only current eligible")
        case .hovering(let symbol, _): return (chinese ? "悬停暂停" : "Paused on hover") + " → " + symbol
        case .paused: return chinese ? "轮播暂停" : "Rotation paused"
        case .pinned(let seconds): return chinese ? "已固定 · \(seconds) 秒" : "Pinned · \(seconds)s"
        case .next(let symbol, let session, let seconds):
            return prefix(session) + (chinese ? "\(seconds) 秒 → \(symbol)" : "\(seconds)s → \(symbol)")
        }
    }

    /// Full sentence for the tooltip and VoiceOver, with the local name when one is saved.
    func detail(chinese: Bool, names: [String: String] = [:]) -> String {
        func named(_ symbol: String) -> String {
            guard let name = names[symbol], name != symbol else { return symbol }
            return symbol + " · " + name
        }
        func quote(_ session: TradingPhase?) -> String {
            guard let session else { return "" }
            return chinese ? "（" + session.label(chinese: true) + "报价）" : " (" + session.label(chinese: false).lowercased() + " quote)"
        }
        switch state {
        case .none:
            return chinese ? "当前视图没有正盘交易中、可轮播的加密货币或有效延长时段报价的标的。这不代表休市，也可能是缺少或过期的数据；出现符合条件的标的后自动继续。"
                : "No symbol in this view has a regular session, a priced digital pair or a valid extended-hours quote right now. This does not mean the market is closed; data may be missing or expired. Rotation resumes on its own."
        case .onlyCurrent(let session):
            return chinese ? "只有当前标的符合条件" + quote(session) + "，轮播停留在此。" : "Only the current symbol qualifies" + quote(session) + ", so rotation stays on it."
        case .hovering(let symbol, let session):
            let target = named(symbol) + quote(session)
            return chinese ? "下一只为 \(target)。移开指针后重新开始 10 秒计时。"
                : "Next is \(target). Move the pointer away to restart the 10-second countdown."
        case .paused:
            return chinese ? "编辑器、详情或对话框打开时，或窗口不可见时，轮播等待。" : "Rotation waits while an editor, detail view or dialog is open, or while the window is hidden."
        case .pinned(let seconds):
            return chinese ? "手动选择固定 60 秒，\(seconds) 秒后恢复，再过 10 秒切换。" : "Your manual choice holds for 60 seconds. Rotation resumes in \(seconds)s, then steps after 10 seconds."
        case .next(let symbol, let session, let seconds):
            return chinese ? "下一只：" + named(symbol) + quote(session) + "，\(seconds) 秒后切换。每 10 秒在当前视图符合条件的标的间轮播。"
                : "Next: " + named(symbol) + quote(session) + " in \(seconds)s. Rotation steps every 10 seconds among eligible symbols in this view."
        }
    }
}

/// Compact rotation status: one line and a 30 × 3 progress track. Only this view redraws every second; it recomputes the
/// visible candidates for the current instant instead of receiving a list computed when the parent last drew.
struct MarketRotationStatus: View {
    let timer: MarketRotation
    let running: Bool
    let chinese: Bool
    let current: String?
    let members: [Position]
    let quotes: [String: QuoteHistory]
    let ticks: [String: IntradayQuote]
    var names: [String: String] = [:]
    /// Fixed instant for rendered previews; no timeline runs.
    var previewTime: Date? = nil

    var body: some View {
        if let previewTime {
            content(previewTime)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { tick in content(tick.date) }
        }
    }

    private func content(_ now: Date) -> some View {
        let status = timer.status(at: now, running: running, current: current, members: members, quotes: quotes, ticks: ticks)
        let detail = status.detail(chinese: chinese, names: names)
        return HStack(spacing: 8) {
            Text(status.label(chinese: chinese)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.85)
            // One step per second without animation, so the window is not re-laid out every frame.
            Capsule().fill(.quaternary).frame(width: 30, height: 3)
                .overlay(alignment: .leading) { Capsule().fill(.tint).frame(width: 30 * status.progress) }
        }
        .frame(maxWidth: 210, alignment: .trailing)
        .help(detail)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(detail))
    }
}

/// Keep the next symbol and switch visible even when all seven groups are present.
struct MarketGroupBar: View {
    let chinese: Bool
    let totals: [MarketSelection.Group: Int]
    @Binding var market: MarketSelection
    @Binding var timer: MarketRotation
    let automatic: Bool
    let status: MarketRotationStatus
    private var groups: some View {
        Picker(chinese ? "分组" : "Group", selection: Binding(get: { market.group }, set: { group in
            market.show(group)
            timer.pinnedUntil = .distantPast
        })) {
            ForEach(MarketSelection.Group.allCases.filter { totals[$0] != nil }) { group in
                Text(group.label(chinese) + " · " + String(totals[group] ?? 0)).tag(group)
            }
        }.labelsHidden()
    }

    private var controls: some View {
        HStack(spacing: 10) {
            if let label = timer.refreshLabel(automatic: automatic, chinese: chinese) {
                status.frame(width: 210)
                Text(label).font(.caption).fixedSize()
                    .help(chinese ? "仅表示开关状态，报价时间请看行情详情。" : "Switch setting only. Check the quote time in details.")
            }
            // Only a click clears the pin; a jump pin set while restoring the switch on mount survives.
            Toggle(chinese ? "轮播" : "Rotate", isOn: Binding(get: { timer.enabled }, set: { timer.enabled = $0; timer.pinnedUntil = .distantPast }))
                .toggleStyle(.switch).controlSize(.small).fixedSize()
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack { groups.pickerStyle(.segmented).fixedSize(); Spacer(minLength: 8); controls }
            VStack(alignment: .trailing, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    groups.pickerStyle(.segmented).fixedSize()
                    groups.pickerStyle(.menu)
                }.frame(maxWidth: .infinity, alignment: .leading)
                controls
            }
        }
    }
}
/// Synthetic rotation fixture for MarketRotationStatusTests and the `market-rotation` preview. Every group has a member,
/// so the picker is as wide as it gets. New York QZAA, QZBB and ^QZX close Friday 2026-12-11 at 100 (fetched 16:01);
/// QZBB alone has an after-hours quote at 16:04 on that close. Hong Kong QZHK has a Monday 2026-12-14 morning quote at
/// 11:59. QZC/USD is a digital pair without bars, EUR/USD and XAU/USD never rotate and ABC/USD awaits metadata.
enum MarketRotationSample {
    private static func at(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }
    /// Friday 10:00 New York: QZAA, QZBB and ^QZX trade.
    static let regular = at("2026-12-11T15:00:00Z")
    /// Friday 16:05 New York: only QZBB has a valid (after-hours) quote.
    static let afterHours = at("2026-12-11T21:05:00Z")
    /// Monday 11:59:30 Hong Kong: QZHK trades in the morning session.
    static let hongKongMorning = at("2026-12-14T03:59:30Z")
    /// Monday 12:30 Hong Kong lunch break: the morning quote no longer qualifies.
    static let lunch = at("2026-12-14T04:30:00Z")
    static let names = ["QZBB": "Quartz Synthetic Semiconductor Holdings", "QZHK": "Quartz Harbour Demo"]
    static let positions = ["QZAA", "QZBB", "^QZX", "QZHK", "QZC/USD", "EUR/USD", "XAU/USD", "ABC/USD"]
        .map { Position(symbol: $0, shares: 0) }

    static var quotes: [String: QuoteHistory] {
        let us = [DailyPrice(day: "2026-12-10", close: 98), DailyPrice(day: "2026-12-11", close: 100)]
        let fetched = at("2026-12-11T21:01:00Z")
        var result: [String: QuoteHistory] = [:]
        for symbol in ["QZAA", "QZBB"] {
            result[symbol] = QuoteHistory(symbol: symbol, currency: "USD", timezone: "America/New_York", bars: us, fetchedAt: fetched)
        }
        result["^QZX"] = QuoteHistory(symbol: "^QZX", currency: "USD", timezone: "America/New_York", bars: us, fetchedAt: fetched,
                                      instrumentType: "Index")
        result["QZHK"] = QuoteHistory(symbol: "QZHK", currency: "HKD", timezone: "Asia/Hong_Kong",
                                      bars: [DailyPrice(day: "2026-12-10", close: 49), DailyPrice(day: "2026-12-11", close: 50)],
                                      fetchedAt: at("2026-12-11T08:20:00Z"))
        result["QZC/USD"] = QuoteHistory(symbol: "QZC/USD", currency: "USD", timezone: "UTC", bars: [], fetchedAt: fetched,
                                         instrumentType: "Digital Currency")
        result["EUR/USD"] = QuoteHistory(symbol: "EUR/USD", currency: "USD", timezone: "UTC",
                                         bars: [DailyPrice(day: "2026-12-11", close: 1.08)], fetchedAt: fetched,
                                         instrumentType: "Physical Currency")
        result["XAU/USD"] = QuoteHistory(symbol: "XAU/USD", currency: "USD", timezone: "UTC",
                                         bars: [DailyPrice(day: "2026-12-11", close: 2_900)], fetchedAt: fetched,
                                         instrumentType: "Commodity")
        return result
    }

    static var ticks: [String: IntradayQuote] {
        ["QZBB": IntradayQuote(symbol: "QZBB", currency: "USD", price: 101.5, timestamp: at("2026-12-11T21:04:00Z"),
                               phase: .afterHours, base: 100),
         "QZHK": IntradayQuote(symbol: "QZHK", currency: "HKD", price: 50.4, timestamp: at("2026-12-14T03:59:00Z"),
                               phase: .regular, base: 50)]
    }
}
