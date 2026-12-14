import CryptoKit
import Foundation

/// Importance assigned by the optional AI ranking. Display order is high, medium, low.
enum NewsImportance: String, Codable, Sendable, CaseIterable {
    case high, medium, low

    var order: Int {
        switch self {
        case .high: 0
        case .medium: 1
        case .low: 2
        }
    }

    func label(chinese: Bool) -> String {
        switch self {
        case .high: chinese ? "重要" : "High"
        case .medium: chinese ? "一般" : "Medium"
        case .low: chinese ? "次要" : "Low"
        }
    }
}

/// Snapshot of one story inside a ranked event. Snippets are not copied, like saved items,
/// so the event stays readable after the story drops out of its feed.
struct NewsRankedMember: Codable, Hashable, Sendable {
    let itemID: String
    let sourceTitle: String
    let title: String
    let link: String?
    let published: Date?
    // Local age evidence for undated stories. A refresh must not change story identity.
    let discoveredAt: Date?

    private struct Identity: Encodable, Hashable {
        let itemID: String
        let sourceTitle: String
        let title: String
        let link: String?
        let published: Date?
    }

    private var identity: Identity {
        Identity(itemID: itemID, sourceTitle: sourceTitle, title: title, link: link, published: published)
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.identity == rhs.identity }
    func hash(into hasher: inout Hasher) { hasher.combine(identity) }

    // NewsPersistence stores ISO 8601 timestamps without fractions. Keep the
    // existing digest representation for whole seconds and undated reports.
    var archivedIdentityDigest: Data {
        guard let published else { return identityDigest }
        let seconds = floor(published.timeIntervalSince1970)
        guard published.timeIntervalSince1970 != seconds else { return identityDigest }
        return digest(Identity(itemID: itemID, sourceTitle: sourceTitle, title: title, link: link,
                               published: Date(timeIntervalSince1970: seconds)))
    }

    var identityDigest: Data { digest(identity) }

    private func digest(_ identity: Identity) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return Data(SHA256.hash(data: (try? encoder.encode(identity)) ?? Data()))
    }

    init(item: NewsItem) {
        itemID = item.id
        sourceTitle = item.sourceTitle
        title = item.title
        link = item.link
        published = item.published
        discoveredAt = item.published == nil ? item.discoveredAt : nil
    }
}

/// One model-written event that merges one or more stories. The identifier is derived from the
/// batch identifier and the event position, never from model text.
struct NewsRankedEvent: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let batchID: String
    let title: String
    let importance: NewsImportance
    let members: [NewsRankedMember]
    let rankedAt: Date
    let model: String
    var batchStartedAt: Date? = nil

    /// Newest member publication time, or the ranking time when no member is dated.
    var time: Date { members.compactMap(\.published).max() ?? rankedAt }
}

enum NewsRankStatus: Codable, Hashable, Sendable {
    /// Reserved before key lookup. No reply is stored yet.
    case sending
    /// The raw reply is stored but not applied yet (replayed on the next load).
    case received
    case applied(events: Int)
    /// The reply failed validation. Nothing was applied; the stories stay pending.
    case rejected(String)
    /// The request failed or was interrupted. Nothing was applied.
    case failed(String)
}

/// Journal entry for one ranking batch. Written before the request is sent and updated with the raw
/// reply before anything is applied, so a crash or invalid reply never loses or duplicates stories.
struct NewsRankJournalEntry: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let createdAt: Date
    let endpointHost: String
    let model: String
    /// Candidate number n (1-based) in the request refers to members[n - 1].
    let members: [NewsRankedMember]
    var status: NewsRankStatus
    var reply: String?
    var updatedAt: Date
    // Absent on legacy records and when a crash interrupted the initial journal reservation.
    var attempted: Bool? = nil

    enum Delivery: Equatable { case unsent, attempted, replied, unknown }
    var delivery: Delivery {
        if reply != nil { return .replied }
        switch attempted {
        case true: return .attempted
        case false: return .unsent
        case nil: return .unknown
        }
    }

    var candidateIDs: [String] { members.map(\.itemID) }
}

/// Persisted ranking overlay. Raw feed stories are never removed or edited by ranking.
struct NewsRankingState: Codable, Equatable, Sendable {
    var events: [NewsRankedEvent] = []
    /// Story identifiers confirmed by an applied batch (included in an event or left out by the model).
    var processed: [String: Date] = [:]
    var processedIdentities: [String: Data]?

    mutating func reconcileIdentities(_ items: [NewsItem]) {
        if processedIdentities == nil {
            processedIdentities = [:]
            // Old archives have only IDs. Prefer actual historical members over the current feed.
            for event in events.sorted(by: { $0.rankedAt > $1.rankedAt }) {
                for member in event.members where processed[member.itemID] != nil && processedIdentities?[member.itemID] == nil {
                    processedIdentities?[member.itemID] = member.identityDigest
                }
            }
        }
        for item in items where processed[item.id] != nil {
            let digest = NewsRankedMember(item: item).identityDigest
            if let prior = processedIdentities?[item.id], prior != digest {
                processed[item.id] = nil
                processedIdentities?[item.id] = nil
            } else {
                processedIdentities?[item.id] = digest
            }
        }
    }
    var journal: [NewsRankJournalEntry] = []

    static let retention: TimeInterval = 7 * 86_400
    static let journalLimit = 30

    /// Drops events and confirmations older than seven days. Confirmations for stories still in the
    /// cache are kept so they are not ranked twice. Applied journal entries beyond the limit are dropped;
    /// entries with a stored, unapplied reply are always kept.
    mutating func prune(now: Date, cachedIDs: Set<String>) {
        events.removeAll { now.timeIntervalSince($0.rankedAt) >= Self.retention }
        processed = processed.filter { cachedIDs.contains($0.key) || now.timeIntervalSince($0.value) < Self.retention }
        processedIdentities = processedIdentities?.filter { processed[$0.key] != nil }
        if journal.count > Self.journalLimit {
            var excess = journal.count - Self.journalLimit
            journal.removeAll { entry in
                guard excess > 0 else { return false }
                if case .received = entry.status { return false }
                excess -= 1
                return true
            }
        }
    }
}

/// Chooses the next batch from unranked stories, following the legacy FeedStore rules:
/// newest first, at most 15 per source and 60 per batch, one story per normalized title.
/// Skipped stories stay pending for a later batch; nothing is discarded.
enum NewsRankPlanner {
   struct Window {
        static let lateGrace: TimeInterval = 7200
        static let firstLookback: TimeInterval = 21600
        static let maxLookback: TimeInterval = 86400

        let requested: Date
        let cutoff: Date
        var truncated: Bool { requested < cutoff }

        /// Saved anchors ahead of the clock (a corrected system time) cannot lift the lower bound past the late grace
        /// or the first lookback, so a recovery never skips stories that are already published.
        init(lastSuccess: Date?, initialCutoff: Date?, at now: Date) {
            requested = lastSuccess.map { min($0, now) - Self.lateGrace }
                ?? initialCutoff.map { min($0, now - Self.firstLookback) }
                ?? (now - Self.firstLookback)
            cutoff = max(now - Self.maxLookback, requested)
        }
    }

    static func discovered(_ items: [NewsItem], previous: [NewsItem], lastSuccess: Date?, initialCutoff: Date?, at now: Date,
                           trackUpdates: Bool = false) -> [NewsItem] {
        let cutoff = Window(lastSuccess: lastSuccess, initialCutoff: initialCutoff, at: now).cutoff
        let prior = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let latest = Dictionary(previous.map { ($0.revisionBaseID ?? $0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return items.map { incoming in
            var item = incoming
            let matchesOriginal = trackUpdates && prior[incoming.id]?.snippet == incoming.snippet
            if !matchesOriginal, let old = latest[incoming.id], old.revisionBaseID != nil || (trackUpdates && old.snippet != incoming.snippet) {
                let id: String
                if trackUpdates && old.snippet != incoming.snippet {
                    let bytes = Data(incoming.id.utf8) + Data([0]) + Data(incoming.snippet.utf8)
                    id = "revision:" + Data(SHA256.hash(data: bytes)).base64EncodedString()
                } else {
                    id = old.id
                }
                item = NewsItem(id: id, sourceID: incoming.sourceID, sourceTitle: incoming.sourceTitle,
                                title: incoming.title, link: incoming.link, published: incoming.published,
                                snippet: incoming.snippet, revisionBaseID: incoming.id)
            }
            if let old = prior[item.id], NewsRankedMember(item: old).matchesSnapshot(item),
               let first = old.discoveredAt, first <= now, let bound = old.discoveryCutoff {
                item.discoveredAt = first
                // A bound later than its discovery's late grace came from a future anchor; lower it so the story stays windowed.
                item.discoveryCutoff = min(bound, first - Window.lateGrace)
            } else {
                item.discoveredAt = now
                item.discoveryCutoff = cutoff
            }
            return item
        }
    }

    static func windowed(_ items: [NewsItem], at now: Date) -> [NewsItem] {
        items.filter { item in
            guard let first = item.discoveredAt, let cutoff = item.discoveryCutoff else { return false }
            guard (0..<7 * 86400).contains(now.timeIntervalSince(first)) else { return false }
            guard let date = item.published else { return true }
            return (item.revisionBaseID != nil || date >= cutoff) && date <= now
        }.sorted(by: newestFirst)
    }

    static func newestFirst(_ left: NewsItem, _ right: NewsItem) -> Bool {
        func timestamp(_ item: NewsItem) -> Date {
            if item.revisionBaseID == nil, let published = item.published { return published }
            return item.discoveredAt ?? .distantPast
        }
        let lhs = timestamp(left), rhs = timestamp(right)
        return lhs == rhs ? left.id < right.id : lhs > rhs
    }

    static let perSourceLimit = 15
    static let batchLimit = 60

    static func candidates(from items: [NewsItem], excluding done: Set<String>) -> [NewsItem] {
        var perSource: [String: Int] = [:]
        var titles = Set<String>()
        var picked: [NewsItem] = []
        for item in items where !done.contains(item.id) {
            guard perSource[item.sourceID, default: 0] < perSourceLimit else { continue }
            let normalized = item.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard normalized.isEmpty || titles.insert(normalized).inserted else { continue }
            perSource[item.sourceID, default: 0] += 1
            picked.append(item)
            if picked.count == batchLimit { break }
        }
        return picked
    }
}

/// The exact batch ranking request, prepared for review before anything is sent.
/// Stories are numbered 1...N; links and saved items are never sent.
struct NewsRankRequest: Sendable, Equatable {
    static let maxSnippetCharacters = 300

    let batchID: String
    let endpoint: URL
    let model: String
    let members: [NewsRankedMember]
    let body: Data

    var bodyPreview: String { String(decoding: body, as: UTF8.self) }

    static func make(batchID: String, items: [NewsItem], settings: NewsAISettings, chinese: Bool) throws -> NewsRankRequest {
        let endpoint = try NewsAISettings.validatedEndpoint(settings.endpoint)
        let model = settings.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw NewsSummaryError.missingModel }
        guard !items.isEmpty else { throw NewsRankError.nothingPending }
        let instruction = chinese
            ? """
            把下面编号的新闻整理成事件。只输出 JSON：{"events":[{"ids":[整数],"title":"字符串","importance":"high|medium|low"}]}。
            同一件事的多条新闻合并为一个事件；每个编号必须且只能出现一次，次要内容标为 low。
            title 用简体中文一句话，只用给出的事实。importance：high 为重大宏观、政策或市场级事件，medium 为值得了解的财经科技新闻，low 为其他。
            """
            : """
            Group the numbered stories below into events. Reply with JSON only: {"events":[{"ids":[integers],"title":"string","importance":"high|medium|low"}]}.
            Merge stories about the same event into one event. Use every number exactly once. Mark minor stories low.
            Write title as one English sentence using only the given facts. importance: high for major macro, policy or market-wide events, medium for useful business and tech news, low for the rest.
            """
        let iso = ISO8601DateFormatter()
        let lines = items.enumerated().map { index, item -> String in
            var line = "[\(index + 1)] Source: \(item.sourceTitle)"
            if let published = item.published { line += " | Published: \(iso.string(from: published))" }
            line += " | Title: \(item.title)"
            if !item.snippet.isEmpty {
                let snippet = item.snippet.replacingOccurrences(of: "\n", with: " ")
                line += " | Snippet: \(String(snippet.prefix(maxSnippetCharacters)))"
            }
            return line
        }
        let payload = Payload(model: model,
                              messages: [.init(role: "system", content: instruction),
                                         .init(role: "user", content: lines.joined(separator: "\n"))],
                              temperature: 0.2)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return NewsRankRequest(batchID: batchID, endpoint: endpoint, model: model,
                               members: items.map(NewsRankedMember.init), body: try encoder.encode(payload))
    }

    func urlRequest(apiKey: String) -> URLRequest {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 90)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = body
        return request
    }

    /// Sends once. No retries and no fallback provider. Returns the raw assistant content.
    func send(apiKey: String, client: WebClient) async throws -> String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw NewsSummaryError.missingKey }
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await client.send(urlRequest(apiKey: key))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw NewsSummaryError.transport(error.localizedDescription)
        }
        try Task.checkCancellation()
        return try NewsSummaryRequest.parseResponse(data: data, status: response.statusCode)
    }

    private struct Payload: Encodable {
        struct Message: Encodable { let role: String; let content: String }
        let model: String
        let messages: [Message]
        let temperature: Double
    }
}

enum NewsRankError: Error, Equatable, Sendable {
    case nothingPending
    case undecodable
    case unknownID(Int)
    case duplicateID(Int)
    case incomplete
    case emptyIDs
    case emptyTitle
    case badImportance(String)

    func message(chinese: Bool) -> String {
        switch self {
        case .nothingPending: chinese ? "没有待排序的新闻。请先刷新。" : "No stories are waiting for ranking. Refresh first."
        case .undecodable: chinese ? "回复不是要求的 JSON 格式。" : "The reply is not the requested JSON."
        case .unknownID(let n): chinese ? "回复引用了不存在的编号 \(n)。" : "The reply refers to unknown story number \(n)."
        case .duplicateID(let n): chinese ? "回复重复使用了编号 \(n)。" : "The reply uses story number \(n) more than once."
        case .incomplete: chinese ? "回复遗漏新闻编号，保留原批次。" : "Missing story numbers. The batch remains pending."
        case .emptyIDs: chinese ? "回复中有事件没有列出新闻编号。" : "The reply has an event without story numbers."
        case .emptyTitle: chinese ? "回复中有事件标题为空。" : "The reply has an event with an empty title."
        case .badImportance(let value): chinese ? "回复中的重要性无效：\(value)" : "The reply has an invalid importance: \(value)"
        }
    }
}

/// Validates a raw reply against its journal entry. Any invalid part rejects the whole reply,
/// so a partly wrong answer never marks stories as processed.
enum NewsRankValidator {
    static let maxTitleCharacters = 200

    static func events(from reply: String, entry: NewsRankJournalEntry, now: Date) throws -> [NewsRankedEvent] {
        guard let data = stripCodeFence(reply).data(using: .utf8),
              let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else {
            throw NewsRankError.undecodable
        }
        var used = Set<Int>()
        var drafts: [(title: String, importance: NewsImportance, members: [NewsRankedMember])] = []
        for event in envelope.events {
            guard !event.ids.isEmpty else { throw NewsRankError.emptyIDs }
            for id in event.ids {
                guard (1...max(entry.members.count, 1)).contains(id), !entry.members.isEmpty else { throw NewsRankError.unknownID(id) }
                guard used.insert(id).inserted else { throw NewsRankError.duplicateID(id) }
            }
            let title = event.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { throw NewsRankError.emptyTitle }
            guard let importance = NewsImportance(rawValue: event.importance.lowercased()) else {
                throw NewsRankError.badImportance(String(event.importance.prefix(40)))
            }
            drafts.append((String(title.prefix(maxTitleCharacters)), importance, event.ids.map { entry.members[$0 - 1] }))
        }
        guard !used.isEmpty, used.count == entry.members.count else { throw NewsRankError.incomplete }
        let events = drafts.enumerated().map { index, draft in
            NewsRankedEvent(id: "\(entry.id)#\(index + 1)", batchID: entry.id, title: draft.title,
                            importance: draft.importance, members: draft.members, rankedAt: now, model: entry.model, batchStartedAt: entry.createdAt)
        }
        return sorted(events)
    }

    /// High first, then newest event time, then identifier for a stable order.
    static func sorted(_ events: [NewsRankedEvent]) -> [NewsRankedEvent] {
        events.sorted { lhs, rhs in
            if lhs.importance.order != rhs.importance.order { return lhs.importance.order < rhs.importance.order }
            if lhs.time != rhs.time { return lhs.time > rhs.time }
            return lhs.id < rhs.id
        }
    }

    static func stripCodeFence(_ text: String) -> String {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.hasPrefix("```") else { return value }
        if let newline = value.firstIndex(of: "\n") { value = String(value[value.index(after: newline)...]) }
        if value.hasSuffix("```") { value = String(value.dropLast(3)) }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private struct Envelope: Decodable {
        struct Event: Decodable {
            let ids: [Int]
            let title: String
            let importance: String
        }
        let events: [Event]
    }
}

/// Case- and diacritic-insensitive search used for stories and sources.
enum NewsSearch {
    static func matches(_ query: String, _ fields: [String?]) -> Bool {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return true }
        let haystack = fields.compactMap { $0 }.joined(separator: " ")
        return terms.allSatisfy { haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    static func stories(_ items: [NewsItem], query: String) -> [NewsItem] {
        items.filter { matches(query, [$0.title, $0.snippet, $0.sourceTitle]) }
    }

    static func sources(_ sources: [NewsSource], query: String) -> [NewsSource] {
        sources.filter { matches(query, [$0.title, $0.url]) }
    }
}
