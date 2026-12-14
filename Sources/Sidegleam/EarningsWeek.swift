import SwiftUI

/// Display metadata stays outside events, calendar exports and fetch targets.
struct EarningsNames {
    private let names: [String: String]

    init(symbols: [String], lookup: (String) -> String?) {
        var values: [String: String] = [:]
        for symbol in Set(symbols) where EarningsCodec.cleanSymbol(symbol) == symbol {
            guard let raw = lookup(symbol), let name = try? Watchlist.checkedName(raw), name != symbol else { continue }
            values[symbol] = name
        }
        names = values
    }

    subscript(_ event: EarningsEvent) -> String? {
        event.source == .sample ? nil : names[event.symbol]
    }

    func peerName(_ symbol: String, for report: EarningsEvent) -> String? {
        report.source == .sample ? nil : names[symbol]
    }

    /// Local watchlist name for an exact listing, for display only.
    func local(_ symbol: String) -> String? { names[symbol] }
}

/// UTC arithmetic advances date labels without skipping days at DST transitions.
struct EarningsWeek: Equatable {
    private(set) var page = 0
    private(set) var pinned = false

    mutating func togglePin() { if page != 0 { pinned.toggle() } }
    private(set) var anchor: String?
    private(set) var selection: String?

    func days(today: String) -> [String] {
        (0..<7).compactMap { EarningsDay.shifted(anchor ?? today, by: $0) }
    }

    func canMove(_ direction: Int, today: String, earliest: String?) -> Bool {
        if direction == -1 {
            return page > 0 || (earliest.map { $0 < (anchor ?? today) } ?? false)
        }
        return direction == 1 && page < 8
    }

    mutating func move(_ direction: Int, today: String, earliest: String?) {
        guard canMove(direction, today: today, earliest: earliest),
              let start = EarningsDay.shifted(anchor ?? today, by: direction * 7) else { return }
        pinned = false
        page += direction
        anchor = page == 0 ? nil : start
        selection = nil
    }

    mutating func select(_ day: String, today: String) {
        guard days(today: today).contains(day) else { return }
        selection = selection == day ? nil : day
    }

    /// The current page rolls with today, so a single day that left its window clears. Other pages keep absolute dates.
    func keepingDay(today: String) -> EarningsWeek {
        var week = self
        if let day = selection, !days(today: today).contains(day) { week.selection = nil }
        return week
    }

    struct Bucket: Identifiable {
        let id: String
        let events: [EarningsEvent]
        let today: String
        var reported: Int { events.count { $0.isReported } }
        let now: Date?
        var awaiting: Int { events.count { $0.outcome(today: today, now: now) == .awaiting } }
        var upcoming: Int { events.count { $0.outcome(today: today, now: now) == .upcoming } }
        var callsOnly: Int { events.count { !$0.hasReleaseDay && !$0.isReported } }
    }

    enum CardStatus {
        case reported, missing, stale, call, confirmed, unconfirmed

        init(_ event: EarningsEvent, today: String, now: Date?) {
            switch event.outcome(today: today, now: now) {
            case .beat, .miss, .inline, .noEstimate: self = .reported
            case .awaiting: self = .missing
            case .stale: self = .stale
            case .callOnly: self = .call
            case .upcoming: self = event.dateStatus == .confirmed ? .confirmed : .unconfirmed
            }
        }

        var icon: String {
            switch self {
            case .reported: "checkmark.circle.fill"
            case .missing: "exclamationmark.circle.fill"
            case .stale: "clock.badge.exclamationmark"
            case .call: "phone.fill"
            case .confirmed: "circle.fill"
            case .unconfirmed: "circle"
            }
        }

        var tint: Color {
            switch self {
            case .reported: .green
            case .missing, .stale: .orange
            case .call, .confirmed: .primary
            case .unconfirmed: .secondary
            }
        }
    }

    struct Card {
        let shown: [EarningsEvent]
        let hidden: Int

        init(_ input: [EarningsEvent], placements: [String: EarningsPlacement], now: Date? = nil,
             watched: Set<String> = [], bellwethers: Set<String> = []) {
            // Preserve agenda order for ties and reserve a place for every occupied slot.
            let groups = Dictionary(grouping: input) { placements[$0.id]?.slot }
            let order: [EarningsPlacement.Slot?] = [.morning, .afternoon, .evening, nil]
            func priority(_ event: EarningsEvent) -> Int {
                let rank = bellwethers.contains(event.symbol) ? 0 : watched.contains(event.symbol) ? 1 : 2
                guard let now else { return rank }
                let times = [placements[event.id]?.instant, event.scheduledCall?.instant].compactMap { $0 }
                let passed = !times.isEmpty && times.allSatisfy { $0 < now }
                return rank + (passed ? 3 : 0)
            }
            let events = order.flatMap { slot -> [EarningsEvent] in
                guard let rows = groups[slot] else { return [] }
                let ranked = Dictionary(grouping: rows, by: priority)
                return (0...5).flatMap { ranked[$0] ?? [] }
            }
            var slots = Set<EarningsPlacement.Slot?>()
            var visible = Set<String>()
            for event in events where slots.insert(placements[event.id]?.slot).inserted {
                visible.insert(event.id)
            }
            for event in events {
                if visible.count >= 5 { break }
                visible.insert(event.id)
            }
            shown = events.filter { visible.contains($0.id) }
            hidden = events.count - shown.count
        }
    }

    struct Recap {
        private var reports: [EarningsEvent] = []
        var reported: Int { reports.count }

        func peerReports(in book: EarningsImpactBook) -> [EarningsEvent] {
            let members = Set(book.groups.flatMap(\.symbols))
            let ids = Set(book.groups.map(\.id))
            return reports.filter { event in
                members.contains(event.symbol) || (book.related[event.symbol]?.contains(where: ids.contains) == true)
            }
        }
        private(set) var beats = 0
        private(set) var misses = 0
        private(set) var inline = 0
        private(set) var paired = 0
        private(set) var beatAndFell = 0
        private(set) var up = 0
        private(set) var moves = 0
        let median: Double?
        var compared: Int { beats + misses + inline }

        init(_ rows: [EarningsEvent], quotes: [String: QuoteHistory], now: Date) {
            var changes: [Double] = []
            for row in rows where row.isReported && !row.callOnly && row.source != .sample {
                if let at = row.reportedTime?.instant, at > now { continue }
                reports.append(row)
                let event = EarningsConsensus.attached(row, now: now)
                let eps = EarningsMath.verdict(actual: event.epsActual, estimate: event.epsEstimate, tolerance: EarningsMath.epsTolerance)
                switch eps {
                case .beat: beats += 1
                case .miss: misses += 1
                case .inline: inline += 1
                case nil: break
                }
                guard let history = quotes[event.symbol], history.symbol == event.symbol, history.fetchedAt <= now,
                      let change = EarningsImpact.reaction(event, history: history, now: now).change, change.isFinite else { continue }
                changes.append(change)
                if change > 0 { up += 1 }
                if let eps {
                    paired += 1
                    if eps == .beat && change < 0 { beatAndFell += 1 }
                }
            }
            moves = changes.count
            median = EarningsImpact.Stats.median(changes)
        }
    }

    struct SlotHeader {
        let day: String
        let slot: EarningsPlacement.Slot?
        var count: Int
    }

    struct Agenda {
        // Keep a flat list of event IDs for selection and scroll-to-row navigation.
        var slotHeaders: [String: SlotHeader] {
            var headers: [String: SlotHeader] = [:]
            var first: String?
            for event in rows {
                guard let position = placements[event.id] else { continue }
                if let first, let current = headers[first], current.day == position.day, current.slot == position.slot {
                    headers[first]?.count += 1
                } else {
                    first = event.id
                    headers[event.id] = SlotHeader(day: position.day, slot: position.slot, count: 1)
                }
            }
            return headers
        }

        let days: [Bucket]
        let earliest: String?
        let placements: [String: EarningsPlacement]
        let rows: [EarningsEvent]
        let next: EarningsPlacement.Item?
        let recent: EarningsPlacement.Item?
    }

    func agenda(_ pool: [EarningsEvent], today: String, now: Date? = nil,
                quotes: [String: QuoteHistory] = [:], local: TimeZone? = nil) -> Agenda {
        let dates = days(today: today)
        let scheduled = Set(dates)
        var placements: [String: EarningsPlacement] = [:]
        typealias Item = EarningsPlacement.Item
        var groups: [String: [Item]] = [:]
        var earliest: String?
        var next: Item?
        var recent: Item?
        for event in pool where event.hasReleaseDay || event.scheduledCall != nil {
            let position = EarningsPlacement.resolve(event, quote: quotes[event.symbol], local: local)
            let item = Item(event: event, position: position)
            earliest = min(earliest ?? position.day, position.day)
            if scheduled.contains(position.day) {
                placements[event.id] = position
                groups[position.day, default: []].append(item)
            } else if page == 0 && selection == nil {
                if position.day > (dates.last ?? today), !event.isReported,
                   next.map({ Item.earlier(item, $0) }) ?? true { next = item }
                if position.day < today, event.isReported,
                   recent.map({ Item.earlier($0, item) }) ?? true { recent = item }
            }
        }
        let buckets = dates.map { day in
            let rows = (groups[day] ?? []).sorted(by: Item.earlier).map(\.event)
            return Bucket(id: day, events: rows, today: today, now: now)
        }
        let visible = buckets.first { $0.id == selection }?.events ?? buckets.flatMap(\.events)
        return Agenda(days: buckets, earliest: earliest, placements: placements, rows: visible,
                      next: visible.isEmpty ? next : nil, recent: visible.isEmpty ? recent : nil)
    }

    func buckets(_ pool: [EarningsEvent], today: String, now: Date? = nil) -> [Bucket] {
        agenda(pool, today: today, now: now).days
    }

    func rows(_ pool: [EarningsEvent], today: String) -> [EarningsEvent] {
        agenda(pool, today: today).rows
    }
}

/// Where Earnings reopens after another page replaced it in the same Personal session. Memory only: no modal, draft,
/// authorization or data source. Explicit symbol, report and alert targets ignore its filters and selection.
struct EarningsReturnPoint: Equatable {
    var scope = EarningsScope.upcoming
    var symbolFilter = ""
    var watchOnly = false
    var week = EarningsWeek()
    var localDates = true
    var weekCards = false
    var selection: String?

    /// On mount: a day that rolled out of the current page clears; a fixed page keeps its dates, day and pin.
    func reopened(today: String, watched: Bool) -> EarningsReturnPoint {
        var point = self
        point.week = week.keepingDay(today: today)
        if !watched { point.watchOnly = false }
        return point
    }

    /// After the calendar loads: a symbol filter needs a calendar entry or a watched listing.
    func loaded(calendar: Set<String>, watched: Set<String>) -> EarningsReturnPoint {
        var point = self
        if !symbolFilter.isEmpty, !calendar.contains(symbolFilter), !watched.contains(symbolFilter) { point.symbolFilter = "" }
        if watched.isEmpty { point.watchOnly = false }
        return point
    }
}

/// The Personal workspace's holder for `EarningsReturnPoint`; see `SessionMemory`. Earnings writes on every change,
/// never on disappear.
typealias EarningsReturnMemory = SessionMemory<EarningsReturnPoint>

struct EarningsWeekStrip: View {
    @Binding var week: EarningsWeek
    @Binding var localDates: Bool
    @Binding var cards: Bool
    let watched: Set<String>
    let names: EarningsNames
    let company: CompanyContext
    let impact: (EarningsEvent) -> (text: String, tint: Color)?
    let bellwethers: Set<String>
    let current: String?
    let choose: (String) -> Void
    let agenda: EarningsWeek.Agenda
    let today: String
    let chinese: Bool

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        let days = agenda.days
        let earliest = agenda.earliest
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                arrow(-1, earliest)
                Text(week.page == 0 ? t("Next 7 days", "未来七天") : week.page < 0 ? t("History", "历史") : t("Future", "未来"))
                    .fontWeight(.semibold)
                arrow(1, earliest)
                if week.page != 0 {
                    Button(t("Today", "回到当前")) { week = EarningsWeek() }.controlSize(.small)
                    let pinLabel = week.pinned ? t("Resume automatic return", "恢复自动返回") : t("Pin this page", "固定此页")
                    Button { week.togglePin() } label: {
                        Image(systemName: week.pinned ? "pin.fill" : "pin")
                    }.controlSize(.small).accessibilityLabel(pinLabel)
                        .help(week.pinned ? pinLabel : t("Pin this page to prevent return after 3 idle minutes", "固定此页，暂停闲置三分钟后自动返回"))
                }
                Spacer(minLength: 2)
                let firstYear = String((days.first?.id ?? today).prefix(4))
                let lastYear = String((days.last?.id ?? today).prefix(4))
                Text(firstYear == lastYear ? firstYear : firstYear + "–" + lastYear).foregroundStyle(.secondary)
                Picker(t("Group dates by", "日期分组"), selection: $localDates) {
                    Text(t("Local", "本地")).tag(true)
                    Text(t("Exchange", "交易所")).tag(false)
                }.labelsHidden().controlSize(.small).frame(width: 90)
                    .help(t("Local uses release time, a session estimate or a call. Rows without a time zone keep their exchange date.", "本地按发布时刻、时段估算或会议安排，无法换算的条目保留交易所日期。"))
                Text(String(days.reduce(0) { $0 + $1.reported }) + t(" reported", " 已公布")).foregroundStyle(.green)
                Text(String(days.reduce(0) { $0 + $1.upcoming }) + t(" due", " 待发布"))
                let calls = days.reduce(0) { $0 + $1.callsOnly }
                if calls > 0 {
                    Text(String(calls) + t(calls == 1 ? " call only" : " calls only", " 仅会议"))
                }
                if days.contains(where: { $0.awaiting > 0 }) {
                    Text(String(days.reduce(0) { $0 + $1.awaiting }) + t(" missing", " 缺结果")).foregroundStyle(.orange)
                }
            }.font(.system(size: 11)).lineLimit(1)
            HStack(spacing: 4) {
                ForEach(days) { bucket in
                    VStack(spacing: 2) {
                        tile(bucket)
                        if cards { entries(bucket) }
                    }.frame(minWidth: 0, maxWidth: .infinity)
                }
            }
        }.padding(.horizontal, 12).padding(.bottom, 10)
    }

    private func entries(_ bucket: EarningsWeek.Bucket) -> some View {
        let card = EarningsWeek.Card(bucket.events, placements: agenda.placements, now: bucket.now,
                                     watched: watched, bellwethers: bellwethers)
        return VStack(spacing: 1) {
            ForEach(card.shown) { event in
                let position = agenda.placements[event.id]
                let stamp = position?.slot?.label(chinese) ?? (localDates ? t("Unknown", "未定") : t("Exchange", "交易所"))
                let status = EarningsWeek.CardStatus(event, today: bucket.today, now: bucket.now)
                let note = event.callDateNote(chinese: chinese)
                let label = cardLabel(event, bucket: bucket, stamp: stamp, position: position, note: note)
                Button {
                    if let day = week.selection, day != bucket.id { week.select(bucket.id, today: today) }
                    choose(event.id)
                } label: {
                    HStack(spacing: 3) {
                        if localDates {
                            Image(systemName: slotIcon(position?.slot)).font(.system(size: 9)).foregroundStyle(.secondary)
                        }
                        if bellwethers.contains(event.symbol) {
                            Image(systemName: "star.fill").font(.system(size: 8)).foregroundStyle(.yellow)
                        }
                        ViewThatFits(in: .horizontal) {
                            if let name = names[event] {
                                Text(verbatim: name + " · " + event.symbol).fixedSize()
                            }
                            Text(event.symbol).lineLimit(1).truncationMode(.middle)
                        }.fontWeight(watched.contains(event.symbol) || bellwethers.contains(event.symbol) ? .bold : .regular)
                        Spacer(minLength: 0)
                        if note != nil {
                            Image(systemName: "exclamationmark.triangle").font(.system(size: 9)).foregroundStyle(.orange)
                        }
                        Image(systemName: status.icon).font(.system(size: 8)).foregroundStyle(status.tint)
                    }.frame(maxWidth: .infinity, minHeight: 17, alignment: .leading).padding(.horizontal, 3)
                        .background(current == event.id ? Color.accentColor.opacity(0.28) : Color.secondary.opacity(0.07), in: .rect(cornerRadius: 4))
                        .contentShape(.rect)
                }.buttonStyle(.plain).help(label).accessibilityLabel(label)
                    .accessibilityAddTraits(current == event.id ? .isSelected : [])
            }
            if card.hidden > 0 {
                Button {
                    if week.selection != bucket.id { week.select(bucket.id, today: today) }
                    cards = false
                } label: {
                    Text("+\(card.hidden)" + t(" more", " 更多")).frame(maxWidth: .infinity, minHeight: 17)
                }.buttonStyle(.plain).help(t("Show the entire day below", "在下方查看当天全部日程"))
                    .accessibilityLabel(bucket.id + t(" · Show all ", " · 查看全部 ") + String(bucket.events.count))
            }
        }.font(.system(size: 10, weight: .medium)).frame(height: 108, alignment: .top)
    }

    private func cardLabel(_ event: EarningsEvent, bucket: EarningsWeek.Bucket, stamp: String,
                           position: EarningsPlacement?, note: String?) -> String {
        var parts = [bucket.id, event.symbol, names[event], stamp].compactMap { $0 }
        if bellwethers.contains(event.symbol) { parts.append(t("Bellwether", "风向标")) }
        if watched.contains(event.symbol) { parts.append(t("On watchlist", "自选")) }
        if let stance = company.earningsStance(event, chinese: chinese) { parts.append(stance) }
        if let position { parts.append(position.caption(chinese: chinese)) }
        if event.isReported {
            parts.append(t("Reported", "已公布"))
            parts.append(contentsOf: EarningsResultSummary.lines(event, chinese: chinese, now: bucket.now ?? .now))
            if let price = impact(event) { parts.append(price.text) }
        } else if !event.callOnly {
            parts.append(event.outcome(today: today, now: bucket.now).label(chinese: chinese))
            parts.append(t("Release date · ", "发布日期 · ") + (event.dateStatus ?? .unknown).label(chinese))
        } else {
            parts.append(t("Call only", "仅会议"))
        }
        if event.scheduledCall != nil {
            parts.append(t("Call · ", "电话会 · ") + (event.callStatus ?? .unknown).label(chinese))
        }
        if let note { parts.append(note) }
        return parts.joined(separator: " · ")
    }

    private func slotIcon(_ slot: EarningsPlacement.Slot?) -> String {
        switch slot {
        case .morning: "sunrise"
        case .afternoon: "sun.max"
        case .evening: "moon"
        case nil: "questionmark.circle"
        }
    }

    private func arrow(_ direction: Int, _ earliest: String?) -> some View {
        let label = direction < 0 ? t("Previous 7 days", "前七天") : t("Following 7 days", "后七天")
        return Button { week.move(direction, today: today, earliest: earliest) } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
        }.controlSize(.small).disabled(!week.canMove(direction, today: today, earliest: earliest))
            .accessibilityLabel(label).help(label)
    }

    private func tile(_ bucket: EarningsWeek.Bucket) -> some View {
        let selected = week.selection == bucket.id
        let index = EarningsDay.date(bucket.id).map { EarningsDay.calendar.component(.weekday, from: $0) - 1 } ?? 0
        let weekday = chinese ? ["周日","周一","周二","周三","周四","周五","周六"][index] : ["Sun","Mon","Tue","Wed","Thu","Fri","Sat"][index]
        let day = bucket.id.suffix(5).replacingOccurrences(of: "-", with: "/")
        let name = bucket.id == today ? t("Today", "今天") : weekday
        return Button { week.select(bucket.id, today: today) } label: {
            VStack(spacing: 4) {
                Text(name + " " + day).font(.system(size: 10, weight: .medium)).minimumScaleFactor(0.8).lineLimit(1)
                Text(bucket.events.isEmpty ? "—" : String(bucket.events.count))
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(bucket.awaiting > 0 ? Color.orange : bucket.events.isEmpty ? Color.secondary : Color.primary)
            }.frame(maxWidth: .infinity).padding(.vertical, 6)
                .background(selected ? Color.accentColor.opacity(0.23) : Color.secondary.opacity(0.09), in: .rect(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? Color.accentColor : .clear))
                .contentShape(.rect)
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            .help(bucket.id + " · " + t("Click again for all seven days", "再次点击查看全部七天"))
    }
}
