import Foundation
import Testing
@testable import Sidegleam

struct PositionImportTests {
    private func read(_ text: String) throws -> PositionImport { try PositionImport(Data(text.utf8)) }

    @MainActor @Test func localNamesRequireReviewAndNeverReplaceExistingNames() throws {
        var review = try read(#"{"sessions":[{"stocks":[{"symbol":"A","name":"  First  "},{"symbol":"A","name":"Second"},{"symbol":"B","name":"Existing"},{"symbol":"C","name":"bad\nline"},{"symbol":"D","name":12}]}],"macros":[{"symbol":"JPY=X","name":"Yen"}]}"#)
        let existing = [Position(symbol: "B", shares: 1)]
        #expect(review.plan(existing: existing).names.isEmpty)
        #expect(review.rows.map(\.localName) == ["First", "Second", "Existing", nil, nil, nil])
        review.rows[0].keepName = true
        review.rows[2].keepName = true
        #expect(review.plan(existing: existing).names == ["A": "First"])
        review.select(1, enabled: true)
        #expect(!review.rows[0].keepName && review.plan(existing: existing).names.isEmpty)
        review.rows[1].keepName = true
        review.rows[1].target = "A:TSX"
        #expect(!review.rows[1].keepName && !review.rows[1].selected)
        review.select(1, enabled: true)
        review.rows[1].keepName = true
        let plan = review.plan(existing: existing)
        #expect(plan.names == ["A:TSX": "Second"])
        let list = Watchlist(file: nil, key: { nil })
        try list.replace(existing, nameEdit: ("B", "Original"))
        #expect(throws: PositionFile.Issue.self) {
            try list.replace(existing + plan.additions, importedNames: ["B": "Override"])
        }
        #expect(list.positions == existing && list.localName("B") == "Original")
        try list.replace(existing + plan.additions, importedNames: plan.names)
        #expect(list.localName("A:TSX") == "Second" && list.localName("B") == "Original")
        #expect(list.positions.map(\.symbol) == ["B", "A:TSX", "C", "D"])
        var flat = try read(#"[{"symbol":"ABC","name":"本机标记"}]"#)
        #expect(flat.plan(existing: []).names.isEmpty)
        flat.rows[0].keepName = true
        #expect(flat.plan(existing: []).names == ["ABC": "本机标记"])
    }

    @MainActor @Test func namedWatchListsStayZeroUnitAndSeparateFromMacros() throws {
        var review = try read(#"{"sessions":[{"indices":[{"symbol":"^GSPC","name":"标普 500","shares":30,"cost":12},{"symbol":"ETF","name":"Fund"}]}],"crypto":[{"symbol":"BTC-USD","name":"Bitcoin","shares":4,"cost":500},{"symbol":"GC=F","name":"Future"}],"macros":[{"symbol":"JPY=X","name":"Yen","unit":"pct"}]}"#)
        #expect(review.plan(existing: []).names.isEmpty)
        #expect(review.rows.map(\.localName) == ["标普 500", "Fund", "Bitcoin", nil, nil])
        review.rows[0].target = "GSPC"
        review.rows[1].target = "ETF"
        for i in [0, 1, 2, 4] { review.select(i, enabled: true) }
        #expect(review.plan(existing: []).names.isEmpty)
        for i in [0, 2] { review.rows[i].keepName = true }
        review.rows[4].useFormat = true
        let plan = review.plan(existing: [])
        #expect(plan.names == ["^GSPC": "标普 500", "BTC/USD": "Bitcoin"])
        #expect(plan.additions.allSatisfy { $0.shares == 0 && $0.cost == nil })
        #expect(plan.formats["USD/JPY"]?.name == "Yen")
        #expect(plan.indicators == ["USD/JPY"])
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let list = Watchlist(file: file, key: { nil })
        try list.replace(plan.additions, pinning: plan.indicators, formats: plan.formats, importedNames: plan.names)
        let saved = Watchlist(file: file, key: { nil })
        #expect(saved.localName("^GSPC") == "标普 500" && saved.localName("BTC/USD") == "Bitcoin")
        #expect(saved.localName("ETF") == nil && saved.localName("USD/JPY") == nil)
        #expect(saved.indicatorFormats["USD/JPY"]?.name == "Yen")
        review.rows[2].target = "ETH/USD"
        #expect(!review.rows[2].keepName && !review.rows[2].selected)
        #expect(review.plan(existing: saved.positions).names.isEmpty)
    }

    @Test func mixedLegacyRequiresExplicitDecisions() throws {
        var review = try read(#"{"sessions":[{"stocks":[{"symbol":" aapl ","shares":51},{"symbol":"SHOP:TSX","shares":-2,"cost":7},{"symbol":"3032.HK","shares":4}],"indices":[{"symbol":"^GSPC","shares":99}]}],"crypto":[{"symbol":"BTC-USD","shares":4,"cost":200}],"macros":[{"symbol":"JPY=X"},{"symbol":"EURUSD=X"},{"symbol":"GC=F"}],"digest":{"command":"ignored","key":"secret"}}"#)
        let existing = [Position(symbol: "AAPL", shares: 1)]
        let first = review.plan(existing: existing)
        #expect(first.statuses == [.existing, .ready, .skipped, .needsCode, .skipped, .skipped, .skipped, .future])
        #expect(first.additions == [Position(symbol: "SHOP:TSX", shares: -2, cost: 7)])
        #expect(review.rows.map(\.target).suffix(4) == ["BTC/USD", "USD/JPY", "EUR/USD", ""])
        review.rows[3].target = "TESTINDEX"
        for i in 3...7 { review.rows[i].selected = true }
        let selected = review.plan(existing: existing).additions
        #expect(selected.map(\.symbol) == ["SHOP:TSX", "^TESTINDEX", "BTC/USD", "USD/JPY", "EUR/USD"])
        #expect(selected.dropFirst().allSatisfy { $0.shares == 0 && $0.cost == nil })
        #expect(!String(describing: review).contains("secret"))
    }

    @Test func malformedValuesAndDuplicatesNeverSubstitute() throws {
        var review = try read(#"[{"symbol":"A","shares":1},{"symbol":"a","shares":9},{"symbol":"SS","shares":"a"},{"symbol":"B","cost":false},{"symbol":"C","cost":0},null,{}, {"symbol":"https://example.invalid/private"},{"symbol":"MSFT","shares":null}]"#)
        #expect(review.plan(existing: []).statuses == [.ready,.duplicate,.invalid,.invalid,.invalid,.invalid,.invalid,.invalid,.ready])
        #expect(!String(describing: review).contains("private"))
        review.select(1, enabled: true)
        #expect(review.plan(existing: []).additions.first?.shares == 9)
        review.select(0, enabled: true)
        review.select(0, enabled: false)
        #expect(review.plan(existing: []).additions.map(\.symbol) == ["MSFT"])
        review.rows[1].selected = true
        #expect(review.plan(existing: []).additions.first?.shares == 9)
    }

    @Test func remappedHoldingNeedsExplicitReviewOrWatchOnly() throws {
        var review = try read(#"{"sessions":[{"stocks":[{"symbol":"ABC.TO","shares":-2,"cost":95,"since":"2026-01-02"},{"symbol":"ABC:TSX","shares":3}]}]}"#)
        review.rows[0].target = "ABC:TSX"
        review.select(0, enabled: true)
        #expect(review.plan(existing: []).statuses == [.needsReview, .ready])
        review.rows[0].selected = true
        #expect(review.plan(existing: []).additions == [Position(symbol: "ABC:TSX", shares: 3)])
        review.rows[0].confirmedHolding = true
        review.select(0, enabled: true)
        #expect(review.plan(existing: []).additions == [Position(symbol: "ABC:TSX", shares: -2, cost: 95, since: "2026-01-02")])
        review.rows[0].target = "ABC:NYSE"
        #expect(!review.rows[0].selected && review.rows[0].needsReview)
        review.rows[0].watchOnly = true
        review.select(0, enabled: true)
        #expect(review.plan(existing: []).additions == [Position(symbol: "ABC:NYSE", shares: 0)])
        review.rows[0].watchOnly = false
        #expect(!review.rows[0].selected && review.rows[0].needsReview)
        #expect(!review.plan(existing: []).canSave)
    }

    @Test func symbolExportHasOnlyCodesAndFullExportPreservesHoldings() throws {
        let rows = [Position(symbol: "ABC:TSX", shares: -2, cost: 95, since: "2026-01-02"),
                    Position(symbol: "USD/JPY", shares: 123.45), Position(symbol: "^SAMPLE", shares: 0)]
        let symbols = try PositionFile.Export.symbols.data(rows)
        let raw = try JSONDecoder().decode([[String: String]].self, from: symbols)
        #expect(raw == rows.map { ["symbol": $0.symbol] })
        var review = try PositionImport(symbols)
        for id in review.rows.indices { review.select(id, enabled: true) }
        let watch = rows.map { Position(symbol: $0.symbol, shares: 0) }
        #expect(review.plan(existing: []).additions == watch)
        #expect(review.plan(existing: rows).additions.isEmpty)
        let full = try PositionFile.Export.holdings.data(rows)
        let decoded = try PositionFile.preview(full)
        #expect(decoded == rows)
        #expect(PositionFile.Export.symbols.filename != PositionFile.Export.holdings.filename)
        #expect(throws: PositionFile.Issue.invalid) { try PositionFile.Export.symbols.data([]) }
    }

    @Test func flatDollarCodesAndLongestIndexRoundTripWithoutPairSubstitution() throws {
        let index = "^" + String(repeating: "A", count: 24) + ":" + String(repeating: "B", count: 15)
        let rows = [Position(symbol: "ABC-USD", shares: -2, cost: 9, since: "2026-01-02"),
                    Position(symbol: "ABC/USD", shares: 0), Position(symbol: "^INDEX-USD", shares: 0),
                    Position(symbol: index, shares: 0)]
        for mode in PositionFile.Export.allCases {
            var review = try PositionImport(mode.data(rows))
            #expect(review.plan(existing: []).statuses == [.skipped, .ready, .skipped, .skipped])
            for id in review.rows.indices { review.select(id, enabled: true) }
            let expected = mode == .symbols ? rows.map { Position(symbol: $0.symbol, shares: 0) } : rows
            #expect(review.plan(existing: []).additions == expected)
            review.rows[0].target = "BTC/USD"
            #expect(review.rows[0].needsReview == (mode == .holdings))
            review.rows[0].target = CurrencyPair.gold
            #expect(review.rows[0].position == nil)
        }
        let legacy = try read(#"{"crypto":[{"symbol":"BTC-USD"}]}"#)
        #expect(legacy.rows[0].target == "BTC/USD" && !legacy.rows[0].selected)
    }

    @Test func deskBoardDefaultMacrosAreOptionalUncheckedSuggestions() throws {
        var review = try read(#"{"sessions":[{"stocks":[{"symbol":"ABC","shares":2}]}],"crypto":[{"symbol":"BTC-USD"}]}"#)
        let before = review.plan(existing: [])
        #expect(review.suggestions == [.macro] && review.offersSuggestions && before.additions == [Position(symbol: "ABC", shares: 2)])
        #expect(review.reveal(.macro) == 2)
        #expect(review.reveal(.macro) == 2 && review.rows.count == 8 && !review.canAdd(.macro) && review.offersSuggestions)
        let added = Array(review.rows.dropFirst(2))
        #expect(added.allSatisfy { $0.suggestion == .macro && $0.group == .macro && !$0.selected && !$0.useFormat && $0.shares == 0 })
        #expect(!review.rows[0].suggested && !review.rows[1].suggested)
        #expect(added.map(\.original) == ["^TNX", "^VIX", "CNY=X", "JPY=X", "GC=F", "BZ=F"])
        #expect(added.map(\.target) == ["", "", "USD/CNY", "USD/JPY", "", ""])
        #expect(added.map { $0.format?.name } == ["10 年美债", "VIX", "美元/人民币", "美元/日元", "黄金", "布伦特"])
        #expect(added.map { $0.format?.unit } == [.basisPoints, .points, .percent, .percent, .percent, .percent])
        #expect(added.map { $0.format?.decimals } == [2, 2, 4, 2, 1, 2])
        let unchanged = review.plan(existing: [Position(symbol: "USD/JPY", shares: 0)])
        #expect(unchanged.statuses.suffix(6) == [.needsCode, .needsCode, .skipped, .existing, .future, .future])
        #expect(unchanged.additions == before.additions && unchanged.indicators.isEmpty)
        review.select(4, enabled: true)
        review.rows[4].useFormat = true
        let chosen = review.plan(existing: [])
        #expect(chosen.additions == [Position(symbol: "ABC", shares: 2), Position(symbol: "USD/CNY", shares: 0)])
        #expect(chosen.indicators == ["USD/CNY"] && chosen.formats["USD/CNY"] == IndicatorFormat(name: "美元/人民币", code: "pct", decimals: 4))
        #expect(try read(#"{"crypto":[{"symbol":"ETH-USD"}],"macros":null}"#).suggestions.contains(.macro))
        for text in [#"{"sessions":[{"stocks":[{"symbol":"ABC"}]}],"macros":[]}"#, #"{"crypto":[{"symbol":"BTC-USD"}],"macros":[{"symbol":"JPY=X"}]}"#, #"[{"symbol":"ABC"}]"#] {
            var other = try read(text)
            let count = other.rows.count
            #expect(!other.suggestions.contains(.macro) && other.reveal(.macro) == nil && other.rows.count == count)
        }
        #expect(throws: PositionFile.Issue.invalid) { try read(#"{"macros":null}"#) }
        #expect(throws: PositionFile.Issue.invalid) { try read(#"{"sessions":[{"stocks":[]}]}"#) }
        let stocks = { (n: Int) in #"{"sessions":[{"stocks":["# + Array(repeating: #"{"symbol":"ABC"}"#, count: n).joined(separator: ",") + "]}]}" }
        let near = try read(stocks(495))
        #expect(near.rows.count == 495 && near.suggestions == [.crypto, .macro] && !near.offersSuggestions && near.plan(existing: []).additions.count == 1)
        var edge = try read(stocks(494))
        #expect(!edge.canAdd(.crypto) && edge.reveal(.crypto) == nil && edge.reveal(.macro) == 494 && edge.rows.count == 500)
        // Capacity is checked per group against the rows already added.
        var both = try read(stocks(487))
        #expect(both.canAdd(.crypto) && both.canAdd(.macro) && both.reveal(.crypto) == 487)
        #expect(!both.canAdd(.macro) && both.reveal(.macro) == nil && both.rows.count == 495 && both.offersSuggestions)
    }

    @Test func deskBoardWatchlistGroupsFollowFallbackAndNeverAutoImport() throws {
        let cases: [(String, [PositionImport.Suggestion])] = [
            (#"{"crypto":[{"symbol":"ABC-USD"}],"macros":[]}"#, [.asia, .us]),
            (#"{"sessions":null,"crypto":[{"symbol":"ABC-USD"}],"macros":[]}"#, [.asia, .us]),
            (#"{"sessions":[],"crypto":[],"macros":[{"symbol":"JPY=X"}]}"#, [.asia, .us, .crypto]),
            (#"{"sessions":[{"stocks":[{"symbol":"ABC"}]}],"crypto":null,"macros":[]}"#, [.crypto]),
            (#"{"sessions":[{"stocks":[]}],"crypto":[{"symbol":"ABC-USD"}],"macros":[]}"#, []),
            (#"[{"symbol":"ABC"}]"#, []),
        ]
        for (text, expected) in cases { #expect(try read(text).suggestions == expected) }

        var review = try read(#"{"crypto":[{"symbol":"ABC-USD","name":"Sample"}]}"#)
        #expect(review.suggestions == [.asia, .us, .macro] && review.reveal(.crypto) == nil)
        #expect(review.reveal(.us) == 1 && review.reveal(.us) == 1 && review.rows.count == 25)
        #expect(review.reveal(.asia) == 25 && review.rows.count == 51 && review.firstRow(of: .macro) == nil)
        #expect(review.rows[0].original == "ABC-USD" && review.rows[0].target == "ABC/USD" && !review.rows[0].suggested)
        let added = review.rows.dropFirst()
        #expect(added.allSatisfy { !$0.selected && !$0.keepName && !$0.useFormat && !$0.carriesHolding && $0.since == nil })
        let first = review.plan(existing: [Position(symbol: "MSFT", shares: 3)])
        #expect(first.additions.isEmpty && first.names.isEmpty && first.statuses[1] == .skipped && first.statuses[3] == .existing)
        let us = Array(review.rows[1...24]), asia = Array(review.rows[25...])
        #expect(us.allSatisfy { $0.suggestion == .us } && asia.allSatisfy { $0.suggestion == .asia })
        #expect(us.prefix(18).allSatisfy { $0.group == .stock } && us.suffix(6).allSatisfy { $0.group == .index && $0.target.isEmpty })
        #expect(us.prefix(8).map(\.original) == ["NVDA", "GOOGL", "MSFT", "AMZN", "AVGO", "TSM", "META", "ANT"])
        #expect(us.suffix(6).map(\.original) == ["^DJI", "^GSPC", "^IXIC", "^RUT", "^SOX", "^NDX"])
        #expect(us[0].target == "NVDA" && us[7].target.isEmpty && us[7].review && us[7].localName == "Anthropic" && first.statuses[8] == .needsCode)
        #expect(asia.prefix(18).allSatisfy { $0.group == .stock && $0.review && $0.target.isEmpty } && asia.suffix(8).allSatisfy { $0.group == .index && $0.target.isEmpty })
        #expect(asia.first?.original == "2330.TW" && asia.last?.original == "3032.HK")
        // Same DeskBoard label on two listings stays two separate rows; names are kept only when checked.
        #expect(us[5].localName == "台积电" && asia[0].localName == "台积电" && us[5].original != asia[0].original)
        review.select(1, enabled: true)
        review.rows[8].target = "SAMPLE"
        review.select(8, enabled: true)
        #expect(review.plan(existing: []).additions == [Position(symbol: "NVDA", shares: 0), Position(symbol: "SAMPLE", shares: 0)])
        #expect(review.plan(existing: []).names.isEmpty)
        review.rows[1].keepName = true
        #expect(review.plan(existing: []).names == ["NVDA": "英伟达"])

        var coins = try read(#"{"sessions":[{"stocks":[{"symbol":"ABC","shares":-2,"cost":95,"since":"2026-01-02"}]}],"macros":[]}"#)
        #expect(coins.suggestions == [.crypto] && coins.reveal(.crypto) == 1)
        let crypto = coins.rows.dropFirst()
        #expect(crypto.map(\.original) == ["BTC-USD", "ETH-USD", "SOL-USD", "BNB-USD", "XRP-USD", "DOGE-USD", "HYPE32196-USD", "TAO22974-USD"])
        #expect(crypto.map(\.target) == ["BTC/USD", "ETH/USD", "SOL/USD", "BNB/USD", "XRP/USD", "DOGE/USD", "", ""])
        #expect(crypto.allSatisfy { $0.group == .crypto && !$0.selected } && crypto.last?.localName == "Bittensor")
        #expect(coins.plan(existing: []).additions == [Position(symbol: "ABC", shares: -2, cost: 95, since: "2026-01-02")])
    }

    @Test func capacityAndCollisions() throws {
        var review = try read(#"{"crypto":[{"symbol":"ETH-USD"},{"symbol":"BTC-USD"}]}"#)
        review.rows[0].selected = true
        review.rows[1].selected = true
        let existing = (1...99).map { Position(symbol: "S" + String($0), shares: 1) }
        #expect(!review.plan(existing: existing).canSave)
        review.rows[1].target = "eth/usd"
        #expect(review.plan(existing: existing).statuses == [.ready,.duplicate])
        #expect(review.plan(existing: existing).canSave)
        #expect(throws: PositionFile.Issue.oversized) { try read("[" + Array(repeating: "{}", count: 501).joined(separator: ",") + "]") }
        #expect(throws: PositionFile.Issue.oversized) { try PositionImport(Data(count: 2_000_001)) }
    }

    @MainActor @Test func failedWritePreservesExistingPortfolio() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "list")
        let list = Watchlist(file: file, key: { nil })
        let existing = [Position(symbol: "ABC", shares: 1)]
        try list.replace(existing)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        let plan = try read(#"[{"symbol":"ABC"},{"symbol":"NEW"}]"#).plan(existing: list.positions)
        #expect(throws: (any Error).self) { try list.replace(list.positions + plan.additions) }
        #expect(list.positions == existing)
    }

    @MainActor @Test func pinOnlyExistingMacroNeedsExplicitChoiceAndKeepsHolding() throws {
        let model = try Watchlist.syntheticIndicators()
        let holding = Position(symbol: "ETH/USD", shares: 2, cost: 1500, since: "2026-01-02")
        try model.replace(model.positions.map { $0.symbol == holding.symbol ? holding : $0 }, nameEdit: (holding.symbol, "Local ether"))
        let held = model.positions, pinned = Set(model.indicators), sample = model.indicatorFormats["^SAMPLE"]
        let bars = try #require(model.quotes["ETH/USD"]).bars.count
        var review = try read(#"{"sessions":[{"stocks":[{"symbol":"AAPL"},{"symbol":"NEW1"}]}],"macros":[{"symbol":"ETH-USD","name":"Ether","unit":"pt","decimals":4},{"symbol":"ETH-USD"},{"symbol":"EURUSD=X","unit":"bp"},{"symbol":"GC=F"}]}"#)
        func plan() -> PositionImport.Plan { review.plan(existing: held, pinned: pinned) }
        let untouched: [PositionImport.Status] = [.existing, .ready, .existing, .existing, .existing, .future]
        #expect(plan().statuses == untouched && plan().pins.isEmpty)
        // Plain select never pins a held row; non-macro, futures and already pinned codes ignore the choice.
        review.select(2, enabled: true)
        for id in [0, 4, 5] { review.pinOnly(id, enabled: true) }
        #expect(plan().statuses == untouched && plan().pins.isEmpty && !review.rows[0].pinOnly && !review.rows[5].pinOnly)
        // One row per code: switching rows clears the earlier choice and its format.
        review.pinOnly(2, enabled: true)
        review.rows[2].useFormat = true
        #expect(plan().pins == ["ETH/USD"] && plan().formats["ETH/USD"]?.unit == .points && plan().additions.map(\.symbol) == ["NEW1"])
        review.pinOnly(3, enabled: true)
        #expect(!review.rows[2].pinOnly && !review.rows[2].useFormat && Array(plan().statuses[2...3]) == [.existing, .pinOnly] && plan().formats.isEmpty)
        review.pinOnly(3, enabled: false)
        #expect(plan().pins.isEmpty)
        review.pinOnly(2, enabled: true)
        review.rows[2].target = "SOL/USD"
        #expect(!review.rows[2].pinOnly && plan().statuses[2] == .skipped && plan().pins.isEmpty)
        review.rows[2].target = "ETH/USD"
        #expect(plan().statuses[2] == .existing)
        // A full list still allows pin-only, which takes no slot.
        review.pinOnly(2, enabled: true)
        review.rows[2].useFormat = true
        let full = held + (held.count..<100).map { Position(symbol: "F" + String($0), shares: 1) }
        #expect(review.plan(existing: full, pinned: pinned).available == 0 && !review.plan(existing: full, pinned: pinned).canSave)
        review.select(1, enabled: false)
        let capped = review.plan(existing: full, pinned: pinned)
        #expect(capped.additions.isEmpty && capped.pins == ["ETH/USD"] && capped.canSave)
        // Watchlist: ordinary pinning never touches held rows; explicit pins default to percent and keep existing formats.
        let fresh = try Watchlist.syntheticIndicators()
        try fresh.replace(fresh.positions, pinning: ["ETH/USD"])
        #expect(fresh.indicatorUnits["ETH/USD"] == nil)
        try fresh.replace(fresh.positions, pinningExisting: ["ETH/USD"])
        #expect(fresh.indicatorUnits["ETH/USD"] == .percent && fresh.indicatorFormats["ETH/USD"] == nil)
        review.select(1, enabled: true)
        let mixed = plan()
        #expect(mixed.indicators.isEmpty && mixed.pins == ["ETH/USD"] && mixed.canSave)
        var formats = mixed.formats
        formats["EUR/USD"] = IndicatorFormat(name: "", unit: .basisPoints, decimals: 1)
        formats["^SAMPLE"] = IndicatorFormat(name: "", unit: .percent, decimals: 0)
        try model.replace(held + mixed.additions, pinning: mixed.indicators, pinningExisting: mixed.pins.union(["EUR/USD", "^SAMPLE"]), formats: formats)
        #expect(model.positions == held + [Position(symbol: "NEW1", shares: 0)])
        #expect(model.positions.first(where: { $0.symbol == "ETH/USD" }) == holding && model.localName("ETH/USD") == "Local ether")
        #expect(model.indicatorUnits["ETH/USD"] == .points && model.indicatorFormats["ETH/USD"]?.decimals == 4)
        #expect(model.indicatorUnits["EUR/USD"] == .percent && model.indicatorFormats["EUR/USD"] == nil && model.indicatorFormats["^SAMPLE"] == sample)
        #expect(model.quotes["ETH/USD"]?.bars.count == bars && model.indicatorUnits["NEW1"] == nil)
    }

    @MainActor @Test func macroRowPinsSameBatchHoldingInOneSlotRegardlessOfOrder() throws {
        // Holding row before macro rows (file order); two macro rows share the code.
        var review = try read(#"{"sessions":[{"stocks":[{"symbol":"ABC","shares":-3,"cost":40,"since":"2026-01-02","name":"Local ABC"},{"symbol":"ABC","shares":9}]}],"macros":[{"symbol":"ABC","name":"ABC gauge","unit":"pt","decimals":3},{"symbol":"ABC","unit":"bp"}]}"#)
        let holding = Position(symbol: "ABC", shares: -3, cost: 40, since: "2026-01-02")
        #expect(review.plan(existing: []).statuses == [.ready, .duplicate, .skipped, .skipped])
        review.rows[0].keepName = true
        // Selecting the macro row keeps the selected holding, its quantity and its name.
        review.select(2, enabled: true)
        review.rows[2].useFormat = true
        var plan = review.plan(existing: [])
        #expect(review.rows[0].selected && review.rows[0].keepName && review.rows[2].selected)
        #expect(plan.statuses == [.ready, .duplicate, .pinWithAddition, .duplicate])
        #expect(plan.additions == [holding] && plan.indicators == ["ABC"] && plan.pins.isEmpty)
        #expect(plan.names == ["ABC": "Local ABC"] && plan.formats["ABC"] == IndicatorFormat(name: "ABC gauge", code: "pt", decimals: 3))
        // One slot: fits exactly one free slot.
        let full = (1...99).map { Position(symbol: "S" + String($0), shares: 1) }
        #expect(review.plan(existing: full).available == 1 && review.plan(existing: full).additions.count == 1 && review.plan(existing: full).canSave)
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let list = Watchlist(file: file, key: { nil })
        try list.replace(plan.additions, pinning: plan.indicators, pinningExisting: plan.pins, formats: plan.formats, importedNames: plan.names)
        let saved = Watchlist(file: file, key: { nil })
        #expect(saved.positions == [holding] && saved.indicators == ["ABC"] && saved.localName("ABC") == "Local ABC")
        #expect(saved.indicatorUnits["ABC"] == .points && saved.indicatorFormats["ABC"]?.decimals == 3)
        // Same kind stays exclusive: the second macro row replaces the first, never adds a second pin or format.
        review.select(3, enabled: true)
        plan = review.plan(existing: [])
        #expect(!review.rows[2].selected && plan.statuses == [.ready, .duplicate, .skipped, .pinWithAddition] && plan.formats.isEmpty)
        review.rows[2].selected = true
        plan = review.plan(existing: [])
        #expect(plan.statuses == [.ready, .duplicate, .pinWithAddition, .duplicate] && plan.additions == [holding] && plan.indicators == ["ABC"])
        review.select(2, enabled: true)
        // Switching holding rows replaces the quantity; quantities are never summed and the macro pin stays.
        review.select(1, enabled: true)
        plan = review.plan(existing: [])
        #expect(!review.rows[0].selected && !review.rows[0].keepName && review.rows[2].selected)
        #expect(plan.statuses == [.skipped, .ready, .pinWithAddition, .duplicate] && plan.additions == [Position(symbol: "ABC", shares: 9)] && plan.names.isEmpty)
        review.select(0, enabled: true)
        // Deselecting the holding leaves the macro row as its own watch-only indicator.
        review.select(0, enabled: false)
        plan = review.plan(existing: [])
        #expect(review.rows[2].selected && plan.statuses == [.skipped, .skipped, .ready, .duplicate])
        #expect(plan.additions == [Position(symbol: "ABC", shares: 0)] && plan.indicators == ["ABC"] && plan.formats["ABC"]?.unit == .points)
        // Reselecting the holding (click order reversed) restores one shared slot with the holding's values.
        review.select(0, enabled: true)
        plan = review.plan(existing: [])
        #expect(plan.statuses == [.ready, .duplicate, .pinWithAddition, .duplicate] && plan.additions == [holding] && plan.indicators == ["ABC"])
        // Deselecting the macro keeps the holding; a code change on the macro row clears it as before.
        review.select(2, enabled: false)
        plan = review.plan(existing: [])
        #expect(review.rows[0].selected && plan.additions == [holding] && plan.indicators.isEmpty && plan.formats.isEmpty)
        review.select(2, enabled: true)
        review.rows[2].useFormat = true
        review.rows[2].target = "XYZ"
        #expect(!review.rows[2].selected && !review.rows[2].useFormat)
        plan = review.plan(existing: [])
        #expect(plan.statuses[2] == .skipped && plan.additions == [holding] && plan.indicators.isEmpty)
        // An already held code keeps the existing pin-only rule; select alone never pins it.
        review.rows[2].target = "ABC"
        review.select(2, enabled: true)
        let held = review.plan(existing: [holding])
        #expect(held.statuses == [.existing, .existing, .existing, .existing] && held.additions.isEmpty && held.indicators.isEmpty && held.pins.isEmpty)

        // Built-in US group appended after the macro row: macro first in row order, both click orders.
        var later = try read(#"{"crypto":[{"symbol":"ETH-USD"}],"macros":[{"symbol":"NVDA","name":"Gauge","unit":"pt","decimals":1}]}"#)
        #expect(later.reveal(.us) == 2 && later.rows[2].original == "NVDA" && later.rows[2].group == .stock)
        for macroFirst in [true, false] {
            var copy = later
            for id in macroFirst ? [1, 2] : [2, 1] { copy.select(id, enabled: true) }
            copy.rows[1].useFormat = true
            copy.rows[2].keepName = true
            let shared = copy.plan(existing: [])
            #expect(copy.rows[1].selected && copy.rows[2].selected)
            #expect(shared.statuses.prefix(3) == [.skipped, .pinWithAddition, .ready])
            #expect(shared.additions == [Position(symbol: "NVDA", shares: 0)] && shared.indicators == ["NVDA"] && shared.pins.isEmpty)
            #expect(shared.names == ["NVDA": "英伟达"] && shared.formats["NVDA"]?.decimals == 1)
        }
        later.select(1, enabled: true)
        #expect(later.plan(existing: []).statuses[1] == .ready && later.plan(existing: []).additions.count == 1)
        // Same fixture as the synthetic import-shared preview, whose preconditions run only when rendering.
        var preview = try read(#"{"sessions":[{"stocks":[{"symbol":"ABC","shares":3,"cost":40,"since":"2026-01-02","name":"Sample ABC"},{"symbol":"XYZ","shares":2}]}],"macros":[{"symbol":"ABC","name":"ABC gauge","unit":"pt","decimals":2},{"symbol":"JPY=X","name":"美元/日元","unit":"pct","decimals":2}]}"#)
        preview.rows[0].keepName = true
        preview.select(2, enabled: true)
        preview.rows[2].useFormat = true
        preview.select(3, enabled: true)
        let shown = preview.plan(existing: [])
        #expect(shown.statuses == [.ready, .ready, .pinWithAddition, .ready] && shown.additions.map(\.symbol) == ["ABC", "XYZ", "USD/JPY"])
        #expect(shown.additions.first?.shares == 3 && shown.indicators == ["ABC", "USD/JPY"] && shown.pins.isEmpty && shown.names == ["ABC": "Sample ABC"])
    }
}
