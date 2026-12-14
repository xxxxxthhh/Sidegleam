import Foundation

/// A provider failure with no request URL, credential, or response body attached.
enum MarketFailure: Error, Equatable {
    case rateLimited(TimeInterval)
    case unauthorized
    case restricted
    case unavailable
    case invalidData
}

enum MarketData {
    static func fetch(symbol: String, apiKey: String, client: WebClient = .live,
                      clock: @MainActor @Sendable () -> Date = { Date() }) async throws -> QuoteHistory {
        let symbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = symbol.split(separator: ":", omittingEmptySubsequences: false)
        let pair = CurrencyPair(symbol.uppercased())
        guard pair != nil || ((1...2).contains(parts.count) && parts.allSatisfy(isSymbolComponent)) else {
            throw MarketFailure.invalidData
        }
        let index = symbol.hasPrefix("^")
        let ticker = (index ? parts[0].dropFirst() : parts[0]).uppercased()
        guard !ticker.isEmpty, !ticker.contains("^"), !parts.dropFirst().contains(where: { $0.contains("^") }) else {
            throw MarketFailure.invalidData
        }
        let exchange = parts.count == 2 ? parts[1].uppercased() : nil
        let normalizedSymbol = parts.map { $0.uppercased() }.joined(separator: ":")

        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw MarketFailure.unauthorized
        }
        var endpoint = URLComponents()
        endpoint.scheme = "https"
        endpoint.host = "api.twelvedata.com"
        endpoint.path = "/time_series"
        var query = [
            URLQueryItem(name: "symbol", value: ticker),
            URLQueryItem(name: "interval", value: "1day"),
            URLQueryItem(name: "outputsize", value: "500"),
        ]
        if pair == nil && !index { query.append(URLQueryItem(name: "adjust", value: "splits")) }
        if let exchange {
            query.append(URLQueryItem(name: "exchange", value: exchange))
        }
        endpoint.queryItems = query
        guard let url = endpoint.url else { throw MarketFailure.invalidData }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("apikey \(key)", forHTTPHeaderField: "Authorization")

        try Task.checkCancellation()
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await client.send(request)
        } catch {
            try Task.checkCancellation()
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                throw CancellationError()
            }
            throw MarketFailure.unavailable
        }
        try Task.checkCancellation()
        let fetchedAt = await clock()
        guard (200...299).contains(response.statusCode) else {
            throw failure(for: response.statusCode, response: response, at: fetchedAt)
        }

        let decoder = JSONDecoder()
        if let error = try? decoder.decode(ProviderError.self, from: data), error.status == "error" {
            throw failure(for: error.code, response: response, at: fetchedAt)
        }
        guard let series = try? decoder.decode(ProviderSeries.self, from: data), series.status == "ok",
              series.meta.symbol.uppercased() == ticker,
              QuoteHistory.indexType(series.meta.type) == index,
              exchange == nil || series.meta.exchange?.uppercased() == exchange,
              let zoneID = series.meta.exchangeTimezone ?? (pair == nil ? nil : "UTC"),
              let timezone = TimeZone(identifier: zoneID),
              (1...500).contains(series.values.count) else {
            throw MarketFailure.invalidData
        }
        let currency: String
        if let pair {
            // Some responses use descriptive names here. Reject conflicting three-letter codes.
            func agrees(_ field: String?, with code: String) -> Bool {
                guard let field, field.utf8.count == 3, field.utf8.allSatisfy({ (65...90).contains($0) }) else { return true }
                return field == code
            }
            guard agrees(series.meta.baseCode, with: pair.base), agrees(series.meta.quoteCode, with: pair.quote),
                  pair.matches(series.meta.type), ["UTC", "GMT", "Etc/UTC"].contains(zoneID),
                  series.meta.currency == nil || series.meta.currency == pair.quote else { throw MarketFailure.invalidData }
            currency = pair.quote
        } else {
            let kind = series.meta.type?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            guard !CurrencyPair.accepts(series.meta.type), !kind.contains("future"), !kind.contains("commodity"),
                  let code = series.meta.currency else { throw MarketFailure.invalidData }
            currency = code
        }
        guard currency.utf8.count == 3,
              currency.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) }) else {
            throw MarketFailure.invalidData
        }
        let calendar = exchangeCalendar(timezone)
        let today = calendar.startOfDay(for: fetchedAt)
        var seenDays = Set<String>()
        let bars = try series.values.map { row in
            guard let day = calendar.dateFromMarketDay(row.datetime), day <= today,
                  row.close.isFinite, row.close > 0, seenDays.insert(row.datetime).inserted else {
                throw MarketFailure.invalidData
            }
            var bar = DailyPrice(day: row.datetime, close: row.close, high: row.high, low: row.low, open: row.open)
            bar.open = bar.candleOpen
            return bar.hasRange ? bar : DailyPrice(day: row.datetime, close: row.close)
        }.sorted { $0.day < $1.day }
        return QuoteHistory(
            symbol: normalizedSymbol, currency: currency, timezone: timezone.identifier,
            bars: bars, fetchedAt: fetchedAt, instrumentType: series.meta.type
        )
    }

    static func yearBase(_ history: QuoteHistory, at now: Date) -> Double? {
        yearAnchor(history, at: now)?.close
    }

    static func yearAnchor(_ history: QuoteHistory, at now: Date) -> DailyPrice? {
        guard let calendar = MarketCalendar(history),
              let startOfYear = calendar.calendar.dateInterval(of: .year, for: now)?.start,
              let finalDay = calendar.previousTradingDay(before: startOfYear),
              let bar = history.bars.last(where: { $0.day == finalDay }),
              bar.close.isFinite, bar.close > 0 else { return nil }
        return bar
    }

    enum DailyIssue: Equatable {
        case future, unverified, missing(String), unsettled

        func label(_ zh: Bool) -> String {
            switch self {
            case .future: zh ? "获取时间晚于当前时间" : "Retrieval time is in the future"
            case .unverified: zh ? "无法核实交易日" : "Unverified session"
            case .missing(let day): zh ? "缺少应有日线 " + day : "Missing expected bar " + day
            case .unsettled: zh ? "收盘后尚未确认" : "Close not yet confirmed"
            }
        }
    }

    static func isStale(_ history: QuoteHistory, at now: Date) -> Bool {
        dailyIssue(history, at: now) != nil
    }

    /// Why the latest daily bar cannot be trusted at `now`, or nil when it can.
    ///
    /// North American listings use `MarketCalendar`. Shanghai and Seoul 2026 and Tokyo, Hong Kong and Taipei 2026–2027 equities
    /// (`SessionDaily`) read the raw input: a retrieval after `now` is `.future`; any row after the local today, or
    /// today's row before the open (09:30 Shanghai and Hong Kong, 09:00 Tokyo and Taipei) or retrieved before it, is `.unverified`;
    /// the latest real session (placeholders ignored) older than the expected close is `.missing(day)`; a close retrieved
    /// before `TradingSchedule.closeConfirmation` (15:01 Shanghai, 15:31 Tokyo and Seoul (16:31 on its exam day), 13:31 Taipei, 16:11 Hong Kong or 12:11
    /// after an HKEX half day, including the fixed 2025-12-31) is `.unsettled`. A valid intraday
    /// bar for today passes. Without a row for today the previous expected close is checked. Fetch-age and calendar-lag
    /// limits used by alerts do not apply, so the last real session before a closure stays valid during it.
    /// Every other market keeps `.unverified`.
    static func dailyIssue(_ history: QuoteHistory, at now: Date) -> DailyIssue? {
        guard history.fetchedAt <= now else { return .future }
        if let scope = SessionDaily(history, at: now) { return scope.issue(history, at: now) }
        guard let calendar = MarketCalendar(history),
              let latest = history.bars.last, latest.close.isFinite, latest.close > 0,
              let day = calendar.calendar.dateFromMarketDay(latest.day),
              let latestHours = calendar.hours(on: day), history.fetchedAt >= latestHours.open else { return .unverified }
        let today = calendar.calendar.marketDay(now)
        let todayHours = calendar.hours(on: now)
        let expected = todayHours.flatMap { now >= $0.close ? today : nil }
            ?? calendar.previousTradingDay(before: now)
        guard let expected else { return .unverified }
        guard latest.day >= expected else { return .missing(expected) }
        return now >= latestHours.close && history.fetchedAt < latestHours.close + 60 ? .unsettled : nil
    }

    /// The daily series a view may show. Inside `SessionDaily` coverage, placeholder rows (`SessionTable.isPlaceholder`:
    /// covered-year weekends and closures, plus Tokyo's 2025-12-31) and every row dated after the exchange-local today
    /// are removed. Symbol, currency, time zone, retrieval time, instrument type and other earlier rows stay as they
    /// are. Elsewhere the input is returned unchanged.
    /// Display only: never write the result back to the cache or the archive.
    static func displayHistory(_ history: QuoteHistory, at now: Date) -> QuoteHistory {
        guard let scope = SessionDaily(history, at: now) else { return history }
        let bars = history.bars.filter(scope.shows)
        guard bars.count != history.bars.count else { return history }
        return QuoteHistory(symbol: history.symbol, currency: history.currency, timezone: history.timezone,
                            bars: bars, fetchedAt: history.fetchedAt, instrumentType: history.instrumentType)
    }

    /// Last row of `displayHistory(_:at:)`, read from the tail without copying the series.
    static func latestDisplayBar(_ history: QuoteHistory, at now: Date) -> DailyPrice? {
        guard let scope = SessionDaily(history, at: now) else { return history.bars.last }
        return scope.tail(history, count: 1).last
    }

    /// True when a daily `response` would move the `cached` series backwards. Compares raw last dates, except for
    /// same-metadata `SessionDaily` series not retrieved after the response, which compare their last real rows
    /// (placeholders skipped); two placeholder-only series fall back to the raw dates.
    static func dailyRegresses(from cached: QuoteHistory, to response: QuoteHistory) -> Bool {
        guard let prior = cached.bars.last, let last = response.bars.last else { return false }
        if cached.symbol == response.symbol, cached.currency == response.currency, cached.timezone == response.timezone,
           cached.fetchedAt <= response.fetchedAt, let scope = SessionDaily(response, at: response.fetchedAt) {
            let real = { (bar: DailyPrice) in !scope.isPlaceholder(bar.day) }
            switch (cached.bars.last(where: real), response.bars.last(where: real)) {
            case let (held?, incoming?): return held.day > incoming.day
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): break
            }
        }
        return prior.day > last.day
    }

    /// True when `dailyIssue`, `displayHistory` and `MarketMark` use the session-calendar daily rules for this symbol.
    static func coversSessionDaily(_ history: QuoteHistory, at now: Date) -> Bool {
        SessionDaily(history, at: now) != nil
    }

    static func settledBarDay(_ history: QuoteHistory, at now: Date) -> Date? {
        guard !isStale(history, at: now), let calendar = MarketCalendar(history),
              let latest = history.bars.last,
              let day = calendar.calendar.dateFromMarketDay(latest.day),
              let hours = calendar.hours(on: day), history.fetchedAt >= hours.close else { return nil }
        return day
    }

    static func confirmedPair(_ history: QuoteHistory, at now: Date) -> Bool {
        closePair(history, at: now) != nil
    }

    /// The confirmed latest close and the close before it, both from `closePair`.
    static func regularCloses(_ history: QuoteHistory, at now: Date) -> (price: Double, base: Double)? {
        confirmedCloses(history, at: now).map { (price: $0.price, base: $0.base) }
    }

    /// `regularCloses` with the exchange-local date of the latest confirmed close, so a view can label it.
    static func confirmedCloses(_ history: QuoteHistory, at now: Date) -> (day: String, price: Double, base: Double)? {
        confirmedCloseDays(history, at: now).map { ($0.day, $0.price, $0.base) }
    }

    /// `confirmedCloses` plus the exchange-local date of the prior close, both rows from the same `closePair`, so a
    /// label can name the two real close dates behind the change (never the raw adjacent rows).
    static func confirmedCloseDays(_ history: QuoteHistory, at now: Date)
        -> (previousDay: String, day: String, price: Double, base: Double)? {
        guard let pair = closePair(history, at: now), pair.previous.close.isFinite, pair.previous.close > 0 else { return nil }
        return (pair.previous.day, pair.latest.day, pair.latest.close, pair.previous.close)
    }

    /// Signed change of a Portfolio holding against its reference close: `shares × (price − base)`.
    ///
    /// A tick valid for `history` at `now` uses its own price and reference close. Otherwise (no tick, or an expired or
    /// mismatched one) only the confirmed pair from `confirmedCloses` is used, never the raw last two rows. Negative
    /// shares keep their sign. Nil without a pair or when the amount is not finite.
    static func positionChange(_ history: QuoteHistory, shares: Double, tick: IntradayQuote?, at now: Date) -> Double? {
        let difference: Double
        if let tick, tick.valid(for: history, at: now) {
            difference = tick.price - tick.base
        } else {
            guard let closes = regularCloses(history, at: now) else { return nil }
            difference = closes.price - closes.base
        }
        let result = shares * difference
        return result.isFinite ? result : nil
    }

    /// Two adjacent real daily rows confirmed at `now`, the single source for `confirmedPair`, `regularCloses`,
    /// `confirmedCloses`, `confirmedCloseDays` and `positionChange`.
    ///
    /// North American listings keep `settledBarDay` and the scheduled previous trading day of the raw last two rows.
    /// Shanghai and Seoul 2026 and Tokyo, Hong Kong and Taipei 2026–2027 equities use `SessionDaily.closePair`. Every other market
    /// has no confirmed pair.
    private static func closePair(_ history: QuoteHistory, at now: Date) -> (latest: DailyPrice, previous: DailyPrice)? {
        if let scope = SessionDaily(history, at: now) { return scope.closePair(history, at: now) }
        guard let day = settledBarDay(history, at: now), let calendar = MarketCalendar(history),
              let latest = history.bars.last, let previous = history.bars.dropLast().last,
              calendar.previousTradingDay(before: day) == previous.day else { return nil }
        return (latest, previous)
    }

    static func session(_ history: QuoteHistory, at now: Date, chinese: Bool) -> String {
        guard let calendar = MarketCalendar(history) else {
            return chinese ? "交易时段未知" : "Session unavailable"
        }
        guard let hours = calendar.hours(on: now) else {
            return chinese ? "休市" : "Market closed"
        }
        if now >= hours.open && now < hours.close {
            return chinese ? "交易中" : "Market open"
        }
        if let premarket = hours.premarket, now >= premarket && now < hours.open {
            return chinese ? "盘前" : "Pre-market"
        }
        if let extendedClose = hours.extendedClose, now >= hours.close && now < extendedClose {
            return chinese ? "盘后" : "After-hours"
        }
        return chinese ? "休市" : "Market closed"
    }

    private static func isSymbolComponent(_ part: Substring) -> Bool {
        !part.isEmpty && part.utf8.allSatisfy { byte in
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
                || byte == 45 || byte == 46 || byte == 94 || byte == 95
        }
    }

    static func failure(for code: Int, response: HTTPURLResponse, at now: Date) -> MarketFailure {
        switch code {
        case 400, 404, 422: .invalidData
        case 401: .unauthorized
        case 403: .restricted
        case 429: .rateLimited(min(86_400, retryDelay(response.value(forHTTPHeaderField: "Retry-After"), at: now)))
        default: .unavailable
        }
    }

    private static func retryDelay(_ header: String?, at now: Date) -> TimeInterval {
        guard let value = header?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return 60 }
        if value.utf8.allSatisfy({ (48...57).contains($0) }), let seconds = Double(value), seconds.isFinite {
            return seconds
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        guard let date = formatter.date(from: value), formatter.string(from: date) == value else { return 60 }
        return max(0, date.timeIntervalSince(now))
    }
}

private struct ProviderError: Decodable {
    let status: String
    let code: Int
}

private struct ProviderSeries: Decodable {
    struct Metadata: Decodable {
        let symbol: String
        let currency: String?
        let exchange: String?
        let type: String?
        let exchangeTimezone: String?
        let baseCode: String?
        let quoteCode: String?

        enum CodingKeys: String, CodingKey {
            case symbol, currency, exchange, type
            case exchangeTimezone = "exchange_timezone"
            case baseCode = "currency_base"
            case quoteCode = "currency_quote"
        }
    }

    struct Row: Decodable {
        let datetime: String
        let close: Double

        let high: Double?
        let low: Double?
        let open: Double?
        enum CodingKeys: String, CodingKey { case datetime, close, high, low, open }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            datetime = try values.decode(String.self, forKey: .datetime)
            func optionalPrice(_ key: CodingKeys) -> Double? {
                if let text = try? values.decode(String.self, forKey: key) { return Double(text) }
                return try? values.decode(Double.self, forKey: key)
            }
            high = optionalPrice(.high)
            low = optionalPrice(.low)
            open = optionalPrice(.open)
            if let text = try? values.decode(String.self, forKey: .close), let price = Double(text) {
                close = price
            } else {
                close = try values.decode(Double.self, forKey: .close)
            }
        }
    }

    let status: String
    let meta: Metadata
    let values: [Row]
}

/// Scheduled equity hours for the supported North American calendars.
struct MarketCalendar {
    enum Exchange: Hashable { case newYork, toronto }

    struct Hours {
        let open: Date
        let close: Date
        let premarket: Date?
        let extendedClose: Date?
    }

    let calendar: Calendar
    let exchange: Exchange

    init?(_ history: QuoteHistory) {
        guard !history.isPair, let timezone = TimeZone(identifier: history.timezone) else { return nil }
        switch timezone.identifier {
        case "America/Toronto", "Canada/Eastern": exchange = .toronto
        case "America/New_York", "US/Eastern":
            exchange = history.symbol.hasSuffix(":TSX") ? .toronto : .newYork
        default: return nil
        }
        calendar = exchangeCalendar(timezone)
    }

    func previousTradingDay(beforeMarketDay day: String) -> String? {
        guard let date = calendar.dateFromMarketDay(day) else { return nil }
        return previousTradingDay(before: date)
    }

    func previousTradingDay(before date: Date) -> String? {
        let day = calendar.startOfDay(for: date)
        for distance in 1...14 {
            guard let candidate = calendar.date(byAdding: .day, value: -distance, to: day) else { return nil }
            if hours(on: candidate) != nil {
                return calendar.marketDay(candidate)
            }
        }
        return nil
    }

    func close(onMarketDay day: String) -> Date? {
        guard let date = calendar.dateFromMarketDay(day) else { return nil }
        return hours(on: date)?.close
    }

    func hours(on date: Date) -> Hours? {
        let parts = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day,
              let weekday = parts.weekday, (2...6).contains(weekday) else { return nil }

        let shortDay: Bool
        switch exchange {
        case .newYork:
            guard !newYorkHoliday(year: year, month: month, day: day, weekday: weekday) else { return nil }
            shortDay = (month == 12 && day == 24) || (month == 7 && day == 3)
                || (month == 11 && weekday == 6 && (23...29).contains(day))
        case .toronto:
            guard !torontoHoliday(year: year, month: month, day: day, weekday: weekday) else { return nil }
            shortDay = month == 12 && day == 24
        }

        guard let open = calendar.date(bySettingHour: 9, minute: 30, second: 0, of: date),
              let close = calendar.date(bySettingHour: shortDay ? 13 : 16, minute: 0, second: 0, of: date) else {
            return nil
        }
        let premarket = exchange == .newYork
            ? calendar.date(bySettingHour: 4, minute: 0, second: 0, of: date) : nil
        let extendedClose = exchange == .newYork
            ? calendar.date(bySettingHour: shortDay ? 17 : 20, minute: 0, second: 0, of: date) : nil
        return Hours(open: open, close: close, premarket: premarket, extendedClose: extendedClose)
    }

    private func newYorkHoliday(year: Int, month: Int, day: Int, weekday: Int) -> Bool {
        switch month {
        case 1:
            // A Saturday New Year's Day does not close the preceding NYSE session.
            return day == 1 || (day == 2 && weekday == 2)
                || (year >= 1998 && weekday == 2 && (15...21).contains(day))
                || (year == 2025 && day == 9) // National day of mourning for Jimmy Carter.
        case 2: return weekday == 2 && (15...21).contains(day)
        case 3, 4: return isGoodFriday(year: year, month: month, day: day)
        case 5: return weekday == 2 && day >= 25
        case 6: return year >= 2022 && observed(day, weekday: weekday, holiday: 19, friday: true)
        case 7: return observed(day, weekday: weekday, holiday: 4, friday: true)
        case 9: return weekday == 2 && day <= 7
        case 11: return weekday == 5 && (22...28).contains(day)
        case 12: return observed(day, weekday: weekday, holiday: 25, friday: true)
        default: return false
        }
    }

    private func torontoHoliday(year: Int, month: Int, day: Int, weekday: Int) -> Bool {
        switch month {
        case 1: return observed(day, weekday: weekday, holiday: 1, friday: false)
        case 2: return year >= 2008 && weekday == 2 && (15...21).contains(day)
        case 3, 4: return isGoodFriday(year: year, month: month, day: day)
        case 5: return weekday == 2 && (18...24).contains(day)
        case 7: return observed(day, weekday: weekday, holiday: 1, friday: false)
        case 8, 9: return weekday == 2 && day <= 7
        case 10: return weekday == 2 && (8...14).contains(day)
        case 12:
            return day == 25 || day == 26
                || (weekday == 2 && (27...28).contains(day)) || (weekday == 3 && (27...28).contains(day))
        default: return false
        }
    }

    /// Weekends are filtered before holiday rules are evaluated.
    private func observed(_ day: Int, weekday: Int, holiday: Int, friday: Bool) -> Bool {
        if friday {
            return day == holiday || (weekday == 6 && day == holiday - 1) || (weekday == 2 && day == holiday + 1)
        }
        return day == holiday || (weekday == 2 && (holiday + 1...holiday + 2).contains(day))
    }

    private func isGoodFriday(year: Int, month: Int, day: Int) -> Bool {
        // Gregorian computus yields the month and day of Easter Sunday.
        let cycle = year % 19
        let century = year / 100
        let yearInCentury = year % 100
        let correction = (century - (century + 8) / 25 + 1) / 3
        let epact = (19 * cycle + century - century / 4 - correction + 15) % 30
        let weekday = (32 + 2 * (century % 4) + 2 * (yearInCentury / 4) - epact - yearInCentury % 4) % 7
        let adjustment = (cycle + 11 * epact + 22 * weekday) / 451
        let easter = epact + weekday - 7 * adjustment + 114
        guard let sunday = calendar.date(from: DateComponents(year: year, month: easter / 31, day: easter % 31 + 1)),
              let friday = calendar.date(byAdding: .day, value: -2, to: sunday) else { return false }
        return calendar.component(.month, from: friday) == month && calendar.component(.day, from: friday) == day
    }
}

/// Daily-bar rules for equities on a verified closure calendar: `Asia/Shanghai` (SSE, `ShanghaiClosures`),
/// `Asia/Tokyo` (JPX, `TokyoClosures`), `Asia/Hong_Kong` (HKEX, `HongKongClosures`), `Asia/Taipei` (TWSE,
/// `TaipeiClosures`) and `Asia/Seoul` (KRX, `SeoulClosures`).
///
/// Applies only while the exchange-local current year is covered (Shanghai and Seoul 2026, Tokyo, Hong Kong and Taipei 2026–2027), to non-index
/// symbols with a `SessionTable` (pairs, `=X` and `=F` excluded). Other markets, indices and other years keep
/// their own rules. Session days come from the market's `SessionTable`, built once from the trading schedule, so
/// filtering a series is a set lookup per row. Only the few days that need clock times ask `TradingSchedule` for them.
/// A close counts as confirmed only from `TradingSchedule.closeConfirmation`: the regular close + 60 s for SSE, JPX and
/// TWSE (13:31; settlement-only days without trading are TWSE closures) and KRX (each session's own close + 60 s: 15:31, or
/// 16:31 on the 2026-11-19 exam day; 2026-01-02 opens at 10:00; the fixed 2025-12-30 year end makes 2025-12-31 a placeholder),
/// the latest HKEX closing-auction end + 60 s for Hong Kong (16:11, 12:11 on a half day and on the fixed 2025-12-31
/// half day, which the weekday fallback would otherwise close at 16:00).
/// Closing alert rules and intraday YTD ranges (`AlertEvaluator`) use the same scope and table.
struct SessionDaily {
    /// Exchange-local today, `yyyy-MM-dd`.
    let today: String
    let table: SessionTable

    init?(_ history: QuoteHistory, at now: Date) {
        guard !history.isIndex, let table = SessionTable.of(history),
              let zone = TimeZone(identifier: history.timezone) else { return nil }
        let parts = exchangeCalendar(zone).dateComponents([.year, .month, .day], from: now)
        guard let year = parts.year, let month = parts.month, let day = parts.day,
              table.years.contains(year) else { return nil }
        self.table = table
        today = String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// Kept by `MarketData.displayHistory`: not after today and not a placeholder.
    func shows(_ bar: DailyPrice) -> Bool {
        bar.day <= today && !isPlaceholder(bar.day)
    }

    /// See `SessionTable.isPlaceholder`: a covered-year weekend, closure or invalid date, or a day between the fixed
    /// year-end session and the first covered year (Tokyo 2025-12-31).
    func isPlaceholder(_ day: String) -> Bool {
        table.isPlaceholder(day)
    }

    /// True when the day string's year is covered by this market's table.
    func covers(_ day: String) -> Bool { table.covers(day) }

    /// The last `count` displayable rows, oldest first, scanning from the tail.
    func tail(_ history: QuoteHistory, count: Int) -> [DailyPrice] {
        var rows: [DailyPrice] = []
        for bar in history.bars.reversed() where shows(bar) {
            rows.insert(bar, at: 0)
            if rows.count == count { break }
        }
        return rows
    }

    /// The real session before a covered-year day. Crossing into the unlisted prior year only trusts the fixed
    /// year-end entry (Shanghai and Taipei 2025-12-31, Tokyo 2025-12-30, the Hong Kong 2025-12-31 half day for 2026). Nil for days
    /// outside the covered years.
    func previousSession(before day: String) -> String? {
        table.previousSession(before: day)
    }

    /// The latest close that should exist at `now`: today from its regular close (the end of continuous trading, 12:00 on
    /// an HKEX half day), otherwise the previous real session.
    func expectedDay(_ history: QuoteHistory, at now: Date) -> String? {
        if table.isSession(today), let close = TradingSchedule.regularClose(history, onMarketDay: today), now >= close {
            return today
        }
        return previousSession(before: today)
    }

    /// YTD reference for the Markets board only (`MarketMark`, `MarketBoard`): the exact final session of the previous
    /// year from the session table (Shanghai 2025-12-31; Tokyo 2025-12-30 for 2026 and 2026-12-30 for 2027; Taipei
    /// 2025-12-31 and 2026-12-31; Hong Kong the 2025-12-31 and 2026-12-31 half days), read from the raw series with a finite positive close retrieved at or
    /// after its `TradingSchedule.closeConfirmation` (Hong Kong half days 12:11, never the 16:00 weekday fallback). An
    /// earlier row never substitutes. `MarketData.yearAnchor` and alerts keep their own rules.
    func yearAnchor(_ history: QuoteHistory) -> DailyPrice? {
        guard let day = table.yearAnchor(for: today),
              let bar = history.bars.last(where: { $0.day == day }), bar.close.isFinite, bar.close > 0,
              let confirmed = TradingSchedule.closeConfirmation(history, onMarketDay: day),
              history.fetchedAt >= confirmed else { return nil }
        return bar
    }

    /// True from today's regular open, including the lunch break and after the close, when today is a real session.
    func sessionOpened(_ history: QuoteHistory, at now: Date) -> Bool {
        guard table.isSession(today), let open = TradingSchedule.regularOpen(history, onMarketDay: today) else { return false }
        return now >= open
    }

    /// See `MarketData.dailyIssue`. Future retrieval is checked by the caller.
    func issue(_ history: QuoteHistory, at now: Date) -> MarketData.DailyIssue? {
        // Raw input: any row after the local today means the feed cannot be trusted yet.
        guard !history.bars.contains(where: { $0.day > today }) else { return .unverified }
        guard let expected = expectedDay(history, at: now) else { return .unverified }
        guard let latest = tail(history, count: 1).last else { return .missing(expected) }
        if latest.day == today, let close = TradingSchedule.regularClose(history, onMarketDay: today), now < close {
            // Today's bar before the close is an intraday bar: only from the open, and retrieved at or after it.
            guard let open = TradingSchedule.regularOpen(history, onMarketDay: today), now >= open,
                  history.fetchedAt >= open, latest.close.isFinite, latest.close > 0 else { return .unverified }
            return nil
        }
        guard latest.day >= expected else { return .missing(expected) }
        guard latest.close.isFinite, latest.close > 0,
              let open = TradingSchedule.regularOpen(history, onMarketDay: latest.day),
              let confirmed = TradingSchedule.closeConfirmation(history, onMarketDay: latest.day),
              history.fetchedAt >= open else { return .unverified }
        return history.fetchedAt < confirmed ? .unsettled : nil
    }

    /// Confirmed adjacent closes for `MarketData.closePair`, read from the displayed tail (weekend, closure placeholders
    /// and rows after today skipped). The raw `issue` must be nil, so future rows, a future retrieval and a missing
    /// expected close all fail. The latest displayed row must be a session whose regular close has passed and was
    /// retrieved at or after its `TradingSchedule.closeConfirmation` (close + 60 s, 59 fails; Hong Kong 16:11 or 12:11
    /// after a half day, 16:10:59 and 12:10:59 fail), so today's open intraday row never pairs; without a row for
    /// today the previous confirmed pair stays valid during the session and through closures (no 36-hour or 4-day
    /// limit). The row before it must be exactly `previousSession(before:)` with a finite positive close: Shanghai
    /// 2026-01-05 pairs with 2025-12-31 and 2026-02-24 with 2026-02-13; Tokyo 2026-01-05 with 2025-12-30 and
    /// 2027-01-04 with 2026-12-30; Hong Kong 2026-01-02 with the 2025-12-31 half day, 2026-02-20 with the 2026-02-16 half
    /// day and 2027-01-04 with the 2026-12-31 half day; Taipei 2026-01-02 with 2025-12-31, 2026-02-23 with 2026-02-11,
    /// 2027-01-04 with 2026-12-31 and 2027-02-11 with 2027-02-01; Seoul 2026-01-02 with 2025-12-30 and 2026-02-19 with
    /// 2026-02-13. An earlier row never substitutes, and a prior-year latest row (no
    /// listed previous session) has no pair.
    func closePair(_ history: QuoteHistory, at now: Date) -> (latest: DailyPrice, previous: DailyPrice)? {
        guard history.fetchedAt <= now, issue(history, at: now) == nil else { return nil }
        let rows = tail(history, count: 2)
        guard rows.count == 2, let previous = rows.first, let latest = rows.last,
              latest.close.isFinite, latest.close > 0,
              let close = TradingSchedule.regularClose(history, onMarketDay: latest.day),
              let confirmed = TradingSchedule.closeConfirmation(history, onMarketDay: latest.day),
              now >= close, history.fetchedAt >= confirmed,
              let expected = previousSession(before: latest.day), previous.day == expected,
              previous.close.isFinite, previous.close > 0 else { return nil }
        return (latest, previous)
    }
}

private func exchangeCalendar(_ timezone: TimeZone) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timezone
    return calendar
}

private extension Calendar {
    func marketDay(_ date: Date) -> String {
        let parts = dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    func dateFromMarketDay(_ day: String) -> Date? {
        let bytes = Array(day.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45,
              let year = Int(day.prefix(4)), year > 0,
              let month = Int(day.dropFirst(5).prefix(2)),
              let date = Int(day.suffix(2)),
              let result = self.date(from: DateComponents(year: year, month: month, day: date)),
              marketDay(result) == day else { return nil }
        return result
    }
}
