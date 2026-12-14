import Foundation

/// Compare publisher timestamps with the original action, even when reopening an archive later.
struct NewsPublication {
    let latest: Date?
    let dated: Int
    let total: Int
    let recorded: Date

    init(_ dates: [Date?], recorded: Date) {
        let values = dates.compactMap { $0 }
        latest = values.max()
        dated = values.count
        total = dates.count
        self.recorded = recorded
    }

    var inconsistent: Bool { latest.map { $0 > recorded } ?? false }

    func label(chinese: Bool, saved: Bool = false, calendar: Calendar = .current) -> String {
        guard let latest else { return chinese ? "无发布日期" : "No publication date" }
        let locale = Locale(identifier: chinese ? "zh_CN" : "en_US")
        let stamp = latest.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale,
                                                     calendar: calendar, timeZone: calendar.timeZone))
        let prefix = total > 1 ? (chinese ? "最新发布 " : "Latest publication ") : (chinese ? "发布于 " : "Published ")
        var text = prefix + stamp
        if dated < total { text += chinese ? " · \(dated)/\(total) 条有日期" : " · \(dated)/\(total) dated" }
        if inconsistent {
            text += saved ? (chinese ? " · 晚于收藏时间" : " · After save time")
                          : (chinese ? " · 晚于入流时间" : " · After ranking")
        }
        return text
    }
}

extension NewsRankedEvent {
    var publication: NewsPublication { NewsPublication(members.map(\.published), recorded: rankedAt) }
}

/// Presentation only. Never changes ranking inputs, saved records or alert rules.
struct NewsSelection {
    let holdings: Set<String>
    let onlyHeld: Bool
    let query: String

    let names: [String: String]
    private let titleLookups: [(String, NSRegularExpression)]

    init(positions: [Position], onlyHeld: Bool, query: String, localNames: [String: String] = [:]) {
        let listed = Set(positions.map(\.symbol))
        let available = localNames.filter { listed.contains($0.key) && !$0.value.isEmpty }
        names = available
        let terms = Set(query.uppercased().split(whereSeparator: \.isWhitespace).map(String.init))
        titleLookups = available.compactMap { symbol, name in
            guard terms.contains(symbol), name != symbol,
                  !available.contains(where: { $0.key != symbol && $0.value.caseInsensitiveCompare(name) == .orderedSame }) else { return nil }
            let han = name.range(of: #"\p{Han}"#, options: .regularExpression) != nil
            guard name.count >= (han ? 2 : 4), name.contains(where: \.isLetter) else { return nil }
            let boundary = han ? "" : #"[A-Za-z0-9_]"#
            let literal = NSRegularExpression.escapedPattern(for: name)
            let pattern = han ? literal : "(?<!" + boundary + ")" + literal + "(?!" + boundary + ")"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
            return (symbol, regex)
        }
        holdings = Set(positions.filter { $0.shares.isFinite && $0.shares != 0 }.map(\.symbol))
        self.onlyHeld = onlyHeld && !holdings.isEmpty
        self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    enum ActiveFilters: Equatable {
        case none, search, holdings, both
    }

    var activeFilters: ActiveFilters {
        if onlyHeld { return query.isEmpty ? .holdings : .both }
        return query.isEmpty ? .none : .search
    }

    func hidesAll(total: Int, matching: Int) -> Bool {
        total > 0 && matching == 0 && activeFilters != .none
    }

    func held(_ title: String) -> Bool {
        !holdings.isEmpty && !holdings.isDisjoint(with: NewsCompany.symbols(title))
    }

    func held(_ event: NewsRankedEvent) -> Bool {
        event.members.contains { held($0.title) }
    }

    func stories(_ items: [NewsItem]) -> [NewsItem] {
        items.filter { item in
            (!onlyHeld || held(item.title)) && matches(item.title, [item.sourceTitle, item.snippet])
        }
    }

    func saved(_ items: [SavedNewsItem]) -> [SavedNewsItem] {
        items.filter { (!onlyHeld || held($0.title)) && matches($0.title, [$0.sourceTitle]) }
    }

    // Only original, untagged headlines may supply a local-name hint for an exact ticker query.
    private func searchFields(_ title: String) -> [String] {
        let tags = NewsCompany.symbols(title)
        if !tags.isEmpty { return tags + tags.compactMap { names[$0] } }
        let range = NSRange(title.startIndex..., in: title)
        return titleLookups.compactMap { symbol, regex in
            regex.firstMatch(in: title, range: range) == nil ? nil : symbol
        }
    }

    private func matches(_ title: String, _ other: [String]) -> Bool {
        query.isEmpty || NewsSearch.matches(query, [title] + other + searchFields(title))
    }

    var filtering: Bool { onlyHeld || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    static func fresh(_ event: NewsRankedEvent, at now: Date) -> Bool {
        (0..<3600).contains(now.timeIntervalSince(event.rankedAt))
    }

    static func recentCount(_ days: [Day], at now: Date) -> Int {
        days.reduce(0) { count, day in
            count + day.visible.filter {
                $0.importance != .low && (0...86_400).contains(now.timeIntervalSince($0.rankedAt))
            }.count
        }
    }

    struct Day: Identifiable {
        let id: Date
        let visible: [NewsRankedEvent]
        let lowCount: Int
        let expanded: Bool
        var total: Int { visible.count + (expanded ? 0 : lowCount) }

        func label(chinese: Bool, now: Date, calendar: Calendar = .current) -> String {
            Self.label(id, chinese: chinese, now: now, calendar: calendar)
        }

        static func label(_ id: Date, chinese: Bool, now: Date, calendar: Calendar = .current) -> String {
            if calendar.isDate(id, inSameDayAs: now) { return chinese ? "今天" : "Today" }
            if let prior = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(id, inSameDayAs: prior) {
                return chinese ? "昨天" : "Yesterday"
            }
            return DayStamp.string(from: id, calendar: calendar)
        }
    }

    struct SavedDay: Identifiable {
        let id: Date
        let entries: [NewsSavedEvents.Entry]
    }

    func savedDays(_ entries: [NewsSavedEvents.Entry], calendar: Calendar = .current) -> [SavedDay] {
        rankedGroups(entries, calendar: calendar, event: { $0.event }).map { SavedDay(id: $0.day, entries: $0.rows) }
    }

    private func rankedGroups<Row>(_ input: [Row], calendar: Calendar, event: (Row) -> NewsRankedEvent) -> [(day: Date, rows: [Row])] {
        let matches = input.filter { includes(event($0)) }
        let prioritize = matches.contains { held(event($0)) }
        let groups = Dictionary(grouping: matches) { calendar.startOfDay(for: event($0).rankedAt) }
        return groups.keys.sorted(by: >).map { day in
            let rows = (groups[day] ?? []).sorted { event($0).rankedAt > event($1).rankedAt }
            guard prioritize else { return (day, rows) }
            var buckets = Array(repeating: [Row](), count: 4)
            for row in rows {
                let ranked = event(row)
                let index = (ranked.importance == .high ? 0 : 2) + (held(ranked) ? 0 : 1)
                buckets[index].append(row)
            }
            return (day, buckets.flatMap { $0 })
        }
    }

    func includes(_ event: NewsRankedEvent) -> Bool {
        guard !onlyHeld || held(event) else { return false }
        guard !query.isEmpty else { return true }
        let fields = event.members.flatMap { [$0.title, $0.sourceTitle] + searchFields($0.title) }
        return NewsSearch.matches(query, [event.title] + fields)
    }

    func days(_ events: [NewsRankedEvent], expanded: Set<Date>, calendar: Calendar = .current) -> [Day] {
        let revealAll = filtering
        return rankedGroups(events, calendar: calendar, event: { $0 }).map { day, rows in
            let main = rows.filter { revealAll || $0.importance != .low }
            let low = rows.filter { !revealAll && $0.importance == .low }
            let show = expanded.contains(day)
            return Day(id: day, visible: show ? main + low : main, lowCount: low.count, expanded: show)
        }
    }
}

/// Reader stepping in the list's visible order. Presentation only; no wrap-around, no stored state.
struct NewsReaderNavigation {
    let position: Int // 1-based
    let total: Int
    let previous: String?
    let next: String?

    init?(ids: [String], selected: String?) {
        guard ids.count > 1, let selected, let index = ids.firstIndex(of: selected) else { return nil }
        position = index + 1
        total = ids.count
        previous = index > 0 ? ids[index - 1] : nil
        next = index + 1 < ids.count ? ids[index + 1] : nil
    }
}

/// Where News reopens after another workspace page replaced it during the current Personal session. In memory only;
/// never written to disk and holds no story text, drafts or send approvals. One point for the whole page, not per section.
struct NewsReturnPoint: Equatable {
    var section: NewsSidebarSelection = .all
    var query = ""
    var onlyHeld = false
    var expandedDays: Set<Date> = []
    var selectedID: String?
    /// Expanded days are local midnights, so they only apply in the time zone they were opened in.
    var timeZone = Calendar.current.timeZone.identifier

    /// Drops what no longer exists: a removed source or a hidden AI ranked section falls back to All stories without a
    /// selection, and Holdings only needs a held listing. Row visibility is checked separately once the list is known.
    func restored(sources: Set<String>, rankedAvailable: Bool, holdings: Bool,
                  timeZone: String = Calendar.current.timeZone.identifier) -> NewsReturnPoint {
        var point = self
        let missing: Bool = switch section {
        case .source(let id): !sources.contains(id)
        case .ranked: !rankedAvailable
        case .all, .saved, .savedEvents: false
        }
        if missing {
            point.section = .all
            point.selectedID = nil
        }
        if !holdings { point.onlyHeld = false }
        if timeZone != self.timeZone { point.expandedDays = [] }
        point.timeZone = timeZone
        return point
    }

    /// An explicit alert destination wins: its section and row, no search or Holdings only that could hide it, and its
    /// day's low-priority rows shown when the event itself is low priority. Other expanded days stay as they were.
    func revealing(_ target: NewsAlert.Target, lowDay: Date? = nil) -> NewsReturnPoint {
        var point = self
        if case .saved = target { point.section = .savedEvents } else { point.section = .ranked }
        point.query = ""
        point.onlyHeld = false
        point.selectedID = target.id
        if let lowDay { point.expandedDays.insert(lowDay) }
        return point
    }

    /// Keeps the selection only while the list shows it; a hidden, filtered-out or deleted row is never opened.
    func keepingSelection(in order: [String]) -> NewsReturnPoint {
        guard let id = selectedID, !order.contains(id) else { return self }
        var point = self
        point.selectedID = nil
        return point
    }
}

/// The personal workspace's holder for `NewsReturnPoint`; see `SessionMemory`.
typealias NewsReturnMemory = SessionMemory<NewsReturnPoint>

/// One-shot way back from a feed story opened with Read in feed from a ranked or saved event reader. In memory only;
/// dropped once another list or story is chosen. Holds the event version as read so a changed copy is never reopened.
struct NewsEventReturn: Equatable {
    /// The event's list as it was: section, search, Holdings only, expanded days and the event's row.
    let origin: NewsReturnPoint
    let event: NewsRankedEvent
    /// The feed story the reader opened.
    let itemID: String

    init?(origin: NewsReturnPoint, event: NewsRankedEvent, itemID: String) {
        guard origin.section == .ranked || origin.section == .savedEvents, origin.selectedID == event.id else { return nil }
        self.origin = origin
        self.event = event
        self.itemID = itemID
    }

    /// Still the same reading: the opened story in All stories.
    func applies(section: NewsSidebarSelection, selectedID: String?) -> Bool {
        section == .all && selectedID == itemID
    }

    /// The list to reopen, or nil when the event is gone or changed, its section is hidden, Holdings only can no longer
    /// apply (never silently widened), or the restored list no longer shows it. `order` returns the on-screen row IDs.
    func destination(current: NewsRankedEvent?, rankedAvailable: Bool, holdings: Bool,
                     timeZone: String = Calendar.current.timeZone.identifier,
                     order: (NewsReturnPoint) -> [String]) -> NewsReturnPoint? {
        guard current == event else { return nil }
        let point = origin.restored(sources: [], rankedAvailable: rankedAvailable, holdings: holdings, timeZone: timeZone)
        guard point.section == origin.section, point.onlyHeld == origin.onlyHeld, order(point).contains(event.id) else { return nil }
        return point
    }
}
