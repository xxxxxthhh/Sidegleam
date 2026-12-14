import SwiftUI

@MainActor @Observable
final class EarningsHistoryBatch {
    typealias Window = EarningsAfterHoursHistory
    enum Status { case saved, partial, skipped, failed, empty, basisMismatch }
    enum Stop { case key, cancelled, provider, storage }
    private(set) var results: [String: Status] = [:]
    private(set) var stop: Stop?
    private(set) var running = false
    private(set) var started = false
    static let limit = 8

    static func missing(_ store: EarningsStore, quotes: [String: QuoteHistory], now: Date) -> [Window] {
        guard !store.storageFailed, !store.historyArchive.blocked else { return [] }
        var sessions = Set<String>()
        return store.events.compactMap { event -> Window? in
            guard event.reportedTime != nil, !store.historyArchive.contains(event.id), let history = quotes[event.symbol],
                  let window = Window(event, history: history, now: now) else { return nil }
            return window
        }.sorted {
            $0.publication == $1.publication ? $0.eventID < $1.eventID : $0.publication > $1.publication
        }.filter { sessions.insert($0.symbol + "|" + $0.day).inserted }
    }

    func cancel() { if running { stop = .cancelled } }

    func run(_ selected: [Window], store: EarningsStore, current: (String) -> QuoteHistory?,
             clock: () -> Date = { Date() }, allowed: () -> Bool = { WorkspaceAccess.shared.enabled },
             readKey: () throws -> String? = { try Vault.read("twelveData") },
             fetch: (Window, String) async throws -> Window.Observation) async {
        guard !started, (1...Self.limit).contains(selected.count),
              Set(selected.map(\.eventID)).count == selected.count,
              Set(selected.map { $0.symbol + "|" + $0.day }).count == selected.count else { return }
        started = true
        running = true
        defer { running = false }
        func active() -> Bool {
            guard stop == nil, !Task.isCancelled, allowed() else { stop = .cancelled; return false }
            guard !store.storageFailed, !store.historyArchive.blocked else { stop = .storage; return false }
            return true
        }
        func pending(_ window: Window) -> Bool {
            guard !store.historyArchive.contains(window.eventID), let history = current(window.symbol),
                  let event = store.events.first(where: { $0.id == window.eventID }) else { return false }
            return Window(event, history: history, now: clock()) == window
        }
        guard active() else { return }
        guard let key = try? readKey(), !key.isEmpty else { stop = .key; return }
        for window in selected {
            guard active() else { return }
            guard pending(window) else { results[window.eventID] = .skipped; continue }
            do {
                let value = try await fetch(window, key)
                guard active() else { return }
                guard pending(window) else { results[window.eventID] = .skipped; continue }
                store.historyArchive.save(value, for: window)
                guard !store.historyArchive.failed, store.historyArchive.contains(window.eventID) else { stop = .storage; return }
                results[window.eventID] = value.complete ? .saved : .partial
            } catch Window.TrackingError.basisMismatch {
                guard active() else { return }
                results[window.eventID] = pending(window) ? .basisMismatch : .skipped
            } catch Window.TrackingError.noBars {
                guard active() else { return }
                results[window.eventID] = pending(window) ? .empty : .skipped
            } catch {
                guard active() else { return }
                results[window.eventID] = .failed
                if (error as? MarketFailure) != .invalidData { stop = .provider; return }
            }
        }
    }
}

struct EarningsHistoryBatchView: View {
    let chinese: Bool
    let store: EarningsStore
    let quotes: [String: QuoteHistory]
    let client: WebClient
    let daily: EarningsHistoryDaily?
    @State private var repeatEmpty = false
    init(chinese: Bool, store: EarningsStore, quotes: [String: QuoteHistory], client: WebClient, now: Date, daily: EarningsHistoryDaily? = nil, previewDaily: Bool = false) {
        _repeatEmpty = State(initialValue: previewDaily)
        self.daily = daily
        self.chinese = chinese
        self.store = store
        self.quotes = quotes
        self.client = client
        let rows = EarningsHistoryBatch.missing(store, quotes: quotes, now: now)
        _options = State(initialValue: rows)
        _picked = State(initialValue: Set(rows.prefix(EarningsHistoryBatch.limit).map(\.eventID)))
        _latest = State(initialValue: quotes)
    }
    @Environment(\.dismiss) private var dismiss
    @State private var batch = EarningsHistoryBatch()
    @State private var options: [EarningsAfterHoursHistory] = []
    @State private var picked = Set<String>()
    @State private var work: Task<Void, Never>?
    @State private var latest: [String: QuoteHistory] = [:]
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private var summary: String {
        switch batch.stop {
        case .key: t("Check the saved Twelve Data key.", "请检查已保存的 Twelve Data 密钥。")
        case .storage: t("Stopped. Check local storage.", "已停止，请检查本机存储。")
        case .cancelled: t("Stopped. Saved readings retained.", "已停止，已存快照保留。")
        case .provider: t("Stopped. Check access, limits and coverage.", "已停止，请检查权限、额度和行情覆盖。")
        case nil: batch.running ? t("Fetching…", "获取中…") : t("Finished", "已结束")
        }
    }
    private func label(_ status: EarningsHistoryBatch.Status) -> String {
        switch status {
        case .saved: t("Saved", "已保存")
        case .partial: t("Saved · partial", "已保存 · 末段缺失")
        case .skipped: t("Changed · skipped", "已变化 · 跳过")
        case .basisMismatch: t("Close mismatch >25%", "收盘价偏差超过 25%")
        case .empty: t("No bars", "暂无行情")
        case .failed: t("No verified data", "未取得可核验数据")
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(t("Missing after-hours readings", "补齐缺失的盘后快照")).font(.title2.bold())
            Text(t("All calendar entries · ET · Last 58 days. Up to 8 requests per round. Each sends a listing, one session range and your saved key to Twelve Data. Credits may apply. Verified readings are saved on this Mac. Check your retention rights first.", "全部日历 · 美东日期 · 近 58 天。每轮最多 8 次请求。每次向 Twelve Data 发送代码、一个交易时段及已存密钥，可能消耗额度。核验通过后保存到本机，请先确认有权保存。"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if options.isEmpty {
                Text(t("No eligible gaps. Check actual publication times, settled daily closes and saved copies.", "没有符合条件的缺口。请核对实际公布时刻、已结算日线及已有快照。"))
            } else {
                List(options, id: \.eventID) { item in
                    HStack {
                        Toggle(item.symbol, isOn: Binding(get: { picked.contains(item.eventID) }, set: { flag in
                            if flag { picked.insert(item.eventID) } else { picked.remove(item.eventID) }
                        })).frame(width: 148, alignment: .leading).disabled(batch.started || (picked.count >= EarningsHistoryBatch.limit && !picked.contains(item.eventID)))
                        Text(item.day).monospacedDigit()
                        Spacer()
                        if let status = batch.results[item.eventID] { Text(label(status)).font(.caption) }
                    }
                }.frame(height: 212)
            }
            if daily != nil, !options.isEmpty, !batch.started {
                Toggle(t("Retry empty sessions every 24 hours", "每 24 小时重试暂无行情的场次"), isOn: $repeatEmpty)
                if repeatEmpty {
                    Text(t("Now and up to two more rounds across Personal tabs. At most \(picked.count * 3) requests. New entries stay excluded. Stop in Earnings or leave Personal.", "立即获取，之后跨个人空间标签页最多再试两轮，共最多 \(picked.count * 3) 次请求。新场次不加入。可在财报页停止或退出个人空间。"))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                if batch.started { Text(summary).font(.caption) }
                Spacer()
                if batch.running {
                    Button(t("Stop", "停止")) { batch.cancel(); work?.cancel() }
                } else {
                    Button(t("Close", "关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
                    if !batch.started {
                        Button(repeatEmpty ? t("Start daily checks", "开启每日补拉") : t("Fetch & save (\(picked.count))", "获取并保存（\(picked.count)）")) {
                            let confirmed = options.filter { picked.contains($0.eventID) }
                            if repeatEmpty, let daily {
                                daily.start(confirmed, store: store)
                                daily.tick(Date())
                                dismiss()
                                return
                            }
                            work = Task {
                                await batch.run(confirmed, store: store, current: { latest[$0] }) { window, key in
                                    try await window.fetch(key: key, client: client)
                                }
                            }
                        }.disabled(picked.isEmpty)
                    }
                }
            }
        }.padding(22).frame(width: 525)
        .onChange(of: quotes.mapValues(\.fetchedAt)) { latest = quotes }
        .onDisappear { batch.cancel(); work?.cancel() }
        .interactiveDismissDisabled(batch.running)
    }
}
