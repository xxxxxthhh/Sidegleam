import Foundation

struct NewsArticle: Equatable {
    enum Basis: String, Encodable { case paragraphs, structured, description, plain }
    let basis: Basis
    let text: String

    static func extract(_ raw: String, html: Bool) -> Self? {
        guard raw.utf8.count <= 400_000, !raw.contains("\0") else { return nil }
        func clean(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        func result(_ text: String, _ basis: Basis) -> Self? {
            let value = clean(text)
            guard value.count >= 80 else { return nil }
            let lower = value.prefix(600).lowercased()
            guard !["enable javascript", "verify you are human", "are you a robot", "access denied", "just a moment", "cloudflare", "please enable cookies", "请完成验证", "访问被拒绝"].contains(where: lower.contains) else { return nil }
            return Self(basis: basis, text: String(value.prefix(2000)))
        }
        guard html else { return result(raw, .plain) }
        guard raw.range(of: #"(?i)<!\s*entity|<!\s*doctype(?!\s+html\s*>)|<\?xml"#, options: .regularExpression) == nil,
              !raw.isEmpty else { return nil }
        // Foundation's HTML tidy pass can unwrap HTML5 section elements.
        let prepared = raw.replacingOccurrences(of: #"(?i)<(nav|footer|header|aside|article|main|template)\b"#, with: "<div data-news-section=\"$1\"", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)</(nav|footer|header|aside|article|main|template)\s*>"#, with: "</div>", options: .regularExpression)
        guard let doc = try? XMLDocument(data: Data(prepared.utf8), options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]),
              let root = doc.rootElement() else { return nil }
        var structured = "", description = ""
        var paragraphs = [String](), article = [String]()
        func inspect(_ value: Any, depth: Int) {
            guard depth < 24 else { return }
            if let object = value as? [String: Any] {
                if let body = object["articleBody"] as? String, body.utf8.count > structured.utf8.count { structured = body }
                for child in object.values { inspect(child, depth: depth + 1) }
            } else if let array = value as? [Any] {
                for child in array { inspect(child, depth: depth + 1) }
            }
        }
        func visit(_ element: XMLElement, inside: Bool, depth: Int) {
            guard depth < 80 else { return }
            let tag = element.attribute(forName: "data-news-section")?.stringValue?.lowercased() ?? element.name?.lowercased() ?? ""
            func attr(_ name: String) -> String { element.attribute(forName: name)?.stringValue ?? "" }
            guard !["nav", "footer", "header", "aside", "style", "noscript", "form", "template", "iframe"].contains(tag),
                  element.attribute(forName: "hidden") == nil, attr("aria-hidden") != "true",
                  !attr("class").lowercased().split(whereSeparator: \.isWhitespace).contains(where: { ["ad", "advertisement", "related", "promo"].contains($0) }) else { return }
            if tag == "script" {
                if attr("type").lowercased() == "application/ld+json", let text = element.stringValue,
                   let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) { inspect(object, depth: 0) }
                return
            }
            if tag == "meta", ["description", "og:description"].contains(attr("name").lowercased()) || attr("property").lowercased() == "og:description" {
                let candidate = clean(attr("content"))
                if candidate.count > description.count { description = candidate }
            }
            if tag == "p" {
                func visible(_ node: XMLNode, level: Int) -> String {
                    guard level < 80 else { return "" }
                    if node.kind == .text { return node.stringValue ?? "" }
                    guard let part = node as? XMLElement,
                          !["script", "style", "noscript", "iframe", "template"].contains(part.name?.lowercased() ?? ""),
                          part.attribute(forName: "hidden") == nil, part.attribute(forName: "aria-hidden")?.stringValue != "true" else { return "" }
                    return (part.children ?? []).map { visible($0, level: level + 1) }.joined()
                }
                let text = clean(visible(element, level: depth))
                if text.count >= 20 {
                    if inside { article.append(text) } else { paragraphs.append(text) }
                }
                return
            }
            for case let child as XMLElement in element.children ?? [] {
                visit(child, inside: inside || tag == "article" || tag == "main", depth: depth + 1)
            }
        }
        visit(root, inside: false, depth: 0)
        var seen = Set<String>()
        let prose = (article.isEmpty ? paragraphs : article).filter { seen.insert($0).inserted }.joined(separator: " ")
        let body = clean(structured)
        if max(prose.count, body.count) < 80 { return result(description, .description) }
        return body.count > prose.count ? result(body, .structured) : result(prose, .paragraphs)
    }
}

struct NewsArticleSelection: Equatable {
    private(set) var items = [String: NewsArticle]()
    var count: Int { items.values.reduce(0) { $0 + $1.text.count } }
    mutating func attach(_ article: NewsArticle, to id: String) -> Bool {
        guard items[id] == nil, items.count < 3, 4000 - count >= 200 else { return false }
        items[id] = NewsArticle(basis: article.basis, text: String(article.text.prefix(min(2000, 4000 - count))))
        return true
    }
    mutating func remove(_ id: String) { items[id] = nil }
}
