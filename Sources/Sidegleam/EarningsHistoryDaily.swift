import SwiftUI

/// Session-only retries for explicitly confirmed empty historical sessions.
@MainActor @Observable final class EarningsHistoryDaily {
    typealias Window = EarningsAfterHoursHistory
    enum End { case finished, exhausted, failed, changed }
    static let rounds = 3
    private(set) var pending: [Window] = []
    private(set) var calendar: EarningsStore?
    private(set) var next: Date?
    private(set) var round = 0
    private(set) var saved = 0
    struct Conflict: Equatable, Hashable {
        let symbol: String
        let day: String
    }
    private(set) var conflicts: [Conflict] = []
    var mismatches: Int { conflicts.count }
    private(set) var reason: End?
    private(set) var busy = false
    var active: Bool { !pending.isEmpty }
    private var generation = UUID()
    @ObservationIgnored private var work: Task<Void, Never>?
    private let quotes: () -> [String: QuoteHistory]
    private let allowed: () -> Bool
    private let clock: () -> Date
    private let readKey: () throws -> String?
    private let fetch: (Window, String) async throws -> Window.Observation

    init(quotes: @escaping () -> [String: QuoteHistory], allowed: @escaping () -> Bool = { WorkspaceAccess.shared.enabled },
         clock: @escaping () -> Date = { Date() }, readKey: @escaping () throws -> String? = { try Vault.read("twelveData") },
         fetch: @escaping (Window, String) async throws -> Window.Observation = { try await $0.fetch(key: $1, client: .live, distinguishEmpty: true) }) {
        self.quotes = quotes
        self.allowed = allowed
        self.clock = clock
        self.readKey = readKey
        self.fetch = fetch
    }

    func start(_ selected: [Window], store: EarningsStore) {
        guard !active, allowed(), (1...EarningsHistoryBatch.limit).contains(selected.count),
              Set(selected.map(\.eventID)).count == selected.count,
              Set(selected.map { $0.symbol + "|" + $0.day }).count == selected.count else { return }
        calendar = store
        pending = selected
        round = 0
        saved = 0
        conflicts = []
        reason = nil
        next = clock()
    }

    func stop(_ end: End? = nil) {
        generation = UUID()
        work?.cancel()
        work = nil
        busy = false
        pending = []
        calendar = nil
        next = nil
        reason = end
        if end == nil { conflicts = [] }
    }

    @discardableResult func tick(_ now: Date) -> Task<Void, Never>? {
        guard let store = calendar, let next, !busy else { return nil }
        guard allowed(), !store.storageFailed, !store.historyArchive.blocked, !store.historyArchive.failed else { stop(.failed); return nil }
        guard now >= next else { return nil }
        let histories = quotes()
        pending = pending.filter { item in
            guard !store.historyArchive.contains(item.eventID), let quote = histories[item.symbol],
                  let event = store.events.first(where: { $0.id == item.eventID }) else { return false }
            return Window(event, history: quote, now: now) == item
        }
        guard active else { stop(.changed); return nil }
        busy = true
        round += 1
        let token = generation
        work = Task { [weak self] in
            guard let self, generation == token else { return }
            let batch = EarningsHistoryBatch()
            await batch.run(pending, store: store, current: { self.quotes()[$0] }, clock: clock,
                            allowed: { self.generation == token && self.allowed() }, readKey: readKey, fetch: fetch)
            guard generation == token else { return }
            for item in pending where batch.results[item.eventID] == .basisMismatch {
                conflicts.append(Conflict(symbol: item.symbol, day: item.day))
            }
            saved += batch.results.values.filter { $0 == .saved || $0 == .partial }.count
            guard batch.stop == nil else { stop(.failed); return }
            pending = pending.filter { batch.results[$0.eventID] == .empty }
            guard active else {
                stop(batch.results.values.contains(.failed) || batch.results.values.contains(.skipped) ? .changed : .finished)
                return
            }
            guard round < Self.rounds else { stop(.exhausted); return }
            self.next = clock() + 86400
            busy = false
            work = nil
        }
        return work
    }
}

struct EarningsConflictNotice: View {
    let items: [EarningsHistoryDaily.Conflict]
    let chinese: Bool
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            Label((chinese ? "收盘价偏差" : "Close mismatch") + " · " + String(items.count), systemImage: "exclamationmark.triangle")
        }
        .fixedSize()
        .popover(isPresented: $showing) {
            EarningsConflictDetail(items: items, chinese: chinese)
        }
        .modifier(EarningsActivityHold(active: showing))
    }
}

struct EarningsConflictDetail: View {
    let items: [EarningsHistoryDaily.Conflict]
    let chinese: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(chinese ? "收盘价偏差超过 25%" : "Closing prices differ by over 25%", systemImage: "exclamationmark.triangle")
                .font(.headline)
            Text(chinese ? "常规时段最后一根五分钟线与日线收盘价不一致。以下场次未保存，本次任务不会重试。请核对复权口径。" : "The last regular five-minute close differs from the daily close. These sessions were skipped and won’t be retried in this run. Check price adjustments.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Divider()
            ForEach(items, id: \.self) { item in
                HStack {
                    Text(verbatim: item.symbol).fontWeight(.medium)
                    Spacer()
                    Text(item.day + (chinese ? " 美东" : " ET")).foregroundStyle(.secondary)
                }.monospacedDigit().textSelection(.enabled)
            }
        }.padding(16).frame(width: 376)
    }
}

struct EarningsDailyStatus: View {
    let daily: EarningsHistoryDaily
    let chinese: Bool
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private var state: String {
        switch daily.reason {
        case .failed: t("Stopped · check access, storage or provider", "已停止，请检查权限、存储或服务商")
        case .changed: t("Changed or invalid entries skipped", "已跳过变化或无效的场次")
        case .finished: t("Finished", "已完成")
        case .exhausted: t("Retry limit reached", "已达到重试上限")
        case nil: daily.busy ? t("Fetching…", "获取中…") : t("Next (local) ", "下次（本地）") + (daily.next?.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: chinese ? "zh_CN" : "en_US"))) ?? "")
        }
    }
    var body: some View {
        HStack {
            Text(t("Daily history", "每日补拉") + " · \(daily.round)/\(EarningsHistoryDaily.rounds)")
            Text(t("Saved ", "已保存 ") + String(daily.saved))
            if !daily.conflicts.isEmpty {
                EarningsConflictNotice(items: daily.conflicts, chinese: chinese)
            }
            Text(state)
            Spacer()
            if daily.active {
                Menu(t("Sessions", "场次") + " (\(daily.pending.count))") {
                    ForEach(daily.pending, id: \.eventID) { item in Text(item.symbol + " · " + item.day + " ET") }
                }.fixedSize()
            }
            Button(daily.active ? t("Stop", "停止") : t("Dismiss", "关闭")) { daily.stop() }
        }.font(.caption).controlSize(.small)
    }
}
