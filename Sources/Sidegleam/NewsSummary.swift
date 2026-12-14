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
        let payload = Payload(model: model, messages: [.init(role: "system", content: instruction),
                                                       .init(role: "user", content: story)],
                              temperature: search ? nil : 0.2, web_search_options: search ? [:] : nil)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return NewsSummaryRequest(endpoint: endpoint, model: model, itemID: itemID, body: try encoder.encode(payload))
    }

    func urlRequest(apiKey: String) -> URLRequest {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = body
        return request
    }

    /// Sends the prepared request. Never retries and never falls back to another provider.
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
        return try Self.parseResponse(data: data, status: response.statusCode)
    }

    static func parseResponse(data: Data, status: Int) throws -> String {
        guard (200...299).contains(status) else {
            let message = (try? JSONDecoder().decode(ErrorEnvelope.self, from: data))?.error.message
            throw NewsSummaryError.http(status, message.map { String($0.prefix(300)) })
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data),
              let content = reply.choices.first?.message.content?.trimmingCharacters(in: .whitespacesAndNewlines),
              !content.isEmpty else {
            throw NewsSummaryError.invalidReply
        }
        return content
    }

    private struct Payload: Encodable {
        struct Message: Encodable { let role: String; let content: String }
        let model: String
        let messages: [Message]
        let temperature: Double?
        let web_search_options: [String: String]?
    }

    private struct Reply: Decodable {
        struct Choice: Decodable { let message: Message }
        struct Message: Decodable { let content: String? }
        let choices: [Choice]
    }

    private struct ErrorEnvelope: Decodable {
        struct Detail: Decodable { let message: String }
        let error: Detail
    }
}

enum NewsSummaryError: Error, Equatable, Sendable {
    case missingModel
    case emptySnippet
    case missingKey
    case http(Int, String?)
    case invalidReply
    case transport(String)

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
