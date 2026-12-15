import Foundation

/// A user-added HTTPS RSS or Atom source.
struct NewsSource: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var url: String
    var title: String?
    var addedAt: Date
    var trackUpdates: Bool? = nil

    /// Validates a user-entered feed address. Only HTTPS without embedded credentials is accepted.
    static func validatedURL(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host, !host.isEmpty,
              let url = components.url else {
            throw NewsFeedError.invalidAddress
        }
        guard scheme == "https" else { throw NewsFeedError.notHTTPS }
        guard components.user == nil, components.password == nil, components.query == nil, components.fragment == nil else { throw NewsFeedError.invalidAddress }
        return url
    }

    /// Feed addresses may also carry a short public query such as `?s=ABC&lang=en`. Parameter names that look like
    /// credentials or account details and values containing `@` are refused. Only feed sources use this; AI endpoints,
    /// article links and other addresses keep `validatedURL`, which accepts no query.
    static func validatedFeedURL(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed), let query = components.percentEncodedQuery else { return try validatedURL(trimmed) }
        var base = components
        base.percentEncodedQuery = nil
        _ = try validatedURL(base.string ?? "")
        guard query.utf8.count <= 256, let items = components.queryItems, (1...8).contains(items.count),
              items.allSatisfy(publicParameter), let url = components.url else { throw NewsFeedError.privateQuery }
        return url
    }

    private static let privateNames: Set<String> = ["key", "auth", "sig", "sid", "pwd", "pass", "user", "uid", "email", "login", "jwt"]
    private static let privateParts = ["token", "secret", "passw", "apikey", "accesskey", "signature", "credential", "session", "oauth", "authorization", "authkey", "accessid"]

    private static func publicParameter(_ item: URLQueryItem) -> Bool {
        let name = item.name.lowercased().filter { $0 != "-" && $0 != "_" && $0 != "." }
        return (1...32).contains(item.name.count) && (item.value?.count ?? 0) <= 128 && item.value?.contains("@") != true
            && !privateNames.contains(name) && !privateParts.contains(where: name.contains)
    }
}

/// One story parsed from a feed. The identifier is derived from feed data, never from a model.
struct NewsItem: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let sourceID: String
    let sourceTitle: String
    let title: String
    let link: String?
    let published: Date?
    let snippet: String
    var discoveredAt: Date? = nil
    var discoveryCutoff: Date? = nil
    var revisionBaseID: String? = nil

    /// Only web links are opened.
    var openableURL: URL? { Self.openableURL(link) }

    /// The single rule for opening stored links: `http`/`https` with a non-empty host.
    static func openableURL(_ link: String?) -> URL? {
        guard let link, let url = URL(string: link),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }
}

/// A locally saved story. Snippets are intentionally not copied into saved items.
struct SavedNewsItem: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let sourceTitle: String
    let title: String
    let link: String?
    let published: Date?
    let savedAt: Date

    // Older bookmarks use the feed identifier directly. A collision gets a separate row ID.
    private var originalID: String? = nil
    var storyID: String { originalID ?? id }

    func matches(_ member: NewsRankedMember) -> Bool {
        storyID == member.itemID && sourceTitle == member.sourceTitle && title == member.title &&
            link == member.link && published == member.published
    }

    // Only the main archive can have lost fractional seconds on disk.
    func matchesArchived(_ member: NewsRankedMember) -> Bool {
        if matches(member) { return true }
        guard let date = member.published, let published,
              published.timeIntervalSince1970 == floor(date.timeIntervalSince1970) else { return false }
        return storyID == member.itemID && sourceTitle == member.sourceTitle && title == member.title && link == member.link
    }

    init(member: NewsRankedMember, savedAt: Date, rowID: String? = nil) {
        id = rowID ?? member.itemID
        if rowID != nil { originalID = member.itemID }
        sourceTitle = member.sourceTitle
        title = member.title
        link = member.link
        published = member.published
        self.savedAt = savedAt
    }

    init(item: NewsItem, savedAt: Date) {
        id = item.id
        sourceTitle = item.sourceTitle
        title = item.title
        link = item.link
        published = item.published
        self.savedAt = savedAt
    }
}

/// Last good parse of a source. Kept when a later refresh fails.
struct NewsFeedSnapshot: Codable, Hashable, Sendable {
    var title: String?
    var items: [NewsItem]
    var fetchedAt: Date
    var truncatedSince: Date? = nil
}

/// Optional AI summary settings. The API key is never stored here; it lives in the Vault.
struct NewsAISettings: Codable, Hashable, Sendable {
    var enabled: Bool = false
    var endpoint: String = "https://api.openai.com/v1/chat/completions"
    var model: String = "gpt-4o-mini"

    static func account(for endpoint: URL) -> String {
        "news.ai." + endpoint.absoluteString
    }

    static func validatedEndpoint(_ raw: String) throws -> URL {
        let url = try NewsSource.validatedURL(raw)
        guard url.query == nil, url.fragment == nil else { throw NewsFeedError.invalidAddress }
        return url
    }
}

struct FeedFailureRun: Codable, Equatable, Sendable {
    let count: Int
    let lastFailure: Date
    var initialCutoff: Date? = nil
}

extension FeedFailureRun {
    /// Lower bound to backfill from when the source first succeeds. Runs saved without one only know their latest failure:
    /// a single failure started the run then; an older streak falls back to the 24-hour cap instead of the first lookback.
    var recoveryCutoff: Date {
        initialCutoff ?? lastFailure - (count <= 1 ? NewsRankPlanner.Window.firstLookback : NewsRankPlanner.Window.maxLookback)
    }
}

struct NewsState: Codable, Sendable, Equatable {
    var sources: [NewsSource] = []
    var saved: [SavedNewsItem] = []
    var cache: [String: NewsFeedSnapshot] = [:]
    var ai = NewsAISettings()
    var pending: [NewsItem] = []
    var ranking = NewsRankingState()
    var schedule = NewsScheduleSettings()
    var failures: [String: FeedFailureRun] = [:]
    var capacityDrops: [String: Int] = [:]
    /// Start of the latest full refresh that ran to completion (manual or scheduled), whatever each feed returned.
    /// Single-source retries, cancelled or refused runs never set it; archives saved before it existed load as nil.
    var lastFullAttempt: Date? = nil

    enum CodingKeys: String, CodingKey {
        case sources, saved, cache, ai, pending, ranking, schedule, failures, capacityDrops, lastFullAttempt
    }
}

extension NewsState {
    /// Tolerant decoding: files written before ranking and scheduling existed still load.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            sources: try container.decodeIfPresent([NewsSource].self, forKey: .sources) ?? [],
            saved: try container.decodeIfPresent([SavedNewsItem].self, forKey: .saved) ?? [],
            cache: try container.decodeIfPresent([String: NewsFeedSnapshot].self, forKey: .cache) ?? [:],
            ai: try container.decodeIfPresent(NewsAISettings.self, forKey: .ai) ?? NewsAISettings(),
            pending: try container.decodeIfPresent([NewsItem].self, forKey: .pending) ?? [],
            ranking: try container.decodeIfPresent(NewsRankingState.self, forKey: .ranking) ?? NewsRankingState(),
            schedule: try container.decodeIfPresent(NewsScheduleSettings.self, forKey: .schedule) ?? NewsScheduleSettings(),
            failures: try container.decodeIfPresent([String: FeedFailureRun].self, forKey: .failures) ?? [:],
            capacityDrops: try container.decodeIfPresent([String: Int].self, forKey: .capacityDrops) ?? [:],
            lastFullAttempt: try container.decodeIfPresent(Date.self, forKey: .lastFullAttempt)
        )
    }
}

enum NewsFeedError: Error, Equatable, Sendable {
    case invalidAddress
    case notHTTPS
    case privateQuery
    case template
    case symbol
    case httpStatus(Int)
    case emptyResponse
    case tooLarge
    case forbiddenDeclaration
    case malformed(String)
    case notAFeed(root: String)
    case transport(String)

    func message(chinese: Bool) -> String {
        switch self {
        case .invalidAddress:
            return chinese ? "地址无效。" : "The address is not valid."
        case .notHTTPS:
            return chinese ? "只支持 HTTPS 地址。" : "Only HTTPS addresses are supported."
        case .privateQuery:
            return chinese ? "查询参数需简短公开，最多 8 个；不接受令牌、密钥、会话、签名、账号或邮箱类参数。" : "Query parameters must be short and public, at most 8. Tokens, keys, sessions, signatures, accounts and email addresses are not accepted."
        case .template:
            return chinese ? "模板须为 HTTPS 地址，并在主机名之后的路径或查询中恰好包含一个 {symbol}。" : "The template must be an HTTPS address with exactly one {symbol} in its path or query, after the host."
        case .symbol:
            return chinese ? "代码仅可包含字母、数字及 . - =（可用 ^ 开头），最长 16 个字符。" : "Codes may use letters, digits and . - = (optionally starting with ^), up to 16 characters."
        case .httpStatus(let code):
            return chinese ? "服务器返回 HTTP \(code)。" : "The server returned HTTP \(code)."
        case .emptyResponse:
            return chinese ? "响应为空。" : "The response was empty."
        case .tooLarge:
            return chinese ? "订阅内容过大（超过 5 MB）。" : "The feed is larger than 5 MB."
        case .forbiddenDeclaration:
            return chinese ? "订阅包含 DOCTYPE 或实体声明，已拒绝。" : "The feed contains a DOCTYPE or entity declaration and was rejected."
        case .malformed(let detail):
            return chinese ? "XML 格式错误：\(detail)" : "Malformed XML: \(detail)"
        case .notAFeed(let root):
            return chinese ? "不是 RSS 或 Atom 订阅（根元素：\(root)）。" : "Not an RSS or Atom feed (root element: \(root))."
        case .transport(let detail):
            return chinese ? "网络错误：\(detail)" : "Network error: \(detail)"
        }
    }
}
