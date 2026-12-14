import SwiftUI

/// A fixed selection of confirmed results, in memory only. Waiting for settlement never spends a request.
@MainActor @Observable final class EarningsCloseRefresh {
    enum End { case complete, changed, expired, failed, exhausted }
    static let limit = 4
    private(set) var calendar: EarningsStore?
    static let selectionLimit = 8
    private(set) var selection: [EarningsEvent] = []
    private(set) var completed: Set<String> = []
    private(set) var counts: [String: Int] = [:]
    var event: EarningsEvent? { selection.first }
    private(set) var peerStore: EarningsImpactStore?
    private var peerBook: EarningsImpactBook?
    private(set) var peerPlan: EarningsPeerPrices?
    var budget: Int { (peerPlan?.items.count ?? Set(selection.map(\.symbol)).count) * Self.limit }
    private(set) var end: End?
    private(set) var attempts = 0
    private(set) var next: Date?
    private(set) var waiting = false
    private(set) var busy = false
    private var deadline = Date.distantPast
    private var previous: [String: Date] = [:]
    private var token = UUID()
    @ObservationIgnored private var work: Task<Void, Never>?
    private let allowed: (String) -> Bool
    private let history: (String) -> QuoteHistory?
    private let clock: () -> Date
    private let refresh: EarningsDailyPriceView.Refresh

    init(allowed: @escaping (String) -> Bool, history: @escaping (String) -> QuoteHistory?,
         clock: @escaping () -> Date = { Date() }, refresh: @escaping EarningsDailyPriceView.Refresh) {
        self.allowed = allowed
        self.history = history
        self.clock = clock
        self.refresh = refresh
    }

    static func eligible(_ event: EarningsEvent, history: QuoteHistory?, now: Date) -> Bool {
        guard event.isReported, event.source != .sample, !event.symbol.hasPrefix("^"), !event.symbol.contains("/"),
              let at = event.reportedTime?.instant, at <= now, now.timeIntervalSince(at) < 365 * 86400 else { return false }
        switch EarningsImpact.reaction(event, history: history, now: now).reason {
        case .awaitingPrices, .awaitingClose, .needsRefresh: return true
        case .missingPrices: return now.timeIntervalSince(at) < 30 * 86400
        default: return false
        }
    }

    @discardableResult func start(_ item: EarningsEvent, store: EarningsStore) -> Task<Void, Never>? {
        start([item], store: store)
    }

    @discardableResult func start(_ items: [EarningsEvent], store: EarningsStore) -> Task<Void, Never>? {
        let now = clock()
        guard calendar == nil, !store.storageFailed, (1...Self.selectionLimit).contains(items.count),
              Set(items.map(\.id)).count == items.count,
              items.allSatisfy({ allowed($0.symbol) && store.events.contains($0) &&
                  Self.eligible($0, history: history($0.symbol), now: now) }) else { return nil }
        calendar = store
        peerPlan = nil
        selection = items
        completed = []
        counts = [:]
        attempts = 0
        end = nil
        deadline = now + 7 * 86400
        return tick(now)
    }

    func stop(_ reason: End? = nil) {
        token = UUID()
        work?.cancel()
        work = nil
        busy = false
        calendar = nil
        peerBook = nil
        peerStore = nil
        if reason == nil { selection = []; peerPlan = nil }
        next = nil
        previous = [:]
        waiting = false
        end = reason
    }

    static func recent(_ item: EarningsEvent, now: Date) -> Bool {
        guard let at = item.reportedTime?.instant else { return false }
        return at <= now && now.timeIntervalSince(at) < 30 * 86400
    }

    private func referenceQuotes(_ item: EarningsEvent, _ book: EarningsImpactBook, symbols: Set<String>) -> [String: QuoteHistory] {
        var values: [String: QuoteHistory] = [:]
        for symbol in symbols.union([item.symbol] + [book.benchmark].compactMap({ $0 })) { values[symbol] = history(symbol) }
        return values
    }

    @discardableResult func startPeers(_ plan: EarningsPeerPrices, selected: Set<String>, event: EarningsEvent,
                                       store: EarningsStore, peers: EarningsImpactStore) -> Task<Void, Never>? {
        let now = clock()
        guard calendar == nil, !store.storageFailed, !peers.storageFailed, peers.loaded,
              store.events.contains(event), Self.recent(event, now: now), plan.anchor == event.symbol,
              plan.window != nil, (1...Self.selectionLimit).contains(selected.count), selected.allSatisfy(allowed) else { return nil }
        let items = plan.items.filter { selected.contains($0.id) }
        let reviewed = EarningsPeerPrices(event: plan.event, book: plan.book, window: plan.window, items: items)
        let quotes = referenceQuotes(event, peers.book, symbols: selected)
        guard items.count == selected.count,
              EarningsPeerPrices.plan(event, book: peers.book, watch: selected, quotes: quotes, now: now) == reviewed else { return nil }
        calendar = store
        peerStore = peers
        peerBook = peers.book
        peerPlan = reviewed
        selection = [event]
        completed = []
        counts = [:]
        attempts = 0
        end = nil
        deadline = now + 7 * 86400
        return tick(now)
    }

    private func peerScopeValid(_ plan: EarningsPeerPrices) -> Bool {
        guard let calendar, let event, let peers = peerStore, let book = peerBook,
              !calendar.storageFailed, !peers.storageFailed, calendar.events.contains(event), peers.book == book,
              plan.items.allSatisfy({ allowed($0.id) }), let window = plan.window else { return false }
        let quotes = referenceQuotes(event, book, symbols: [])
        guard case let .window(current) = EarningsImpact.window(event, quotes: quotes, benchmark: book.benchmark, now: clock()) else { return false }
        return current == window
    }

    private func peerDue(_ plan: EarningsPeerPrices, now: Date) -> [String] {
        guard let event, let window = plan.window, peerScopeValid(plan) else { stop(.changed); return [] }
        guard now < deadline, Self.recent(event, now: now) else { stop(.expired); return [] }
        var dates: [String: Date] = [:]
        for row in plan.items where !completed.contains(row.id) {
            let series = EarningsImpact.verifiedHistory(history(row.id), for: row.id, now: now)
            let move = EarningsImpact.move(series, window, now: now)
            if move.change != nil { completed.insert(row.id); continue }
            guard let reason = move.reason, [.missingPrices, .needsRefresh, .awaitingPrices].contains(reason) else { stop(.changed); return [] }
            guard counts[row.id, default: 0] < Self.limit else { continue }
            dates[row.id] = earliest(row.id, history: series, gap: reason == .missingPrices)
        }
        if completed.count == plan.items.count { stop(.complete); return [] }
        guard !dates.isEmpty else { stop(.exhausted); return [] }
        next = dates.values.min().flatMap { $0 > now ? $0 : nil }
        return plan.items.map(\.id).filter { (dates[$0] ?? .distantFuture) <= now }
    }

    private func earliest(_ symbol: String, history: QuoteHistory?, gap: Bool) -> Date {
        max(previous[symbol].map { $0 + (gap ? 21600 : 3600) } ?? .distantPast,
            gap ? (history?.fetchedAt ?? .distantPast) + 21600 : .distantPast)
    }

    /// The request budget and cooldown belong to the listing, even across fiscal periods.
    private func due(_ now: Date) -> [String] {
        guard let calendar else { return [] }
        if let peerPlan { return peerDue(peerPlan, now: now) }
        var dates: [String: Date] = [:]
        var canWait = false
        var hasExpired = false
        for item in selection where !completed.contains(item.id) {
            let symbol = item.symbol
            guard !calendar.storageFailed, allowed(symbol), calendar.events.contains(item) else { stop(.changed); return [] }
            let series = EarningsImpact.verifiedHistory(history(symbol), for: symbol, now: now)
            let move = EarningsImpact.reaction(item, history: series, now: now)
            if move.change != nil { completed.insert(item.id); continue }
            guard now < deadline, Self.eligible(item, history: series, now: now) else { hasExpired = true; continue }
            guard counts[symbol, default: 0] < Self.limit else { continue }
            if move.reason == .awaitingClose { canWait = true; continue }
            let gap = move.reason == .missingPrices
            let earliest = earliest(symbol, history: series, gap: gap)
            dates[symbol] = min(earliest, dates[symbol] ?? .distantFuture)
        }
        if completed.count == selection.count { stop(.complete); return [] }
        if dates.isEmpty && !canWait { stop(hasExpired ? .expired : .exhausted); return [] }
        waiting = dates.isEmpty
        next = dates.values.min().flatMap { $0 > now ? $0 : nil }
        return dates.keys.filter { dates[$0]! <= now }.sorted()
    }

    @discardableResult func tick(_ now: Date) -> Task<Void, Never>? {
        guard calendar != nil else { return nil }
        if busy {
            if let peerPlan {
                if !peerScopeValid(peerPlan) { stop(.changed) }
                return nil
            }
            if let calendar, calendar.storageFailed || selection.contains(where: { !completed.contains($0.id) && (!allowed($0.symbol) || !calendar.events.contains($0)) }) { stop(.changed) }
            return nil
        }
        let queue = due(now)
        guard !queue.isEmpty else { return nil }
        busy = true
        let generation = token
        work = Task { [weak self] in
            guard let self else { return }
            for symbol in queue {
                guard generation == token, !Task.isCancelled else { return }
                guard due(clock()).contains(symbol) else { continue }
                attempts += 1
                counts[symbol, default: 0] += 1
                let result = await refresh(symbol)
                guard generation == token, !Task.isCancelled else { return }
                previous[symbol] = clock()
                guard result == .saved || result == .partial else { stop(.failed); return }
            }
            guard generation == token else { return }
            busy = false
            work = nil
            _ = due(clock())
        }
        return work
    }
}

struct EarningsCloseStatus: View {
    let session: EarningsCloseRefresh
    let chinese: Bool
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private var state: String {
        switch session.end {
        case .complete: return t("Settled closes available", "已取得正式收盘价")
        case .changed: return t("Scope or window changed", "范围或观察窗口已变化")
        case .expired: return t("Window expired or no longer eligible", "已过期或不再适用")
        case .failed: return t("Stopped · check Markets", "已停止，请检查行情状态")
        case .exhausted: return t("Request limit reached", "已达到请求上限")
        case nil:
            if session.busy { return t("Refreshing…", "刷新中…") }
            if session.waiting { return t("Awaiting settlement · local checks only", "等待结算中 · 仅本地检查") }
            if let next = session.next {
                return t("Next (local) ", "下次（本地）") + next.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: chinese ? "zh_CN" : "en_US")))
            }
            return t("Refreshing…", "刷新中…")
        }
    }
    var body: some View {
        if let event = session.event {
            HStack {
                if let plan = session.peerPlan, let window = plan.window {
                    Menu(t("Peers · ", "同窗 · ") + plan.anchor + " (\(session.completed.count)/\(plan.items.count))") {
                        Text(window.baseDay + " → " + window.endDay)
                        ForEach(plan.items) { row in
                            Text(row.id + (row.benchmark ? t(" · benchmark", " · 基准") : "") + (session.completed.contains(row.id) ? " ✓" : ""))
                        }
                    }.fixedSize()
                } else if session.selection.count == 1 {
                    Text(t("First close · ", "首日收盘 · ") + event.symbol + " · " + event.day)
                } else {
                    Menu(t("First closes", "首日收盘") + " (\(session.completed.count)/\(session.selection.count))") {
                        ForEach(session.selection) { item in
                            Text(item.symbol + " · " + item.day + (session.completed.contains(item.id) ? " ✓" : ""))
                        }
                    }.fixedSize()
                }
                Text(t("Attempts ", "请求 ") + "\(session.attempts)/\(session.budget)")
                Text(state)
                Spacer()
                Button(session.end == nil ? t("Stop", "停止") : t("Dismiss", "关闭")) { session.stop() }
            }.font(.caption).controlSize(.small)
        }
    }
}

struct EarningsCloseConsent: View {
    let event: EarningsEvent
    let session: EarningsCloseRefresh
    let store: EarningsStore
    let chinese: Bool
    @State private var confirm = false
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    var body: some View {
        Button(t("Check until first close…", "自动补取首日收盘价…")) { confirm = true }
            .controlSize(.small).modifier(EarningsActivityHold(active: confirm))
            .alert(t("Check for a settled close?", "自动补取正式收盘价？"), isPresented: $confirm) {
                Button(t("Cancel", "取消"), role: .cancel) {}
                Button(t("Start", "开启")) { session.start(event, store: store) }
            } message: {
                Text(event.symbol + " · " + event.day + t(" · Up to 4 daily requests over 7 days across Personal tabs, starting when due. Each sends this listing and saved key to Twelve Data and may use credits. At least 1 hour apart, 6 hours for gaps. Updates Markets. Stop here or leave Personal.", " · 跨个人空间标签页运行，符合条件即开始，7 天内最多 4 次日线请求。每次向 Twelve Data 发送此代码和已存密钥，可能消耗额度。最短间隔 1 小时，日线缺口为 6 小时。更新本机行情，可在财报页停止或退出个人空间。"))
            }
    }
}
