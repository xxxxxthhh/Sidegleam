import Foundation
import Observation
import UserNotifications

/// Local macOS notification delivery. Permission is requested only from an explicit user action.
struct AlertNotifier: Sendable {
    let authorize: @Sendable () async -> Bool
    let deliver: @Sendable (_ id: String, _ title: String, _ body: String) async -> Bool

    static let none = AlertNotifier(authorize: { false }, deliver: { _, _, _ in false })

    static let live = AlertNotifier(
        authorize: {
            // Personal workspace only; the gate is checked before any system API is touched.
            guard await WorkspaceAccess.shared.enabled else { return false }
            // UNUserNotificationCenter requires a bundled app; an unbundled build simply reports no consent.
            guard Bundle.main.bundleIdentifier != nil else { return false }
            return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        },
        deliver: { id, title, body in
            guard !Task.isCancelled, await WorkspaceAccess.shared.enabled else { return false }
            guard Bundle.main.bundleIdentifier != nil else { return false }
            let center = UNUserNotificationCenter.current()
            let status = await center.notificationSettings().authorizationStatus
            guard status == .authorized || status == .provisional else { return false }
            // Cancellation may arrive while settings were awaited; check again right before the system add.
            guard !Task.isCancelled, await WorkspaceAccess.shared.enabled else { return false }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let request = UNNotificationRequest(identifier: "sidegleam.alert." + id, content: content, trigger: nil)
            do { try await center.add(request); return true } catch { return false }
        })
}

@MainActor @Observable final class PriceAlertStore {
    private(set) var state = AlertState()
    private(set) var skipped: [UUID: AlertSkip] = [:]
    private(set) var lastEvaluated: Date?
    /// Set when the user switched notifications on but macOS did not grant permission.
    private(set) var permissionDenied = false
    /// Language for notification text; the alerts view keeps it in sync.
    var chinese = false
    /// Storage problem shown in the view. A locking error means the archive on disk is never overwritten.
    private(set) var storageError: AlertStorageError?

    @ObservationIgnored private let persistence: AlertPersistence
    @ObservationIgnored private let notifier: AlertNotifier
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private var loaded = false
    /// Every in-flight notification batch, so all of them can be cancelled.
    @ObservationIgnored private var deliveries: [UUID: Task<Void, Never>] = [:]
    /// The most recent notification batch, exposed so tests can await delivery.
    @ObservationIgnored private(set) var delivery: Task<Void, Never>?

    /// No disk, permission or notification access happens here.
    convenience init() {
        self.init(persistence: .live, notifier: .live, calendar: .current)
    }

    init(persistence: AlertPersistence, notifier: AlertNotifier, calendar: Calendar) {
        self.persistence = persistence
        self.notifier = notifier
        self.calendar = calendar
    }

    var rules: [AlertRule] { state.rules }
    var log: [AlertEvent] { state.log }

    /// Reads persisted state on first use (the alerts view appearing or the first evaluation).
    func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        switch persistence.load() {
        case .missing: storageError = nil
        case .loaded(let saved): state = saved; storageError = nil
        case .corrupt: storageError = .corrupt
        case .unsupportedVersion(let v): storageError = .unsupportedVersion(v)
        case .unreadable(let detail): storageError = .unreadable(detail)
        }
    }

    /// True while the archive could not be read; nothing is written until a retry succeeds.
    var archiveLocked: Bool { storageError?.locksArchive == true }

    /// User-initiated retry after an archive error. Replaces in-memory state only if the read succeeds.
    func retryLoad() {
        guard archiveLocked else { return }
        let memory = state
        loaded = false
        loadIfNeeded()
        if archiveLocked { state = memory }
    }

    /// Number of notification batches still in flight.
    var pendingDeliveries: Int { deliveries.count }

    /// Cancels every in-flight notification batch. Undelivered alerts stay in the log, unnotified.
    func stopDelivery() {
        for task in deliveries.values { task.cancel() }
        deliveries.removeAll()
    }

    func evaluate(positions: [Position], quotes: [String: QuoteHistory], now: Date) {
        loadIfNeeded()
        let result = AlertEvaluator.evaluate(rules: state.rules, positions: positions, quotes: quotes,
                                             now: now, alreadyFired: Set(state.fired))
        skipped = result.skipped
        lastEvaluated = now
        guard !result.events.isEmpty else { return }
        let quiet = state.quietHours.contains(now, calendar: calendar)
        let events = result.events.map { event -> AlertEvent in
            var copy = event
            copy.quiet = quiet
            return copy
        }
        state.record(events)
        persist()
        guard state.notificationsOn, !quiet else { return }
        let messages = events.map { ($0.id, Self.title($0, chinese: chinese), Self.body($0, chinese: chinese)) }
        let notifier = notifier
        let token = UUID()
        let task = Task { [weak self] in
            var sent: [String] = []
            for (id, title, body) in messages {
                if Task.isCancelled { break }
                if await notifier.deliver(id, title, body) { sent.append(id) }
            }
            self?.finishDelivery(token, sent: sent)
        }
        deliveries[token] = task
        delivery = task
    }

    private func finishDelivery(_ token: UUID, sent: [String]) {
        deliveries[token] = nil
        markNotified(sent)
    }

    private func markNotified(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        let set = Set(ids)
        for index in state.log.indices where set.contains(state.log[index].id) { state.log[index].notified = true }
        persist()
    }

    @discardableResult
    func add(_ rule: AlertRule) -> Bool {
        loadIfNeeded()
        guard rule.isValid, !state.rules.contains(where: {
            $0.symbol == rule.symbol && $0.kind == rule.kind && $0.threshold == rule.threshold
        }) else { return false }
        state.rules.append(rule)
        persist()
        return true
    }

    func remove(_ id: UUID) {
        loadIfNeeded()
        state.rules.removeAll { $0.id == id }
        skipped[id] = nil
        persist()
    }

    func setEnabled(_ id: UUID, _ enabled: Bool) {
        loadIfNeeded()
        guard let index = state.rules.firstIndex(where: { $0.id == id }) else { return }
        state.rules[index].enabled = enabled
        persist()
    }

    func setQuietHours(_ quiet: QuietHours) {
        loadIfNeeded()
        state.quietHours = quiet
        persist()
    }

    /// Clears the visible log but keeps dedupe keys so cleared alerts do not fire again the same day.
    func clearLog() {
        loadIfNeeded()
        state.log = []
        persist()
    }

    /// Called only from the user's toggle. Switching on asks macOS for permission once.
    func setNotifications(_ on: Bool) async {
        loadIfNeeded()
        guard on else {
            stopDelivery()
            state.notificationsOn = false
            permissionDenied = false
            persist()
            return
        }
        let granted = await notifier.authorize()
        state.notificationsOn = granted
        permissionDenied = !granted
        persist()
    }

    private func persist() {
        // Never write over an archive that could not be read.
        guard !archiveLocked else { return }
        do {
            try persistence.save(state)
            if storageError != nil { storageError = nil }
        } catch {
            storageError = .writeFailed((error as NSError).localizedDescription)
        }
    }

    nonisolated static func formatted(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2)).grouping(.automatic).locale(Locale(identifier: "en_US_POSIX")))
    }

    nonisolated static func describe(kind: AlertKind, threshold: Double, currency: String?, chinese: Bool) -> String {
        if kind.isPercent { return kind.title(chinese) + " " + formatted(threshold) + "%" }
        return kind.title(chinese) + " " + formatted(threshold) + (currency.map { " " + $0 } ?? "")
    }

    nonisolated static func title(_ event: AlertEvent, chinese: Bool) -> String {
        chinese ? "Sidegleam 价格提醒：\(event.symbol)" : "Sidegleam price alert: \(event.symbol)"
    }

    nonisolated static func body(_ event: AlertEvent, chinese: Bool) -> String {
        let rule = describe(kind: event.kind, threshold: event.threshold, currency: event.currency, chinese: chinese)
        let move = (event.percent >= 0 ? "+" : "") + formatted(event.percent) + "%"
        let close = formatted(event.close) + " " + event.currency
        return chinese
            ? "\(rule)。\(event.day) 收盘 \(close)（\(move)）。"
            : "\(rule). Close \(close) on \(event.day) (\(move))."
    }
}
