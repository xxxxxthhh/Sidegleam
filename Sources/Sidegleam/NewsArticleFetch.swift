import Foundation

struct NewsArticleFetch: Equatable, Sendable {
    let url: URL
    let itemID: String

    init?(_ member: NewsRankedMember) {
        guard let raw = member.link, raw.utf8.count <= 2048,
              let url = try? NewsSource.validatedURL(raw), url.port == nil || url.port == 443,
              let host = url.host?.lowercased(), host.contains("."), host.utf8.count <= 253,
              !["news.google.com", "consent.google.com"].contains(host),
              !(host.hasSuffix(".google.com") && url.path.hasPrefix("/rss/")),
              ![".local", ".localhost", ".internal", ".lan", ".home.arpa"].contains(where: host.hasSuffix),
              let suffix = host.split(separator: ".").last, suffix.count >= 2, suffix.allSatisfy({ $0.isLetter }),
              host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ label in
                  (1...63).contains(label.count) && label.first != "-" && label.last != "-" &&
                      label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
              }) else { return nil }
        self.url = url
        itemID = member.itemID
    }

    func read(client: WebClient) async throws -> NewsArticle {
        try Task.checkCancellation()
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue("text/html, application/xhtml+xml, text/plain", forHTTPHeaderField: "Accept")
        let (data, response) = try await client.send(request)
        try Task.checkCancellation()
        guard response.url == url, response.statusCode == 200, data.count <= 400_000,
              let type = response.mimeType?.lowercased(), ["text/html", "application/xhtml+xml", "text/plain"].contains(type),
              let text = String(data: data, encoding: .utf8),
              let article = NewsArticle.extract(text, html: type != "text/plain") else { throw URLError(.cannotParseResponse) }
        try Task.checkCancellation()
        return article
    }
}
