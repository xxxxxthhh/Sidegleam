import Foundation
import Observation
import UserNotifications

/// Local macOS notification delivery. Permission is requested only from an explicit user action.
struct AlertNotifier: Sendable {
    let authorize: @MainActor @Sendable () async -> Bool
    let deliver: @MainActor @Sendable (_ id: String, _ title: String, _ body: String) async -> Bool

    static let none = AlertNotifier(authorize: { false }, deliver: { _, _, _ in false })

    static let live = AlertNotifier(
        authorize: {
            // Personal workspace only; the gate is checked before any system API is touched.
            guard WorkspaceAccess.shared.enabled else { return false }
            // UNUserNotificationCenter requires a bundled app; an unbundled build simply reports no consent.
            guard Bundle.main.bundleIdentifier != nil else { return false }
            return (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        },
        deliver: { id, title, body in
            guard WorkspaceAccess.shared.enabled, !Task.isCancelled else { return false }
            guard Bundle.main.bundleIdentifier != nil else { return false }
            let center = UNUserNotificationCenter.current()
            let status = await center.notificationSettings().authorizationStatus
            guard status == .authorized || status == .provisional else { return false }
            // Cancellation may arrive while settings were awaited; check again right before the system add.
            guard WorkspaceAccess.shared.enabled, !Task.isCancelled else { return false }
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
    private(set) var evaluatedRules: Set<UUID> = []
    private(set) var intradayCoverage: IntradayAlertCoverage?
    /// Set when the user switched notifications on but macOS did not grant permission.
    private(set) var permissionDenied = false
    private(set) var submissionFailed = false
    /// Language for notification text; the alerts view keeps it in sync.
    var chinese = false
    /// Storage problem shown in the view. A locking error means the archive on disk is never overwritten.
    private(set) var storageError: AlertStorageError?

    @ObservationIgnored private let persistence: AlertPersistence
    @ObservationIgnored private let notifier: AlertNotifier
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private let cooldown: TimeInterval
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var authorizationRequest: UUID?
    /// Every in-flight notification batch, so all of them can be cancelled.
    @ObservationIgnored private var deliveries: [UUID: Task<Void, Never>] = [:]
    /// The most recent notification batch, exposed so tests can await delivery.
    @ObservationIgnored private(set) var delivery: Task<Void, Never>?

    /// No disk, permission or notification access happens here.
    convenience init() {
        self.init(persistence: .live, notifier: .live, calendar: .autoupdatingCurrent)
    }

    init(persistence: AlertPersistence, notifier: AlertNotifier, calendar: Calendar,
         clock: @escaping @MainActor () -> Date = Date.init, cooldown: TimeInterval = 15 * 60) {
        self.persistence = persistence
        self.notifier = notifier
        self.calendar = calendar
        self.clock = clock
        self.cooldown = cooldown
    }

    var rules: [AlertRule] { state.rules }
    var log: [AlertEvent] { state.log }
    var hasUnread: Bool { state.log.contains { $0.unread == true } || state.research.log.contains { $0.unread } || state.feeds.log.contains { $0.unread } || state.headlines.log.contains { $0.unread } || state.earnings.log.contains { $0.unread } }

    /// Call on Personal entry to show persisted unread history in navigation.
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

    /// Number of notification batches still active.
    var pendingDeliveries: Int { deliveries.values.count { !$0.isCancelled } }

    /// Cancels in-flight work. Undelivered alerts stay in the log, unnotified.
    func stopDelivery() {
        authorizationRequest = nil
        cancelSubmissions()
    }

    private func cancelSubmissions() {
        for task in deliveries.values { task.cancel() }
        // Keep submissions reserved until the notifier returns. A cancelled system add can still succeed.
    }

    func evaluate(positions: [Position], quotes: [String: QuoteHistory], now: Date, only id: UUID? = nil) {
        loadIfNeeded()
        guard !state.paused, !archiveLocked else { return }
        let rules = state.rules.filter { $0.enabled && $0.isValid && (id == nil || $0.id == id) }
        if let id {
            guard !rules.isEmpty else { return }
            evaluatedRules.insert(id)
            skipped[id] = nil
        } else {
            lastEvaluated = now
            evaluatedRules = Set(rules.map { $0.id })
            skipped = [:]
        }
        // Older rules can recover their original unit even if the current feed has changed currency.
        var bound = false
        for index in state.rules.indices {
            let rule = state.rules[index]
            guard (id == nil || rule.id == id), rule.usesPrice, rule.priceCurrency == nil,
                  let receipt = state.log.first(where: { $0.ruleID == rule.id && $0.symbol == rule.symbol && $0.kind == rule.kind }) else { continue }
            state.rules[index].priceCurrency = receipt.currency
            bound = true
        }
        let selected = state.rules.filter { id == nil || $0.id == id }
        let result = AlertEvaluator.evaluate(rules: selected, positions: positions, quotes: quotes,
                                             now: now, alreadyFired: Set(state.fired),
                                             includeWatchOnly: state.includeWatchOnly)
        skipped.merge(result.skipped) { _, new in new }
        // Without historical evidence, wait for a valid evaluation, including a non-crossing close.
        for index in state.rules.indices {
            let rule = state.rules[index]
            guard (id == nil || rule.id == id), rule.usesPrice, rule.priceCurrency == nil, rule.enabled, rule.isValid, skipped[rule.id] == nil,
                  let quote = quotes[rule.symbol], quote.symbol == rule.symbol, !quote.currency.isEmpty else { continue }
            state.rules[index].priceCurrency = quote.currency
            bound = true
        }
        guard !result.events.isEmpty else {
            if bound { persist() }
            return
        }
        recordPrices(result.events, now: now)
    }

    // Personal session only. Retain attempt days across stop/re-enable to avoid duplicate requests.
    private(set) var automaticRanges: Set<String> = []
    private(set) var rangeResults: [String: Watchlist.RangeRefresh] = [:]
    private var rangeDays: [String: String] = [:]
    @ObservationIgnored private var rangeWork: Task<Void, Never>?
    @ObservationIgnored private var rangeSymbol: String?
    @ObservationIgnored private var rangeID = UUID()

    /// Exchange calendar that dates both automatic recovery eligibility and its once-per-trading-day budget
    /// (`tickRanges`): the North American `MarketCalendar`, or the exchange zone of equities that `SessionDaily` covers at
    /// `date` (Shanghai and Seoul 2026, Tokyo, Hong Kong and Taipei 2026–2027). Each listing still needs the user's own Auto refresh choice
    /// and gets one attempt per exchange-local day. Missing calendars cannot be repaired by fetching more bars.
    static func rangeCalendar(_ history: QuoteHistory?, at date: Date) -> Calendar? {
        guard let history else { return nil }
        if let market = MarketCalendar(history) { return market.calendar }
        guard SessionDaily(history, at: date) != nil, let zone = TimeZone(identifier: history.timezone) else { return nil }
        var exchange = Calendar(identifier: .gregorian)
        exchange.timeZone = zone
        return exchange
    }

    static func supportsAutomaticRange(_ history: QuoteHistory?, at date: Date) -> Bool {
        rangeCalendar(history, at: date) != nil
    }

    func enableRange(_ symbol: String, issue: IntradayAlertCoverage.Issue) {
        guard state.trackExtremes, !state.paused, !archiveLocked, issue.canRefresh,
              intradayCoverage?.rangeSkipped[symbol] == issue, automaticRanges.count < 8 else { return }
        automaticRanges.insert(symbol)
    }

    func stopRanges() {
        rangeWork?.cancel()
        rangeWork = nil
        rangeSymbol = nil
        rangeID = UUID()
        automaticRanges.removeAll()
        rangeResults.removeAll()
    }

    /// Removes one listing and its last result. Cancels only that listing's in-flight automatic request; other
    /// listings, manual refreshes and the attempt day stay intact, so re-enabling it the same day does not retry.
    func stopRange(_ symbol: String) {
        if rangeWork != nil, rangeSymbol == symbol {
            rangeWork?.cancel()
            rangeWork = nil
            rangeSymbol = nil
            rangeID = UUID()
        }
        automaticRanges.remove(symbol)
        rangeResults[symbol] = nil
    }

    func retainRanges(_ positions: [Position]) {
        let watched = AlertEvaluator.watchedSymbols(positions, includeWatchOnly: state.includeWatchOnly)
        for symbol in automaticRanges.subtracting(watched) { stopRange(symbol) }
    }

    @discardableResult
    func tickRanges(_ list: Watchlist, now: Date, allowed: @escaping @MainActor () -> Bool) -> Task<Void, Never>? {
        guard !automaticRanges.isEmpty else { return nil }
        retainRanges(list.positions)
        guard allowed(), !state.paused, !archiveLocked, state.trackExtremes, list.options.regular,
              !list.damaged else { stopRanges(); return nil }
        guard rangeWork == nil, !list.isRefreshing, let report = intradayCoverage, report.checkedAt == now else { return nil }
        for symbol in automaticRanges.sorted() {
            guard let issue = report.rangeSkipped[symbol], issue.canRefresh,
                  let history = list.quotes[symbol], let exchange = Self.rangeCalendar(history, at: now),
                  history.fetchedAt + 60 <= now, list.dailyRetryAfter(symbol, at: now) == nil else { continue }
            let day = DayStamp.string(from: now, calendar: exchange)
            guard day > (rangeDays[symbol] ?? "") else { continue }
            let id = UUID()
            rangeID = id
            rangeSymbol = symbol
            let work = Task { @MainActor in
                defer { if self.rangeID == id { self.rangeWork = nil; self.rangeSymbol = nil } }
                guard self.rangeID == id, allowed(), !Task.isCancelled else { return }
                let result = await list.refreshAlertRange(symbol, issue: issue, alerts: self, onAttempt: { started in
                    guard DayStamp.string(from: started, calendar: exchange) == day else { return false }
                    self.rangeDays[symbol] = day
                    return true
                }) { self.rangeID == id && allowed() }
                guard self.rangeID == id, allowed(), !Task.isCancelled else { return }
                self.rangeResults[symbol] = result
            }
            rangeWork = work
            return work
        }
        return nil
    }

    func setIntradayExtremes(_ enabled: Bool, recheck: (() -> Void)? = nil) {
        loadIfNeeded()
        guard !archiveLocked, enabled != state.trackExtremes else { return }
        if !enabled { stopRanges() }
        state.trackExtremes = enabled
        updateIntradaySettings(recheck)
    }

    func setIntraday(enabled: Bool, threshold: Int, recheck: (() -> Void)? = nil) {
        loadIfNeeded()
        guard !archiveLocked, (1...30).contains(threshold),
              enabled != state.trackIntraday || threshold != state.intradayThreshold else { return }
        let affectsChecks = enabled || state.trackIntraday
        state.trackIntraday = enabled
        state.intradayThreshold = threshold
        if affectsChecks { updateIntradaySettings(recheck) } else { persist() }
    }

    private func updateIntradaySettings(_ recheck: (() -> Void)?) {
        intradayCoverage = nil
        persist()
        guard !state.paused, state.trackIntraday || state.trackExtremes else { return }
        recheck?()
    }

    private static let intradayRule = UUID(uuidString: "81713420-BD28-46A5-8D34-BC9F8D623F82")!

    func checkIntraday(positions: [Position], quotes: [String: QuoteHistory], ticks: [String: IntradayQuote],
                       receipts: [String: Date], now: Date, regularEnabled: Bool = true) {
        loadIfNeeded()
        guard state.trackIntraday || state.trackExtremes, !state.paused, !archiveLocked else { return }
        let symbols = AlertEvaluator.watchedSymbols(positions, includeWatchOnly: state.includeWatchOnly)
        let seen = Set(state.fired)
        let threshold = Double(state.intradayThreshold)
        var hits: [AlertEvent] = []
        var coverage = IntradayAlertCoverage(checkedAt: now, total: symbols.count)
        var dates: [AlertEvaluator.RangeCalendar: [String]] = [:]
        for symbol in symbols.sorted() {
            guard regularEnabled else { coverage.skipped[symbol] = .disabled; continue }
            guard !symbol.contains("/"), !symbol.hasPrefix("^") else { coverage.skipped[symbol] = .unsupported; continue }
            guard let history = quotes[symbol], history.symbol == symbol else { coverage.skipped[symbol] = .missingDaily; continue }
            guard !history.isIndex else { coverage.skipped[symbol] = .unsupported; continue }
            guard TradingSchedule.current(history, at: now).phase == .regular else { coverage.skipped[symbol] = .outsideSession; continue }
            guard let tick = ticks[symbol], tick.phase == .regular, let received = receipts[symbol] else {
                coverage.skipped[symbol] = .missingTick; continue
            }
            guard now.timeIntervalSince(tick.timestamp) <= 600 else { coverage.skipped[symbol] = .expired; continue }
            guard tick.declaredDelay == 0, tick.timestamp <= received, received <= now, tick.valid(for: history, at: now),
                  let zone = TimeZone(identifier: history.timezone) else { coverage.skipped[symbol] = .unverified; continue }
            var exchange = Calendar(identifier: .gregorian)
            exchange.timeZone = zone
            let day = DayStamp.string(from: tick.timestamp, calendar: exchange)
            let prefix = "intraday|" + symbol + "|" + day + "|"
            func add(_ kind: AlertKind, level: Double? = nil, sessions: Int? = nil) {
                let key = prefix + kind.rawValue
                guard !seen.contains(key) else { return }
                hits.append(AlertEvent(id: key, ruleID: Self.intradayRule, symbol: symbol, kind: kind,
                                       threshold: kind.isBreakout ? 0 : threshold, previousClose: tick.base,
                                       close: tick.price, percent: tick.changePercent, day: day, currency: tick.currency,
                                       firedAt: now, quiet: false, notified: false, level: level, sessions: sessions,
                                       tradeTime: tick.timestamp))
            }
            if state.trackIntraday, abs(tick.changePercent) >= threshold {
                add(tick.changePercent > 0 ? .dailyGain : .dailyLoss)
            }
            if state.trackExtremes {
                switch AlertEvaluator.intradayRange(history, tick: tick, now: now, dates: &dates) {
                case .failure(let reason): coverage.rangeSkipped[symbol] = reason
                case .success(let range):
                    if tick.price > range.high { add(.yearHigh, level: range.high, sessions: range.sessions) }
                    if tick.price < range.low { add(.yearLow, level: range.low, sessions: range.sessions) }
                }
            }
        }
        intradayCoverage = coverage
        if !hits.isEmpty { recordPrices(hits, now: now) }
    }

    private func recordPrices(_ hits: [AlertEvent], now: Date) {
        let quiet = state.quietHours.contains(now, calendar: calendar)
        let events = hits.map { event -> AlertEvent in
            var copy = event
            copy.quiet = quiet
            return copy
        }
        state.record(events)
        persist()
        guard state.notificationsOn, !quiet else { return }
        deliverBatch(events)
    }

    private func deliverBatch(_ events: [AlertEvent]) {
        guard !events.isEmpty else { return }
        if cooldown > 0 {
            guard deliveries.isEmpty else { return }
            if let last = state.lastNotificationAt, clock().timeIntervalSince(last) < cooldown { return }
        }
        let notifier = notifier
        let clock = clock
        let token = UUID()
        let task = Task { [weak self] in
            defer { self?.deliveries[token] = nil }
            guard !Task.isCancelled, let message = self?.batchMessage(events, at: clock()) else { return }
            // Intraday deduplication keys contain the listing. Never pass them to macOS.
            guard await notifier.deliver(token.uuidString, message.title, message.body) else {
                if !Task.isCancelled { self?.submissionFailed = true }
                return
            }
            self?.submissionFailed = false
            self?.markNotified(events, at: clock())
        }
        deliveries[token] = task
        delivery = task
    }

    private func batchMessage(_ events: [AlertEvent], at now: Date) -> (title: String, body: String)? {
        guard let first = events.first else { return nil }
        let count = events.count
        guard state.notificationsOn, !state.paused, !state.quietHours.contains(now, calendar: calendar) else { return nil }
        let genericBody = Self.genericBody(chinese: chinese)
        if count == 1 {
            return state.notificationDetails ? (Self.title(first, chinese: chinese), Self.body(first, chinese: chinese))
                : (Self.genericTitle(chinese: chinese), genericBody)
        }
        let title = chinese ? "Sidegleam 有 \(count) 条新价格提醒" : "Sidegleam: \(count) new price alerts"
        guard state.notificationDetails else { return (title, genericBody) }
        if events.allSatisfy({ $0.symbol == first.symbol }) {
            let names = events.prefix(2).map { Self.condition($0, chinese: chinese) }
            let suffix = count > 2 ? (chinese ? " 等" : " and more") : ""
            return (title, first.symbol + " · " + names.joined(separator: chinese ? "、" : ", ") + suffix)
        }
        let detail = chinese ? "\(first.symbol) 等。" : "\(first.symbol) and others. "
        return (title, detail + genericBody)
    }

    private func markNotified(_ events: [AlertEvent], at now: Date) {
        let ids = Set(events.map(\.id))
        for index in state.log.indices where ids.contains(state.log[index].id) { state.log[index].notified = true }
        state.lastNotificationAt = max(state.lastNotificationAt ?? now, now)
        persist()
    }

    @discardableResult
    func add(_ rule: AlertRule) -> Bool {
        loadIfNeeded()
        guard rule.isValid, !containsRule(rule) else { return false }
        state.rules.append(rule)
        persist()
        return true
    }

    func containsRule(_ rule: AlertRule) -> Bool {
        state.rules.contains {
            $0.id == rule.id || ($0.symbol == rule.symbol && $0.kind == rule.kind && $0.threshold == rule.threshold)
        }
    }

    func addAndCheck(_ rule: AlertRule, positions: [Position], quotes: [String: QuoteHistory], now: Date) -> Bool {
        guard add(rule) else { return false }
        evaluate(positions: positions, quotes: quotes, now: now, only: rule.id)
        return true
    }

    func remove(_ id: UUID) {
        loadIfNeeded()
        state.rules.removeAll { $0.id == id }
        skipped[id] = nil
        evaluatedRules.remove(id)
        persist()
    }

    func setEnabled(_ id: UUID, _ enabled: Bool, recheck: (() -> Void)? = nil) {
        loadIfNeeded()
        guard !archiveLocked, let index = state.rules.firstIndex(where: { $0.id == id }),
              state.rules[index].enabled != enabled else { return }
        state.rules[index].enabled = enabled
        skipped[id] = nil
        evaluatedRules.remove(id)
        persist()
        if enabled && !state.paused && !archiveLocked { recheck?() }
    }

    /// Pauses or resumes every rule. Pausing also cancels in-flight notifications.
    // Position edits need another pass only when they change the eligible symbol set.
    func recheckCachedAlerts(positions: [Position], quotes: [String: QuoteHistory], now: Date,
                             previousPositions: [Position]? = nil, checkIntradayFromCache: () -> Void) {
        loadIfNeeded()
        if let previousPositions {
            retainRanges(positions)
            let include = state.includeWatchOnly
            guard AlertEvaluator.watchedSymbols(previousPositions, includeWatchOnly: include) !=
                    AlertEvaluator.watchedSymbols(positions, includeWatchOnly: include) else { return }
            intradayCoverage = nil
        }
        guard !state.paused, !archiveLocked else { return }
        evaluate(positions: positions, quotes: quotes, now: now)
        checkIntradayFromCache()
        checkEarnings(positions: positions, quotes: quotes, now: now)
    }

    func setPaused(_ paused: Bool) {
        loadIfNeeded()
        if paused { stopRanges(); stopDelivery(); skipped = [:]; evaluatedRules = []; lastEvaluated = nil }
        intradayCoverage = nil
        state.paused = paused
        persist()
    }

    func setIncludeWatchOnly(_ include: Bool) {
        loadIfNeeded()
        intradayCoverage = nil
        if include != state.includeWatchOnly {
            stopRanges()
            skipped = [:]
            evaluatedRules = []
            lastEvaluated = nil
        }
        state.includeWatchOnly = include
        persist()
    }

    func setNotificationDetails(_ details: Bool) {
        loadIfNeeded()
        if state.notificationDetails && !details { cancelSubmissions() }
        state.notificationDetails = details
        persist()
    }

    func setQuietHours(_ quiet: QuietHours) {
        loadIfNeeded()
        state.quietHours = quiet
        persist()
    }

    @ObservationIgnored private var upcoming: [EarningsEvent] = []

    func setEarningsAlerts(_ enabled: Bool) {
        loadIfNeeded()
        guard !archiveLocked, state.earnings.enabled != enabled else { return }
        state.earnings.enabled = enabled
        if !enabled { upcoming = [] }
        persist()
    }

    func loadEarningsSchedule(file: URL) {
        guard state.earnings.enabled, !archiveLocked else { return }
        upcoming = []
        guard let data = try? Data(contentsOf: file), let decoded = try? EarningsCodec.decode(data) else { return }
        upcoming = decoded.events.filter { (!$0.isReported || $0.callTime != nil || $0.reportedTime != nil) && $0.source != .sample }
    }

    func checkEarnings(saved: [EarningsEvent]? = nil, newlyReported: Set<String> = [],
                       positions: [Position], quotes: [String: QuoteHistory], now: Date) {
        guard !archiveLocked, state.earnings.enabled else { return }
        if let saved { upcoming = saved.filter { (!$0.isReported || $0.callTime != nil || $0.reportedTime != nil) && $0.source != .sample } }
        guard !state.paused else { return }
        var next = state.earnings
        let watched = AlertEvaluator.watchedSymbols(positions, includeWatchOnly: state.includeWatchOnly)
        next.evaluate(saved ?? upcoming, newlyReported: newlyReported, watched: watched, quotes: quotes, now: now)
        guard next != state.earnings else { return }
        state.earnings = next
        persist()
    }

    func setNewsAlerts(_ enabled: Bool) {
        loadIfNeeded()
        guard !archiveLocked, state.headlines.enabled != enabled else { return }
        state.headlines.enabled = enabled
        persist()
    }

    func checkNews(_ events: [NewsRankedEvent], positions: [Position], now: Date) {
        loadIfNeeded()
        guard !archiveLocked, state.headlines.enabled, !state.paused else { return }
        var next = state.headlines
        let watched = AlertEvaluator.watchedSymbols(positions, includeWatchOnly: state.includeWatchOnly)
        next.evaluate(events, watched: watched, now: now)
        guard next != state.headlines else { return }
        state.headlines = next
        persist()
    }

    func setFeedWarnings(_ enabled: Bool) {
        loadIfNeeded()
        guard !archiveLocked, state.feeds.enabled != enabled else { return }
        state.feeds.enabled = enabled
        persist()
    }

    func checkFeeds(_ news: NewsState, now: Date) {
        loadIfNeeded()
        guard !archiveLocked, state.feeds.enabled, !state.paused else { return }
        let day = DayStamp.string(from: now, calendar: calendar)
        var keys = Set(state.feeds.seen)
        var additions: [FeedWarning] = []
        for source in news.sources {
            guard let run = news.failures[source.id], run.count >= 3, run.lastFailure <= now,
                  calendar.isDate(run.lastFailure, inSameDayAs: now),
                  let host = URL(string: source.url)?.host, !host.isEmpty else { continue }
            let id = source.id + "|" + day
            guard keys.insert(id).inserted else { continue }
            additions.append(FeedWarning(id: id, host: host, count: run.count, time: run.lastFailure))
        }
        guard !additions.isEmpty else { return }
        state.feeds.seen = Array((state.feeds.seen + additions.map(\.id)).suffix(AlertState.firedLimit))
        state.feeds.log = Array((additions + state.feeds.log).sorted { $0.time > $1.time }.prefix(AlertState.logLimit))
        persist()
    }

    func setResearchAlerts(_ enabled: Bool) {
        loadIfNeeded()
        guard !archiveLocked, state.research.enabled != enabled else { return }
        state.research.enabled = enabled
        state.research.baseline = [:]
        persist()
    }

    /// Clear only the affected baseline, even while delivery is paused.
    func forgetResearchBaseline(_ verdict: ResearchVerdict) {
        loadIfNeeded()
        guard !archiveLocked, state.research.enabled else { return }
        let key = ResearchAlerts.baselineKey(verdict)
        guard state.research.baseline.removeValue(forKey: key) != nil else { return }
        persist()
    }

    func checkResearch(positions: [Position], now: Date, file: URL) {
        loadIfNeeded()
        guard !archiveLocked, state.research.enabled, !state.paused,
              let data = try? Data(contentsOf: file), let decoded = try? ResearchCodec.decode(data), decoded.skipped == 0 else { return }
        let watched = AlertEvaluator.watchedSymbols(positions, includeWatchOnly: state.includeWatchOnly)
        var next = state.research
        next.evaluate(decoded.verdicts, watched: watched, now: now)
        guard next != state.research else { return }
        state.research = next
        persist()
    }

    /// Explicit user action only. `nil` marks every category and date read. Otherwise only entries whose
    /// `AlertsView.Entry.id` (category prefix included) is in `ids` change; an empty set changes nothing.
    func markRead(only ids: Set<String>? = nil) {
        loadIfNeeded()
        guard hasUnread, ids?.isEmpty != true else { return }
        func selected(_ entry: AlertsView.Entry) -> Bool { ids?.contains(entry.id) ?? true }
        var changed = false
        for index in state.earnings.log.indices where state.earnings.log[index].unread && selected(.earnings(state.earnings.log[index])) {
            state.earnings.log[index].unread = false; changed = true
        }
        for index in state.headlines.log.indices where state.headlines.log[index].unread && selected(.news(state.headlines.log[index])) {
            state.headlines.log[index].unread = false; changed = true
        }
        for index in state.feeds.log.indices where state.feeds.log[index].unread && selected(.feed(state.feeds.log[index])) {
            state.feeds.log[index].unread = false; changed = true
        }
        for index in state.research.log.indices where state.research.log[index].unread && selected(.research(state.research.log[index])) {
            state.research.log[index].unread = false; changed = true
        }
        // Price events store read as nil, matching archives written before the unread field existed.
        for index in state.log.indices where state.log[index].unread == true && selected(.price(state.log[index])) {
            state.log[index].unread = nil; changed = true
        }
        if changed { persist() }
    }

    /// Clears the visible log but keeps dedupe keys so cleared alerts do not fire again the same day.
    func clearLog() {
        loadIfNeeded()
        state.log = []
        state.research.log = []
        state.feeds.log = []
        state.headlines.log = []
        state.earnings.log = []
        persist()
    }

    /// Called only from the user's toggle. Switching on asks macOS for permission once.
    func setNotifications(_ on: Bool) async {
        loadIfNeeded()
        guard on else {
            stopDelivery()
            state.notificationsOn = false
            submissionFailed = false
            permissionDenied = false
            persist()
            return
        }
        let request = UUID()
        authorizationRequest = request
        let granted = await notifier.authorize()
        guard authorizationRequest == request else { return }
        authorizationRequest = nil
        guard !Task.isCancelled else { return }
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
        if kind.isBreakout { return kind.title(chinese) }
        if kind.isPercent { return kind.title(chinese) + " " + formatted(threshold) + "%" }
        return kind.title(chinese) + " " + formatted(threshold) + (currency.map { " " + $0 } ?? "")
    }

    /// Notification text used when details are off: no symbol, price or rule leaves the app.
    nonisolated static func genericTitle(chinese: Bool) -> String {
        chinese ? "Sidegleam 新的价格提醒" : "Sidegleam: new price alert"
    }

    nonisolated static func genericBody(chinese: Bool) -> String {
        chinese ? "打开 Sidegleam 个人空间的提醒页查看详情。" : "Open Alerts in the Sidegleam Personal workspace for details."
    }

    nonisolated static func title(_ event: AlertEvent, chinese: Bool) -> String {
        chinese ? "Sidegleam 价格提醒：\(event.symbol)" : "Sidegleam price alert: \(event.symbol)"
    }

    nonisolated static func condition(_ event: AlertEvent, chinese: Bool) -> String {
        guard event.tradeTime != nil else {
            return describe(kind: event.kind, threshold: event.threshold, currency: event.currency, chinese: chinese)
        }
        switch event.kind {
        case .yearHigh: return chinese ? "年内新高" : "New YTD high"
        case .yearLow: return chinese ? "年内新低" : "New YTD low"
        case .dailyGain: return (chinese ? "涨幅 ≥ " : "Gain ≥ ") + formatted(event.threshold) + "%"
        case .dailyLoss: return (chinese ? "跌幅 ≥ " : "Loss ≥ ") + formatted(event.threshold) + "%"
        default: return event.kind.title(chinese)
        }
    }

    nonisolated static func body(_ event: AlertEvent, chinese: Bool) -> String {
        let rule = describe(kind: event.kind, threshold: event.threshold, currency: event.currency, chinese: chinese)
        let move = (event.percent >= 0 ? "+" : "") + formatted(event.percent) + "%"
        let close = formatted(event.close) + " " + event.currency
        if event.tradeTime != nil, event.kind.isBreakout, let level = event.level, let sessions = event.sessions {
            let high = event.kind == .yearHigh
            return chinese ? "盘中年内新\(high ? "高" : "低") · \(event.day) 成交 \(close)，此前 \(sessions) 日极值 \(formatted(level))。"
                : "Intraday YTD \(high ? "high" : "low") · \(event.day) trade \(close), prior \(sessions)-session extreme \(formatted(level))."
        }
        if event.tradeTime != nil {
            return chinese ? "盘中 · \(event.day) 成交 \(close)，较昨收 \(move)。" : "Regular session · \(event.day) trade \(close), \(move) from previous close."
        }
        if event.kind.isBreakout, let level = event.level, let sessions = event.sessions {
            let prior = formatted(level) + " " + event.currency
            let high = event.kind == .yearHigh
            return chinese
                ? "\(rule)。\(event.day) 收盘 \(close)（\(move)），此前\(high ? "高点" : "低点") \(prior)（\(sessions) 个交易日）。"
                : "\(rule). Close \(close) on \(event.day) (\(move)), prior \(high ? "high" : "low") \(prior) over \(sessions) sessions."
        }
        return chinese
            ? "\(rule)。\(event.day) 收盘 \(close)（\(move)）。"
            : "\(rule). Close \(close) on \(event.day) (\(move))."
    }
}
