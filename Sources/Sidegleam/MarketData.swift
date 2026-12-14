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
        guard let calendar = MarketCalendar(history),
              let startOfYear = calendar.calendar.dateInterval(of: .year, for: now)?.start,
              let finalDay = calendar.previousTradingDay(before: startOfYear),
              let bar = history.bars.last(where: { $0.day == finalDay }),
              bar.close.isFinite, bar.close > 0 else { return nil }
        return bar.close
    }

    static func isStale(_ history: QuoteHistory, at now: Date) -> Bool {
        guard history.fetchedAt <= now, let calendar = MarketCalendar(history),
              let latest = history.bars.last, latest.close.isFinite, latest.close > 0,
              let day = calendar.calendar.dateFromMarketDay(latest.day),
              let latestHours = calendar.hours(on: day), history.fetchedAt >= latestHours.open else { return true }

        let today = calendar.calendar.marketDay(now)
        let todayHours = calendar.hours(on: now)
        let expected = todayHours.flatMap { now >= $0.close ? today : nil }
            ?? calendar.previousTradingDay(before: now)
        guard let expected, latest.day >= expected else { return true }
        return now >= latestHours.close && history.fetchedAt < latestHours.close
    }

    static func confirmedPair(_ history: QuoteHistory, at now: Date) -> Bool {
        guard !isStale(history, at: now), let calendar = MarketCalendar(history),
              let latest = history.bars.last,
              let day = calendar.calendar.dateFromMarketDay(latest.day),
              let hours = calendar.hours(on: day), history.fetchedAt >= hours.close,
              let previous = history.bars.dropLast().last else { return false }
        return calendar.previousTradingDay(before: day) == previous.day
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
