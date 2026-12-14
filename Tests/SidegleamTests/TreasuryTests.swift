import Foundation
import Testing
@testable import Sidegleam

struct TreasuryTests {
    static func feed(_ rows: String) -> Data {
        Data("""
        <feed xmlns="http://www.w3.org/2005/Atom" xmlns:m="http://schemas.microsoft.com/ado/2007/08/dataservices/metadata" xmlns:d="http://schemas.microsoft.com/ado/2007/08/dataservices"><title>DailyTreasuryYieldCurveRateData</title>\(rows)</feed>
        """.utf8)
    }
    static func row(_ day: String, ten: String = "4.57") -> String {
        """
        <entry><content><m:properties><d:NEW_DATE>\(day)T00:00:00</d:NEW_DATE><d:BC_2YEAR>4.25</d:BC_2YEAR><d:BC_10YEAR>\(ten)</d:BC_10YEAR><d:BC_30YEAR m:null="true"/></m:properties></content></entry>
        """
    }
    @Test func pinsUseStableIdentifiersAndIgnoreDuplicates() {
        #expect(TreasuryMetric.pins("10-2,10,10,other") == [.ten, .spread])
        #expect(TreasuryMetric.spread.toggle("10,10-2") == "10")
        #expect(TreasuryMetric.two.toggle("10") == "2,10")
        #expect(TreasuryMetric.ten.toggle("10").isEmpty)
    }

    @Test func spreadChangesAreAlreadyInBasisPoints() {
        let base = TreasuryDay(day: "2025-12-31", rates: [2: 4.2, 10: 4.48])
        let row = TreasuryDay(day: "2026-01-02", rates: [2: 4.3, 10: 4.25])
        let missing = TreasuryDay(day: "2026-01-05", rates: [10: 4.35])
        #expect(TreasuryMetric.ten.change(row, since: base) == -23)
        #expect(TreasuryMetric.spread.text(row) == "-5 bp")
        #expect(TreasuryMetric.spread.change(row, since: base) == -33)
        #expect(TreasuryMetric.spread.change(missing, since: row) == nil)
        #expect(TreasuryMetric.spread.change(row, since: missing) == nil)
        #expect(TreasuryMetric.spread.reading(missing) == nil)
        let rows = [base, row, missing]
        #expect(TreasuryRates.reference(rows, basis: .day, today: missing.day)?.day == row.day)
        #expect(TreasuryRates.reference(rows, basis: .year, today: missing.day)?.day == base.day)
        #expect(TreasuryRates.reference(rows, basis: .year, today: "2027-01-01") == nil)
    }

    @Test func weekendYearEndRequiresFinalWeekday() {
        let friday = TreasuryDay(day: "2023-12-29", rates: [10: 4])
        let early = TreasuryDay(day: "2023-12-28", rates: [10: 3.9])
        let january = TreasuryDay(day: "2024-01-02", rates: [10: 4.1])
        #expect(TreasuryRates.reference([friday, january], basis: .year, today: january.day)?.day == friday.day)
        #expect(TreasuryRates.reference([early, january], basis: .year, today: january.day) == nil)
        #expect(TreasuryRates.reference([friday], basis: .year, today: "2024-01-01") == nil)
    }

    @Test func sameDaySpreadAndMissingTerms() throws {
        let data = Self.feed(Self.row("2025-01-03", ten: "4.10") + Self.row("2025-01-02"))
        let days = try TreasuryRates.decode(data, year: 2025, through: "2025-01-03")
        #expect(days.map(\.day) == ["2025-01-02", "2025-01-03"])
        #expect(days.first?.spread == 32)
        #expect(days.last?.spread == -15)
        #expect(days.last?.change(10, since: days.first) == -47)
        #expect(days.last?.change(30, since: days.first) == nil)
        #expect(days.last?.change(10, since: nil) == nil)
    }
    @Test func rejectsAmbiguousAndUnsupportedResponses() {
        let row = Self.row("2025-01-02")
        for data in [Self.feed(row + row), Self.feed(Self.row("2025-01-03")), Self.feed(Self.row("2024-12-31")),
                     Self.feed(Self.row("2025-01-02", ten: "nan")), Data("<html/>".utf8),
                     Data("<!DOCTYPE feed><feed/>".utf8), Data(repeating: 65, count: 2_000_001)] {
            #expect(throws: (any Error).self) { try TreasuryRates.decode(data, year: 2025, through: "2025-01-02") }
        }
    }
    @Test func requestUsesOnlyPublicYearAndDataset() async throws {
        let api = WebClient { request in
            let url = try #require(request.url)
            #expect(url.host == "home.treasury.gov")
            #expect(request.httpMethod == "GET")
            #expect(request.httpBody == nil && request.value(forHTTPHeaderField: "Authorization") == nil)
            let year = String(url.absoluteString.suffix(4))
            #expect(url.query == "data=daily_treasury_yield_curve&field_tdr_date_value=" + year)
            return (Self.feed(Self.row(year + "-01-02")), try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)))
        }
        let now = try #require(ISO8601DateFormatter().date(from: "2026-01-01T02:00:00Z"))
        let rows = try await TreasuryRates.fetch(client: api, now: now)
        #expect(rows.map(\.day) == ["2024-01-02", "2025-01-02"])
    }
}
