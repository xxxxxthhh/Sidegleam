import SwiftUI

/// One explicitly selected live session or saved partial observation.
@MainActor @Observable
final class EarningsHistoryRetry {
    typealias Window = EarningsAfterHoursHistory
    enum End { case complete, expired, changed, failed, limit, partial, unconfirmed, basisMismatch }
    static let limit = 3
    static let trackingLimit = 16 // Fifteen quarter-hour checks plus final confirmation.
    private(set) var tracking = false
    private(set) var provisional: Window.Observation?
    private let liveClient: WebClient
    private(set) var window: Window?
    private(set) var calendar: EarningsStore?
    private(set) var next: Date?
    private(set) var attempts = 0
    private(set) var reason: End?
    private(set) var busy = false
    private var expected: Window.Observation?
    private var checkAt: Date?
    private var generation = UUID()
    @ObservationIgnored private var task: Task<Void, Never>?
    private let current: (String) -> QuoteHistory?
    private let allowed: () -> Bool
    private let readKey: () throws -> String?
    private let clock: () -> Date
    private let fetch: (Window, String) async throws -> Window.Observation

    init(current: @escaping (String) -> QuoteHistory?, allowed: @escaping () -> Bool = { WorkspaceAccess.shared.enabled },
         readKey: @escaping () throws -> String? = { try Vault.read("twelveData") }, clock: @escaping () -> Date = { Date() },
         liveClient: WebClient = .live,
         fetch: @escaping (Window, String) async throws -> Window.Observation = { try await $0.fetch(key: $1, client: .live) }) {
        self.liveClient = liveClient
        self.current = current
        self.allowed = allowed
        self.readKey = readKey
        self.clock = clock
        self.fetch = fetch
    }

    func start(_ item: Window, store: EarningsStore) {
        let now = clock()
        guard window == nil, allowed(), now + 3600 <= item.end + 86400,
              let saved = store.historyArchive.reading(item), !saved.complete else { return }
        calendar = store
        window = item
        expected = saved
        attempts = 0
        reason = nil
        next = now + 3600
        checkAt = now
        tick(now)
    }

    func track(_ item: Window, store: EarningsStore) {
        let now = clock()
        guard window == nil, allowed(), now < item.end, !store.historyArchive.contains(item.eventID) else { return }
        tracking = true
        window = item
        calendar = store
        attempts = 0
        next = now
        checkAt = now
        reason = nil
    }

    func stop(_ end: End? = nil) {
        tracking = false
        provisional = nil
        generation = UUID()
        task?.cancel()
        task = nil
        busy = false
        reason = end
        window = nil
        calendar = nil
        expected = nil
        next = nil
        checkAt = nil
    }

    private func valid(_ item: Window, store: EarningsStore, now: Date) -> Bool {
        guard allowed(), !store.storageFailed, !store.historyArchive.failed,
              let event = store.events.first(where: { $0.id == item.eventID }), let quote = current(item.symbol),
              Window(event, history: quote, now: now, tracking: tracking) == item,
              tracking ? !store.historyArchive.contains(item.eventID) : (expected != nil && store.historyArchive.reading(item) == expected) else { stop(.changed); return false }
        guard now <= item.end + 86400 else { stop(.expired); return false }
        return true
    }

    private func scheduleTracking(_ item: Window, after received: Date) {
        let candidate = received + 900
        next = candidate < item.end && attempts < Self.trackingLimit - 1 ? candidate : item.end + 600
        busy = false
        task = nil
    }

    @discardableResult func tick(_ now: Date) -> Task<Void, Never>? {
        guard let item = window, let store = calendar, let next, !busy,
              now >= (checkAt ?? now) || now >= next else { return nil }
        checkAt = now + 300
        guard valid(item, store: store, now: now), now >= next else { return nil }
        if tracking, now >= item.end, now < item.end + 600 {
            self.next = item.end + 600
            return nil
        }
        busy = true
        let token = generation
        task = Task { [weak self] in
            guard let self, generation == token, valid(item, store: store, now: clock()) else { return }
            let sent = clock()
            if tracking, sent >= item.end, sent < item.end + 600 {
                self.next = item.end + 600
                busy = false
                return
            }
            guard let key = try? readKey(), !key.isEmpty else { stop(.failed); return }
            attempts += 1
            do {
                if tracking {
                    let reading = try await item.fetch(key: key, client: liveClient, through: sent)
                    let received = clock()
                    guard generation == token, !Task.isCancelled, valid(item, store: store, now: received) else { return }
                    if sent >= item.end + 600 {
                        guard reading.ended >= (provisional?.ended ?? .distantPast) else { stop(.unconfirmed); return }
                        store.historyArchive.save(reading, for: item)
                        guard !store.historyArchive.failed, store.historyArchive.reading(item) == reading else { stop(.failed); return }
                        stop(reading.complete ? .complete : .partial)
                    } else {
                        if reading.ended > (provisional?.ended ?? .distantPast) { provisional = reading }
                        scheduleTracking(item, after: received)
                    }
                    return
                }
                let reading = try await fetch(item, key)
                let received = clock()
                guard generation == token, !Task.isCancelled, valid(item, store: store, now: received), let previous = expected else { return }
                if reading.ended > previous.ended {
                    store.historyArchive.save(reading, for: item)
                    guard !store.historyArchive.failed, let saved = store.historyArchive.reading(item), saved.ended == reading.ended else { stop(.failed); return }
                    expected = saved
                    if saved.complete { stop(.complete); return }
                }
                if attempts >= Self.limit { stop(.limit); return }
                guard received + 3600 <= item.end + 86400 else { stop(.expired); return }
                self.next = received + 3600
                busy = false
                task = nil
            } catch Window.TrackingError.basisMismatch {
                if generation == token { stop(.basisMismatch) }
            } catch Window.TrackingError.noBars {
                guard generation == token, tracking, valid(item, store: store, now: clock()) else { return }
                scheduleTracking(item, after: clock())
            } catch {
                if generation == token { stop(.failed) }
            }
        }
        return task
    }
}

struct EarningsRetryStatus: View {
    let retry: EarningsHistoryRetry
    let chinese: Bool
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private func text(_ end: EarningsHistoryRetry.End) -> String {
        switch end {
        case .complete: t("Confirmed reading saved", "已保存确认结果")
        case .partial: t("Saved with late bars missing", "已保存，末段仍缺数据")
        case .unconfirmed: t("Earlier data returned. Nothing saved.", "复核数据较早，未保存。")
        case .expired: t("Retry window ended", "盘后补齐时限已到")
        case .changed: t("Stopped after a data or access change", "数据或访问权限已变化，已停止")
        case .basisMismatch: t("Stopped · regular and daily closes differ by over 25%", "已停止，五分钟线与日线收盘价相差超过 25%")
        case .failed: t("Stopped. Check storage, key or coverage", "已停止，请检查存储、密钥或行情覆盖")
        case .limit: t("Retry limit reached", "已达到重试上限")
        }
    }
    var body: some View {
        HStack {
            if let window = retry.window, let next = retry.next {
                let title = retry.tracking ? t("Tracking after hours", "盘后追踪") : t("After-hours retry", "自动补齐盘后末段")
                Text(verbatim: "\(title) · \(window.symbol) · \(window.day) ET")
                let locale = Locale(identifier: chinese ? "zh_CN" : "en_US")
                let format = Date.FormatStyle.dateTime.month().day().hour().minute().locale(locale)
                let nextLabel = t("Next (local) ", "下次（本地）") + next.formatted(format)
                Text(retry.busy ? t("Fetching…", "获取中…") : nextLabel)
                Text("\(retry.attempts)/\(retry.tracking ? EarningsHistoryRetry.trackingLimit : EarningsHistoryRetry.limit)")
                Spacer()
                Button(t("Stop", "停止")) { retry.stop() }
            } else if let reason = retry.reason {
                Text(t("After-hours retry · ", "盘后补齐 · ") + text(reason))
                Spacer()
                Button(t("Dismiss", "关闭")) { retry.stop() }
            }
        }.font(.caption).controlSize(.small)
    }
}
