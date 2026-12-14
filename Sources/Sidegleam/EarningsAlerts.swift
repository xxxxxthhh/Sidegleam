import Foundation

struct EarningsAlert: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let symbol: String
    let day: String
    let time: Date
    /// Legacy archive key for the scheduled instant. Nil denotes a saved result.
    let estimate: Date?
    enum Timing: String, Codable, Sendable { case release, call, estimated }
    var timing: Timing? = nil
    /// Supplied actual publication, separate from the local alert creation time.
    var publishedAt: Date? = nil
    var scheduleKind: Timing? { estimate == nil ? nil : timing ?? .estimated }
    var unread = true
    var result: ResultSnapshot? = nil

    /// Recheck the saved instant even for past alerts. A call may have moved onto a report.
    func calendarDestination(in events: [EarningsEvent], quote: QuoteHistory?) -> String? {
        guard let at = estimate, let kind = scheduleKind else { return reportDestination(in: events) }
        let candidates = events.filter { event in
            guard event.symbol == symbol, event.source != .sample else { return false }
            if kind == .call { return event.scheduledCall?.instant == at }
            guard event.hasReleaseDay, event.day == day else { return false }
            if let release = event.releaseTime { return release.instant == at }
            guard kind == .estimated else { return false }
            return EarningsPlacement.release(event, quote: quote, local: .current).instant == at
        }
        if let original = candidates.first(where: {
            id == "schedule|" + $0.id + "|" + String(Int(at.timeIntervalSince1970))
        }) { return original.id }
        return candidates.count == 1 ? candidates.first?.id : nil
    }

    func actionLabel(chinese: Bool) -> String {
        switch scheduleKind {
        case .call: chinese ? "查看电话会议" : "Open call"
        case .release, .estimated: chinese ? "查看发布安排" : "Open release schedule"
        case nil: chinese ? "查看对应财报" : "Open report"
        }
    }

    /// A corrected day needs an independently matching publication instant and a unique result.
    func reportDestination(in events: [EarningsEvent]) -> String? {
        guard estimate == nil else { return nil }
        let matches = events.filter { event in
            guard event.symbol == symbol, event.isReported, !event.callOnly, event.source != .sample else { return false }
            if let publishedAt, event.reportedTime?.instant != publishedAt { return false }
            if let period = result?.period, period != event.fiscalPeriod {
                guard let a = EarningsQuarter(period), let b = EarningsQuarter(event.fiscalPeriod), a == b else { return false }
            }
            return event.day == day || publishedAt != nil
        }
        if let original = matches.first(where: { $0.day == day }) { return original.id }
        return matches.count == 1 ? matches.first?.id : nil
    }

    /// Historical classifications only. No amounts or raw consensus history enter the alert log.
    struct ResultSnapshot: Codable, Hashable, Sendable {
        struct Metric: Codable, Hashable, Sendable {
            let verdict: EarningsVerdict?
            let fromSnapshot: Bool

            func label(_ chinese: Bool) -> String {
                let outcome: EarningsOutcome = switch verdict {
                case .beat: .beat
                case .miss: .miss
                case .inline: .inline
                case nil: .noEstimate
                }
                return outcome.label(chinese: chinese) + (fromSnapshot ? (chinese ? "（快照）" : " (snapshot)") : "")
            }
        }
        let period: String?
        let source: EarningsSource
        let eps: Metric?
        let revenue: Metric?

        init(_ event: EarningsEvent, now: Date) {
            let e = EarningsConsensus.attached(event, now: now)
            period = e.fiscalPeriod
            source = e.source
            eps = e.epsActual.map { actual in
                Metric(verdict: EarningsMath.verdict(actual: actual, estimate: e.epsEstimate, tolerance: EarningsMath.epsTolerance),
                       fromSnapshot: event.epsEstimate == nil && e.epsEstimate != nil)
            }
            revenue = e.revenueActual.map { _ in
                Metric(verdict: e.revenueVerdict, fromSnapshot: event.revenueEstimate == nil && e.revenueEstimate != nil)
            }
        }

        func comparison(_ chinese: Bool) -> String {
            [eps.map { "EPS " + $0.label(chinese) }, revenue.map { (chinese ? "营收 " : "Revenue ") + $0.label(chinese) }]
                .compactMap { $0 }.joined(separator: " · ")
        }
    }
}

struct EarningsAlerts: Codable, Hashable, Sendable {
    var enabled = false
    var seen: [String] = []
    var log: [EarningsAlert] = []

    static func schedule(_ event: EarningsEvent, quote: QuoteHistory?, now: Date) -> (Date, EarningsAlert.Timing)? {
        if !event.isReported && event.hasReleaseDay {
            let position = EarningsPlacement.resolve(event, quote: quote, local: .current)
            if let at = position.instant, at > now {
                if let call = event.scheduledCall?.instant, call > now, call < at, call.timeIntervalSince(now) <= 86400 {
                    return (call, .call)
                }
                guard at.timeIntervalSince(now) <= 86400 else { return nil }
                switch position.source {
                case .release: return (at, .release)
                case .call: return (at, .call)
                case .estimated: return (at, .estimated)
                case .exchange: break
                }
            }
        }
        // A result or an elapsed release does not cancel a later conference call.
        guard let at = event.scheduledCall?.instant, at > now, at.timeIntervalSince(now) <= 86400 else { return nil }
        return (at, .call)
    }

    static func resultEligible(_ event: EarningsEvent, newlySaved: Bool, quote: QuoteHistory?, now: Date) -> Bool {
        guard event.isReported else { return false }
        if let supplied = event.reportedTime {
            guard let published = supplied.instant else { return false }
            return (0..<86400).contains(now.timeIntervalSince(published))
        }
        guard !event.staleDate, newlySaved, let zoneID = event.releaseTime?.zone ?? quote?.timezone,
              let zone = TimeZone(identifier: zoneID), let day = EarningsDay.date(event.day),
              let today = EarningsDay.date(EarningsDay.string(now, in: zone)) else { return false }
        return (0...86400).contains(today.timeIntervalSince(day))
    }

    /// Compare old publication keys without rewriting the archive or adding aliases to its bounded history.
    private static func comparisonKey(_ key: String) -> String {
        guard key.hasPrefix("published|") else { return key }
        let parts = key.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false)
        guard parts.count == 4, let period = EarningsQuarter(String(parts[3])) else { return key }
        let year = period.year.map { " " + String(format: "%04d", $0) } ?? ""
        return parts.prefix(3).joined(separator: "|") + "|Q" + String(period.number) + year
    }

    mutating func evaluate(_ events: [EarningsEvent], newlyReported: Set<String>, watched: Set<String>,
                           quotes: [String: QuoteHistory], now: Date) {
        guard enabled, !watched.isEmpty else { return }
        var keys = Set(seen)
        var checkedLegacyPeriods = false
        var additions: [EarningsAlert] = []
        for event in events where event.source != .sample && watched.contains(event.symbol) {
            let history = quotes[event.symbol]
            let quote = history?.symbol == event.symbol ? history : nil
            if Self.resultEligible(event, newlySaved: newlyReported.contains(event.id), quote: quote, now: now) {
                let id = "result|" + event.id
                let published = event.reportedTime?.instant
                // Preserve the legacy entry key and recognize a corrected report date at the same instant.
                var identities = [id]
                if let published {
                    let period = event.fiscalPeriod ?? ""
                    let key = "published|" + event.symbol + "|" + String(Int(published.timeIntervalSince1970)) + "|" + period
                    let normalized = Self.comparisonKey(key)
                    if !checkedLegacyPeriods && !keys.contains(normalized) && EarningsQuarter(period) != nil {
                        checkedLegacyPeriods = true
                        keys.formUnion(seen.lazy.filter { $0.hasPrefix("published|") }.map(Self.comparisonKey))
                    }
                    identities.append(normalized)
                }
                let first = keys.isDisjoint(with: identities)
                for key in identities where keys.insert(key).inserted { seen.append(key) }
                if first {
                    additions.append(EarningsAlert(id: id, symbol: event.symbol, day: event.day, time: now,
                                                   estimate: nil, publishedAt: published, result: .init(event, now: now)))
                }
            }
            guard let (at, kind) = Self.schedule(event, quote: quote, now: now) else { continue }
            // Retain the original key so upgrading an estimate to the same exact time does not replay it.
            let id = "schedule|" + event.id + "|" + String(Int(at.timeIntervalSince1970))
            // The same call may also be attached to a dated report or a corrected report day.
            let callKey = "call|" + event.symbol + "|" + String(Int(at.timeIntervalSince1970))
            let duplicate = keys.contains(id) || (kind == .call && keys.contains(callKey))
            if keys.insert(id).inserted { seen.append(id) }
            if kind == .call && keys.insert(callKey).inserted { seen.append(callKey) }
            if duplicate { continue }
            let alertDay = event.staleDate && kind == .call ? event.callTime?.day ?? event.day : event.day
            additions.append(EarningsAlert(id: id, symbol: event.symbol, day: alertDay, time: now, estimate: at, timing: kind))
        }
        if seen.count > AlertState.firedLimit { seen = Array(seen.suffix(AlertState.firedLimit)) }
        guard !additions.isEmpty else { return }
        log = Array((additions + log).prefix(AlertState.logLimit))
    }
}
