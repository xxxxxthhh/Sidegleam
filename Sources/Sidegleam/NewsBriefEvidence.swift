import SwiftUI

struct NewsBriefEvidence: Codable, Equatable {
    let article: Int
    let feed: Int
    let descriptions: Int
    enum Level { case article, feed, limited }
    var level: Level { article >= 300 ? .article : feed >= 60 ? .feed : .limited }
    var needsReview: Bool { article < 300 }

    init(_ reports: [NewsEventBrief.Report]) {
        article = reports.reduce(0) { $0 + ($1.pastedBasis == .description ? 0 : $1.pasted?.count ?? 0) }
        feed = reports.reduce(0) { $0 + ($1.excerpt?.count ?? 0) }
        descriptions = reports.count { $0.pastedBasis == .description }
    }

    func label(_ chinese: Bool) -> String {
        let title: String
        switch level {
        case .article: title = chinese ? "含报道摘录" : "Article excerpts"
        case .feed: title = chinese ? "以订阅摘要为主" : "Feed excerpts"
        case .limited: title = chinese ? "材料有限" : "Limited evidence"
        }
        var line = title + (chinese ? " · 正文 \(article) 字符 · 摘要 \(feed) 字符" : " · Article \(article) chars · Feed \(feed) chars")
        if descriptions > 0 { line += chinese ? " · 网页描述 \(descriptions) 篇" : " · Page descriptions \(descriptions)" }
        return line
    }
}

struct NewsHeadlineSearch: Identifiable {
    let title: String
    let url: URL
    var id: String { url.absoluteString }

    init?(_ member: NewsRankedMember) {
        let query = member.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !query.isEmpty, var components = URLComponents(string: "https://duckduckgo.com/") else { return nil }
        title = String(query.prefix(240))
        components.queryItems = [URLQueryItem(name: "q", value: title)]
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let destination = components.url else { return nil }
        url = destination
    }
}

struct NewsBriefReview: View {
    let event: NewsRankedEvent
    let chinese: Bool
    @State private var selected: NewsHeadlineSearch?
    @Environment(\.openURL) private var openURL
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    var body: some View {
        Menu(t("Check a headline in browser…", "在浏览器中查证原标题…")) {
            ForEach(event.members.prefix(60), id: \.itemID) { member in
                if let search = NewsHeadlineSearch(member) {
                    Button { selected = search } label: { Text(verbatim: search.title) }
                }
            }
        }.fixedSize()
        .sheet(item: $selected) { search in
            VStack(alignment: .leading, spacing: 14) {
                Text(t("Search DuckDuckGo?", "使用 DuckDuckGo 搜索？")).font(.headline)
                Text(verbatim: search.title).textSelection(.enabled)
                Text(t("Your browser sends the text above to DuckDuckGo. Results stay in the browser. They are not added to your brief.", "浏览器会将上方文字发送给 DuckDuckGo。搜索结果留在浏览器中，不会自动加入简报。"))
                HStack {
                    Button(t("Cancel", "取消")) { selected = nil }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(t("Open search", "打开搜索")) { selected = nil; openURL(search.url) }
                }
            }.padding(20).frame(width: 420)
        }
    }
}
