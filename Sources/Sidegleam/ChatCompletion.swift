import Foundation

/// Shared OpenAI-compatible chat/completions plumbing for the explicit AI requests.
/// Callers keep their own validation, timeouts, cancellation checks and error types.
enum ChatCompletion {
    enum Failure: Error { case http(Int, String?), invalidReply, transport(String) }

    /// Pretty-printed, key-sorted body. Nil fields are omitted.
    static func body(model: String, system: String, user: String, temperature: Double?, search: Bool = false) throws -> Data {
        let payload = Payload(model: model, messages: [.init(role: "system", content: system), .init(role: "user", content: user)],
                              temperature: temperature, web_search_options: search ? [:] : nil)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(payload)
    }

    static func urlRequest(endpoint: URL, body: Data, apiKey: String, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = body
        return request
    }

    /// Sends once. No retry and no fallback provider. Cancellation stays `CancellationError`.
    static func send(_ request: URLRequest, client: WebClient, error map: (Failure) -> Error) async throws -> String {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await client.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw map(.transport(error.localizedDescription))
        }
        try Task.checkCancellation()
        return try content(data: data, status: response.statusCode, error: map)
    }

    /// Trimmed first-choice content, or the provider error message capped at 300 characters.
    static func content(data: Data, status: Int, error map: (Failure) -> Error) throws -> String {
        guard (200...299).contains(status) else {
            let detail = (try? JSONDecoder().decode(ErrorEnvelope.self, from: data))?.error.message
            throw map(.http(status, detail.map { String($0.prefix(300)) }))
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data),
              let content = reply.choices.first?.message.content?.trimmingCharacters(in: .whitespacesAndNewlines),
              !content.isEmpty else { throw map(.invalidReply) }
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
