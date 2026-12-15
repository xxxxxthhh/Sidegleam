import Foundation

/// Optional, explicit AI summary of one selected story through an OpenAI-compatible
/// chat/completions HTTPS endpoint. The request is prepared first so the user sees the
/// exact body before anything is sent. Only the selected story's feed snippet is included.
struct NewsSummaryRequest: Sendable, Equatable {
    let endpoint: URL
    let model: String
    let itemID: String
    let body: Data
    var eventDigest: Data? = nil // Local review identity, excluded from the HTTP body.

    /// The exact JSON body that will be sent, as shown to the user.
    var bodyPreview: String { String(decoding: body, as: UTF8.self) }

    static func make(item: NewsItem, settings: NewsAISettings, chinese: Bool) throws -> NewsSummaryRequest {
        let endpoint = try NewsAISettings.validatedEndpoint(settings.endpoint)
        let model = settings.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw NewsSummaryError.missingModel }
        guard !item.snippet.isEmpty else { throw NewsSummaryError.emptySnippet }
        let instruction = chinese
            ? "用简体中文将下面这条新闻摘要为不超过三句话。只依据给出的文字，不要补充事实。"
            : "Summarize the following news story in at most three sentences. Use only the provided text and do not add facts."
        var story = "Title: \(item.title)\nSource: \(item.sourceTitle)"
        if let published = item.published {
            story += "\nPublished: \(ISO8601DateFormatter().string(from: published))"
        }
        story += "\nSnippet: \(item.snippet)"
        return try encoded(endpoint: endpoint, model: model, itemID: item.id, instruction: instruction, story: story)
    }

    static func encoded(endpoint: URL, model: String, itemID: String, instruction: String, story: String, search: Bool = false) throws -> Self {
        let body = try ChatCompletion.body(model: model, system: instruction, user: story, temperature: search ? nil : 0.2, search: search)
        return NewsSummaryRequest(endpoint: endpoint, model: model, itemID: itemID, body: body)
    }

    func urlRequest(apiKey: String) -> URLRequest {
        ChatCompletion.urlRequest(endpoint: endpoint, body: body, apiKey: apiKey, timeout: 60)
    }

    /// Sends the prepared request. Never retries and never falls back to another provider.
    func send(apiKey: String, client: WebClient) async throws -> String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw NewsSummaryError.missingKey }
        return try await ChatCompletion.send(urlRequest(apiKey: key), client: client) { NewsSummaryError($0) }
    }

    static func parseResponse(data: Data, status: Int) throws -> String {
        try ChatCompletion.content(data: data, status: status) { NewsSummaryError($0) }
    }
}

enum NewsSummaryError: Error, Equatable, Sendable {
    case missingModel
    case emptySnippet
    case missingKey
    case http(Int, String?)
    case invalidReply
    case transport(String)

    init(_ failure: ChatCompletion.Failure) {
        switch failure {
        case .http(let code, let detail): self = .http(code, detail)
        case .invalidReply: self = .invalidReply
        case .transport(let detail): self = .transport(detail)
        }
    }

    func message(chinese: Bool) -> String {
        switch self {
        case .missingModel:
            return chinese ? "请先填写模型名称。" : "Enter a model name first."
        case .emptySnippet:
            return chinese ? "这条新闻没有摘要文字可发送。" : "This story has no feed snippet to send."
        case .missingKey:
            return chinese ? "钥匙串中没有保存 API 密钥。请在 AI 设置中保存。" : "No API key is saved in the Keychain. Save one in AI settings."
        case .http(let code, let detail):
            let base = chinese ? "服务返回 HTTP \(code)。" : "The service returned HTTP \(code)."
            return detail.map { base + " " + $0 } ?? base
        case .invalidReply:
            return chinese ? "服务返回的内容无法识别。" : "The service reply could not be read."
        case .transport(let detail):
            return chinese ? "网络错误：\(detail)" : "Network error: \(detail)"
        }
    }
}
