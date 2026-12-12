import Foundation
import Observation

/// Local JSON persistence for the News feature. Opened only after the Personal News view appears.
struct NewsPersistence: Sendable {
    let fileURL: URL

    static func live() -> NewsPersistence {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return NewsPersistence(fileURL: base.appendingPathComponent("Sidegleam/News/news.json"))
    }

    func load() throws -> NewsState {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return NewsState() }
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

enum NewsSourceStatus: Equatable, Sendable {
    case idle
    case loading
    case ok(Date)
    case failed(NewsFeedError)
}

@MainActor
@Observable
final class NewsStore {
    private(set) var state = NewsState()
    private(set) var status: [String: NewsSourceStatus] = [:]
    private(set) var isRefreshing = false
    private(set) var loaded = false
    private var invalidArchive = false
    var storageError: String?

    @ObservationIgnored private let persistence: NewsPersistence
    @ObservationIgnored private let client: WebClient
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    init(persistence: NewsPersistence, client: WebClient, now: @escaping @Sendable () -> Date = { Date() }) {
        self.persistence = persistence
        self.client = client
        self.now = now
    }

    static func live() -> NewsStore {
        NewsStore(persistence: .live(), client: .live)
    }

    var sources: [NewsSource] { state.sources }
    var saved: [SavedNewsItem] { state.saved.sorted { $0.savedAt > $1.savedAt } }
    var aiSettings: NewsAISettings { state.ai }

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
        do { state = try persistence.load() } catch { invalidArchive = true; storageError = error.localizedDescription }
    }

    @discardableResult
    func addSource(_ raw: String) throws -> NewsSource {
        let url = try NewsSource.validatedURL(raw)
        if let existing = state.sources.first(where: { $0.url == url.absoluteString }) { return existing }
        let source = NewsSource(id: UUID().uuidString, url: url.absoluteString, title: nil, addedAt: now())
        state.sources.append(source)
        status[source.id] = .idle
        persist()
        return source
    }

    func removeSource(_ id: String) {
        state.sources.removeAll { $0.id == id }
        state.cache[id] = nil
        status[id] = nil
        persist()
    }

    func toggleSaved(_ item: NewsItem) {
        if isSaved(item.id) {
            state.saved.removeAll { $0.id == item.id }
        } else {
            state.saved.append(SavedNewsItem(item: item, savedAt: now()))
        }
        persist()
    }

    func removeSaved(_ id: String) {
        state.saved.removeAll { $0.id == id }
        persist()
    }

    func updateAISettings(_ settings: NewsAISettings) {
        guard settings != state.ai else { return }
        state.ai = settings
        persist()
    }

    /// Manual refresh. Failures keep the last good cache for that source.
    func refresh(only sourceID: String? = nil) {
        guard !isRefreshing else { return }
        let targets = state.sources.filter { sourceID == nil || $0.id == sourceID }
        guard !targets.isEmpty else { return }
        isRefreshing = true
        for source in targets { status[source.id] = .loading }
        let fetcher = NewsFeedFetcher(client: client)
        refreshTask = Task { [weak self] in
            await withTaskGroup(of: (NewsSource, Result<ParsedFeed, NewsFeedError>?).self) { group in
                for source in targets {
                    group.addTask {
                        do { return (source, .success(try await fetcher.fetch(source))) }
                        catch let error as NewsFeedError { return (source, .failure(error)) }
                        catch is CancellationError { return (source, nil) }
                        catch { return (source, .failure(.transport(error.localizedDescription))) }
                    }
                }
                for await (source, result) in group {
                    self?.apply(result, for: source)
                }
            }
            self?.finishRefresh()
        }
    }

    func cancelAll() {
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
            if let title = feed.title { state.sources[index].title = title }
            let items = NewsFeedFetcher.items(from: feed, source: state.sources[index])
            let stamp = now()
            state.cache[source.id] = NewsFeedSnapshot(title: feed.title, items: items, fetchedAt: stamp)
            status[source.id] = .ok(stamp)
        case .failure(let error)?:
            status[source.id] = .failed(error)
        case nil:
            status[source.id] = state.cache[source.id].map { .ok($0.fetchedAt) } ?? .idle
        }
    }

    private func finishRefresh() {
        isRefreshing = false
        refreshTask = nil
        for (id, value) in status where value == .loading {
            status[id] = state.cache[id].map { .ok($0.fetchedAt) } ?? .idle
        }
        persist()
    }

    private func persist() {
        guard !invalidArchive else { return }
        do {
            try persistence.save(state)
            storageError = nil
        } catch {
            storageError = error.localizedDescription
        }
    }
}
