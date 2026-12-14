import Foundation

struct PositionImport {
    // ^ + 24 ticker characters + : + 15 venue characters.
    static let codeLimit = 41
    enum Group { case flat, stock, index, crypto, macro }
    /// `pinWithAddition`: a selected macro row whose code is also a selected new non-macro row in this batch;
    /// it pins that single addition (holding row keeps its units, cost, date and name) and takes no extra slot.
    enum Status: Equatable { case invalid, future, needsCode, needsReview, existing, pinOnly, duplicate, skipped, ready, pinWithAddition }
    struct Row: Identifiable {
        let id: Int
        let group: Group
        let original: String
        let shares: Double
        let cost: Double?
        let since: String?
        let invalid: Bool
        let review: Bool
        let format: IndicatorFormat?
        let hasFormat: Bool
        let localName: String?
        /// Built-in DeskBoard group this row came from; nil for rows from the selected file.
        let suggestion: Suggestion?
        var keepName = false
        var useFormat = false
        /// Explicit consent to pin a macro row's already-held symbol; never set by `select`.
        var pinOnly = false { didSet { if oldValue && !pinOnly { useFormat = false } } }
        var confirmedHolding = false { didSet { if !confirmedHolding { selected = false } } }
        var watchOnly = false { didSet { if oldValue != watchOnly { confirmedHolding = false } } }
        var target: String {
            didSet {
                if target != oldValue {
                    selected = false
                    pinOnly = false
                    useFormat = false
                    keepName = false
                    confirmedHolding = false
                    watchOnly = false
                }
            }
        }
        var carriesHolding: Bool { shares != 0 || cost != nil || since != nil }
        var remapped: Bool {
            carriesHolding && target.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() != original
        }
        var needsReview: Bool { remapped && !watchOnly && !confirmedHolding }
        var selected: Bool { didSet { if !selected { keepName = false } } }

        var suggested: Bool { suggestion != nil }
        var ambiguousDollarCode: Bool { group == .flat && original.hasSuffix("-USD") }

        var position: Position? {
            guard !invalid, !original.hasSuffix("=F") else { return nil }
            let entered = target.trimmingCharacters(in: .whitespacesAndNewlines)
            let needsIndex = original.hasPrefix("^") && !entered.hasPrefix("^")
            let p = Position(symbol: needsIndex ? "^" + entered : entered, shares: watchOnly ? 0 : shares,
                             cost: watchOnly ? nil : cost, since: watchOnly ? nil : since)
            guard let valid = try? PositionFile.validated([p]).first else { return nil }
            let preserveLiteral = ambiguousDollarCode && valid.symbol == original
            if !preserveLiteral && (group == .crypto || original.hasSuffix("-USD") || original.hasSuffix("=X")) {
                guard CurrencyPair(valid.symbol) != nil else { return nil }
            }
            if group == .index && valid.symbol.contains("/") { return nil }
            if valid.symbol == CurrencyPair.gold && (group == .crypto || original.hasSuffix("=X") || original.hasSuffix("-USD")) { return nil }
            return valid
        }
    }

    struct Input: Decodable {
        enum Key: String, CodingKey { case symbol, shares, cost, since, name, unit, decimals }
        let format: IndicatorFormat?
        let hasFormat: Bool
        let symbol: String
        let shares: Double?
        let cost: Double?
        let since: String?
        let localName: String?
        let malformed: Bool
        /// Built-in rows whose provider code cannot be derived without guessing start with an empty target.
        let blankTarget: Bool

        /// A built-in watch-only row: no units, cost or date.
        init(_ symbol: String, _ name: String, unit: String? = nil, decimals: Int? = nil, blankTarget: Bool = false) {
            self.symbol = symbol
            shares = nil
            cost = nil
            since = nil
            malformed = false
            localName = try? Watchlist.checkedName(name)
            hasFormat = true
            format = IndicatorFormat(name: name, code: unit, decimals: decimals)
            self.blankTarget = blankTarget
        }

        init(from decoder: Decoder) throws {
            let c = try? decoder.container(keyedBy: Key.self)
            symbol = (try? c?.decode(String.self, forKey: .symbol)) ?? ""
            shares = try? c?.decode(Double.self, forKey: .shares)
            cost = try? c?.decode(Double.self, forKey: .cost)
            since = try? c?.decode(String.self, forKey: .since)
            let rawName = try? c?.decode(String.self, forKey: .name)
            localName = rawName.flatMap { try? Watchlist.checkedName($0) }
            hasFormat = [Key.name, .unit, .decimals].contains { c?.contains($0) == true }
            do {
                format = try IndicatorFormat(name: c?.decodeIfPresent(String.self, forKey: .name),
                                             code: c?.decodeIfPresent(String.self, forKey: .unit),
                                             decimals: c?.decodeIfPresent(Int.self, forKey: .decimals))
            } catch { format = nil }
            blankTarget = false
            let quantity = shares ?? 0
            malformed = (since == nil && (try? c?.decodeNil(forKey: .since)) == false)
                || (since.map { !Position.validStart($0) || quantity == 0 } ?? false)
                || (shares == nil && (try? c?.decodeNil(forKey: .shares)) == false)
                || (cost == nil && (try? c?.decodeNil(forKey: .cost)) == false)
        }
    }
    private struct Legacy: Decodable {
        struct Session: Decodable { let stocks: [Input]?; let indices: [Input]? }
        let sessions: [Session]?
        let crypto: [Input]?
        let macros: [Input]?
    }
    var rows: [Row] = []
    /// DeskBoard groups this legacy document falls back to, in menu order; flat arrays get none.
    private(set) var suggestions: [Suggestion] = []

    init(_ data: Data) throws {
        guard data.count <= 2_000_000 else { throw PositionFile.Issue.oversized }
        let decoder = JSONDecoder()
        if let flat = try? decoder.decode([Input].self, from: data) {
            try add(flat, group: .flat)
        } else {
            let doc = try decoder.decode(Legacy.self, from: data)
            for session in doc.sessions ?? [] { try add(session.stocks ?? [], group: .stock) }
            for session in doc.sessions ?? [] { try add(session.indices ?? [], group: .index) }
            try add(doc.crypto ?? [], group: .crypto)
            try add(doc.macros ?? [], group: .macro)
            // Mirrors DeskBoard Config: sessions and crypto fall back when missing, null or empty; macros only when missing or null.
            if doc.sessions?.isEmpty ?? true { suggestions += [.asia, .us] }
            if doc.crypto?.isEmpty ?? true { suggestions.append(.crypto) }
            if doc.macros == nil { suggestions.append(.macro) }
        }
        guard !rows.isEmpty else { throw PositionFile.Issue.invalid }
        var seen = Set<String>()
        for i in rows.indices where rows[i].selected {
            guard let p = rows[i].position, seen.insert(p.symbol).inserted else { rows[i].selected = false; continue }
        }
    }

    func firstRow(of group: Suggestion) -> Int? { rows.first { $0.suggestion == group }?.id }
    /// An offered group can be appended once while it fits in the remaining 500-row capacity.
    func canAdd(_ group: Suggestion) -> Bool {
        suggestions.contains(group) && firstRow(of: group) == nil && rows.count + group.count <= 500
    }
    var offersSuggestions: Bool { suggestions.contains { canAdd($0) || firstRow(of: $0) != nil } }

    /// Appends an offered group once as unchecked watch-only rows and returns its first row; later calls only locate it.
    mutating func reveal(_ group: Suggestion) -> Int? {
        if let id = firstRow(of: group) { return id }
        guard canAdd(group) else { return nil }
        let first = rows.count
        for (kind, inputs) in group.lists { try? add(inputs, group: kind, suggestion: group) }
        return first
    }

    private mutating func add(_ inputs: [Input], group: Group, suggestion: Suggestion? = nil) throws {
        guard rows.count + inputs.count <= 500 else { throw PositionFile.Issue.oversized }
        for input in inputs {
            let raw = input.symbol.trimmingCharacters(in: .whitespacesAndNewlines)
            let safe = raw.utf8.count <= Self.codeLimit && raw.range(of: #"^[A-Za-z0-9.^=/_:~-]+$"#, options: .regularExpression) != nil && !raw.contains("//")
            let symbol = safe ? raw.uppercased() : ""
            let holding = group == .stock || group == .flat
            let shares = holding ? input.shares ?? 0 : 0
            let cost = holding ? input.cost : nil
            let invalid = !safe || (holding && (input.malformed || abs(shares) > 1e12 || (cost.map { $0 <= 0 || $0 > 1e12 } ?? false)))
            let review = !holding || input.blankTarget || (safe && (try? PositionFile.validated([Position(symbol: symbol, shares: 0)])) == nil) || symbol.contains("=") || symbol.hasSuffix("-USD") || symbol.hasPrefix("^") || (group == .stock && symbol.contains("."))
            var target = symbol
            if group == .crypto || (group != .flat && symbol.hasSuffix("-USD")) {
                target = symbol.replacingOccurrences(of: "-", with: "/")
            }
            if symbol.hasSuffix("=X") {
                let code = symbol.dropLast(2)
                if code.count == 3 { target = "USD/" + code }
                else if code.count == 6 { target = code.prefix(3) + "/" + code.suffix(3) }
            }
            if group == .index || (group != .flat && symbol.hasPrefix("^")) || symbol.hasSuffix("=F") || input.blankTarget { target = "" }
            rows.append(Row(id: rows.count, group: group, original: symbol, shares: shares, cost: cost, since: holding && !invalid ? input.since : nil,
                            invalid: invalid, review: review,
                            format: group == .macro && input.hasFormat ? input.format : nil,
                            hasFormat: group == .macro && input.hasFormat,
                            localName: group != .macro && !invalid && !symbol.hasSuffix("=F") ? input.localName : nil,
                            suggestion: suggestion, target: target, selected: !invalid && !review && suggestion == nil))
        }
    }

    struct Plan {
        var statuses: [Status] = []
        var additions: [Position] = []
        var indicators: Set<String> = []
        /// Already-held symbols explicitly chosen to pin only; they add no row and use no slot.
        var pins: Set<String> = []
        var formats: [String: IndicatorFormat] = [:]
        var names: [String: String] = [:]
        let available: Int
        var canSave: Bool { (!additions.isEmpty || !pins.isEmpty) && additions.count <= available }
    }

    mutating func select(_ id: Int, enabled: Bool) {
        guard !rows[id].needsReview, let symbol = rows[id].position?.symbol else { return }
        // Exclusive per code within the same kind only: a macro row and a holding row may share one final code.
        let macro = rows[id].group == .macro
        for i in rows.indices where rows[i].selected && (rows[i].group == .macro) == macro && rows[i].position?.symbol == symbol {
            rows[i].selected = false
        }
        rows[id].selected = enabled
    }

    /// Pins a macro row's already-held symbol without touching its holding; at most one row per symbol.
    mutating func pinOnly(_ id: Int, enabled: Bool) {
        guard rows[id].group == .macro, let symbol = rows[id].position?.symbol else { return }
        for i in rows.indices where rows[i].pinOnly && rows[i].position?.symbol == symbol {
            rows[i].pinOnly = false
        }
        rows[id].pinOnly = enabled
    }

    func plan(existing: [Position], pinned: Set<String> = []) -> Plan {
        let known = Set(existing.map { $0.symbol.uppercased() })
        // Selected new non-macro codes first, so a macro row reuses them regardless of row or click order.
        var holdings = Set<String>()
        for row in rows where row.group != .macro && row.selected && !row.invalid && !row.needsReview {
            if let p = row.position, !known.contains(p.symbol) { holdings.insert(p.symbol) }
        }
        var seen = Set<String>(), seenMacro = Set<String>()
        var plan = Plan(available: max(0, 100 - existing.count))
        for row in rows {
            let status: Status
            if row.invalid { status = .invalid }
            else if row.original.hasSuffix("=F") { status = .future }
            else if let p = row.position {
                if known.contains(p.symbol) {
                    if row.group == .macro && row.pinOnly && !pinned.contains(p.symbol) && !plan.pins.contains(p.symbol) {
                        status = .pinOnly
                        plan.pins.insert(p.symbol)
                        if row.useFormat { plan.formats[p.symbol] = row.format }
                    } else { status = .existing }
                }
                else if row.needsReview { status = .needsReview }
                else if row.group == .macro {
                    if seenMacro.contains(p.symbol) { status = .duplicate }
                    else if !row.selected { status = .skipped }
                    else {
                        seenMacro.insert(p.symbol)
                        plan.indicators.insert(p.symbol)
                        if row.useFormat { plan.formats[p.symbol] = row.format }
                        if holdings.contains(p.symbol) { status = .pinWithAddition }
                        else {
                            status = .ready
                            plan.additions.append(p)
                        }
                    }
                }
                else if seen.contains(p.symbol) { status = .duplicate }
                else if !row.selected { status = .skipped }
                else {
                    status = .ready
                    seen.insert(p.symbol)
                    plan.additions.append(p)
                    if row.keepName, let name = row.localName { plan.names[p.symbol] = name }
                }
            } else { status = .needsCode }
            plan.statuses.append(status)
        }
        return plan
    }
}
