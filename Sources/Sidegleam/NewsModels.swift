import Foundation

/// A user-added HTTPS RSS or Atom source.
struct NewsSource: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var url: String
    var title: String?
    var addedAt: Date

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

    /// Only web links are opened.
    var openableURL: URL? {
        guard let link, let url = URL(string: link),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.host != nil else { return nil }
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

struct NewsState: Codable, Sendable, Equatable {
    var sources: [NewsSource] = []
    var saved: [SavedNewsItem] = []
    var cache: [String: NewsFeedSnapshot] = [:]
    var ai = NewsAISettings()
}

enum NewsFeedError: Error, Equatable, Sendable {
    case invalidAddress
    case notHTTPS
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
