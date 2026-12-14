import Foundation

/// Uses only the period supplied with the reported event, never a quarter inferred from release month.
enum ResearchCoverage: Equatable {
    case matched, predates, unverified

    static func assess(_ item: ResearchMonitorItem, report: EarningsEvent, today: String) -> Self {
        assess(text: item.latest, asOf: item.readingAsOf, report: report, today: today)
    }

    static func assessSource(_ item: ResearchMonitorItem, report: EarningsEvent, today: String) -> Self? {
        guard let source = item.sourceReading else { return nil }
        return assess(text: source.latest, asOf: source.day, report: report, today: today)
    }

    func label(chinese: Bool) -> String {
        switch self {
        case .matched: chinese ? "财报期匹配" : "Period matched"
        case .predates: chinese ? "读数早于发布日" : "Reading predates report"
        case .unverified: chinese ? "财报期未核实" : "Period unverified"
        }
    }

    private static func assess(text: String, asOf: String?, report: EarningsEvent, today: String) -> Self {
        guard report.source != .sample, report.isReported, ResearchDay.isValid(report.day), report.day <= today,
              let asOf, ResearchDay.isValid(asOf), asOf <= today else { return .unverified }
        guard asOf >= report.day else { return .predates }
        guard let label = report.fiscalPeriod else { return .unverified }
        let fields = label.split(separator: "/", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard fields.count <= 2, let first = fields.first else { return .unverified }
        let end = fields.count == 2 ? fields[1] : first
        if fields.count == 2 || ResearchDay.isValid(end) {
            guard ResearchDay.isValid(end), end <= report.day else { return .unverified }
            if contains("(?<![0-9])" + end + "(?![0-9])", in: text) { return .matched }
        }
        guard let quarter = Quarter(first) else { return .unverified }
        return quarter.mentioned(in: text) ? .matched : .unverified
    }

    private static func contains(_ pattern: String, in text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private struct Quarter {
        let number: String
        let year: String
        let fiscal: Bool

        init?(_ label: String) {
            let compact = label.uppercased().filter { !$0.isWhitespace && $0 != "-" && $0 != "'" && $0 != "’" }
                .replacingOccurrences(of: "财年", with: "FY")
            fiscal = compact.contains("FY")
            let q = compact.replacingOccurrences(of: "FY", with: "")
            guard let found = q.range(of: "Q[1-4]|^[1-4]Q", options: .regularExpression) else { return nil }
            number = String(q[found].filter(\.isNumber))
            let raw = q.replacingCharacters(in: found, with: "")
            guard raw.allSatisfy({ $0.isASCII && $0.isNumber }), raw.count == 4 || (fiscal && raw.count == 2) else { return nil }
            year = raw.count == 2 ? "20" + raw : raw
            let accepted = ["Q" + number, number + "Q"].flatMap { part -> [String] in
                if fiscal { return [part + "FY" + raw, "FY" + raw + part, raw + "FY" + part] }
                return [part + raw, raw + part]
            }
            guard accepted.contains(compact) else { return nil }
        }

        func mentioned(in text: String) -> Bool {
            let join = #"[\s-]*"#
            let q = "(?:Q" + number + "|" + number + "Q)"
            let short = year.hasPrefix("20") ? "|" + year.suffix(2) : ""
            let full = "(?:" + year + short + ")"
            let fy = "FY" + join + "['’]?" + full
            let choices: [String]
            if fiscal {
                choices = [q + join + fy, fy + join + q, year + join + "财年" + join + q]
            } else {
                var forms = [q + join + year, year + join + q]
                if year.hasPrefix("20") {
                    forms.append(q + join + "['’]" + year.suffix(2))
                    forms.append(number + "Q" + year.suffix(2))
                }
                // Avoid treating the second half of an explicit fiscal label as a calendar quarter.
                choices = forms.map { "(?<!FY)(?<!FY )" + $0 }
            }
            let pattern = "(?<![A-Z0-9])(?:" + choices.joined(separator: "|") + ")(?![A-Z0-9]|[ ]*[%％])"
            let evidence = fiscal ? text : text.replacingOccurrences(of: #"(?i)FY[\s-]*['’]?"#, with: "FY", options: .regularExpression)
            return ResearchCoverage.contains(pattern, in: evidence)
        }
    }
}
