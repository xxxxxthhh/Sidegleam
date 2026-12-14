import Foundation

/// Parsed feed before it is bound to a source.
struct ParsedFeed: Sendable, Equatable {
    enum Kind: String, Sendable { case rss, rdf, atom }
    let kind: Kind
    let title: String?
    let entries: [Entry]

    struct Entry: Sendable, Equatable {
        var guid: String?
        var title: String
        var link: String?
        var published: Date?
        var snippet: String
    }
}

/// Strict RSS 2.0, RSS 1.0 (RDF) and Atom parser.
/// Rejects DOCTYPE and entity declarations, never resolves external entities,
/// and fails on well-formed XML whose root is not a feed (for example XHTML login pages).
enum NewsFeedParser {
    static let maxBytes = 5 * 1024 * 1024
    static let maxSnippetCharacters = 2_000

    static func parse(_ data: Data) throws -> ParsedFeed {
        guard !data.isEmpty, data.contains(where: { !isXMLWhitespace($0) }) else { throw NewsFeedError.emptyResponse }
        guard data.count <= maxBytes else { throw NewsFeedError.tooLarge }
        if containsDeclaration(data) { throw NewsFeedError.forbiddenDeclaration }

        let delegate = FeedParserDelegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        parser.delegate = delegate
        let ok = parser.parse()
        if delegate.sawDeclaration { throw NewsFeedError.forbiddenDeclaration }
        if let rootFailure = delegate.rootFailure { throw NewsFeedError.notAFeed(root: rootFailure) }
        guard ok else {
            let detail = parser.parserError.map { "\(($0 as NSError).code) line \(parser.lineNumber)" } ?? "line \(parser.lineNumber)"
            throw NewsFeedError.malformed(detail)
        }
        guard let kind = delegate.kind else { throw NewsFeedError.notAFeed(root: delegate.rootName ?? "none") }
        if kind == .rss && !delegate.sawChannel { throw NewsFeedError.notAFeed(root: "rss without channel") }
        return ParsedFeed(kind: kind, title: delegate.feedTitle.flatMap(clean), entries: delegate.entries)
    }

    private static func isXMLWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }

    /// Rejects any DOCTYPE or ENTITY declaration in the document (UTF-8 or ASCII-compatible encodings).
    static func containsDeclaration(_ data: Data) -> Bool {
        let upper = Data(data.map { ($0 >= 0x61 && $0 <= 0x7A) ? $0 - 0x20 : $0 })
        return upper.range(of: Data("<!DOCTYPE".utf8)) != nil || upper.range(of: Data("<!ENTITY".utf8)) != nil
    }

    /// Converts feed HTML or text into plain readable text.
    static func plainText(_ html: String) -> String {
        var text = html
        text = text.replacingOccurrences(of: "<!\\[CDATA\\[|\\]\\]>", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "<(script|style)[^>]*>[\\s\\S]*?</\\1>", with: " ", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<br\\s*/?>|</p>|</div>|</li>|</h[1-6]>", with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "</?(a|b|i|u|em|strong|span|code|small|sup|sub|mark|abbr|cite|q|s)(\\s[^>]*)?>", with: "", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        text = decodeEntities(text)
        let lines = text.components(separatedBy: .newlines).map {
            $0.replacingOccurrences(of: "[ \\t\\x{00A0}]+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }
        var result: [String] = []
        for line in lines where !line.isEmpty || result.last?.isEmpty == false {
            result.append(line)
        }
        return result.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let named: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
                                       "mdash": "—", "ndash": "–", "hellip": "…", "rsquo": "’", "lsquo": "‘",
                                       "rdquo": "”", "ldquo": "“"]
        var output = ""
        var index = text.startIndex
        while index < text.endIndex {
            let char = text[index]
            if char == "&", let semi = text[index...].prefix(12).firstIndex(of: ";") {
                let name = String(text[text.index(after: index)..<semi])
                var replacement: String?
                if name.hasPrefix("#x") || name.hasPrefix("#X") {
                    replacement = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                } else if name.hasPrefix("#") {
                    replacement = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
                } else {
                    replacement = named[name]
                }
                if let replacement {
                    output += replacement
                    index = text.index(after: semi)
                    continue
                }
            }
            output.append(char)
            index = text.index(after: index)
        }
        return output
    }

    static func clean(_ text: String) -> String? {
        let value = plainText(text)
        return value.isEmpty ? nil : value
    }

    static func parseDate(_ raw: String) -> Date? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: value) { return date }
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: value) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEE, dd MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss Z",
                       "dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm zzz", "EEE, dd MMM yyyy HH:mm Z",
                       "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }
}

private final class FeedParserDelegate: NSObject, XMLParserDelegate {
    var kind: ParsedFeed.Kind?
    var rootName: String?
    var rootFailure: String?
    var sawDeclaration = false
    var sawChannel = false
    var feedTitle: String?
    var entries: [ParsedFeed.Entry] = []

    private var stack: [String] = []
    private var text = ""
    private var current: Draft?

    private struct Draft {
        var guid: String?
        var title: String?
        var link: String?
        var alternateLink: String?
        var published: Date?
        var updated: Date?
        var summary: String?
        var content: String?
    }

    private static func local(_ name: String) -> String {
        name.split(separator: ":").last.map(String.init) ?? name
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String] = [:]) {
        let name = Self.local(elementName)
        if stack.isEmpty {
            rootName = elementName
            switch name.lowercased() {
            case "rss": kind = .rss
            case "rdf": kind = .rdf
            case "feed": kind = .atom
            default:
                rootFailure = elementName
                parser.abortParsing()
                return
            }
        }
        stack.append(name)
        text = ""
        switch name {
        case "channel":
            sawChannel = true
        case "item" where kind == .rss || kind == .rdf:
            current = Draft()
        case "entry" where kind == .atom:
            current = Draft()
        case "link" where kind == .atom:
            guard let href = attributes["href"] else { break }
            let rel = attributes["rel"] ?? "alternate"
            if var draft = current {
                if rel == "alternate" { draft.alternateLink = draft.alternateLink ?? href }
                else if draft.link == nil && rel != "self" && rel != "edit" && rel != "replies" { draft.link = href }
                current = draft
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        text += String(decoding: CDATABlock, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = Self.local(elementName)
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        defer {
            if !stack.isEmpty { stack.removeLast() }
            text = ""
        }
        let isEntryEnd = (name == "item" && kind != .atom) || (name == "entry" && kind == .atom)
        if isEntryEnd, let draft = current {
            finish(draft)
            current = nil
            return
        }
        guard var draft = current else {
            // Feed-level title: direct child of channel (RSS/RDF) or of the Atom root.
            if name == "title", feedTitle == nil, !value.isEmpty {
                let parent = stack.dropLast().last
                if parent == "channel" || (kind == .atom && stack.count == 2) { feedTitle = value }
            }
            return
        }
        guard !value.isEmpty else { return }
        switch name {
        case "title": draft.title = draft.title ?? value
        case "link" where kind != .atom: draft.link = draft.link ?? value
        case "guid", "id": draft.guid = draft.guid ?? value
        case "pubDate", "published", "issued", "date": draft.published = draft.published ?? NewsFeedParser.parseDate(value)
        case "updated", "modified": draft.updated = draft.updated ?? NewsFeedParser.parseDate(value)
        case "description", "summary": draft.summary = draft.summary ?? value
        case "encoded", "content": draft.content = draft.content ?? value
        default: break
        }
        current = draft
    }

    func parser(_ parser: XMLParser, foundElementDeclarationWithName elementName: String, model: String) {
        sawDeclaration = true; parser.abortParsing()
    }

    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
        sawDeclaration = true; parser.abortParsing()
    }

    func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?) {
        sawDeclaration = true; parser.abortParsing()
    }

    func parser(_ parser: XMLParser, resolveExternalEntityName name: String, systemID: String?) -> Data? {
        sawDeclaration = true
        return nil
    }

    private func finish(_ draft: Draft) {
        let link = draft.alternateLink ?? draft.link
        let snippetSource = draft.summary ?? draft.content ?? ""
        var snippet = NewsFeedParser.plainText(snippetSource)
        if snippet.count > NewsFeedParser.maxSnippetCharacters {
            snippet = String(snippet.prefix(NewsFeedParser.maxSnippetCharacters)) + "…"
        }
        let title = draft.title.flatMap(NewsFeedParser.clean)
            ?? (snippet.isEmpty ? nil : String(snippet.prefix(90)))
            ?? link
            ?? "Untitled"
        entries.append(ParsedFeed.Entry(guid: draft.guid, title: title, link: link,
                                        published: draft.published ?? draft.updated, snippet: snippet))
    }
}

/// Fetches and parses one source through the shared WebClient.
struct NewsFeedFetcher: Sendable {
    let client: WebClient

    func fetch(_ source: NewsSource) async throws -> ParsedFeed {
        let url = try NewsSource.validatedFeedURL(source.url)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/rss+xml, application/atom+xml, application/xml;q=0.9, text/xml;q=0.8", forHTTPHeaderField: "Accept")
        request.httpShouldHandleCookies = false
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await client.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as NewsFeedError {
            throw error
        } catch {
            if (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw NewsFeedError.transport(error.localizedDescription)
        }
        try Task.checkCancellation()
        guard (200...299).contains(response.statusCode) else { throw NewsFeedError.httpStatus(response.statusCode) }
        return try NewsFeedParser.parse(data)
    }

    /// Binds parsed entries to a source with stable, feed-derived identifiers. No entry is dropped:
    /// duplicate identifiers get a numeric suffix instead of being discarded.
    static func items(from feed: ParsedFeed, source: NewsSource) -> [NewsItem] {
        let sourceTitle = feed.title ?? source.title ?? URL(string: source.url)?.host ?? source.url
        var seen: [String: Int] = [:]
        return feed.entries.map { entry in
            let key = entry.guid ?? entry.link ?? "\(entry.title)|\(entry.published?.timeIntervalSince1970 ?? 0)"
            var id = "\(source.id)|\(key)"
            let count = seen[id, default: 0]
            seen[id] = count + 1
            if count > 0 { id += "#\(count + 1)" }
            return NewsItem(id: id, sourceID: source.id, sourceTitle: sourceTitle, title: entry.title,
                            link: entry.link, published: entry.published, snippet: entry.snippet)
        }
    }
}
