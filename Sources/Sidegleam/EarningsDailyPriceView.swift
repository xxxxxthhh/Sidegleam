import SwiftUI

struct EarningsDailyPriceView: View {
    typealias Refresh = @MainActor (String) async -> Watchlist.Status

    /// Local re-check after a saved refresh: the stored series is read again from this Mac and the
    /// first-day reaction is recomputed with EarningsImpact.reaction. No request is made.
    enum Check: Equatable {
        /// A first-day reaction can now be measured from the saved series.
        case measured(baseDay: String, endDay: String, change: Double)
        /// The saved series still cannot measure the first day.
        case unavailable(EarningsImpact.Reason)
        /// The stored series belongs to another listing and is not used.
        case wrongListing(String)
        /// The stored series carries a fetch time later than now and is not used.
        case futureReceipt
        /// The calendar entry changed while refreshing; the old window no longer applies.
        case entryChanged
    }

    static func check(_ event: EarningsEvent, quotes: [String: QuoteHistory], now: Date) -> Check {
        guard let raw = EarningsImpact.keyed(quotes)[event.symbol] else { return .unavailable(.awaitingPrices) }
        guard raw.symbol == event.symbol else { return .wrongListing(raw.symbol) }
        guard raw.fetchedAt <= now else { return .futureReceipt }
        let move = EarningsImpact.reaction(event, history: raw, now: now)
        if case let .value(baseDay, _, endDay, _) = move, let change = move.change {
            return .measured(baseDay: baseDay, endDay: endDay, change: change)
        }
        return .unavailable(move.reason ?? .awaitingPrices)
    }

    static func message(_ result: Watchlist.Status, check: Check?, symbol: String, chinese: Bool) -> String {
        func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
        switch result {
        case .saved: break
        case .idle: return t("Market refresh busy or listing unavailable.", "行情正在刷新或标的已不可用。")
        case .missingKey, .keyError, .denied: return t("Check the Twelve Data key in Markets.", "请在行情中检查 Twelve Data 密钥。")
        case .rateLimited: return t("Rate limited. Check the cooldown in Markets.", "请求受限，请在行情中查看冷却时间。")
        case .diskError: return t("Could not save daily prices.", "日线保存失败。")
        case .partial: return t("No verified daily update. Check access and coverage.", "未取得可核验的日线，请检查权限和覆盖范围。")
        }
        guard let check else {
            return t("Daily prices saved. The first day was not re-checked here.", "日线已保存，此处未复核首日反应。")
        }
        switch check {
        case let .measured(baseDay, endDay, change):
            return t("Saved and checked on this Mac · First day ", "已保存并在本机复核 · 首日 ") + EarningsImpact.percent(change)
                + " · " + EarningsImpact.windowLabel(baseDay, endDay, chinese: chinese)
        case let .wrongListing(stored):
            return t("Saved series is for \(stored), not \(symbol). It is not used.", "已存日线属于 \(stored)，不是 \(symbol)，未用于计算。")
        case .futureReceipt:
            return t("Saved series has a fetch time later than now. It is not used; check the Mac clock.", "已存日线的获取时间晚于当前时间，未用于计算；请检查本机时钟。")
        case .entryChanged:
            return t("The entry changed while refreshing. Review it again.", "刷新期间条目已变化，请重新核对。")
        case let .unavailable(reason):
            let detail: String
            switch reason {
            case .missingPrices: detail = t("a weekday inside the window still has no bar; it is not skipped.", "区间内仍有工作日缺日线，不做跳日计算。")
            case .needsRefresh: detail = t("the required close is still missing. The provider may not have it yet.", "所需收盘价仍缺失，数据源可能尚未更新。")
            case .awaitingClose: detail = t("the first full session has not closed or its close is not settled.", "首个完整交易日尚未收盘或收盘价未确认。")
            case .awaitingPrices: detail = t("no daily history for this listing was found on this Mac.", "本机未找到该标的日线。")
            default: detail = reason.label(chinese: chinese) + t(".", "。")
            }
            return t("Saved, but ", "已保存，但") + detail
        }
    }

    /// Result of one confirmed refresh. A nil status means the entry changed before anything was sent.
    struct Feedback: Equatable {
        var status: Watchlist.Status?
        var check: Check?
    }

    /// One refresh bound to the full calendar entry it was confirmed for. A nil feedback means in progress.
    struct Run: Equatable {
        let event: EarningsEvent
        var feedback: Feedback?
    }

    static let missingReasons: Set<EarningsImpact.Reason> = [.needsRefresh, .missingPrices, .awaitingPrices]

    /// Whether a run still describes what the panel shows now. In-progress runs stay for the same entry id,
    /// so a quote change or an entry revision never tears down the request. A finished result is shown only
    /// while the full entry is unchanged and the live reaction still agrees with it; a success never
    /// outlives a later quote correction or entry revision.
    static func visible(_ run: Run?, event: EarningsEvent, live: EarningsImpact.Move) -> Bool {
        guard let run, run.event.id == event.id else { return false }
        guard let feedback = run.feedback else { return true }
        let liveMeasured: Bool
        if case .value = live { liveMeasured = true } else { liveMeasured = false }
        if feedback.status == nil || feedback.check == .entryChanged { return !liveMeasured }
        guard run.event == event else { return false }
        switch feedback.check {
        case let .measured(baseDay, endDay, change)?:
            guard case let .value(liveBase, _, liveEnd, _) = live, let liveChange = live.change else { return false }
            return liveBase == baseDay && liveEnd == endDay && liveChange == change
        case let .unavailable(reason)?: return live.reason == reason
        case .wrongListing?, .futureReceipt?: return live.reason == .awaitingPrices
        case .entryChanged?: return !liveMeasured
        case nil: return !liveMeasured
        }
    }

    /// Whether the panel offers this view: missing daily prices, or a run that is still current.
    static func entry(_ run: Run?, event: EarningsEvent, live: EarningsImpact.Move) -> Bool {
        visible(run, event: event, live: live) || live.reason.map { missingReasons.contains($0) } == true
    }

    /// Confirmed refresh: refuses an entry that left the calendar before sending, then re-checks the saved
    /// series at completion time (clock is read after the request returns). Nil when cancelled.
    static func perform(_ event: EarningsEvent, current: (@MainActor (EarningsEvent) -> Bool)?,
                        quotes: (@MainActor () -> [String: QuoteHistory])?, refresh: Refresh,
                        clock: @MainActor () -> Date = { Date() }) async -> Feedback? {
        guard current?(event) ?? true else { return Feedback(status: nil, check: nil) }
        let status = await refresh(event.symbol)
        guard !Task.isCancelled else { return nil }
        guard status == .saved, let quotes else { return Feedback(status: status, check: nil) }
        guard current?(event) ?? true else { return Feedback(status: status, check: .entryChanged) }
        return Feedback(status: status, check: check(event, quotes: quotes(), now: clock()))
    }

    static func message(_ feedback: Feedback, symbol: String, chinese: Bool) -> String {
        guard let status = feedback.status else {
            return chinese ? "条目已变化，未发送请求，请重新核对。" : "The entry changed before sending. Nothing was requested; review it again."
        }
        return message(status, check: feedback.check, symbol: symbol, chinese: chinese)
    }

    let event: EarningsEvent
    let chinese: Bool
    let refresh: Refresh
    /// The reaction the panel currently shows for this entry.
    let live: EarningsImpact.Move
    @Binding var run: Run?
    /// Whether the entry is still in the calendar; nil when the host has no calendar store.
    var current: (@MainActor (EarningsEvent) -> Bool)? = nil
    /// Saved series read again after `.saved`; nil when the host cannot supply current quotes.
    var quotes: (@MainActor () -> [String: QuoteHistory])? = nil
    @State private var confirm = false
    @State private var running = false
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    private var shown: Feedback? {
        guard Self.visible(run, event: event, live: live) else { return nil }
        return run?.feedback
    }

    private var measured: Bool {
        if case .measured? = shown?.check { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !measured {
                Button(running ? t("Refreshing…", "刷新中…") : t("Refresh daily prices for ", "刷新日线 · ") + event.symbol + "…") { confirm = true }
                    .disabled(running).controlSize(.small)
            }
            if let shown {
                Text(Self.message(shown, symbol: event.symbol, chinese: chinese))
                    .foregroundStyle(measured || (shown.status == .saved && shown.check == nil) ? Color.secondary : Color.orange)
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
            }
        }
        .modifier(EarningsActivityHold(active: confirm || running))
        .alert(t("Refresh one listing?", "仅刷新这个标的？"), isPresented: $confirm) {
            Button(t("Cancel", "取消"), role: .cancel) {}
            Button(t("Refresh", "刷新")) { run = Run(event: event, feedback: nil); running = true }
        } message: {
            Text(event.symbol + t(" · One Twelve Data request sends this listing and the saved API key. It may use credits and updates local Markets history. No other listings or minute quotes are requested.", " · 将向 Twelve Data 发送此标的及已保存的密钥，请求一次，可能消耗额度并更新本机行情记录。不会请求其他标的或分钟行情。"))
        }
        .task(id: running) {
            guard running, let started = run?.event, run?.feedback == nil else { running = false; return }
            let feedback = await Self.perform(started, current: current, quotes: quotes, refresh: refresh)
            if run?.event == started, run?.feedback == nil {
                run = feedback.map { Run(event: started, feedback: $0) }
            }
            running = false
        }
    }
}
