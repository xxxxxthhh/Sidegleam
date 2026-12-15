import Foundation
import Testing
@testable import Sidegleam

struct MarketBoardTests {
    @Test func saveFeedbackDistinguishesValidationFromStorage() {
        var draft = PositionDraft(Position(symbol: "AAPL", shares: 0))
        func message(_ error: Error, name: String = "") -> String {
            draft.saveError(error, localName: name, chinese: false)
        }
        #expect(message(PositionFile.Issue.duplicate).contains("already"))
        #expect(message(PositionFile.Issue.oversized).contains("100"))
        #expect(message(CocoaError(.fileWriteNoPermission)).contains("save locally"))
        #expect(message(PositionFile.Issue.invalid, name: String(repeating: "x", count: 65)).contains("local name"))
        draft.symbol = "?"
        #expect(message(PositionFile.Issue.invalid).contains("symbol format"))
        draft.symbol = "^GSPC"
        #expect(message(PositionFile.Issue.invalid).contains("watch-only"))
    }

    @Test func positionDraftReviewIsBoundToDestinationAndHoldingFields() throws {
        let original = Position(symbol: "ABC", shares: -2, cost: 95, since: "2026-01-02")
        var draft = PositionDraft(original)
        draft.symbol = " abc "
        let unchanged = try draft.validated(from: original, reviewed: nil)
        #expect(unchanged == original)
        draft.symbol = "ABC:TSX"
        #expect(throws: PositionFile.Issue.invalid) { try draft.validated(from: original, reviewed: nil) }
        let accepted = draft
        let moved = try draft.validated(from: original, reviewed: accepted)
        #expect(moved.symbol == "ABC:TSX" && moved.since == original.since)
        draft.cost = "94"
        #expect(throws: PositionFile.Issue.invalid) { try draft.validated(from: original, reviewed: accepted) }
        draft.symbol = "XYZ"
        draft.cost = accepted.cost
        #expect(throws: PositionFile.Issue.invalid) { try draft.validated(from: original, reviewed: accepted) }
        draft.shares = "0"
        #expect(throws: PositionFile.Issue.invalid) { try draft.validated(from: original, reviewed: draft) }
        draft.watchOnly()
        let watch = try draft.validated(from: original, reviewed: nil)
        #expect(watch == Position(symbol: "XYZ", shares: 0))
        #expect(original.shares == -2 && original.cost == 95 && original.since != nil)
        #expect(!accepted.needsReview(from: Position(symbol: "", shares: 0)))
    }

    @MainActor @Test func openingDatesRoundTripAndChangeOnlyHoldingYTD() throws {
        let json = #"[{"symbol":"ABC","shares":2,"cost":90,"since":"2026-01-02"},{"symbol":"BAD","shares":1,"since":"2026-02-29"},{"symbol":"TYPE","shares":2,"since":4},{"symbol":"OLD","shares":1}]"#
        let review = try PositionImport(Data(json.utf8))
        let positions = review.plan(existing: []).additions
        #expect(positions.map(\.symbol) == ["ABC", "OLD"])
        #expect(positions.first?.since == "2026-01-02" && positions.last?.since == nil)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let list = Watchlist(file: file, key: { nil })
        try list.replace(positions)
        let restored = Watchlist(file: file, key: { nil })
        #expect(restored.positions == positions)
        let exported = try JSONEncoder().encode(restored.positions)
        let decoded = try PositionFile.preview(exported)
        #expect(decoded == positions)
        let history = quote("ABC")
        func contribution(_ day: String?, cost: Double? = 90) -> MarketBoard.Contribution? {
            let p = Position(symbol: "ABC", shares: 2, cost: cost, since: day)
            return MarketBoard([p], quotes: ["ABC": history], ticks: [:], basis: .year, now: now).segments.first?.items.first
        }
        #expect(contribution("2026-01-02")?.year == 20)
        #expect(contribution("2026-01-02")?.day == 10)
        #expect(contribution("2025-12-31")?.year == 40)
        #expect(contribution("2026-01-02", cost: nil)?.year == 40)
        #expect(contribution("2026-01-06")?.year == nil)
        #expect(contribution("2026-12-31")?.year == nil)
        let demo = try Watchlist.syntheticYearContributions(withEntry: true)
        let time = try #require(demo.ticks["DOWN"]?.timestamp)
        let board = MarketBoard(demo.positions, quotes: demo.quotes, ticks: demo.ticks, basis: .year, now: time)
        let short = try #require(board.segments.first?.items.first { $0.id == "DOWN" })
        #expect(short.year == -2 && short.day == 4 && short.entryDay == "2026-01-02")
    }

    @MainActor @Test func firstOvernightPriceHonorsExchangeEntryDateAcrossMidnight() throws {
        let model = try Watchlist.syntheticYearOpening()
        let before = try Date("2026-01-02T04:55:00Z", strategy: .iso8601)
        let after = before + 600
        let row = Position(symbol: "DOWN", shares: -2, cost: 95, since: "2026-01-02")
        func board(_ time: Date, trade: Date?) -> MarketBoard {
            let ticks = trade.map { ["DOWN": IntradayQuote(symbol: "DOWN", currency: "USD", price: 96, timestamp: $0, phase: .overnight, base: 98)] } ?? [:]
            return MarketBoard([row], quotes: model.quotes, ticks: ticks, basis: .year, now: time, chinese: true)
        }
        let waiting = board(before, trade: nil)
        #expect(waiting.marks["DOWN"]?.waitingLabel(.year) == "待开市")
        #expect(waiting.segments.first?.items.first?.yearNotice(mark: waiting.marks["DOWN"], chinese: true) == "未到建仓日")
        let previous = board(after, trade: before)
        #expect(previous.marks["DOWN"]?.phase == .overnight)
        #expect(previous.segments.first?.year.covered == 0)
        #expect(previous.segments.first?.items.first?.yearNotice(mark: previous.marks["DOWN"], chinese: true) == "建仓前报价")
        let fresh = board(after, trade: after)
        let item = try #require(fresh.segments.first?.items.first)
        #expect(item.year == -2 && item.extendedChange == 4 && item.entryDay == row.since)
        #expect(item.yearNotice(mark: fresh.marks["DOWN"], chinese: false) == nil)
        #expect(fresh.segments.first?.year.covered == 1)
    }

    @MainActor @Test func yearOpeningCoverageSeparatesFlatPendingStaleAndShort() throws {
        let model = try Watchlist.syntheticYearContributions()
        let timestamp = try #require(model.ticks["FLAT"]?.timestamp)
        let board = MarketBoard(model.positions, quotes: model.quotes, ticks: model.ticks, basis: .year, now: timestamp)
        let segment = try #require(board.segments.first)
        #expect(segment.items.count == 4 && segment.stale == 1)
        #expect(segment.year.covered == 2 && segment.year.value == 4)
        #expect(segment.change.covered == 2 && segment.day.covered == 3)
        #expect(segment.gain.covered == 4 && segment.net.covered == 4)
        #expect(segment.items.first { $0.id == "FLAT" }?.year == 0)
        #expect(segment.items.first { $0.id == "DOWN" }?.year == 4)
        #expect(board.marks["UP"]?.waitingLabel(.year) == "Awaiting quote")
        #expect(board.marks["STALE"]?.waitingLabel(.year) == nil)
        let holiday = MarketBoard(model.positions, quotes: model.quotes, ticks: [:], basis: .year, now: timestamp - 86400)
        let waiting = try #require(holiday.segments.first)
        #expect(waiting.year.covered == 0 && waiting.year.value == nil)
    }

    let now = ISO8601DateFormatter().date(from: "2026-01-06T16:00:00Z")!
    func quote(_ symbol: String, _ currency: String = "USD", year: Bool = true) -> QuoteHistory {
        let anchor = year ? [DailyPrice(day: "2025-12-31", close: 80)] : []
        return QuoteHistory(symbol: symbol, currency: currency, timezone: "America/New_York",
                            bars: anchor + [DailyPrice(day: "2026-01-02", close: 95), DailyPrice(day: "2026-01-05", close: 100)],
                            fetchedAt: now - 60)
    }

    @MainActor @Test func overnightAndPremarketKeepFridayContributionAcrossLocalMidnight() throws {
        let list = try Watchlist.syntheticExtendedContribution(overnight: true)
        let night = try #require(list.ticks["SHORT"])
        func board(_ tick: IntradayQuote, age: Double) -> MarketBoard {
            MarketBoard(list.positions, quotes: list.quotes, ticks: ["SHORT": tick], basis: .day,
                        now: tick.timestamp + age, chinese: true)
        }
        for age in [900.0, 2100.0] {
            let live = board(night, age: age)
            let row = try #require(live.segments.first?.byDailyImpact.first)
            #expect(row.id == "SHORT" && row.day == -20 && row.extendedChange == 50)
            #expect(live.marks["SHORT"]?.delayLabel == "标注延迟 15 分钟")
            #expect(live.segments.first?.day.value == -10)
        }
        let expired = board(night, age: 2101)
        #expect(expired.marks["SHORT"]?.delayLabel == nil && expired.marks["SHORT"]?.phase == nil)
        #expect(expired.segments.first?.byDailyImpact.first?.net == -220)
        #expect(expired.segments.first?.byDailyImpact.first?.extendedChange == nil)
        let pre = try Date("2026-10-26T08:02:00Z", strategy: .iso8601)
        let early = IntradayQuote(symbol: "SHORT", currency: "USD", price: 115, timestamp: pre, phase: .preMarket, base: 110)
        let live = board(early, age: 60)
        #expect(live.marks["SHORT"]?.delayLabel == nil)
        #expect(live.segments.first?.byDailyImpact.first?.extendedChange == -10)
        #expect(live.segments.first?.day.value == -10)
        #expect(board(early, age: 1201).segments.first?.byDailyImpact.first?.extendedChange == nil)
    }

    @MainActor @Test func extendedMoveNeverReplacesRegularContribution() throws {
        let list = try Watchlist.syntheticExtendedContribution()
        let time = try #require(list.ticks["SHORT"]?.timestamp)
        var quotes = list.quotes
        func group() throws -> MarketBoard.Segment {
            try #require(MarketBoard(list.positions, quotes: quotes, ticks: list.ticks, basis: .day, now: time).segments.first)
        }
        let full = try group()
        let short = try #require(full.byDailyImpact.first)
        let company = CompanyPrices(symbol: "SHORT", positions: list.positions, quotes: quotes, ticks: list.ticks, now: time)
        #expect(short.id == "SHORT" && short.net == -170 && short.gain == 10)
        #expect(short.day == -20 && short.extendedChange == 50 && company.regularMove?.contribution == short.day)
        #expect(full.change.value == -10 && full.day.covered == 2)
        quotes["SHORT"] = QuoteHistory(symbol: "SHORT", currency: "USD", timezone: "America/New_York",
                                       bars: [DailyPrice(day: "2026-10-23", close: 110)], fetchedAt: time - 600)
        let partial = try group()
        #expect(partial.day.covered == 1 && partial.day.value == 10)
        #expect(partial.byDailyImpact.last?.extendedChange == 50 && partial.byDailyImpact.last?.day == nil)
    }

    @MainActor @Test func expiredAfterHoursNeverBridgesAMissingRegularClose() throws {
        let list = try Watchlist.syntheticExtendedContribution()
        let tick = try #require(list.ticks["SHORT"])
        var quotes = list.quotes
        quotes["SHORT"] = QuoteHistory(symbol: "SHORT", currency: "USD", timezone: "America/New_York",
                                       bars: [.init(day: "2026-10-21", close: 100), .init(day: "2026-10-23", close: 110)],
                                       fetchedAt: tick.timestamp - 600)
        for age in [1200.0, 1201.0] {
            let time = tick.timestamp + age
            let board = MarketBoard(list.positions, quotes: quotes, ticks: list.ticks, basis: .day, now: time)
            let group = try #require(board.segments.first)
            let short = try #require(group.byDailyImpact.last)
            let company = CompanyPrices(symbol: "SHORT", positions: list.positions, quotes: quotes, ticks: list.ticks, now: time)
            #expect(short.id == "SHORT" && short.day == nil && company.regularMove == nil)
            #expect(group.day.covered == 1 && group.day.value == 10)
            #expect(short.extendedChange == company.extendedContribution)
            let mark = try #require(board.marks["SHORT"])
            #expect(mark.missingPriorDay == "2026-10-22" && mark.timing.contains("Missing prior close 2026-10-22"))
            #expect(mark.priorNotice == "No prior close" && board.marks["LONG"]?.priorNotice == nil)
            #expect(mark.waitingLabel(.day) == (age == 1201 ? "No prior close" : nil))
            if age == 1201 {
                #expect(short.extendedChange == nil && short.net == -220 && short.gain == -40)
                #expect(board.marks["SHORT"]?.percent(.day) == nil)
            } else {
                #expect(short.extendedChange == 50 && short.net == -170)
            }
        }
    }

    @Test func dailyMarkKeepsOpenBarButRejectsUnconfirmedAndStaleCloses() throws {
        let bars = quote("A").bars + [DailyPrice(day: "2026-01-06", close: 105)]
        let close = try Date("2026-01-06T21:00:00Z", strategy: .iso8601)
        func mark(_ fetched: Date, _ time: Date) -> MarketMark? {
            let history = QuoteHistory(symbol: "A", currency: "USD", timezone: "America/New_York", bars: bars, fetchedAt: fetched)
            return MarketMark(history, tick: nil, now: time)
        }
        #expect(mark(now, now)?.base(.day) == 100)
        #expect(mark(now, close)?.base(.day) == nil)
        #expect(mark(close + 59, close + 60)?.base(.day) == nil)
        #expect(mark(close + 60, close + 60)?.base(.day) == 100)
        #expect(mark(close + 60, close + 86400)?.base(.day) == nil)
    }

    @Test func excludedCoverageSeparatesGroupAndPortfolioWithoutCountingWatches() throws {
        let visible = [Position(symbol: "A", shares: 2), Position(symbol: "SHORT", shares: -1)]
        let all = visible + [Position(symbol: "WATCH", shares: 0), Position(symbol: "BAD", shares: 2),
                             Position(symbol: "OTHER", shares: 1), Position(symbol: "OK", shares: 1)]
        let quotes = ["A": quote("A"), "BAD": quote("BAD", ""), "OK": quote("OK", "EUR")]
        let board = MarketBoard(visible, quotes: quotes, ticks: [:], basis: .year, now: now)
        #expect(board.excludedSymbols == ["SHORT"])
        #expect(board.allExcluded(in: all, visible: visible, quotes: quotes, ticks: [:]) == ["SHORT", "BAD", "OTHER"])
        #expect(board.segments.map(\.id) == ["USD"])
        let priced = Array(visible.prefix(1))
        let only = MarketBoard(priced, quotes: quotes, ticks: [:], basis: .day, now: now)
        #expect(only.missing == 0)
        #expect(only.allExcluded(in: all, visible: priced, quotes: quotes, ticks: [:]).count == 3)
    }

    @Test func benchmarkOmissionsSeparatePortfolioGapsAndRestoreOriginalDates() throws {
        let positions = [Position(symbol: "A", shares: 1), Position(symbol: "B", shares: 1), Position(symbol: "REF", shares: 0)]
        func history(_ symbol: String, _ days: [Int]) -> QuoteHistory {
            QuoteHistory(symbol: symbol, currency: "USD", timezone: "America/New_York",
                         bars: days.map { DailyPrice(day: "2026-01-0" + String($0), close: Double(100 + $0)) }, fetchedAt: now)
        }
        func simulate(_ ref: [Int]?) throws -> PortfolioAnalysis.Simulation {
            let quotes = ["A": history("A", [1,2,3,4,5,6]), "B": history("B", [1,2,3,4,6]), "REF": history("REF", ref ?? [])]
            let analysis = PortfolioAnalysis(positions: positions, quotes: quotes, period: .all, benchmarkSymbol: ref == nil ? nil : "REF")
            let segment = try #require(analysis.segments.first)
            guard case .available(let series) = segment.history else { throw PositionFile.Issue.invalid }
            return series
        }
        let comparison = try simulate([2,4,5])
        let coverage = try #require(comparison.comparisonCoverage)
        #expect(coverage.first == "2026-01-01" && coverage.last == "2026-01-06")
        #expect(coverage.omitted == 3 && comparison.omittedDays == 4)
        #expect(comparison.points.map(\.day) == ["2026-01-02", "2026-01-04"])
        let solo = try simulate(nil)
        #expect(solo.comparisonCoverage == nil && solo.omittedDays == 1)
        #expect(solo.points.count == 5 && solo.returnPercent > comparison.returnPercent)
        let fallback = try simulate([2])
        #expect(fallback.comparisonCoverage == nil && fallback.returnPercent == solo.returnPercent)
        let interior = try simulate([1,3,4,6])
        #expect(interior.comparisonCoverage?.omitted == 1 && interior.returnPercent == solo.returnPercent)
    }

    @Test func navInspectionUsesRecordedDatesAndSignedPercentagePoints() throws {
        typealias NAV = PortfolioAnalysis.Simulation
        let start = now
        let first = NAV.Point(day: "2026-01-06", date: start, index: 100, benchmarkIndex: 100)
        let last = NAV.Point(day: "2026-01-10", date: start + 345600, index: 98, benchmarkIndex: 105)
        let series = NAV(points: [first, last], contributions: [:], benchmarkIssue: nil, candidateDays: 5)
        #expect(series.nearest(to: start + 172800)?.day == first.day)
        #expect(series.nearest(to: start + 172801)?.day == last.day)
        #expect(series.step(from: nil, forward: true) == first.day)
        #expect(series.step(from: nil, forward: false) == last.day)
        #expect(series.step(from: first.day, forward: true) == last.day)
        #expect(series.step(from: last.day, forward: false) == first.day)
        #expect(series.step(from: last.day, forward: true) == last.day)
        #expect(series.step(from: first.day, forward: false) == first.day)
        #expect(last.returnPercent == -2 && last.benchmarkReturnPercent == 5)
        #expect(last.excessPercentagePoints == -7)
        let solo = NAV.Point(day: first.day, date: start, index: 120, benchmarkIndex: nil)
        #expect(solo.benchmarkReturnPercent == nil && solo.excessPercentagePoints == nil)
    }

    @Test func automaticBenchmarkRequiresExactCachedGroupIndexAndRespectsOptOut() {
        typealias Choice = PortfolioAnalysis.ContributionBenchmark
        for (currency, symbol, zone) in [("USD", "^GSPC", "America/New_York"), ("HKD", "^HSI", "Asia/Hong_Kong"),
                                         ("JPY", "^N225", "Asia/Tokyo"), ("KRW", "^KS11", "Asia/Seoul"),
                                         ("TWD", "^TWII", "Asia/Taipei"), ("CNY", "^000001.SS", "Asia/Shanghai")] {
            let positions = [Position(symbol: symbol, shares: 0), Position(symbol: "OTHER", shares: 1)]
            func cache(_ type: String, _ timezone: String, _ unit: String) -> [String: QuoteHistory] {
                [symbol: QuoteHistory(symbol: symbol, currency: unit, timezone: timezone,
                                      bars: quote(symbol).bars, fetchedAt: now, instrumentType: type),
                 "OTHER": quote("OTHER", currency)]
            }
            let quotes = cache("Index", zone, currency)
            #expect(Choice.automatic.resolve(currency: currency, positions: positions, quotes: quotes) == symbol)
            #expect(Choice.disabled.resolve(currency: currency, positions: positions, quotes: quotes) == nil)
            #expect(Choice.selected("OTHER").resolve(currency: currency, positions: positions, quotes: quotes) == "OTHER")
            #expect(Choice.selected("GONE").resolve(currency: currency, positions: positions, quotes: quotes) == nil)
            #expect(Choice.automatic.resolve(currency: currency, positions: [], quotes: quotes) == nil)
            for invalid in [cache("Stock", zone, currency), cache("Index", "UTC", currency), cache("Index", zone, "CAD")] {
                #expect(Choice.automatic.resolve(currency: currency, positions: positions, quotes: invalid) == nil)
            }
        }
    }

    @Test func contributionChartLimitsHoldingsAndBenchmarkToGroupCurrency() throws {
        let group = [Position(symbol: "USD1", shares: 2), Position(symbol: "USD2", shares: -1),
                     Position(symbol: "CAD", shares: 1), Position(symbol: "INDEX", shares: 0),
                     Position(symbol: "FOREIGN", shares: 0), Position(symbol: "MISSING", shares: 3)]
        let sparse = QuoteHistory(symbol: "USD2", currency: "USD", timezone: "America/New_York",
                                  bars: [DailyPrice(day: "2025-12-31", close: 80), DailyPrice(day: "2026-01-05", close: 100)], fetchedAt: now)
        let quotes = ["USD1": quote("USD1"), "USD2": sparse, "INDEX": quote("INDEX"),
                      "CAD": quote("CAD", "CAD"), "FOREIGN": quote("FOREIGN", "CAD"), "OUTSIDE": quote("OUTSIDE")]
        let board = MarketBoard(group, quotes: quotes, ticks: [:], basis: .day, now: now)
        let usd = try #require(board.segments.first { $0.id == "USD" })
        let scoped = PortfolioAnalysis.contributionPositions(usd, from: group, quotes: quotes)
        #expect(scoped.map(\.symbol) == ["USD1", "USD2", "INDEX"])
        let analysis = PortfolioAnalysis(positions: scoped, quotes: quotes, period: .all, benchmarkSymbol: "INDEX")
        let segment = try #require(analysis.segments.first)
        #expect(segment.holdings.count == 2)
        guard case .available(let simulation) = segment.history else { Issue.record("Expected shared closes"); return }
        #expect(simulation.points.map(\.day) == ["2025-12-31", "2026-01-05"])
        #expect(simulation.omittedDays == 1)
        #expect(simulation.returnPercent == 25)
        #expect(simulation.benchmarkReturnPercent == 25)
    }

    @Test func dailyImpactOrderAndCoverageStayIndependentOfSelectedBasis() throws {
        let holdings = [Position(symbol: "NONE", shares: 10), Position(symbol: "Z", shares: 1),
                        Position(symbol: "A", shares: -1), Position(symbol: "BIG", shares: -3),
                        Position(symbol: "WATCH", shares: 0)]
        let quotes = ["Z": quote("Z"), "A": quote("A"), "BIG": quote("BIG", year: false),
                      "NONE": QuoteHistory(symbol: "NONE", currency: "USD", timezone: "America/New_York",
                                           bars: [DailyPrice(day: "2026-01-05", close: 100)], fetchedAt: now),
                      "WATCH": quote("WATCH")]
        for basis in [MarketBasis.day, .year] {
            let board = MarketBoard(holdings, quotes: quotes, ticks: [:], basis: basis, now: now)
            let group = try #require(board.segments.first)
            #expect(group.byDailyImpact.map(\.id) == ["BIG", "A", "Z", "NONE"])
            #expect(group.items.map(\.id) == ["NONE", "Z", "A", "BIG"])
            #expect(group.day.covered == 3 && group.day.value == -15)
            #expect(group.year.covered == 2 && group.year.value == 0)
            #expect(group.change.value == (basis == .day ? -15 : 0))
            #expect(group.byDailyImpact.last?.day == nil)
        }
    }

    @Test func mixedCurrenciesAndSignedContributions() throws {
        let holdings = [Position(symbol: "ABC", shares: 2, cost: 90), Position(symbol: "SHORT", shares: -1, cost: 110),
                        Position(symbol: "NOBASE", shares: 1), Position(symbol: "CA", shares: 1),
                        Position(symbol: "MISSING", shares: 4), Position(symbol: "WATCH", shares: 0)]
        let quotes = ["ABC": quote("ABC"), "SHORT": quote("SHORT"), "NOBASE": quote("NOBASE", year: false), "CA": quote("CA", "CAD")]
        let board = MarketBoard(holdings, quotes: quotes, ticks: [:], basis: .year, now: now)
        #expect(board.missing == 1)
        #expect(board.segments.map(\.id) == ["CAD", "USD"])
        let usd = try #require(board.segments.last)
        #expect(usd.net.value == 200)
        #expect(usd.change.value == 20)
        #expect(usd.change.covered == 2)
        #expect(usd.gain.value == 30)
        #expect(usd.gain.covered == 2)
        #expect(usd.items[1].change == -20)
        #expect(usd.weight(usd.items[1]) == 25)
        #expect(usd.concentration(1) == 50)
        #expect(usd.concentration(3) == 100)
        #expect(board.marks["NOBASE"]?.percent(.year) == nil)
        #expect(board.marks["ABC"]?.percent(.year) == 25)
        let daily = MarketBoard(holdings, quotes: quotes, ticks: [:], basis: .day, now: now)
        #expect(daily.segments.last?.change.value == 10)
        #expect(daily.segments.last?.change.covered == 3)
    }

    @Test func tickAndSummaryUseSameMarkUntilExpiry() {
        let tick = IntradayQuote(symbol: "ABC", currency: "USD", price: 125, timestamp: now, phase: .regular, base: 100)
        func board(_ date: Date) -> MarketBoard {
            MarketBoard([Position(symbol: "ABC", shares: -2, cost: 110)], quotes: ["ABC": quote("ABC")],
                        ticks: ["ABC": tick], basis: .day, now: date)
        }
        let live = board(now)
        #expect(live.marks["ABC"]?.percent(.day) == 25)
        #expect(live.marks["ABC"]?.percent(.year) == 56.25)
        #expect(live.segments.first?.change.value == -50)
        #expect(live.segments.first?.gain.value == -30)
        let fallback = board(now + 1201)
        #expect(fallback.marks["ABC"]?.price == 100)
        #expect(fallback.segments.first?.gain.value == 20)
        #expect(fallback.segments.first?.change.value == -10)
    }

    @Test func stalePricesAndMissingHistoryStayVisible() {
        let data = ["^INDEX": quote("^INDEX"), "A": quote("A", "GBp"), "B": quote("B", "GBP")]
        let board = MarketBoard(data.keys.map { Position(symbol: $0, shares: 1) }, quotes: data, ticks: [:], basis: .day, now: now + 86400)
        #expect(board.segments.map(\.id) == ["GBP", "GBp"])
        #expect(board.missing == 1)
        #expect(board.segments.first?.stale == 1)
        #expect(board.segments.first?.gain.value == nil)
        #expect(board.marks["^INDEX"]?.unit == "pts")
        #expect(MarketBoard.Metric([Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude]).value == nil)
    }

    @Test func gridPrefersFewerEmptySlotsWithinAvailableSpace() {
        #expect(MarketLayout.standard.columns(6, width: 600) == 3)
        #expect(MarketLayout.standard.columns(7, width: 600) == 4)
        #expect(MarketLayout.standard.columns(12, width: 600) == 4)
        #expect(MarketLayout.standard.columns(4, width: 300) == 2)
        #expect(MarketLayout.compact.columns(6, width: 440) == 4)
        #expect(MarketLayout.focus.columns(20, width: 600) == 1)
    }
}
