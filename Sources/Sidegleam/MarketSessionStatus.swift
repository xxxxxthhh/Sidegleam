import SwiftUI

/// Compact trading-session status for the Markets detail row, derived at one instant from the existing exchange
/// schedule only (`TradingSchedule.current`, `nextOpen`, `regularClose`, `MarketCalendar`). It never fetches and never
/// adds a calendar. A morning segment followed by a lunch break counts down to the break, not the close; an HKEX half
/// day counts down to its 12:00 close (no lunch, no reopening); a closed market names the next regular open in
/// exchange-local date and time. Times from a weekday fallback (uncovered Asian years such as Seoul 2027, except at a
/// verified calendar boundary) are marked as estimates. Pairs, futures, FX codes and unknown zones show no times.
struct MarketSessionStatus: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case pair, unknown
        /// Regular trading that ends at a scheduled lunch break.
        case morning
        case lunch
        /// Regular trading that ends at the day's regular close.
        case regular
        /// HKEX half day: continuous trading ends at 12:00 and that is the close.
        case halfDay
        /// North American shortened session (close before 16:00).
        case earlyClose
        case preMarket, afterHours, overnight
        /// No regular trading now; `nextOpen` is the next regular open.
        case closed
        /// No regular trading now and no open within the schedule's search window.
        case closedNoNextOpen, calendarEnded
    }

    let kind: Kind
    /// The current segment for trading, lunch and extended phases; nil when closed, unknown or a pair.
    let segment: DateInterval?
    /// Next regular open: the reopening for `.morning` and `.lunch`, the next session for `.closed`.
    let nextOpen: Date?
    /// The exchange-local day's regular close, nil when the day has no regular session.
    let close: Date?
    /// The day's regular open, nil when the day has no regular session.
    let open: Date?
    /// True when the times come from a weekday fallback rather than a verified holiday calendar.
    let estimated: Bool
    /// True on a listed HKEX half day (`HongKongClosures.halfDays`).
    let halfDayToday: Bool
    let zone: TimeZone?

    init(_ history: QuoteHistory, at now: Date) {
        guard !history.isPair else {
            self.init(kind: .pair)
            return
        }
        guard TradingSchedule.hasExchangeSessions(history), let zone = TimeZone(identifier: history.timezone) else {
            self.init(kind: .unknown)
            return
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let day = DayStamp.string(from: now, calendar: calendar)
        let halfDay = history.timezone == "Asia/Hong_Kong" && HongKongClosures.halfDays.contains(day)
        let close = TradingSchedule.regularClose(history, onMarketDay: day)
        let open = TradingSchedule.regularOpen(history, onMarketDay: day)
        let schedule = TradingSchedule.current(history, at: now)
        var kind: Kind
        var next: Date? = nil
        switch schedule.phase {
        case .regular:
            guard let end = schedule.interval?.end else { self.init(kind: .unknown); return }
            if TradingSchedule.current(history, at: end).phase == .lunch {
                kind = .morning
                next = TradingSchedule.nextOpen(history, after: end)
            } else if halfDay {
                kind = .halfDay
            } else if MarketCalendar(history) != nil,
                      calendar.component(.hour, from: end) * 60 + calendar.component(.minute, from: end) < 16 * 60 {
                kind = .earlyClose
            } else {
                kind = .regular
            }
        case .lunch:
            kind = .lunch
            next = schedule.interval?.end
        case .preMarket: kind = .preMarket
        case .afterHours: kind = .afterHours
        case .overnight: kind = .overnight
        case .closed:
            next = TradingSchedule.nextOpen(history, after: now)
            kind = next == nil ? .closedNoNextOpen : .closed
        case .unknown:
            self.init(kind: .unknown)
            return
        }
        // North America uses rule-based holidays for every year. Asian schedules are verified only inside their listed
        // years (SSE 2026, JPX, HKEX and TWSE 2026–2027, KRX 2026). Both ends must be covered, so the KRX 2026 year end
        // (12-30 close, 12-31 closed) names no 2027 reopening.
        let target = next ?? schedule.interval?.end ?? now
        let estimated = MarketCalendar(history) == nil
            && !([now, target].allSatisfy { TradingSchedule.coversSessionCalendar(history, year: calendar.component(.year, from: $0)) })
        if kind == .closed, estimated, TradingSchedule.coversSessionCalendar(history, year: calendar.component(.year, from: now)) {
            // Do not turn the first weekday outside the verified calendar into a holiday reopening date.
            kind = .calendarEnded
            next = nil
        }
        self.init(kind: kind, segment: schedule.interval, nextOpen: next, close: close, open: open, estimated: estimated && kind != .calendarEnded,
                  halfDayToday: halfDay, zone: zone)
    }

    private init(kind: Kind, segment: DateInterval? = nil, nextOpen: Date? = nil, close: Date? = nil, open: Date? = nil,
                 estimated: Bool = false, halfDayToday: Bool = false, zone: TimeZone? = nil) {
        self.kind = kind
        self.segment = segment
        self.nextOpen = nextOpen
        self.close = close
        self.open = open
        self.estimated = estimated
        self.halfDayToday = halfDayToday
        self.zone = zone
    }

    /// The instant the compact countdown runs to, nil when the status shows no countdown.
    func countdownTarget(at now: Date) -> Date? {
        switch kind {
        case .morning, .lunch, .regular, .halfDay, .earlyClose, .preMarket, .afterHours, .overnight: return segment?.end
        case .closed: return sameDay(nextOpen, now) ? nextOpen : nil
        case .pair, .unknown, .closedNoNextOpen, .calendarEnded: return nil
        }
    }

    /// One-line status. `pairLabel` is shown for pairs. Durations use H:MM:SS so the width stays stable each second.
    func text(at now: Date, chinese: Bool, pairLabel: String = "") -> String {
        let tr = { (en: String, zh: String) in chinese ? zh : en }
        let left = countdownTarget(at: now).map { Self.countdown($0.timeIntervalSince(now)) } ?? ""
        let est = estimated ? tr(" (est.)", " · 预计") : ""
        switch kind {
        case .pair: return pairLabel
        case .unknown: return tr("Session unavailable", "交易时段未知")
        case .morning: return tr("Morning · lunch in ", "上午盘 · 距午休 ") + left + est
        case .lunch: return tr("Lunch · reopens in ", "午休 · 距复开 ") + left + est
        case .regular: return tr("Open · closes in ", "交易中 · 距收市 ") + left + est
        case .halfDay: return tr("Half day · closes in ", "半日市 · 距收市 ") + left + est
        case .earlyClose: return tr("Early close · closes in ", "提前收市 · 距收市 ") + left + est
        case .preMarket: return tr("Pre-market · opens in ", "盘前 · 距开盘 ") + left + est
        case .afterHours: return tr("After-hours · ends in ", "盘后 · 距结束 ") + left + est
        case .overnight: return tr("Overnight · pre-market in ", "夜盘 · 距盘前 ") + left + est
        case .calendarEnded: return closedPrefix(at: now, chinese: chinese) + tr(" · next year’s calendar unverified", " · 下一年日历待核实")
        case .closedNoNextOpen: return closedPrefix(at: now, chinese: chinese) + tr(" · next open unknown", " · 下次开盘未知")
        case .closed:
            guard let nextOpen, let zone else { return closedPrefix(at: now, chinese: chinese) }
            let prefix = closedPrefix(at: now, chinese: chinese)
            if sameDay(nextOpen, now) {
                let time = MinuteClock.label(nextOpen, zone: zone)
                return chinese ? prefix + " · " + (estimated ? "预计" : "") + "当地 " + time + " 开盘 · 还有 " + left
                               : prefix + " · opens " + time + " exchange time" + est + " · in " + left
            }
            let when = Self.dayText(nextOpen, zone: zone, chinese: chinese, year: year(nextOpen) != year(now)) + " "
                + MinuteClock.label(nextOpen, zone: zone)
            return chinese ? prefix + " · " + (estimated ? "预计" : "") + "当地 " + when + " 开盘"
                           : prefix + " · opens " + when + " exchange time" + est
        }
    }

    /// Full explanation for the tooltip and VoiceOver, with minute-precision durations and both exchange and local times.
    func detail(at now: Date, chinese: Bool, local: TimeZone, pairLabel: String = "") -> String {
        let tr = { (en: String, zh: String) in chinese ? zh : en }
        guard let zone else {
            return kind == .pair
                ? pairLabel + tr(". No exchange hours or countdown are shown for this pair.", "。此交易对不显示交易所时段或倒计时。")
                : tr("Session unavailable: no exchange schedule for this listing (pair, futures, FX code or unsupported time zone), so no open, close or countdown is shown.",
                     "交易时段未知：该标的没有交易所时段（交易对、期货、外汇代码或未支持的时区），因此不显示开收市时刻或倒计时。")
        }
        var lines: [String] = []
        let hm = { (date: Date, zone: TimeZone) in MinuteClock.label(date, zone: zone) }
        let zoneNote = tr(" (exchange time, ", "（交易所当地时间，") + zone.identifier + tr(")", "）")
        if let segment, kind != .closed, kind != .closedNoNextOpen {
            let name: String
            switch kind {
            case .morning: name = tr("Morning session", "上午盘")
            case .lunch: name = tr("Lunch break", "午休")
            case .halfDay: name = tr("Half-day session", "半日市")
            case .preMarket: name = tr("Pre-market", "盘前")
            case .afterHours: name = tr("After-hours", "盘后")
            case .overnight: name = tr("Overnight", "夜盘")
            default: name = tr("Regular session", "正盘")
            }
            lines.append(name + " " + hm(segment.start, zone) + "–" + hm(segment.end, zone) + zoneNote
                         + tr("; local ", "；本机 ") + hm(segment.start, local) + "–" + hm(segment.end, local) + " " + local.identifier + tr(".", "。"))
            let elapsed = Self.duration(now.timeIntervalSince(segment.start), chinese: chinese)
            let left = Self.duration(segment.end.timeIntervalSince(now), chinese: chinese)
            lines.append(kind == .lunch ? tr("Reopens in ", "距复开 ") + left + tr(".", "。")
                         : tr("Open for ", "本段已开 ") + elapsed + tr(", ", "，剩余 ") + left + tr(" left.", "。"))
        }
        switch kind {
        case .morning:
            if let lunchEnd = nextOpen, let segment {
                lines.append(tr("Lunch break from ", "") + hm(segment.end, zone) + tr(", trading resumes at ", " 起午休，") + hm(lunchEnd, zone)
                             + (close.map { tr(", regular close ", " 复开，") + hm($0, zone) + tr(".", " 收市。") } ?? tr(".", " 复开。")))
            }
        case .lunch:
            if let close { lines.append(tr("Regular close ", "收市 ") + hm(close, zone) + tr(".", "。")) }
        case .halfDay:
            lines.append(tr("HKEX half day: continuous trading ends at 12:00 and that is the close; there is no lunch break and no afternoon session. The closing auction that follows sets the official close, so the last trade is not a confirmed closing price.",
                            "港交所半日市：12:00 持续交易结束即收市，无午休、无下午盘。随后的收市竞价决定官方收盘价，最后成交不代表收盘价已确认。"))
        case .earlyClose:
            lines.append(tr("Scheduled early close today per the exchange calendar.", "今日按交易所日历提前收市。"))
        case .regular:
            if halfDayToday == false, let close, let segment, close != segment.end {
                lines.append(tr("Regular close ", "收市 ") + hm(close, zone) + tr(".", "。"))
            }
        case .preMarket, .afterHours, .overnight:
            lines.append(tr("Extended-session times are approximate.", "扩展时段时刻为近似值。"))
        case .closed:
            if let nextOpen {
                let full = { (date: Date, zone: TimeZone) in
                    Self.dayText(date, zone: zone, chinese: chinese, year: true) + " " + MinuteClock.label(date, zone: zone)
                }
                lines.append(tr("Next regular open ", "下次正盘开盘 ") + full(nextOpen, zone) + zoneNote
                             + tr("; local ", "；本机 ") + full(nextOpen, local) + " " + local.identifier
                             + tr(", in ", "，约 ") + Self.duration(nextOpen.timeIntervalSince(now), chinese: chinese) + tr(".", " 后。"))
            }
        case .calendarEnded:
            lines.append(tr("The next opening date falls outside the verified exchange calendar.", "下一次开盘已超出核实的交易日历范围。"))
        case .closedNoNextOpen:
            lines.append(tr("No regular session found in the schedule's 14-day search, so no time is shown.", "交易所时段在 14 天搜索范围内没有找到正盘，因此不显示时刻。"))
        case .pair, .unknown: break
        }
        if halfDayToday, kind == .closed || kind == .closedNoNextOpen || kind == .calendarEnded, let close, now >= close {
            lines.append(tr("Today was an HKEX half day: the market closed at 12:00 with no afternoon session. The official close comes from the closing auction.",
                            "今日为港交所半日市，已于 12:00 收市，无下午盘；官方收盘价以收市竞价结果为准。"))
        }
        if estimated {
            lines.append(tr("Estimated: no verified holiday calendar covers this market or year, so sessions follow weekdays and unlisted holidays may differ.",
                            "预计：该市场或年份没有已核对的休市日历，按工作日推算，未列出的假期可能不同。"))
        }
        let head = text(at: now, chinese: chinese, pairLabel: pairLabel)
        return ([head] + lines).joined(separator: "\n")
    }

    /// Compact phase for one Markets board row ("Open", "午休", "Closed"), with the estimate marker. Nil for
    /// pairs and unknown sessions. `live` is the phase of the row's valid intraday quote: a pre-market, after-hours or
    /// overnight name shows only when that quote belongs to the same segment; otherwise the regular-session state
    /// stands in and `noExtendedQuote` is true, so a daily price is never presented as an extended-hours trade.
    func compact(at now: Date, chinese: Bool, live: TradingPhase?) -> (text: String, noExtendedQuote: Bool)? {
        let tr = { (en: String, zh: String) in chinese ? zh : en }
        let text: String
        var noExtendedQuote = false
        switch kind {
        case .pair, .unknown: return nil
        case .morning: text = tr("Morning", "上午盘")
        case .lunch: text = tr("Lunch", "午休")
        case .regular: text = tr("Open", "交易中")
        case .halfDay: text = tr("Open · half day", "交易中 · 半日市")
        case .earlyClose: text = tr("Open · early close", "交易中 · 提前收市")
        case .preMarket, .afterHours, .overnight:
            let phase: TradingPhase = kind == .preMarket ? .preMarket : kind == .afterHours ? .afterHours : .overnight
            if live == phase {
                text = phase.label(chinese: chinese)
            } else {
                text = closedPrefix(at: now, chinese: chinese, compact: true)
                noExtendedQuote = true
            }
        case .closed, .closedNoNextOpen, .calendarEnded: text = closedPrefix(at: now, chinese: chinese, compact: true)
        }
        return (text + (estimated ? tr(" (est.)", " · 预计") : ""), noExtendedQuote)
    }

    private func closedPrefix(at now: Date, chinese: Bool, compact: Bool = false) -> String {
        let tr = { (en: String, zh: String) in chinese ? zh : en }
        if let close, now >= close { return halfDayToday ? tr("Half day closed", "半日市已收市") : tr(compact ? "Closed" : "Closed for the day", "已收市") }
        if let open, now < open { return tr("Not open yet", "未开盘") }
        return tr("Closed", "休市")
    }

    private func sameDay(_ date: Date?, _ now: Date) -> Bool {
        guard let date, let zone else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.isDate(date, inSameDayAs: now)
    }

    private func year(_ date: Date) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone ?? TimeZone(identifier: "UTC")!
        return calendar.component(.year, from: date)
    }

    /// H:MM:SS, rounded up so the last second shows 0:00:01 rather than zero.
    static func countdown(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
    }

    /// Minute-precision duration for the tooltip: "2d 3h", "1h 5m", "<1m" ("2 天 3 小时", "1 小时 5 分", "不到 1 分").
    static func duration(_ seconds: TimeInterval, chinese: Bool) -> String {
        let minutes = max(0, Int(seconds / 60))
        let (d, h, m) = (minutes / 1440, minutes / 60 % 24, minutes % 60)
        if d > 0 { return chinese ? "\(d) 天 \(h) 小时" : "\(d)d \(h)h" }
        if h > 0 { return chinese ? "\(h) 小时 \(m) 分" : "\(h)h \(m)m" }
        if m > 0 { return chinese ? "\(m) 分" : "\(m)m" }
        return chinese ? "不到 1 分" : "<1m"
    }

    /// Locale-independent day text in `zone`: "12-15 周二" or "Tue Dec 15", with the year when asked.
    static func dayText(_ date: Date, zone: TimeZone, chinese: Bool, year: Bool) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        let (y, mo, d, w) = (parts.year ?? 0, parts.month ?? 1, parts.day ?? 1, (parts.weekday ?? 1) - 1)
        if chinese {
            let week = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"][w]
            return (year ? String(format: "%04d-%02d-%02d ", y, mo, d) : String(format: "%02d-%02d ", mo, d)) + week
        }
        let week = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][w]
        let month = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][mo - 1]
        return week + " " + month + " \(d)" + (year ? " \(y)" : "")
    }
}

/// City of the exchange schedule behind a listing, read from the stored time zone of its daily history, with aliases
/// folded (`US/Eastern` is New York, `Canada/Eastern` Toronto). A New York-zone `:TSX` listing is Toronto because
/// `MarketCalendar` already schedules it on TSX hours; no other symbol pattern is read. It names the schedule's city,
/// never a particular exchange (Asia/Shanghai is Shanghai for every listing in that zone). Nil for pairs, `=X` and `=F`
/// codes and zones without an exchange schedule.
enum MarketCity: Hashable, Sendable {
    case newYork, toronto, shanghai, hongKong, tokyo, seoul, taipei

    init?(_ history: QuoteHistory) {
        guard TradingSchedule.hasExchangeSessions(history) else { return nil }
        self.init(listing: history)
    }

    /// The same city from the stored zone alone, also for unscheduled codes (pairs, `=X`, `=F`) in a city's zone, so the
    /// Markets filter keeps them with that city as before. Nil for zones without an exchange city.
    init?(listing history: QuoteHistory) {
        switch history.timezone {
        case "America/Toronto", "Canada/Eastern": self = .toronto
        case "America/New_York", "US/Eastern": self = MarketCalendar(history)?.exchange == .toronto ? .toronto : .newYork
        case "Asia/Shanghai": self = .shanghai
        case "Asia/Hong_Kong": self = .hongKong
        case "Asia/Tokyo": self = .tokyo
        case "Asia/Seoul": self = .seoul
        case "Asia/Taipei": self = .taipei
        default: return nil
        }
    }

    func name(chinese: Bool) -> String {
        switch self {
        case .newYork: chinese ? "纽约" : "New York"
        case .toronto: chinese ? "多伦多" : "Toronto"
        case .shanghai: chinese ? "上海" : "Shanghai"
        case .hongKong: chinese ? "香港" : "Hong Kong"
        case .tokyo: chinese ? "东京" : "Tokyo"
        case .seoul: chinese ? "首尔" : "Seoul"
        case .taipei: chinese ? "台北" : "Taipei"
        }
    }
}

/// City and session for each priced, scheduled row of one Markets board, built with the board at its 30-second instant.
/// One `MarketSessionStatus` per city and extended-hours capability serves every row of that market, so a long list costs
/// one schedule lookup per market. The label is the exchange timetable, not a quote: rows without a price, pairs,
/// futures, FX codes and unknown zones get none, and an extended segment without that segment's valid quote reads as
/// the regular-session state.
struct MarketSessionLabels {
    struct Entry: Equatable {
        let city: String
        /// City and compact phase: "New York · Open", "香港 · 午休".
        let row: String
        let inline: String
        /// The row text with its caveats, for the tooltip and VoiceOver.
        let help: String
    }

    private struct Market: Hashable {
        let city: MarketCity
        let extended: Bool
    }

    let entries: [String: Entry]
    /// True when the labelled rows span two or more cities; only then does the list repeat the label on each row.
    let mixed: Bool

    init(_ positions: [Position], quotes: [String: QuoteHistory], marks: [String: MarketMark], now: Date, chinese: Bool) {
        let tr = { (en: String, zh: String) in chinese ? zh : en }
        var statuses: [Market: MarketSessionStatus] = [:]
        var entries: [String: Entry] = [:]
        var cities = Set<MarketCity>()
        for p in positions where entries[p.symbol] == nil {
            guard let mark = marks[p.symbol], let q = quotes[p.symbol], q.symbol == p.symbol, let city = MarketCity(q) else { continue }
            let market = Market(city: city, extended: q.supportsExtended)
            let status = statuses[market] ?? MarketSessionStatus(q, at: now)
            statuses[market] = status
            guard let phase = status.compact(at: now, chinese: chinese, live: mark.phase) else { continue }
            cities.insert(city)
            let name = city.name(chinese: chinese)
            let row = name + " · " + phase.text
            var notes = [tr("Exchange timetable, not a live quote.", "按交易所时间表，不代表实时报价。")]
            if phase.noExtendedQuote {
                notes.insert(tr("Extended session by the timetable, but no valid extended-hours quote: the price shown is not an extended-hours trade.",
                                "按时间表处于延长时段，但无有效延长时段报价，所示价格不是延长时段成交。"), at: 0)
            }
            if status.estimated {
                notes.append(tr("Estimated from weekdays: no verified holiday calendar.", "预计：按工作日推算，无已核对的假期日历。"))
            }
            // Regular and extended ticks already have a phase badge below the position.
            let repeatsBadge = mark.phase != nil && !status.estimated && !phase.noExtendedQuote
                && [.regular, .preMarket, .afterHours, .overnight].contains(status.kind)
            entries[p.symbol] = Entry(city: name, row: row, inline: repeatsBadge ? name : row, help: row + tr(". ", "。") + notes.joined(separator: " "))
        }
        self.entries = entries
        mixed = cities.count > 1
    }
}

/// The live session status beside the Markets chart controls. Only this label redraws every second (its own
/// `TimelineView`); the chart, quote and requests keep their own cadence. The status always reflects the current
/// instant, never a selected replay. `previewTime` renders a fixed instant without a timeline.
struct MarketSessionClock: View {
    let history: QuoteHistory
    let chinese: Bool
    var previewTime: Date? = nil
    var local: TimeZone = .current

    var body: some View {
        if let previewTime {
            label(at: previewTime)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { context in label(at: context.date) }
        }
    }

    private func label(at now: Date) -> some View {
        let status = MarketSessionStatus(history, at: now)
        let pair = history.pairLabel(chinese: chinese)
        let detail = status.detail(at: now, chinese: chinese, local: local, pairLabel: pair)
        return Text(status.text(at: now, chinese: chinese, pairLabel: pair))
            .monospacedDigit().foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.8)
            .help(detail).accessibilityLabel(detail)
    }
}

/// Session status and chart controls on one line when both fit at their ideal widths, otherwise the status on its own
/// line above right-aligned controls, so neither is squeezed at narrow widths such as a 1100-point window.
struct MarketSessionRow<Controls: View>: View {
    let status: MarketSessionClock
    @ViewBuilder let controls: Controls

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                status.fixedSize()
                Spacer(minLength: 8)
                controls
            }
            VStack(alignment: .leading, spacing: 6) {
                status
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    controls
                }
            }
        }
    }
}
