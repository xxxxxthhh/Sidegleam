import Foundation

struct NewsAlert: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let symbol: String
    let headline: String
    let time: Date
    var unread = true
    var memberDigest: Data? = nil
    var archivedMemberDigest: Data? = nil

    enum Target: Equatable {
        case ranked(String), saved(String)

        var id: String {
            switch self { case .ranked(let id), .saved(let id): id }
        }
    }

    func target(ranked: [NewsRankedEvent], saved: [NewsSavedEvents.Entry]) -> Target? {
        if let match = destination(in: ranked) { return .ranked(match) }
        guard memberDigest != nil, let match = destination(in: saved.compactMap { $0.id == id ? $0.event : nil }) else { return nil }
        return .saved(match)
    }

    func destination(in events: [NewsRankedEvent]) -> String? {
        let matches = events.filter { $0.id == id }
        guard matches.count == 1, let event = matches.first, event.importance == .high,
              event.rankedAt == time || (memberDigest != nil && event.rankedAt.timeIntervalSince1970 == floor(time.timeIntervalSince1970)),
              event.members.contains(where: { member in
                  String(member.title.prefix(300)) == headline && NewsAlerts.symbols(in: member.title).contains(symbol)
                      && (memberDigest == nil || member.identityDigest == memberDigest || member.identityDigest == archivedMemberDigest)
              }) else { return nil }
        return event.id
    }
}

struct NewsAlerts: Codable, Hashable, Sendable {
    var enabled = false
    var seen: [String] = []
    var log: [NewsAlert] = []
    var seenMembers: [Data]? = nil

    // Explicit tags and DeskBoard numeric listings only: four to six digits with
    // .HK/.SS/.SZ, exactly four digits with Taiwan .TW or Tokyo .T, or exactly six
    // digits with Korea .KS (DeskBoard defaults such as 2330.TW, 9984.T and
    // 005930.KS; leading zeros are kept). 2330.TW, 2330.T, 2330:TWSE and TSM stay
    // separate codes. Do not infer company names, provider aliases or other venues,
    // or treat words in generated summaries as evidence.
    private static let pattern = try! NSRegularExpression(pattern:
        #"(?<![A-Za-z0-9_.$:-])(?:(?<![/@=])\$?([0-9]{4,6}\.(?:HK|SS|SZ)|[0-9]{4}\.TW?|[0-9]{6}\.KS)(?![/@])|\$([0-9]{4,6}:[A-Z][A-Z0-9_]{0,14})|\$([A-Z][A-Z0-9.-]{0,23}(?::[A-Z0-9_]{1,15})?)|[\[【［]([A-Z0-9][A-Z0-9.-]{0,23}(?::[A-Z0-9_]{1,15})?)[\]】］]|[(（]([A-Z0-9_]{1,15})[:：]\s*([A-Z0-9][A-Z0-9.-]{0,23})[)）])(?![A-Za-z0-9_:-]|\.[A-Za-z0-9])"#)

    static func symbols(in title: String) -> [String] {
        tags(in: title).map(\.code)
    }

    /// `symbols(in:)` with the UTF-16 range of each whole tag (marker and brackets included), for callers that must
    /// keep a tagged code out of a later plain-text scan.
    static func tags(in title: String) -> [(code: String, range: NSRange)] {
        let text = title as NSString
        return pattern.matches(in: title, range: NSRange(location: 0, length: text.length)).compactMap { match in
            func part(_ index: Int) -> String? {
                let range = match.range(at: index)
                return range.location == NSNotFound ? nil : text.substring(with: range)
            }
            if let code = part(1) ?? part(2) { return (code, match.range) }
            if let code = part(3) { return (code.trimmingCharacters(in: CharacterSet(charactersIn: ".")), match.range) }
            let tag = text.substring(with: match.range)
            guard let open = tag.first, let close = tag.last,
                  ["[]", "【】", "［］", "()", "（）"].contains(String(open) + String(close)) else { return nil }
            if let code = part(4) { return (code, match.range) }
            guard let venue = part(5), let ticker = part(6) else { return nil }
            return (ticker + ":" + venue, match.range)
        }
    }

    mutating func evaluate(_ events: [NewsRankedEvent], watched: Set<String>, now: Date) {
        guard enabled, !watched.isEmpty else { return }
        func recent(_ date: Date) -> Bool { (0..<3600).contains(now.timeIntervalSince(date)) }
        var keys = Set(seen)
        var fresh: [NewsAlert] = []
        var covered = Set(seenMembers ?? [])
        var additions: [Data] = []
        for event in events where event.importance == .high && recent(event.rankedAt) && !keys.contains(event.id) {
            guard let start = event.batchStartedAt, start <= event.rankedAt, recent(start) else { continue }
            // All eligible members are covered by this event, including after regrouping.
            var selected: NewsAlert?
            for member in event.members {
                if let published = member.published {
                    guard recent(published) else { continue }
                } else {
                    guard let discovered = member.discoveredAt, discovered <= start, recent(discovered) else { continue }
                }
                guard let symbol = Self.symbols(in: member.title).first(where: watched.contains) else { continue }
                let digest = member.identityDigest
                let archived = member.archivedIdentityDigest
                guard !covered.contains(digest), covered.insert(archived).inserted else { continue }
                additions.append(archived)
                if selected == nil {
                    selected = NewsAlert(id: event.id, symbol: symbol, headline: String(member.title.prefix(300)),
                                         time: event.rankedAt, memberDigest: digest,
                                         archivedMemberDigest: archived == digest ? nil : archived)
                }
            }
            guard let selected else { continue }
            keys.insert(event.id)
            seen.append(event.id)
            fresh.append(selected)
        }
        guard !fresh.isEmpty else { return }
        seen = Array(seen.suffix(AlertState.firedLimit))
        seenMembers = Array(((seenMembers ?? []) + additions).suffix(AlertState.firedLimit))
        log = Array((fresh + log).sorted { $0.time > $1.time }.prefix(AlertState.logLimit))
    }
}
