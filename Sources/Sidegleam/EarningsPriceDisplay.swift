import Foundation

/// Both views resolve the same price. A five-minute bar is dated by its end.
struct EarningsPriceDisplay {
    enum Source: Equatable { case quote, saved, tracking, none }
    let source: Source
    let after: EarningsImpact.AfterHoursOutcome
    let reaction: EarningsImpact.Move
    let waiting: Bool
    var headline: EarningsImpact.Headline { EarningsImpact.headline(reaction, after) }

    func label(chinese: Bool) -> String {
        let head = headline
        if head.kind == .afterHours, case let .value(value) = after {
            let prefix: String
            if value.stage == .tailMissing { prefix = chinese ? "盘后不全 " : "After-hours (partial) " }
            else if source == .tracking { prefix = chinese ? "盘后暂报 " : "After-hours (live) " }
            else { return head.text(chinese: chinese) }
            return prefix + EarningsImpact.percent(head.change)
        }
        return head.text(chinese: chinese)
    }

    @MainActor static func resolve(_ event: EarningsEvent, history: QuoteHistory?, quote: IntradayQuote?,
                                  archive: EarningsHistoryArchive?, retry: EarningsHistoryRetry?, now: Date) -> Self {
        let history = EarningsImpact.verifiedHistory(history, for: event.symbol, now: now)
        let quote = quote.flatMap { $0.symbol == event.symbol ? $0 : nil }
        let reaction = EarningsImpact.reaction(event, history: history, now: now)
        let tick = EarningsImpact.afterHours(event, history: history, quote: quote, now: now)
        let fallback = Self(source: tick.change == nil ? .none : .quote, after: tick, reaction: reaction, waiting: false)
        guard let history, let window = EarningsAfterHoursHistory(event, history: history, now: now, restoring: true, tracking: true) else { return fallback }
        let tracking = retry?.tracking == true && retry?.window == window
        let waiting = tracking && now >= window.end
        let saved = now >= window.end ? archive?.reading(window) : nil
        guard let reading = saved ?? (tracking ? retry?.provisional : nil), reading.ended <= now else {
            if waiting, tick.change == nil { return Self(source: .none, after: tick, reaction: reaction, waiting: true) }
            return fallback
        }
        if case let .value(live) = tick, live.at > reading.ended { return fallback }
        let stage: EarningsImpact.AfterHoursStage
        if saved != nil { stage = reading.complete ? .complete : .tailMissing }
        else { stage = now.timeIntervalSince(reading.ended) > EarningsImpact.afterHoursLag ? .lagging : .running }
        let snapshot = EarningsImpact.AfterHoursSnapshot(baseDay: window.day, base: window.base, baseKind: .officialClose,
                                                         price: reading.price, at: reading.ended, currency: history.currency, stage: stage)
        return Self(source: saved != nil ? .saved : .tracking, after: .value(snapshot), reaction: reaction, waiting: waiting)
    }
}
