import Foundation
import Observation

/// Local JSON persistence for Personal news, alerts and company snapshots.
struct NewsPersistence: Sendable {
    let fileURL: URL

    static func live() -> NewsPersistence {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return NewsPersistence(fileURL: base.appendingPathComponent("Sidegleam/News/news.json"))
    }

    func load(requireExisting: Bool = false) throws -> NewsState {
        if !requireExisting && !FileManager.default.fileExists(atPath: fileURL.path) { return NewsState() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(NewsState.self, from: Data(contentsOf: fileURL))
    }

    func save(_ state: NewsState) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(state).write(to: fileURL, options: [.atomic])
    }
}

enum NewsRankPhase: Equatable, Sendable {
    case idle
    case preview(NewsRankRequest)
    case sending(NewsRankRequest)
    case done(events: Int, stories: Int)
    case failed(String)
}

enum NewsSourceStatus: Equatable, Sendable {
    case idle
    case loading
    case ok(Date)
    case failed(NewsFeedError)
}

@MainActor
@Observable
final class NewsStore {
    let overviewArchive: NewsOverviewArchive
    let briefArchive: NewsOverviewArchive
    let savedEvents: NewsSavedEvents
    private(set) var dailyPlan: DailyOverviewPlan?
    private(set) var dailyStatus: DailyOverviewStatus = .off
    @ObservationIgnored private var dailyTask: Task<Void, Never>?
    @ObservationIgnored private var dailyAttempts = Set<String>()
    @ObservationIgnored private let personalAccess: @MainActor () -> Bool
    private(set) var state = NewsState()
    private(set) var status: [String: NewsSourceStatus] = [:]
    private(set) var isRefreshing = false
    private(set) var loaded = false
    private(set) var invalidArchive = false
    private(set) var pendingWrite = false
    private(set) var bookmarkRolledBack = false
    var storageError: String?

    /// Session-only auto-refresh. Never persisted, so a new launch never fetches on its own.
    private(set) var autoRefresh = false
    private(set) var nextScheduledRefresh: Date?
    /// True while the due time has passed but the quiet period (01:00–07:00, all markets closed) holds the refresh.
    /// The due time is kept, so the next poll or wake refreshes once a market opens or at 07:00.
    private(set) var scheduledQuiet = false
    private(set) var rankPhase: NewsRankPhase = .idle
    private(set) var previewLanguage: Bool?
    private var automaticPreviewID: String?
    struct DeferredRanking {
        let request: NewsRankRequest
        let chinese: Bool
        let sources: Set<String>
        let start: Date
        var isBackup = false
        var duration: TimeInterval = 3600
        /// Scheduled session batches may include displaced stories from their feeds; a reviewed one-off send may not.
        var includesDisplaced = false
        var deadline: Date { start + duration }
    }
    private(set) var deferredRanking: DeferredRanking?

    struct RankingScope: Equatable {
        let sources: [NewsSource]
        let settings: NewsAISettings
        let chinese: Bool
        var ids: Set<String> { Set(sources.map(\.id)) }
        let fallback: String?
        let backupEndpoint: String?
        var backupSettings: NewsAISettings? {
            guard let fallback, let url = try? NewsAISettings.validatedEndpoint(backupEndpoint ?? settings.endpoint) else { return nil }
            return NewsAISettings(enabled: true, endpoint: url.absoluteString, model: fallback)
        }
        var validFallback: Bool {
            guard let fallback else { return backupEndpoint == nil }
            guard let backupSettings, let primary = try? NewsAISettings.validatedEndpoint(settings.endpoint) else { return false }
            return !fallback.isEmpty && fallback.utf8.count <= 256 && fallback.rangeOfCharacter(from: .controlCharacters) == nil
                && (backupSettings.endpoint != primary.absoluteString || fallback != settings.model.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        init(sources: [NewsSource], settings: NewsAISettings, chinese: Bool, fallback: String? = nil, backupEndpoint: String? = nil) {
            self.backupEndpoint = backupEndpoint
            self.fallback = fallback?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.sources = sources
            self.settings = settings
            self.chinese = chinese
        }

        init(source: NewsSource, settings: NewsAISettings, chinese: Bool) {
            self.init(sources: [source], settings: settings, chinese: chinese)
        }
    }
    struct RankingSession {
        let scope: RankingScope
        let start: Date
        let baseline: Set<String>
        var remaining = 3
        var deadline: Date { start + 10800 }
    }
    private(set) var rankingSession: RankingSession?

    enum BackupKeyError: Error { case unavailable, invalid }

    func saveBackupKey(_ input: String, reviewed: RankingScope,
                       write: (String, String) throws -> Void = { try Vault.save($0, for: $1) }) throws {
        guard loaded, personalAccess(), !invalidArchive, rankingSession == nil, state.ai.enabled,
              state.ai == reviewed.settings else { throw BackupKeyError.unavailable }
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard reviewed.validFallback, let backup = reviewed.backupSettings,
              let url = try? NewsAISettings.validatedEndpoint(backup.endpoint),
              let primary = try? NewsAISettings.validatedEndpoint(state.ai.endpoint),
              url.absoluteString != primary.absoluteString, !key.isEmpty,
              key.rangeOfCharacter(from: .controlCharacters) == nil else { throw BackupKeyError.invalid }
        try write(key, NewsAISettings.account(for: url))
    }

    @discardableResult func startRankingSession(_ scope: RankingScope) -> Bool {
        guard personalAccess(), loaded, !invalidArchive, storageError == nil, autoRefresh, !isRefreshing,
              rankingSession == nil, previewLanguage == nil, activeBatch == nil, deferredRanking == nil,
              scope.validFallback, (1...4).contains(scope.sources.count), scope.ids.count == scope.sources.count,
              scope.sources.allSatisfy({ state.sources.contains($0) && state.cache[$0.id] != nil }),
              state.ai == scope.settings, state.ai.enabled, (try? NewsAISettings.validatedEndpoint(state.ai.endpoint)) != nil,
              !state.ai.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch rankPhase { case .idle, .done: break; default: return false }
        let ids = scope.ids
        let baseline = Set(candidates.filter { ids.contains($0.sourceID) }.map(\.id))
        rankingSession = RankingSession(scope: scope, start: now(), baseline: baseline)
        return true
    }

    func stopRankingSession() {
        guard rankingSession != nil else { return }
        rankingSession = nil
        cancelRanking()
    }

    private func rankScheduledStories(_ successful: Set<String>) {
        guard var plan = rankingSession, activeBatch == nil else { return }
        let scope = plan.scope, stamp = now()
        guard personalAccess(), autoRefresh, storageError == nil, state.ai == scope.settings,
              (plan.start..<plan.deadline).contains(stamp), plan.remaining > 0,
              scope.ids.isSubset(of: successful), scope.sources.allSatisfy({ reviewed in
                  state.cache[reviewed.id] != nil && sources.contains {
                      $0.id == reviewed.id && $0.url == reviewed.url && $0.trackUpdates == reviewed.trackUpdates
                  }
              }) else {
            stopRankingSession()
            return
        }
        // Current and displaced stories of the selected feeds: unsent arrivals pushed out by a later fetch stay eligible.
        let ids = scope.ids
        let fresh = candidates.filter {
            ids.contains($0.sourceID) && !plan.baseline.contains($0.id) && ($0.discoveredAt ?? .distantPast) > plan.start
        }
        let batch = NewsRankPlanner.candidates(from: NewsRankPlanner.windowed(fresh, at: stamp), excluding: settledOrInFlight)
        guard !batch.isEmpty else { return }
        do {
            let request = try NewsRankRequest.make(batchID: "rank-" + UUID().uuidString, items: batch,
                                                   settings: scope.settings, chinese: scope.chinese)
            plan.remaining -= 1
            rankingSession = plan
            rankPhase = .preview(request)
            let approval = DeferredRanking(request: request, chinese: scope.chinese, sources: Set(batch.map(\.sourceID)), start: plan.start,
                                           duration: 10800, includesDisplaced: true)
            sendRanking(request, chinese: scope.chinese, deferred: approval)
            if !isRanking { stopRankingSession() }
        } catch {
            stopRankingSession()
            rankPhase = .failed(error.localizedDescription)
        }
    }

    private func liveRankingSources(_ request: NewsRankRequest, chinese: Bool) -> Set<String>? {
        let stories = retryScope.matching(request.members)
        guard stories.count == request.members.count,
              stories.allSatisfy({ item(id: $0.id) == $0 }),
              (try? NewsRankRequest.make(batchID: request.batchID, items: stories, settings: state.ai, chinese: chinese)) == request else { return nil }
        return Set(stories.map(\.sourceID))
    }

    @discardableResult func deferRanking(_ request: NewsRankRequest, chinese: Bool) -> Bool {
        guard personalAccess(), loaded, !invalidArchive, storageError == nil, !isRefreshing,
              deferredRanking == nil, state.ai.enabled, rankPhase == .preview(request),
              let sources = liveRankingSources(request, chinese: chinese) else { return false }
        deferredRanking = DeferredRanking(request: request, chinese: chinese, sources: sources, start: now())
        return true
    }

    private enum DeferredStop: String, Error {
        case expired, access, storage, coverage, changed

        func message(chinese: Bool) -> String {
            let reason: String
            switch self {
            case .expired: reason = chinese ? "授权已过期或系统时间发生变化" : "Authorization expired or the clock changed"
            case .access: reason = chinese ? "个人会话授权已撤销" : "Personal access was revoked"
            case .storage: reason = chinese ? "新闻归档未能保存" : "The news archive could not be saved"
            case .coverage: reason = chinese ? "本轮未成功刷新全部相关来源" : "Some required feeds were not refreshed successfully"
            case .changed: reason = chinese ? "原稿已移出订阅或请求已变化" : "A story left the feed or the request changed"
            }
            return reason + (chinese ? "，未发送。请重新预览。" : ". Nothing sent. Preview again.")
        }
    }

    private func validateDeferred(_ plan: DeferredRanking) throws(DeferredStop) {
        guard personalAccess() else { throw DeferredStop.access }
        guard (plan.start..<plan.deadline).contains(now()) else { throw DeferredStop.expired }
        guard storageError == nil, !invalidArchive else { throw DeferredStop.storage }
        // The sending journal entry reserves these IDs, so inspect live snapshots directly.
        let stamp = now()
        let stories = plan.request.members.compactMap { member in
            item(id: member.itemID) ?? (plan.includesDisplaced
                ? state.pending.first(where: { $0.id == member.itemID && !pendingExpired($0, at: stamp) }) : nil)
        }
        // Session batches also carry displaced stories, so recheck the live session, its feeds, baseline and start.
        if plan.includesDisplaced {
            guard let session = rankingSession, session.start == plan.start, plan.sources.isSubset(of: session.scope.ids),
                  stories.allSatisfy({ !session.baseline.contains($0.id) && ($0.discoveredAt ?? .distantPast) > session.start })
            else { throw DeferredStop.changed }
        }
        var settings = state.ai
        if plan.isBackup {
            guard let backup = rankingSession?.scope.backupSettings else { throw DeferredStop.changed }
            settings = backup
        }
        guard state.ai.enabled, Set(stories.map(\.sourceID)) == plan.sources,
              (try? NewsRankRequest.make(batchID: plan.request.batchID, items: stories, settings: settings,
                                         chinese: plan.chinese)) == plan.request else { throw DeferredStop.changed }
    }

    func expireDeferredRanking() {
        if let plan = rankingSession, !personalAccess() || !(plan.start..<plan.deadline).contains(now()) || storageError != nil { stopRankingSession() }
        guard let plan = deferredRanking else { return }
        let reason: DeferredStop = personalAccess() ? .expired : .access
        if reason == .access || !(plan.start..<plan.deadline).contains(now()) {
            deferredRanking = nil
            rankPhase = .failed(reason.message(chinese: plan.chinese))
        }
    }

    private func finishDeferredRanking(_ successful: Set<String>) {
        guard let plan = deferredRanking else { previewAfterRefresh(successful); return }
        deferredRanking = nil
        guard rankPhase == .preview(plan.request) else { return }
        do throws(DeferredStop) {
            try validateDeferred(plan)
            guard plan.sources.isSubset(of: successful) else { throw DeferredStop.coverage }
        } catch {
            rankPhase = .failed(error.message(chinese: plan.chinese))
            return
        }
        sendRanking(plan.request, chinese: plan.chinese, deferred: plan)
    }

    var hasAutomaticPreview: Bool {
        if case .preview(let request) = rankPhase { return request.batchID == automaticPreviewID }
        return false
    }

    func setRefreshPreview(_ enabled: Bool, chinese: Bool) {
        if enabled { stopRankingSession() }
        if hasAutomaticPreview { deferredRanking = nil; rankPhase = .idle }
        automaticPreviewID = nil
        previewLanguage = enabled && loaded && personalAccess() && !invalidArchive && state.ai.enabled ? chinese : nil
    }

    private func previewAfterRefresh(_ successful: Set<String>) {
        guard let chinese = previewLanguage, personalAccess(), state.ai.enabled, storageError == nil,
              !successful.isEmpty, activeBatch == nil else { return }
        switch rankPhase {
        case .idle, .done: break
        case .preview, .sending, .failed: return
        }
        let input = candidates.filter { successful.contains($0.sourceID) }
        let batch = NewsRankPlanner.candidates(from: NewsRankPlanner.windowed(input, at: now()), excluding: settledOrInFlight)
        guard !batch.isEmpty else { return }
        preview(batch, chinese: chinese)
        if case .preview(let request) = rankPhase { automaticPreviewID = request.batchID }
    }

    @ObservationIgnored private let persistence: NewsPersistence
    @ObservationIgnored private let client: WebClient
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let readKey: @Sendable (URL) throws -> String?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var timerTask: Task<Void, Never>?
    @ObservationIgnored private var rankTask: Task<Void, Never>?
    @ObservationIgnored private var activeBatch: String?

    init(persistence: NewsPersistence, client: WebClient, now: @escaping @Sendable () -> Date = { Date() },
         calendar: Calendar = .autoupdatingCurrent,
         personalAccess: @escaping @MainActor () -> Bool = { WorkspaceAccess.shared.enabled },
         readKey: @escaping @Sendable (URL) throws -> String? = { try Vault.read(NewsAISettings.account(for: $0)) }) {
        self.personalAccess = personalAccess
        self.persistence = persistence
        savedEvents = NewsSavedEvents(newsURL: persistence.fileURL)
        overviewArchive = NewsOverviewArchive(newsURL: persistence.fileURL)
        briefArchive = NewsOverviewArchive(newsURL: persistence.fileURL, briefs: true)
        self.client = client
        self.now = now
        self.calendar = calendar
        self.readKey = readKey
    }

    static func live() -> NewsStore {
        NewsStore(persistence: .live(), client: .live)
    }

    var sources: [NewsSource] { state.sources }
    var saved: [SavedNewsItem] { state.saved.sorted { $0.savedAt > $1.savedAt } }
    var aiSettings: NewsAISettings { state.ai }

    /// Read the cache without starting a session or recovering a ranking journal.
    func companyStories() -> [NewsItem]? { companyNews()?.items }

    func companyNews() -> (items: [NewsItem], events: [NewsRankedEvent])? {
        guard !invalidArchive, let snapshot = loaded ? state : (try? persistence.load()) else { return nil }
        return (snapshot.sources.flatMap { snapshot.cache[$0.id]?.items ?? [] }, snapshot.ranking.events)
    }

    /// All cached stories, newest first; undated stories keep feed order after dated ones.
    func items(for sourceID: String?) -> [NewsItem] {
        let ids = sourceID.map { [$0] } ?? state.sources.map(\.id)
        let all = ids.flatMap { state.cache[$0]?.items ?? [] }
        return all.enumerated().sorted { lhs, rhs in
            switch (lhs.element.published, rhs.element.published) {
            case let (l?, r?): return l == r ? lhs.offset < rhs.offset : l > r
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    func item(id: String) -> NewsItem? {
        for snapshot in state.cache.values {
            if let found = snapshot.items.first(where: { $0.id == id }) { return found }
        }
        return nil
    }

    func isSaved(_ id: String) -> Bool { state.saved.contains { $0.id == id } }

    func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        savedEvents.reload()
        do { state = try persistence.load() } catch { invalidArchive = true; storageError = error.localizedDescription; return }
        prunePending()
        let loadedItems = candidates
        state.ranking.reconcileIdentities(loadedItems)
        recoverJournal()
        overviewArchive.reload()
    }

    /// A failed load may only be retried by reading an existing, repaired file.
    @discardableResult func retryPersistence() -> Bool {
        guard loaded, storageError != nil else { return false }
        if invalidArchive {
            guard state == NewsState(), !isRefreshing, !isRanking else { return false }
            do {
                state = try persistence.load(requireExisting: true)
            } catch {
                storageError = error.localizedDescription
                return false
            }
            invalidArchive = false
            storageError = nil
            prunePending()
            let restored = candidates
            state.ranking.reconcileIdentities(restored)
            recoverJournal()
        } else {
            guard pendingWrite else { return false }
            persist()
        }
        return storageError == nil
    }

    @discardableResult
    func addSource(_ raw: String) throws -> NewsSource {
        guard !invalidArchive else { throw CocoaError(.fileReadCorruptFile) }
        let url = try NewsSource.validatedFeedURL(raw)
        if let existing = state.sources.first(where: { $0.url == url.absoluteString }) { return existing }
        let source = NewsSource(id: UUID().uuidString, url: url.absoluteString, title: nil, addedAt: now())
        state.sources.append(source)
        status[source.id] = .idle
        persist()
        return source
    }

    /// Adds several feed addresses with a single write. The whole batch is validated before anything changes. Addresses already
    /// subscribed or repeated in the batch are skipped, so an all-duplicate batch returns no sources and writes nothing.
    /// A failed write throws the original error and leaves the sources unchanged.
    @discardableResult
    func addSources(_ raws: [String]) throws -> [NewsSource] {
        guard !invalidArchive else { throw CocoaError(.fileReadCorruptFile) }
        let urls = try raws.map { try NewsSource.validatedFeedURL($0).absoluteString }
        var known = Set(state.sources.map(\.url))
        let stamp = now()
        let added = urls.filter { known.insert($0).inserted }.map { NewsSource(id: UUID().uuidString, url: $0, title: nil, addedAt: stamp) }
        guard !added.isEmpty else { return [] }
        var next = state
        next.sources += added
        try persistence.save(next)
        state = next
        pendingWrite = false
        storageError = nil
        for source in added { status[source.id] = .idle }
        return added
    }

    func setTrackUpdates(_ enabled: Bool, sourceID: String) {
        guard loaded, !invalidArchive, !isRefreshing,
              let index = state.sources.firstIndex(where: { $0.id == sourceID }) else { return }
        if rankingSession?.scope.ids.contains(sourceID) == true { stopRankingSession() }
        state.sources[index].trackUpdates = enabled ? true : nil
        persist()
    }

    func removeSource(_ id: String) {
        state.sources.removeAll { $0.id == id }
        state.cache[id] = nil
        state.failures[id] = nil
        state.capacityDrops[id] = nil
        state.pending.removeAll { $0.sourceID == id }
        cancelRanking()
        status[id] = nil
        persist()
    }

    func toggleSaved(_ item: NewsItem) {
        if let prior = savedItem(NewsRankedMember(item: item)) { _ = removeSaved(prior) }
        else { saveStory(NewsRankedMember(item: item)) }
    }

    @discardableResult
    func saveEventBrief(_ text: String, request: NewsSummaryRequest, articles: NewsArticleSelection, chinese: Bool) -> Bool {
        guard personalAccess(), loaded, !invalidArchive, let event = event(id: request.itemID) else { return false }
        let latest = NewsEventBrief(event: event, settings: aiSettings, chinese: chinese, articles: articles,
                                    cached: { item(id: $0) })
        guard (try? latest.request()) == request else { return false }
        return briefArchive.saveBrief(text, request: request, event: event, evidence: NewsBriefEvidence(latest.reports))
    }

    func searchBrief(_ search: NewsBriefSearch, current: NewsEventBrief?) async throws -> NewsBriefSearch.Result {
        try Task.checkCancellation()
        guard personalAccess(), current == search.reviewed, aiSettings == search.reviewed.settings,
              event(id: search.request.itemID) != nil,
              let key = try readKey(search.request.endpoint)?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            throw NewsSummaryError.missingKey
        }
        let (data, response) = try await client.send(search.request.urlRequest(apiKey: key))
        try Task.checkCancellation()
        guard personalAccess(), response.url == search.request.endpoint, aiSettings == search.reviewed.settings else { throw NewsSummaryError.invalidReply }
        return try NewsBriefSearch.Result(data, status: response.statusCode)
    }

    func saveSearchBrief(_ result: NewsBriefSearch.Result, search: NewsBriefSearch, current: NewsEventBrief?) -> Bool {
        guard personalAccess(), loaded, !invalidArchive, current == search.reviewed,
              aiSettings == search.reviewed.settings, let event = event(id: search.request.itemID),
              event.snapshotDigest == search.reviewed.eventDigest else { return false }
        return briefArchive.saveBrief(result.source, request: search.request, event: event, evidence: NewsBriefEvidence(search.reviewed.reports),
                                      searchCitations: result.citations)
    }

    func overviewController() -> NewsSummaryController {
        NewsSummaryController(client: client, readKey: readKey)
    }

    /// Send gate for the single-story summary. Acts only while the controller still previews exactly this request, so a
    /// stale button cannot clear a newer preview. Rebuilds the request from the latest cached story and settings in the
    /// current language; any mismatch, lost access or unreadable archive replaces the preview without reading the key or sending.
    func sendStorySummary(_ request: NewsSummaryRequest, controller: NewsSummaryController, chinese: Bool) {
        guard controller.phase == .preview(request) else { return }
        guard personalAccess(), loaded, !invalidArchive, aiSettings.enabled, let item = item(id: request.itemID),
              (try? NewsSummaryRequest.make(item: item, settings: aiSettings, chinese: chinese)) == request else {
            controller.phase = .failed(chinese ? "报道、语言或设置已变化，请重新预览。" : "Story, language or settings changed. Preview again.")
            return
        }
        controller.send(request, chinese: chinese)
    }

    func savedItem(_ id: String) -> SavedNewsItem? { state.saved.first { $0.id == id } }

    func savedItem(_ member: NewsRankedMember) -> SavedNewsItem? {
        state.saved.first { $0.matches(member) }
    }

    /// A feed cache entry may be evicted or replaced independently of the ranked snapshot.
    func rankedMatches(for saved: SavedNewsItem) -> [NewsRankedEvent] {
        guard savedItem(saved.id) == saved else { return [] }
        let events = state.ranking.events
        let counts = Dictionary(grouping: events, by: \.id)
        return events.filter { event in
            counts[event.id]?.count == 1 && event.members.contains(where: saved.matches)
        }.sorted { lhs, rhs in
            lhs.rankedAt == rhs.rankedAt ? lhs.id < rhs.id : lhs.rankedAt > rhs.rankedAt
        }
    }

    func alertTarget(_ alert: NewsAlert, ranked: [NewsRankedEvent]) -> NewsAlert.Target? {
        alert.target(ranked: ranked, saved: savedEvents.failure == .invalid ? [] : savedEvents.entries)
    }

    func savedGroups(for saved: SavedNewsItem) -> [NewsSavedEvents.Entry] {
        guard savedItem(saved.id) == saved, savedEvents.failure != .invalid else { return [] }
        return savedEvents.entries.filter { group in
            group.event.members.contains(where: saved.matchesArchived)
        }
    }

    func archivedBookmark(_ member: NewsRankedMember) -> SavedNewsItem? {
        savedItem(member) ?? state.saved.first { $0.matchesArchived(member) }
    }

    func archivedReading(_ member: NewsRankedMember) -> SavedReading {
        guard let item = item(id: member.itemID) else { return .missing }
        let metadata = SavedNewsItem(item: item, savedAt: .distantPast)
        return metadata.matchesArchived(member) ? .cached(item) : .changed
    }

    enum SavedReading: Equatable {
        case cached(NewsItem), changed, missing
    }

    func savedReading(_ saved: SavedNewsItem) -> SavedReading {
        guard let item = item(id: saved.storyID) else { return .missing }
        return saved.matches(NewsRankedMember(item: item)) ? .cached(item) : .changed
    }

    func saveStory(_ member: NewsRankedMember) {
        guard savedItem(member) == nil else { return }
        let rowID = isSaved(member.itemID) ? "bookmark-" + UUID().uuidString : nil
        _ = commitSaved(state.saved + [SavedNewsItem(member: member, savedAt: now(), rowID: rowID)])
    }

    func removeSaved(_ reviewed: SavedNewsItem) -> Bool {
        guard savedItem(reviewed.id) == reviewed else { return false }
        return commitSaved(state.saved.filter { $0.id != reviewed.id })
    }

    private func commitSaved(_ saved: [SavedNewsItem]) -> Bool {
        guard loaded, !invalidArchive else { return false }
        var next = state
        next.saved = saved
        do {
            try persistence.save(next)
            state = next
            pendingWrite = false
            bookmarkRolledBack = false
            storageError = nil
            return true
        } catch {
            bookmarkRolledBack = true
            storageError = error.localizedDescription
            return false
        }
    }

    func updateAISettings(_ settings: NewsAISettings) {
        guard !invalidArchive, settings != state.ai else { return }
        setRefreshPreview(false, chinese: false)
        cancelRanking()
        stopDailyOverview()
        state.ai = settings
        persist()
    }

    /// Enabled work that `updateAISettings(settings)` would stop right now, in display order. Read-only: it starts,
    /// stops or sends nothing. Empty when the call would be a no-op. Feed refresh and session auto-refresh never stop.
    enum AISettingsStop: Equatable, Sendable {
        /// The authorized automatic ranking session (it sends scheduled batches).
        case automaticRanking
        /// Preview after refresh: builds local batches only and sends nothing.
        case refreshPreview
        /// A ranking request currently being sent.
        case rankingSend
        /// A ranking preview awaiting review.
        case rankingPreview
        /// A reviewed batch authorized to send once after the next refresh.
        case deferredRanking
        /// The authorized daily overview, sending after this local hour.
        case dailyOverview(hour: Int)
    }

    func aiSettingsStops(for settings: NewsAISettings) -> [AISettingsStop] {
        guard !invalidArchive, settings != state.ai else { return [] }
        var stops: [AISettingsStop] = []
        if rankingSession != nil { stops.append(.automaticRanking) }
        if previewLanguage != nil { stops.append(.refreshPreview) }
        switch rankPhase {
        case .sending: stops.append(.rankingSend)
        case .preview where deferredRanking == nil: stops.append(.rankingPreview)
        default: break
        }
        if deferredRanking != nil { stops.append(.deferredRanking) }
        if let dailyPlan { stops.append(.dailyOverview(hour: dailyPlan.hour)) }
        return stops
    }

    struct FeedRetry: Equatable {
        let warning: FeedWarning
        let source: NewsSource
        let count: Int
        let lastFailure: Date
    }

    func retryTarget(_ warning: FeedWarning) -> FeedRetry? {
        let date = now()
        let day = DayStamp.string(from: warning.time, calendar: calendar)
        guard loaded, !invalidArchive, storageError == nil, warning.count >= 3,
              warning.time <= date, calendar.isDate(warning.time, inSameDayAs: date),
              let source = sources.first(where: { $0.id + "|" + day == warning.id }),
              let url = try? NewsSource.validatedFeedURL(source.url), url.host == warning.host,
              let run = state.failures[source.id], run.count >= 3,
              run.lastFailure >= warning.time, run.lastFailure <= date else { return nil }
        return FeedRetry(warning: warning, source: source, count: run.count, lastFailure: run.lastFailure)
    }

    @discardableResult func retryFeed(_ reviewed: FeedRetry) -> Bool {
        guard personalAccess(), !isRefreshing, retryTarget(reviewed.warning) == reviewed else { return false }
        refresh(only: reviewed.source.id)
        return isRefreshing
    }

    /// Manual refresh. Failures keep the last good cache for that source.
    func refresh(only sourceID: String? = nil) { beginRefresh(only: sourceID, scheduled: false) }

    private func beginRefresh(only sourceID: String?, scheduled: Bool) {
        guard !isRefreshing else { return }
        let targets = state.sources.filter { sourceID == nil || $0.id == sourceID }
        guard !targets.isEmpty, !invalidArchive else { return }
        // Preserve the prior batch before another refresh can displace its cache.
        guard !pendingWrite || retryPersistence() else { return }
        isRefreshing = true
        // Only a full batch that is allowed to start records its start time; it is written when the batch ends uncancelled.
        let fullStart: Date? = sourceID == nil ? now() : nil
        // A started manual full refresh restarts the session pacing from now, like the legacy full run;
        // single-source retries and scheduled runs (already rescheduled by the tick) leave the due time alone.
        if !scheduled, let fullStart, autoRefresh {
            nextScheduledRefresh = NewsMarketHours.nextRun(after: fullStart, settings: state.schedule, calendar: calendar)
            setScheduledQuiet(false)
        }
        for source in targets { status[source.id] = .loading }
        let fetcher = NewsFeedFetcher(client: client)
        let limit = Self.refreshConcurrency
        refreshTask = Task { [weak self] in
            var successful = Set<String>()
            let fetch: @Sendable (NewsSource) async -> (NewsSource, Result<ParsedFeed, NewsFeedError>?) = { source in
                do { return (source, .success(try await fetcher.fetch(source))) }
                catch let error as NewsFeedError { return (source, .failure(error)) }
                catch is CancellationError { return (source, nil) }
                catch { return (source, .failure(.transport(error.localizedDescription))) }
            }
            await withTaskGroup(of: (NewsSource, Result<ParsedFeed, NewsFeedError>?).self) { group in
                // At most `limit` requests are in flight; each finished source starts the next queued one still subscribed.
                var queue = targets.makeIterator()
                var inFlight = 0
                while !Task.isCancelled {
                    while inFlight < limit, let source = queue.next() {
                        guard self?.sources.contains(where: { $0.id == source.id }) == true else { continue }
                        group.addTask { await fetch(source) }
                        inFlight += 1
                    }
                    guard let finished = await group.next() else { break }
                    let (source, result) = finished
                    inFlight -= 1
                    guard !Task.isCancelled else { return }
                    self?.apply(result, for: source)
                    if case .success? = result { successful.insert(source.id) }
                }
            }
            if !Task.isCancelled {
                self?.finishRefresh(fullAttempt: fullStart)
                if scheduled, self?.rankingSession != nil { self?.rankScheduledStories(successful) }
                else { self?.finishDeferredRanking(successful) }
            }
        }
    }

    func cancelAll() {
        deferredRanking = nil
        refreshTask?.cancel()
        refreshTask = nil
        if isRefreshing { finishRefresh() }
    }

    /// Awaits the current refresh; used by tests.
    func waitForRefresh() async {
        await refreshTask?.value
    }

    func apply(_ result: Result<ParsedFeed, NewsFeedError>?, for source: NewsSource) {
        guard let index = state.sources.firstIndex(where: { $0.id == source.id }) else { return }
        switch result {
        case .success(let feed)?:
            let initialCutoff = state.failures.removeValue(forKey: source.id)?.recoveryCutoff
            if let title = feed.title { state.sources[index].title = title }
            let stamp = now()
            let previous = state.cache[source.id]
            let items = NewsRankPlanner.discovered(NewsFeedFetcher.items(from: feed, source: state.sources[index]),
                previous: (previous?.items ?? []) + state.pending.filter { $0.sourceID == source.id },
                lastSuccess: previous?.fetchedAt, initialCutoff: initialCutoff, at: stamp,
                trackUpdates: state.sources[index].trackUpdates == true)
            state.ranking.reconcileIdentities(items)
            if let old = state.cache[source.id] {
                var known = Set(items.map(\.id))
                let prior = old.items + state.pending
                let displaced = prior.filter { item in
                    !pendingExpired(item, at: stamp) && state.ranking.processed[item.id] == nil && known.insert(item.id).inserted
                }.sorted(by: NewsRankPlanner.newestFirst)
                for item in displaced.dropFirst(Self.displacedLimit) {
                    let count = state.capacityDrops[item.sourceID, default: 0]
                    if count < Int.max { state.capacityDrops[item.sourceID] = count + 1 }
                }
                state.pending = Array(displaced.prefix(Self.displacedLimit))
            }
            let window = NewsRankPlanner.Window(lastSuccess: previous?.fetchedAt, initialCutoff: initialCutoff, at: stamp)
            state.cache[source.id] = NewsFeedSnapshot(title: feed.title, items: items, fetchedAt: stamp,
                                                       truncatedSince: window.truncated ? window.cutoff : nil)
            status[source.id] = .ok(stamp)
        case .failure(let error)?:
            let prior = max(0, state.failures[source.id]?.count ?? 0)
            let stamp = now()
            // Failures never move the recovery start forward, including runs saved before it was recorded.
            let floor = stamp - NewsRankPlanner.Window.firstLookback
            let initial = min(state.failures[source.id]?.recoveryCutoff ?? floor, floor)
            state.failures[source.id] = FeedFailureRun(count: min(prior, 999_999) + 1, lastFailure: stamp, initialCutoff: initial)
            status[source.id] = .failed(error)
        case nil:
            status[source.id] = state.cache[source.id].map { .ok($0.fetchedAt) } ?? .idle
        }
    }

    private func finishRefresh(fullAttempt: Date? = nil) {
        isRefreshing = false
        refreshTask = nil
        if let fullAttempt { state.lastFullAttempt = fullAttempt }
        for (id, value) in status where value == .loading {
            status[id] = state.cache[id].map { .ok($0.fetchedAt) } ?? .idle
        }
        prunePending()
        pruneRanking()
        persist()
    }

    // MARK: Search

    /// Stories for a source (or all), filtered by a search query over title, snippet and source.
    func items(for sourceID: String?, matching query: String) -> [NewsItem] {
        NewsSearch.stories(items(for: sourceID), query: query)
    }

    func sources(matching query: String) -> [NewsSource] {
        NewsSearch.sources(state.sources, query: query)
    }

    // MARK: Session auto-refresh

    func updateSchedule(_ settings: NewsScheduleSettings) {
        guard !invalidArchive, settings != state.schedule else { return }
        state.schedule = settings
        if autoRefresh {
            nextScheduledRefresh = NewsMarketHours.nextRun(after: now(), settings: settings, calendar: calendar)
            setScheduledQuiet(false)
        }
        persist()
    }

    /// Turns on auto-refresh for this session. The first scheduled refresh is one interval from now;
    /// it never fetches immediately. Model requests require separate ranking authorization.
    func startAutoRefresh(pollEvery seconds: Double = 30) {
        guard !invalidArchive, !autoRefresh else { return }
        autoRefresh = true
        nextScheduledRefresh = NewsMarketHours.nextRun(after: now(), settings: state.schedule, calendar: calendar)
        setScheduledQuiet(false)
        timerTask?.cancel()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                self.scheduledTick()
            }
        }
    }

    func stopAutoRefresh() {
        stopRankingSession()
        autoRefresh = false
        nextScheduledRefresh = nil
        setScheduledQuiet(false)
        timerTask?.cancel()
        timerTask = nil
    }

    /// One timer step, also called once on system wake. Short polling instead of one long sleep keeps wall-clock
    /// pacing across sleep/wake. A due time reached in the quiet period stays due and sets `scheduledQuiet`.
    /// Returns true when a refresh was started.
    @discardableResult
    func scheduledTick() -> Bool {
        guard autoRefresh, let due = nextScheduledRefresh else { return false }
        let current = now()
        guard current >= due else { setScheduledQuiet(false); return false }
        let quiet = NewsMarketHours.isQuiet(current, calendar: calendar)
        setScheduledQuiet(quiet)
        guard !quiet else { return false }
        nextScheduledRefresh = NewsMarketHours.nextRun(after: current, settings: state.schedule, calendar: calendar)
        guard !isRefreshing, !state.sources.isEmpty else { return false }
        beginRefresh(only: nil, scheduled: true)
        return isRefreshing
    }

    /// Writes only on change, so 30-second polls do not invalidate the News view.
    private func setScheduledQuiet(_ value: Bool) {
        if scheduledQuiet != value { scheduledQuiet = value }
    }

    /// Ends the Personal session: stops the timer and cancels feed and ranking requests. State is kept.
    func stopSession() {
        setRefreshPreview(false, chinese: false)
        stopDailyOverview()
        stopAutoRefresh()
        cancelRanking()
        cancelAll()
    }

    func startDailyOverview(_ plan: DailyOverviewPlan) {
        guard dailyPlan == nil else { return }
        guard personalAccess(), loaded, !invalidArchive, storageError == nil,
              plan.valid, plan.settings == aiSettings else { dailyStatus = .failed; return }
        dailyPlan = plan
        dailyStatus = .waiting
        tickDailyOverview()
    }

    func stopDailyOverview() {
        dailyTask?.cancel()
        dailyTask = nil
        dailyPlan = nil
        dailyStatus = .off
    }

    func tickDailyOverview() {
        guard let plan = dailyPlan else { return }
        guard personalAccess(), plan.settings == aiSettings, storageError == nil else {
            stopDailyOverview(); dailyStatus = .failed; return
        }
        let date = now()
        let local = Calendar.autoupdatingCurrent
        let day = DayStamp.string(from: date, calendar: local)
        guard dailyTask == nil else { return }
        guard !dailyAttempts.contains(day) else {
            if dailyStatus != .saved && dailyStatus != .skipped { dailyStatus = .attempted }
            return
        }
        dailyStatus = .waiting
        guard local.component(.hour, from: date) >= plan.hour, rankTask == nil else { return }
        let input = NewsOverview(events: rankedEvents, settings: plan.settings, chinese: plan.chinese, now: date,
                                 includeSnippets: plan.includeSnippets, cached: { item(id: $0) })
        guard !input.events.isEmpty else { return }
        overviewArchive.reload()
        guard overviewArchive.failure == nil, let request = try? input.request() else {
            stopDailyOverview(); dailyStatus = .failed; return
        }
        if overviewArchive.entries.contains(where: { local.isDate($0.savedAt, inSameDayAs: date) }) {
            dailyAttempts.insert(day); dailyStatus = .skipped; return
        }
        guard overviewArchive.entries.count < 365 else { stopDailyOverview(); dailyStatus = .failed; return }
        dailyAttempts.insert(day)
        dailyStatus = .running
        dailyTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            do {
                guard self.personalAccess(), self.dailyPlan == plan,
                      let key = try self.readKey(request.endpoint) else { throw NewsSummaryError.missingKey }
                let text = try await request.send(apiKey: key, client: self.client)
                guard !Task.isCancelled, self.dailyPlan == plan else { return }
                let finished = self.now()
                guard self.personalAccess(), self.aiSettings == plan.settings,
                      DayStamp.string(from: finished, calendar: local) == day else { throw NewsSummaryError.invalidReply }
                self.overviewArchive.reload()
                guard self.overviewArchive.failure == nil else { throw NewsOverviewArchive.Failure.invalid }
                self.dailyTask = nil
                if self.overviewArchive.entries.contains(where: { local.isDate($0.savedAt, inSameDayAs: finished) }) {
                    self.dailyStatus = .skipped
                } else if self.overviewArchive.save(text, overview: input, at: finished) {
                    self.dailyStatus = .saved
                } else { throw NewsOverviewArchive.Failure.invalid }
            } catch {
                guard !Task.isCancelled else { return }
                self.dailyTask = nil
                self.dailyPlan = nil
                self.dailyStatus = .failed
            }
        }
    }

    func waitForDailyOverview() async { await dailyTask?.value }

    // MARK: AI ranking

    @discardableResult func saveEvent(_ reviewed: NewsRankedEvent) -> Bool {
        guard state.ranking.events.filter({ $0.id == reviewed.id }) == [reviewed] else { return false }
        return savedEvents.save(reviewed, at: now())
    }

    /// Company drawers: `changed` asks to reopen (event updated, expired or gone; entry changed), `refused` shows
    /// `savedEvents.failure` when set. Neither path starts a session, journal recovery, feed or model request.
    enum CompanyEventChange: Equatable { case done, changed, refused }

    /// Reads only the local saved-events file when News itself has not loaded yet.
    func prepareCompanyEvents() { if !loaded { savedEvents.reload() } }

    /// Saves the whole original event, re-checked against the read-only cache (`companyNews()`), never the drawer's
    /// coverage filtered to one listing.
    func saveCompanyEvent(_ reviewed: NewsRankedEvent) -> CompanyEventChange {
        guard personalAccess() else { return .refused }
        guard (0..<NewsRankingState.retention).contains(now().timeIntervalSince(reviewed.rankedAt)),
              companyNews()?.events.filter({ $0.id == reviewed.id }) == [reviewed] else { return .changed }
        return savedEvents.save(reviewed, at: now()) ? .done : .refused
    }

    /// Removes only the reviewed entry; another version with the same ID is never touched.
    func removeCompanyEvent(_ reviewed: NewsSavedEvents.Entry) -> CompanyEventChange {
        guard personalAccess() else { return .refused }
        guard savedEvents.entry(reviewed.id) == reviewed else { return .changed }
        return savedEvents.remove(reviewed) ? .done : .refused
    }

    var rankedEvents: [NewsRankedEvent] { NewsRankValidator.sorted(state.ranking.events) }
    var rankJournal: [NewsRankJournalEntry] { state.ranking.journal.enumerated()
        .sorted { $0.element.createdAt == $1.element.createdAt ? $0.offset > $1.offset : $0.element.createdAt > $1.element.createdAt }
        .map(\.element) }

    func event(id: String) -> NewsRankedEvent? { state.ranking.events.first { $0.id == id } }

    /// Story identifiers that are processed or part of a batch whose result is not settled yet.
    private var settledOrInFlight: Set<String> {
        var ids = Set(state.ranking.processed.keys)
        for entry in state.ranking.journal {
            switch entry.status {
            case .sending, .received: ids.formUnion(entry.candidateIDs)
            default: break
            }
        }
        return ids
    }

    private var candidates: [NewsItem] { candidates(at: now()) }

    private func candidates(at stamp: Date) -> [NewsItem] {
        var seen = Set<String>()
        return (items(for: nil) + state.pending.filter { !pendingExpired($0, at: stamp) }).filter { seen.insert($0.id).inserted }
    }

    static let displacedLimit = 500
    /// Feed requests in flight during one refresh; a large batch from one host is fetched a few at a time.
    static let refreshConcurrency = 6
    /// Displaced stories leave the queue seven days after discovery, matching the legacy pending retention.
    /// Stories saved before discovery times existed stay until ranked, evicted or their source is removed.
    static let pendingRetention: TimeInterval = 7 * 86400

    private func pendingExpired(_ item: NewsItem, at stamp: Date) -> Bool {
        guard let first = item.discoveredAt else { return false }
        return stamp.timeIntervalSince(first) >= Self.pendingRetention
    }

    private func prunePending() {
        let stamp = now()
        state.pending.removeAll { pendingExpired($0, at: stamp) }
    }

    var pendingBySource: [String: Int] { pendingBySource(at: now()) }

    /// Outstanding counts at a caller-supplied instant, so a view can read them with the same clock as `displacedUsage(at:)`.
    func pendingBySource(at stamp: Date) -> [String: Int] {
        let done = settledOrInFlight
        return candidates(at: stamp).reduce(into: [:]) { counts, item in
            if !done.contains(item.id) { counts[item.sourceID, default: 0] += 1 }
        }
    }

    /// Storage held by the displaced queue. `stored` is the real archive size; `expired` stories are already
    /// excluded from candidates and counts and leave storage at the next load or refresh.
    /// Stories without a discovery time never expire here.
    struct DisplacedUsage: Equatable {
        var stored: Int
        var expired: Int
        var retained: Int { stored - expired }
    }

    /// Read-only: never prunes, persists or fetches.
    func displacedUsage(at stamp: Date) -> DisplacedUsage {
        DisplacedUsage(stored: state.pending.count, expired: state.pending.count { pendingExpired($0, at: stamp) })
    }

    var pendingRankCount: Int {
        let done = settledOrInFlight
        return candidates.count { !done.contains($0.id) }
    }

    /// Builds the next batch request for review. Reads no key and sends nothing.
    func rankingBatch(windowed: Bool) -> [NewsItem] {
        let input = windowed ? NewsRankPlanner.windowed(candidates, at: now()) : candidates.sorted(by: NewsRankPlanner.newestFirst)
        return NewsRankPlanner.candidates(from: input, excluding: settledOrInFlight)
    }

    func prepareRanking(chinese: Bool, windowed: Bool = false) {
        let batch = rankingBatch(windowed: windowed)
        preview(batch, chinese: chinese)
    }

    struct RetryScope {
        let stories: [String: NewsItem]
        let unavailable: Set<String>

        func matching(_ members: [NewsRankedMember]) -> [NewsItem] {
            var seen = Set<String>()
            return members.compactMap { member in
                guard !unavailable.contains(member.itemID), let item = stories[member.itemID],
                      member.matchesSnapshot(item), seen.insert(item.id).inserted else { return nil }
                return item
            }
        }
    }

    var retryScope: RetryScope {
        RetryScope(stories: Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, $0) }), unavailable: settledOrInFlight)
    }

    /// Re-prepares a failed or rejected batch with its stories that are still cached and unprocessed.
    /// A new preview and an explicit Send are required again.
    func prepareRetry(_ entryID: String, chinese: Bool) {
        guard let entry = state.ranking.journal.first(where: { $0.id == entryID }) else { return }
        let batch = retryScope.matching(entry.members)
        preview(batch, chinese: chinese)
    }

    func prepareAlternateRetry(_ entryID: String, model: String, chinese: Bool) {
        guard let entry = state.ranking.journal.first(where: { $0.id == entryID }) else { return }
        switch entry.status { case .failed, .rejected: break; default: return }
        let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 256, name.rangeOfCharacter(from: .controlCharacters) == nil,
              name != entry.model else { return }
        preview(retryScope.matching(entry.members), chinese: chinese, alternate: name)
    }

    private func preview(_ batch: [NewsItem], chinese: Bool, alternate: String? = nil) {
        guard activeBatch == nil, !isRanking, deferredRanking == nil, rankingSession == nil else { return }
        guard state.ai.enabled else {
            rankPhase = .failed(chinese ? "请先在 AI 设置中开启。" : "Turn on AI in AI settings first.")
            return
        }
        let batchID = "rank-" + UUID().uuidString
        do {
            var settings = state.ai
            if let alternate { settings.model = alternate }
            rankPhase = .preview(try NewsRankRequest.make(batchID: batchID, items: batch, settings: settings, chinese: chinese))
        } catch let error as NewsRankError {
            rankPhase = .failed(error.message(chinese: chinese))
        } catch let error as NewsSummaryError {
            rankPhase = .failed(error.message(chinese: chinese))
        } catch let error as NewsFeedError {
            rankPhase = .failed(error.message(chinese: chinese))
        } catch {
            rankPhase = .failed(error.localizedDescription)
        }
    }

    var isRanking: Bool { if case .sending = rankPhase { return true } else { return false } }

    func sendRanking(_ request: NewsRankRequest, chinese: Bool) {
        guard deferredRanking == nil else { return }
        sendRanking(request, chinese: chinese, deferred: nil)
    }

    private func sendRanking(_ request: NewsRankRequest, chinese: Bool, deferred: DeferredRanking?) {
        guard activeBatch == nil, case .preview(let prepared) = rankPhase, prepared == request, state.ai.enabled else { return }
        let current = retryScope.matching(request.members)
        var settings = state.ai
        if deferred == nil { settings.model = prepared.model }
        if deferred?.isBackup == true {
            guard let backup = rankingSession?.scope.backupSettings else { return }
            settings = backup
        }
        guard (try? NewsRankRequest.make(batchID: request.batchID, items: current, settings: settings, chinese: chinese)) == request else {
            rankPhase = .failed(chinese ? "报道或请求已变化，请重新预览。未发送。" : "Stories or request changed. Preview again. Nothing was sent.")
            return
        }
        let stamp = now()
        state.ranking.journal.append(NewsRankJournalEntry(id: request.batchID, createdAt: stamp,
                                                          endpointHost: request.endpoint.host ?? "", model: request.model,
                                                          members: request.members, status: .sending, reply: nil, updatedAt: stamp))
        persist()
        guard storageError == nil, !invalidArchive else {
            state.ranking.journal.removeLast()
            rankPhase = .failed(chinese ? "无法保存批次，未发送。" : "Could not save the batch. Nothing was sent.")
            return
        }
        activeBatch = request.batchID
        rankPhase = .sending(request)
        let client = client
        let readKey = readKey
        rankTask = Task { [weak self] in
            guard self?.activeBatch == request.batchID, !Task.isCancelled else { return }
            defer {
                if let self, self.activeBatch == request.batchID {
                    self.activeBatch = nil
                    self.rankTask = nil
                    if let session = self.rankingSession {
                        switch self.rankPhase {
                        case .done where session.remaining > 0 && self.storageError == nil: break
                        default: self.rankingSession = nil
                        }
                    }
                }
            }
            do {
                if let deferred {
                    guard let self else { return }
                    try self.validateDeferred(deferred)
                }
                guard let key = try readKey(request.endpoint), !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw NewsSummaryError.missingKey
                }
                try Task.checkCancellation()
                if let deferred {
                    guard let self, self.activeBatch == request.batchID else { return }
                    try self.validateDeferred(deferred)
                }
                guard self?.activeBatch == request.batchID,
                      let index = self?.state.ranking.journal.firstIndex(where: { $0.id == request.batchID }) else { return }
                // Mark in memory before yielding. A crash before settlement must remain ambiguous on disk.
                self?.state.ranking.journal[index].attempted = true
                let reply = try await request.send(apiKey: key, client: client)
                guard self?.activeBatch == request.batchID else { return }
                if deferred != nil, self?.personalAccess() != true { throw CancellationError() }
                self?.receive(reply, batchID: request.batchID, chinese: chinese)
            } catch let reason as DeferredStop {
                guard self?.activeBatch == request.batchID else { return }
                self?.settle(request.batchID, .failed(reason.message(chinese: false)))
                self?.rankPhase = .failed(reason.message(chinese: chinese))
            } catch is CancellationError {
                guard self?.activeBatch == request.batchID else { return }
                self?.settle(request.batchID, .failed("cancelled"))
                self?.rankPhase = .idle
            } catch let error as NewsSummaryError {
                guard self?.activeBatch == request.batchID else { return }
                self?.settle(request.batchID, .failed(error.message(chinese: false)))
                self?.rankPhase = .failed(error.message(chinese: chinese))
                if case .http(503, _) = error, let deferred { self?.tryScheduledFallback(deferred) }
            } catch {
                guard self?.activeBatch == request.batchID else { return }
                self?.settle(request.batchID, .failed(error.localizedDescription))
                self?.rankPhase = .failed(error.localizedDescription)
            }
        }
    }

    private func tryScheduledFallback(_ original: DeferredRanking) {
        guard var session = rankingSession, session.remaining > 0, !Task.isCancelled,
              !original.isBackup, let settings = session.scope.backupSettings,
              session.scope.settings == state.ai, autoRefresh, !isRefreshing,
              state.ranking.journal.last?.id == original.request.batchID,
              state.ranking.journal.last?.attempted == true,
              (try? validateDeferred(original)) != nil else { return }
        let stories = retryScope.matching(original.request.members)
        guard let next = try? NewsRankRequest.make(batchID: "rank-" + UUID().uuidString, items: stories,
                                                   settings: settings, chinese: original.chinese),
              next.members == original.request.members, next.endpoint.absoluteString == settings.endpoint else { return }
        session.remaining -= 1
        rankingSession = session
        activeBatch = nil
        rankTask = nil
        rankPhase = .preview(next)
        let approval = DeferredRanking(request: next, chinese: original.chinese, sources: original.sources,
                                       start: original.start, isBackup: true, duration: original.duration,
                                       includesDisplaced: original.includesDisplaced)
        sendRanking(next, chinese: original.chinese, deferred: approval)
        if !isRanking { stopRankingSession() }
    }

    /// Await the primary and any authorized follow-up in tests.
    func waitForRanking() async {
        while let task = rankTask { await task.value }
    }

    func cancelRanking() {
        rankingSession = nil
        deferredRanking = nil
        if let activeBatch { settle(activeBatch, .failed("cancelled")) }
        activeBatch = nil
        rankTask?.cancel()
        rankTask = nil
        switch rankPhase {
        case .preview, .sending: rankPhase = .idle
        default: break
        }
    }

    func dismissRanking() {
        guard !isRanking else { return }
        deferredRanking = nil
        rankPhase = .idle
    }

    /// Stores the raw reply in the journal first, then validates and applies it.
    func receive(_ reply: String, batchID: String, chinese: Bool) {
        guard let index = state.ranking.journal.firstIndex(where: { $0.id == batchID }),
              case .sending = state.ranking.journal[index].status else { return }
        state.ranking.journal[index].reply = reply
        state.ranking.journal[index].status = .received
        state.ranking.journal[index].updatedAt = now()
        persist()
        replay(batchID, chinese: chinese)
    }

    /// Re-validates and applies a stored reply without any network request. Idempotent:
    /// an applied batch is never applied twice and event identifiers are never duplicated.
    func replay(_ batchID: String, chinese: Bool) {
        guard deferredRanking == nil, rankingSession == nil || activeBatch == batchID, activeBatch == nil || activeBatch == batchID else { return }
        guard let index = state.ranking.journal.firstIndex(where: { $0.id == batchID }),
              let reply = state.ranking.journal[index].reply else { return }
        if case .applied = state.ranking.journal[index].status { return }
        let entry = state.ranking.journal[index]
        let stamp = now()
        do {
            let events = try NewsRankValidator.events(from: reply, entry: entry, now: stamp)
            let known = Set(state.ranking.events.map(\.id))
            state.ranking.events.append(contentsOf: events.filter { !known.contains($0.id) })
            let current = retryScope.stories
            for member in entry.members {
                if let item = current[member.itemID], !member.matchesSnapshot(item) { continue }
                state.ranking.processed[member.itemID] = stamp
                state.ranking.processedIdentities?[member.itemID] = member.identityDigest
            }
            let snapshots = Set(entry.members)
            state.pending.removeAll { snapshots.contains(NewsRankedMember(item: $0)) }
            state.ranking.journal[index].status = .applied(events: events.count)
            state.ranking.journal[index].updatedAt = stamp
            rankPhase = .done(events: events.count, stories: entry.members.count)
        } catch let error as NewsRankError {
            state.ranking.journal[index].status = .rejected(error.message(chinese: false))
            state.ranking.journal[index].updatedAt = stamp
            rankPhase = .failed(error.message(chinese: chinese))
        } catch {
            state.ranking.journal[index].status = .rejected(error.localizedDescription)
            rankPhase = .failed(error.localizedDescription)
        }
        pruneRanking()
        persist()
    }

    private func settle(_ batchID: String, _ status: NewsRankStatus) {
        guard let index = state.ranking.journal.firstIndex(where: { $0.id == batchID }) else { return }
        if case .sending = state.ranking.journal[index].status {
            if state.ranking.journal[index].attempted == nil { state.ranking.journal[index].attempted = false }
            state.ranking.journal[index].status = status
            state.ranking.journal[index].updatedAt = now()
            persist()
        }
    }

    /// On load: a stored but unapplied reply is replayed locally; a request that was in flight when the
    /// app quit is marked interrupted. Nothing is sent.
    private func recoverJournal() {
        var changed = false
        for index in state.ranking.journal.indices {
            if case .sending = state.ranking.journal[index].status {
                state.ranking.journal[index].status = .failed("interrupted")
                changed = true
            }
        }
        let received = state.ranking.journal.filter { if case .received = $0.status { return true } else { return false } }
        for entry in received { replay(entry.id, chinese: false) }
        rankPhase = .idle
        if changed { persist() }
    }

    private func pruneRanking() {
        let cached = Set(state.cache.values.flatMap { $0.items.map(\.id) })
        state.ranking.prune(now: now(), cachedIDs: cached)
    }

    private func persist() {
        guard !invalidArchive else { return }
        do {
            try persistence.save(state)
            pendingWrite = false
            storageError = nil
        } catch {
            pendingWrite = true
            storageError = error.localizedDescription
        }
    }
}
