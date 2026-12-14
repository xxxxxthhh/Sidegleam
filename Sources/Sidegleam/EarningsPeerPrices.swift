import SwiftUI

struct EarningsPeerPrices: Equatable {
    struct Item: Identifiable, Equatable {
        let id: String
        let benchmark: Bool
        let reason: EarningsImpact.Reason
    }
    let event: EarningsEvent
    let book: EarningsImpactBook
    var anchor: String { event.symbol }
    let window: EarningsImpact.Window?
    let items: [Item]

    enum SavedCheck: Equatable {
        case comparable, review, unavailable(EarningsImpact.Reason)

        func label(chinese: Bool) -> String {
            switch self {
            case .comparable: chinese ? "已保存 · 可比较" : "Saved · Comparable"
            case .review: chinese ? "已保存 · 请重新核对窗口" : "Saved · Review window"
            case .unavailable(let reason): (chinese ? "已保存 · " : "Saved · ") + reason.label(chinese: chinese)
            }
        }
    }

    func checkSaved(_ symbol: String, quotes: [String: QuoteHistory], now: Date) -> SavedCheck {
        let history = EarningsImpact.verifiedHistory(quotes[symbol], for: symbol, now: now)
        guard let history else { return .unavailable(.awaitingPrices) }
        switch EarningsImpact.window(event, quotes: quotes, benchmark: book.benchmark, now: now) {
        case .unavailable(let reason): return .unavailable(reason)
        case .window(let live):
            guard live == window else { return .review }
            let move = EarningsImpact.move(history, live, now: now)
            if let reason = move.reason { return .unavailable(reason) }
            return .comparable
        }
    }

    static func plan(_ event: EarningsEvent, book: EarningsImpactBook, watch: Set<String>,
                     quotes: [String: QuoteHistory], now: Date) -> Self? {
        guard event.isReported, event.source != .sample else { return nil }
        let quotes = quotes.filter { EarningsImpact.verifiedHistory($0.value, for: $0.key, now: now) != nil }
        let linked = Set(book.related[event.symbol] ?? [])
        let groups = book.groups.filter { linked.contains($0.id) || $0.symbols.contains(event.symbol) }
        guard !groups.isEmpty else { return nil }
        var symbols = Set(groups.flatMap(\.symbols))
        if let benchmark = book.benchmark { symbols.insert(benchmark) }
        symbols.remove(event.symbol)
        let window: EarningsImpact.Window?
        let pending: EarningsImpact.Reason?
        switch EarningsImpact.window(event, quotes: quotes, benchmark: book.benchmark, now: now) {
        case let .window(value): window = value; pending = nil
        case let .unavailable(reason): window = nil; pending = reason
        }
        let items = symbols.intersection(watch).sorted().compactMap { symbol -> Item? in
            guard !symbol.hasPrefix("^"), !symbol.contains("/") else { return nil }
            let benchmark = symbol == book.benchmark
            let reason: EarningsImpact.Reason?
            if let window {
                reason = EarningsImpact.move(quotes[symbol], window, now: now).reason
            } else {
                guard benchmark, quotes[symbol] != nil || quotes[event.symbol] == nil else { return nil }
                if let own = quotes[event.symbol], own.timezone != quotes[symbol]?.timezone { return nil }
                reason = pending
            }
            guard let reason, [.awaitingPrices, .needsRefresh, .missingPrices].contains(reason) else { return nil }
            return Item(id: symbol, benchmark: benchmark, reason: reason)
        }
        guard !items.isEmpty else { return nil }
        return Self(event: event, book: book, window: window, items: items.filter(\.benchmark) + items.filter { !$0.benchmark })
    }
}

@MainActor @Observable final class EarningsPeerBatch {
    static let limit = 8
    private(set) var results: [String: Watchlist.Status] = [:]
    private(set) var checks: [String: EarningsPeerPrices.SavedCheck] = [:]
    private(set) var running = false
    private(set) var started = false
    private(set) var stopped = false
    var comparableCount: Int { checks.values.filter { $0 == .comparable }.count }
    var savedCount: Int { checks.count }

    init() {}

    init(previewChecks: [String: EarningsPeerPrices.SavedCheck]) {
        started = true
        checks = previewChecks
        results = previewChecks.mapValues { _ in .saved }
    }

    func stop() { stopped = true }

    func run(_ plan: EarningsPeerPrices, selected: Set<String>, current: () -> EarningsPeerPrices?,
             checkSaved: (String) -> EarningsPeerPrices.SavedCheck = { _ in .review },
             refresh: EarningsDailyPriceView.Refresh) async {
        guard !started, !stopped, (1...Self.limit).contains(selected.count),
              selected.isSubset(of: Set(plan.items.map(\.id))) else { return }
        started = true
        running = true
        defer { running = false }
        for row in plan.items where selected.contains(row.id) {
            guard !Task.isCancelled, !stopped else { stopped = true; return }
            guard let live = current(), live.event == plan.event, live.book == plan.book, live.window == plan.window,
                  live.items.contains(row) else { results[row.id] = .idle; continue }
            let result = await refresh(row.id)
            guard !Task.isCancelled, !stopped else { stopped = true; return }
            results[row.id] = result
            if result != .saved { stopped = true; return }
            checks[row.id] = checkSaved(row.id)
        }
    }
}

struct EarningsPeerPriceSheet: View {
    let chinese: Bool
    let plan: EarningsPeerPrices
    let current: () -> EarningsPeerPrices?
    let refresh: EarningsDailyPriceView.Refresh
    var checkSaved: (String) -> EarningsPeerPrices.SavedCheck = { _ in .review }
    var schedule: ((Set<String>) -> Bool)? = nil
    @State var automatic = false
    @State private var changed = false
    @Environment(\.dismiss) private var dismiss
    @State var batch = EarningsPeerBatch()
    @State var selected: Set<String> = []
    @State private var work: Task<Void, Never>?
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private func cancel() { batch.stop(); work?.cancel() }
    private func status(_ value: Watchlist.Status) -> String {
        switch value {
        case .saved: t("Series saved", "已保存日线")
        case .idle: t("Skipped or busy", "跳过或忙碌")
        case .rateLimited: t("Rate limited", "请求受限")
        case .diskError: t("Save failed", "保存失败")
        case .keyError, .missingKey, .denied: t("Check key", "检查密钥")
        case .partial: t("No update", "未更新")
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("Missing peer prices", "补齐同窗日线")).font(.title2.bold())
            if let window = plan.window {
                Text(plan.anchor + " · " + window.baseDay + " → " + window.endDay + " · " + window.timezone)
            } else { Text(plan.anchor + t(" · Refresh the benchmark to determine the window", " · 先刷新基准以确定观察窗口")) }
            if batch.started {
                Text(t("Selected \(selected.count) · Saved \(batch.savedCount) · Comparable \(batch.comparableCount)",
                       "所选 \(selected.count) · 已保存 \(batch.savedCount) · 可比较 \(batch.comparableCount)"))
                    .font(.callout.bold()).monospacedDigit()
            } else {
                Text(t("Choose up to eight watchlist listings. Each refresh sends one daily request to Twelve Data with the listing and saved key. Credits may apply. Series are saved in Markets. A refresh may leave gaps.", "最多选择 8 个自选标的。每次刷新向 Twelve Data 发送该代码的日线请求，附已存密钥，可能消耗额度。结果保存到行情，刷新后仍可能缺价。"))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            List(plan.items) { row in
                HStack {
                    Toggle(row.id, isOn: Binding(get: { selected.contains(row.id) }, set: { on in
                        if on { selected.insert(row.id) } else { selected.remove(row.id) }
                    })).frame(width: 134, alignment: .leading)
                        .disabled(batch.started || (selected.count >= EarningsPeerBatch.limit && !selected.contains(row.id)))
                    if row.benchmark { Text(t("Benchmark", "基准")).font(.caption.bold()) }
                    Spacer()
                    Text(batch.checks[row.id]?.label(chinese: chinese) ?? batch.results[row.id].map(status) ?? row.reason.label(chinese: chinese))
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.frame(height: 190)
            if schedule != nil, !batch.started {
                Toggle(t("Retry missing prices across Personal tabs", "跨个人空间标签页自动重试缺价标的"), isOn: $automatic)
                if automatic {
                    Text(t("Starts when due. Up to \(selected.count * EarningsCloseRefresh.limit) requests in 7 days. Each listing waits 1 hour, 6 hours for gaps. Stop in Earnings or leave Personal. Changes to groups or dates stop checks.", "到期即补取，7 天内最多 \(selected.count * EarningsCloseRefresh.limit) 次请求。同一代码间隔 1 小时，日线缺口为 6 小时。分组或日期变化会停止，可在财报页停止或退出个人空间。"))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if changed { Text(t("Selection changed. Review again.", "选择已变化，请重新核对。")).foregroundStyle(.orange) }
            HStack {
                if batch.started {
                    if batch.running { Text(t("Refreshing…", "刷新中…")) }
                    else if batch.stopped { Text(t("Stopped", "已停止")) }
                    else if batch.comparableCount < selected.count {
                        Text(t("Some listings still need review", "部分标的仍需核对")).foregroundStyle(.orange)
                    } else { Text(t("All selected listings comparable", "所选标的均可比较")) }
                }
                Spacer()
                if batch.running { Button(t("Stop", "停止")) { cancel() } }
                else {
                    Button(t("Close", "关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
                    if !batch.started {
                        Button((automatic ? t("Start checks", "开启补取") : t("Refresh selected", "刷新所选")) + " (\(selected.count))") {
                            let confirmed = selected
                            if automatic {
                                if schedule?(confirmed) == true { dismiss() } else { changed = true }
                                return
                            }
                            work = Task { await batch.run(plan, selected: confirmed, current: current, checkSaved: checkSaved, refresh: refresh) }
                        }.disabled(selected.isEmpty)
                    }
                }
            }
        }.padding(22).frame(width: 525).interactiveDismissDisabled(batch.running).onDisappear { cancel() }
    }
}
