import Foundation

/// Display names identify feed labels, not independently verified publishers.
struct NewsEventSources {
    let names: [String]
    let headlines: String
    var compact: String { names.prefix(2).joined(separator: " · ") }
    var remaining: Int { max(0, names.count - 2) }

    init(_ event: NewsRankedEvent, chinese: Bool) {
        var seen = Set<String>()
        var labels = [String]()
        var lines = [String]()
        for member in event.members {
            let name = Self.singleLine(member.sourceTitle)
            if !name.isEmpty && seen.insert(name).inserted { labels.append(name) }
            let display = name.isEmpty ? (chinese ? "来源未知" : "Unknown source") : name
            lines.append(display + (chinese ? "：" : ": ") + Self.singleLine(member.title))
        }
        names = labels
        headlines = lines.joined(separator: "\n")
    }

    private static func singleLine(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

extension NewsRankedMember {
    func matchesSnapshot(_ item: NewsItem) -> Bool {
        self == NewsRankedMember(item: item)
    }
}
