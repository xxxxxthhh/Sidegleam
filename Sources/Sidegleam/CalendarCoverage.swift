import Foundation

/// Year coverage of one listing's verified exchange closure calendar, judged in the exchange's own time zone. Only
/// schedules with a year-bound table (`TradingSchedule.calendarCoverage`: Shanghai SSE, Hong Kong HKEX, Tokyo JPX, Seoul KRX,
/// Taipei TWSE) qualify; New York and Toronto follow `MarketCalendar` rules with no fixed end year, and pairs, `=X`, `=F`
/// and unknown zones have no schedule, so none of them ever yields a coverage. Indices follow whatever their schedule
/// supports. Display only: it never changes sessions, quotes, alerts or refreshes and is never counted as a fault.
struct CalendarCoverage: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// The current exchange-local year is covered, the next one is not.
        case nextYearEstimated
        /// The current exchange-local year is past the table: sessions are already estimated by weekdays.
        case currentYearEstimated
        /// The current exchange-local year precedes the table (a clock before its first year); never called expired.
        case beforeCoverage
    }

    let city: MarketCity
    let years: ClosedRange<Int>
    /// Exchange-local calendar year at the checked instant.
    let currentYear: Int

    init?(_ history: QuoteHistory, at now: Date) {
        guard let coverage = TradingSchedule.calendarCoverage(history, at: now),
              let city = MarketCity(listing: history) else { return nil }
        (self.city, years, currentYear) = (city, coverage.years, coverage.currentYear)
    }

    /// Nil while both the current and the next exchange-local year are covered.
    var kind: Kind? {
        if currentYear < years.lowerBound { return .beforeCoverage }
        if currentYear > years.upperBound { return .currentYearEstimated }
        return years.contains(currentYear + 1) ? nil : .nextYearEstimated
    }

    /// First year estimated by weekdays: the year after the table, or the current year before it starts.
    var estimatedFrom: Int { currentYear < years.lowerBound ? currentYear : years.upperBound + 1 }
}

/// Compact Data health note for watchlist markets whose closure calendar ends within a year. One coverage per city (the
/// first listing seen), and cities sharing the same kind, table years and first estimated year share one line.
struct CalendarCoverageNotice: Equatable, Sendable {
    let kind: CalendarCoverage.Kind
    /// Cities in a fixed order: Shanghai, Hong Kong, Tokyo, Seoul, Taipei.
    let cities: [MarketCity]
    let years: ClosedRange<Int>
    let estimatedFrom: Int

    private static let order: [MarketCity] = [.shanghai, .hongKong, .tokyo, .seoul, .taipei, .newYork, .toronto]

    static func notices(_ histories: some Sequence<QuoteHistory>, at now: Date) -> [CalendarCoverageNotice] {
        var seen: Set<MarketCity> = []
        var groups: [CalendarCoverageNotice] = []
        for history in histories {
            guard let coverage = CalendarCoverage(history, at: now), seen.insert(coverage.city).inserted,
                  let kind = coverage.kind else { continue }
            if let index = groups.firstIndex(where: {
                $0.kind == kind && $0.years == coverage.years && $0.estimatedFrom == coverage.estimatedFrom
            }) {
                let cities = groups[index].cities + [coverage.city]
                groups[index] = CalendarCoverageNotice(kind: kind, cities: cities, years: coverage.years,
                                                       estimatedFrom: coverage.estimatedFrom)
            } else {
                groups.append(CalendarCoverageNotice(kind: kind, cities: [coverage.city], years: coverage.years,
                                                     estimatedFrom: coverage.estimatedFrom))
            }
        }
        let rank = { (city: MarketCity) in order.firstIndex(of: city) ?? order.count }
        return groups
            .map { CalendarCoverageNotice(kind: $0.kind, cities: $0.cities.sorted { rank($0) < rank($1) }, years: $0.years,
                                          estimatedFrom: $0.estimatedFrom) }
            .sorted { rank($0.cities[0]) < rank($1.cities[0]) }
    }

    /// e.g. `Shanghai and Seoul · Calendar through 2026. Weekday estimates from 2027.` /
    /// `上海、首尔 · 日历覆盖至 2026 年，2027 年起按工作日估算`.
    func line(chinese: Bool) -> String {
        let names = cities.map { $0.name(chinese: chinese) }
        let label = chinese ? names.joined(separator: "、")
            : (names.count > 1 ? names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1] : names.joined())
        let end = String(years.upperBound), from = String(estimatedFrom), start = String(years.lowerBound)
        switch kind {
        case .nextYearEstimated:
            return chinese ? "\(label) · 日历覆盖至 \(end) 年，\(from) 年起按工作日估算"
                : "\(label) · Calendar through \(end). Weekday estimates from \(from)."
        case .currentYearEstimated:
            return chinese ? "\(label) · 日历覆盖至 \(end) 年，当前按工作日估算（\(from) 年起）"
                : "\(label) · Calendar through \(end). Now on weekday estimates since \(from)."
        case .beforeCoverage:
            return chinese ? "\(label) · 日历自 \(start) 年起，\(from) 年暂按工作日估算"
                : "\(label) · Calendar from \(start). Weekday estimates for \(from)."
        }
    }
}
