import Foundation

extension EarningsEvent {
    var scheduledCall: EarningsMoment? { callStatus == .stale ? nil : callTime }
}

/// A display position only. The underlying release day, market session and result stay unchanged.
struct EarningsPlacement {
    enum Source { case exchange, release, call, estimated }
    let day: String
    let source: Source
    let instant: Date?
    let clock: String?
    enum Slot {
        case morning, afternoon, evening
        init(hour: Int) { self = hour < 12 ? .morning : hour < 18 ? .afternoon : .evening }
        func label(_ chinese: Bool) -> String {
            switch self {
            case .morning: chinese ? "上午" : "Morning"
            case .afternoon: chinese ? "下午" : "Afternoon"
            case .evening: chinese ? "晚间" : "Evening"
            }
        }
    }
    let slot: Slot?

    static func nextRelease(_ events: [EarningsEvent], today: String, now: Date?, quote: QuoteHistory?,
                            local: TimeZone = .current) -> EarningsEvent? {
        events.lazy.filter { $0.outcome(today: today, now: now) == .upcoming }
            .map { Item(event: $0, position: release($0, quote: quote, local: local)) }
            .min(by: Item.earlier)?.event
    }

    /// A conference call is a separate milestone, even when it anchors the weekly row.
    static func release(_ event: EarningsEvent, quote: QuoteHistory?, local: TimeZone?) -> Self {
        var copy = event
        copy.callTime = nil
        return resolve(copy, quote: quote, local: local)
    }

    static func resolve(_ event: EarningsEvent, quote: QuoteHistory?, local: TimeZone?) -> Self {
        let fallback = Self(day: event.day, source: .exchange, instant: nil, clock: nil, slot: nil)
        if !event.hasReleaseDay, let call = event.scheduledCall, local == nil {
            return Self(day: call.day, source: .call, instant: call.instant, clock: call.time, slot: nil)
        }
        guard let local else { return fallback }
        func place(_ moment: EarningsMoment, _ source: Source) -> Self? {
            guard let at = moment.instant else { return nil }
            var calendar = EarningsDay.calendar
            calendar.timeZone = local
            let parts = calendar.dateComponents([.hour, .minute], from: at)
            let clock = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
            return Self(day: EarningsDay.string(at, in: local), source: source, instant: at,
                        clock: source == .estimated ? nil : clock, slot: Slot(hour: parts.hour ?? 0))
        }
        if !event.hasReleaseDay { return event.scheduledCall.flatMap { place($0, .call) } ?? fallback }
        if let release = event.releaseTime, let result = place(release, .release) { return result }
        if let call = event.scheduledCall, call.day != event.day, let result = place(call, .call) { return result }
        if let quote, quote.symbol == event.symbol, !quote.isPair,
           event.session == .beforeOpen || event.session == .afterClose {
            let time = event.session == .beforeOpen ? "08:00" : "16:30"
            let anchor = EarningsMoment(day: event.day, time: time, zone: quote.timezone)
            if let result = place(anchor, .estimated) { return result }
        }
        if let call = event.scheduledCall, let result = place(call, .call) { return result }
        return fallback
    }

    struct Item {
        let event: EarningsEvent
        let position: EarningsPlacement

        static func earlier(_ a: Self, _ b: Self) -> Bool {
            if a.position.day != b.position.day { return a.position.day < b.position.day }
            let lhs = a.position.instant ?? .distantFuture
            let rhs = b.position.instant ?? .distantFuture
            if lhs != rhs { return lhs < rhs }
            func rank(_ session: EarningsSession) -> Int {
                switch session {
                case .beforeOpen: 0
                case .duringMarket: 1
                case .afterClose: 2
                case .unknown: 3
                }
            }
            return (rank(a.event.session), a.event.id) < (rank(b.event.session), b.event.id)
        }
    }

    func caption(chinese: Bool) -> String {
        let period = slot?.label(chinese) ?? ""
        switch source {
        case .release: return period + (chinese ? "发布 " : " release ") + (clock ?? "")
        case .call:
            guard slot != nil else { return (chinese ? "会议原时 " : "Call source ") + (clock ?? "") }
            return period + (chinese ? "会议 " : " call ") + (clock ?? "")
        case .estimated: return (chinese ? "本地估算 · " : "Estimated · ") + period
        case .exchange: return chinese ? "交易所日期" : "Exchange date"
        }
    }
}
