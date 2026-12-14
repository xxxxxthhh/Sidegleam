import Foundation

struct TreasuryDay: Identifiable, Sendable {
    static let terms = [2, 5, 10, 30]
    let day: String
    let rates: [Int: Double]
    var id: String { day }
    var spread: Int? {
        guard let ten = rates[10], let two = rates[2] else { return nil }
        return Int(((ten - two) * 100).rounded())
    }
    func change(_ term: Int, since previous: Self?) -> Int? {
        guard let current = rates[term], let base = previous?.rates[term] else { return nil }
        return Int(((current - base) * 100).rounded())
    }
}

enum TreasuryMetric: String, CaseIterable, Identifiable {
    case two = "2", five = "5", ten = "10", thirty = "30", spread = "10-2"
    var id: String { rawValue }
    func label(_ zh: Bool) -> String {
        if self == .spread { return zh ? "10 年 − 2 年" : "10Y − 2Y" }
        return rawValue + (zh ? " 年" : "Y")
    }
    static func pins(_ value: String) -> [Self] {
        let tokens = Set(value.split(separator: ",").map(String.init))
        return allCases.filter { tokens.contains($0.rawValue) }
    }
    func toggle(_ value: String) -> String {
        let current = Self.pins(value)
        return Self.allCases.filter { current.contains($0) != ($0 == self) }.map(\.rawValue).joined(separator: ",")
    }
    func reading(_ row: TreasuryDay) -> Double? {
        guard let term = Int(rawValue) else { return row.spread.map(Double.init) }
        return row.rates[term]
    }
    func text(_ row: TreasuryDay) -> String {
        guard let value = reading(row) else { return "—" }
        return self == .spread ? String(format: "%+.0f bp", value) : String(format: "%.2f%%", value)
    }
    func change(_ row: TreasuryDay, since base: TreasuryDay?) -> Int? {
        guard let base, base.day < row.day else { return nil }
        if let term = Int(rawValue) { return row.change(term, since: base) }
        guard let current = row.spread, let prior = base.spread else { return nil }
        return current - prior
    }
}

enum TreasuryRates {
    static func reference(_ rows: [TreasuryDay], basis: MarketBasis, today: String) -> TreasuryDay? {
        guard let last = rows.last, last.day <= today else { return nil }
        if basis == .day { return rows.dropLast().last }
        guard let year = Int(today.prefix(4)), last.day.prefix(4) == today.prefix(4),
              let previous = rows.last(where: { $0.day < "\(year)-01-01" }) else { return nil }
        // Only use the final weekday. If unpublished, leave the comparison unavailable.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let end = calendar.date(from: DateComponents(year: year - 1, month: 12, day: 31)) else { return nil }
        let weekday = calendar.component(.weekday, from: end)
        let day = weekday == 1 ? 29 : (weekday == 7 ? 30 : 31)
        return previous.day == "\(year - 1)-12-\(day)" ? previous : nil
    }
    static func easternDay(_ now: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "America/New_York")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: now)
    }

    static func fetch(client: WebClient, now: Date) async throws -> [TreasuryDay] {
        let today = easternDay(now)
        guard let year = Int(today.prefix(4)) else { throw MarketFailure.invalidData }
        var result: [TreasuryDay] = []
        for y in [year - 1, year] {
            try Task.checkCancellation()
            let address = "https://home.treasury.gov/resource-center/data-chart-center/interest-rates/pages/xml?data=daily_treasury_yield_curve&field_tdr_date_value=\(y)"
            guard let url = URL(string: address) else { throw MarketFailure.invalidData }
            let (data, response) = try await client.send(URLRequest(url: url))
            try Task.checkCancellation()
            guard response.statusCode == 200 else { throw MarketFailure.unavailable }
            result += try decode(data, year: y, through: today)
        }
        guard !result.isEmpty else { throw MarketFailure.invalidData }
        return result
    }

    static func decode(_ data: Data, year: Int, through today: String) throws -> [TreasuryDay] {
        guard data.count <= 2_000_000, let xml = String(data: data, encoding: .utf8),
              !xml.contains("\0"), !xml.contains("<!DOCTYPE"), !xml.contains("<!ENTITY") else { throw MarketFailure.invalidData }
        let doc = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
        guard let root = doc.rootElement(), root.name == "feed",
              root.elements(forName: "title").first?.stringValue == "DailyTreasuryYieldCurveRateData" else { throw MarketFailure.invalidData }
        let entries = root.elements(forName: "entry")
        guard entries.count <= 366 else { throw MarketFailure.invalidData }
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.timeZone = .gmt
        date.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        var seen = Set<String>()
        var rows = [TreasuryDay]()
        for entry in entries {
            guard let props = entry.elements(forName: "content").first?.elements(forName: "m:properties").first,
                  let stamp = props.elements(forName: "d:NEW_DATE").first?.stringValue,
                  stamp.hasPrefix("\(year)-"), stamp.hasSuffix("T00:00:00"),
                  let parsed = date.date(from: stamp), date.string(from: parsed) == stamp else { throw MarketFailure.invalidData }
            let day = String(stamp.prefix(10))
            guard day <= today, seen.insert(day).inserted else { throw MarketFailure.invalidData }
            var rates: [Int: Double] = [:]
            for term in TreasuryDay.terms {
                let fields = props.elements(forName: "d:BC_\(term)YEAR")
                guard fields.count <= 1 else { throw MarketFailure.invalidData }
                guard let field = fields.first, field.attribute(forName: "m:null")?.stringValue != "true" else { continue }
                guard let text = field.stringValue, let number = Double(text), number.isFinite,
                      (-100...100).contains(number) else { throw MarketFailure.invalidData }
                rates[term] = number
            }
            guard !rates.isEmpty else { throw MarketFailure.invalidData }
            rows.append(TreasuryDay(day: day, rates: rates))
        }
        return rows.sorted { $0.day < $1.day }
    }
}
