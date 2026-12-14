import Foundation

struct MinutePoint: Sendable, Identifiable {
    let time: Date
    let price: Double
    let run: Int
    var id: Date { time }

    func continues(_ previous: MinutePoint) -> Bool {
        run == previous.run && time.timeIntervalSince(previous.time) == 60
    }
}

struct IntradayQuote: Sendable {
    struct ReplayID: Equatable {
        let symbol: String
        let timestamp: Date
    }
    var replayID: ReplayID { ReplayID(symbol: symbol, timestamp: timestamp) }

    /// The caller supplies an active tick already validated against its history.
    func extendedContribution(shares: Double) -> Double? {
        guard phase == .preMarket || phase == .afterHours || phase == .overnight,
              shares != 0, price > 0, base > 0 else { return nil }
        let amount = shares * (price - base)
        return amount.isFinite ? amount : nil
    }

    let symbol: String
    let currency: String
    let price: Double
    let timestamp: Date
    let phase: TradingPhase
    let base: Double
    var declaredDelay: TimeInterval = 0
    var minutes: [MinutePoint] = []
    var lunchBreak: DateInterval? = nil
    var changePercent: Double { (price - base) / base * 100 }

    /// Only extend the left edge. A newer response owns its entire range, including gaps.
    func retainingEarlierMinutes(from prior: Self?, history: QuoteHistory, at now: Date) -> Self {
        let schedule = TradingSchedule.current(history, at: now)
        guard let prior, let first = minutes.first, !prior.minutes.isEmpty,
              symbol == prior.symbol, currency == prior.currency, phase == prior.phase,
              base == prior.base, declaredDelay == prior.declaredDelay, timestamp >= prior.timestamp,
              valid(for: history, at: now),
              let window = schedule.interval, schedule.allowsChartPoint(prior.timestamp) else { return self }
        let prefix = prior.minutes.prefix { $0.time < first.time }
        guard !prefix.isEmpty else { return self }
        var result = self
        result.minutes = []
        var run = 0
        for point in (Array(prefix) + minutes).suffix(480) {
            guard schedule.allowsChartPoint(point.time), point.time <= timestamp,
                  point.price.isFinite, point.price > 0 else { return self }
            if let last = result.minutes.last {
                guard point.time > last.time else { return self }
                if point.time.timeIntervalSince(last.time) != 60 { run += 1 }
            }
            result.minutes.append(MinutePoint(time: point.time, price: point.price, run: run))
        }
        if let morning = schedule.morning, let start = result.minutes.first?.time, start < morning.end {
            result.lunchBreak = DateInterval(start: morning.end, end: window.start)
        }
        return result
    }
}

private extension TradingSchedule {
    func allowsChartPoint(_ time: Date) -> Bool {
        if let interval, time >= interval.start, time < interval.end { return true }
        if let morning, time >= morning.start, time < morning.end { return true }
        return false
    }
}

struct RefreshOptions: Equatable, Sendable {
    enum Overnight: String, CaseIterable, Sendable { case off, overnight, boats }
    var minutes = 30
    var regular = false
    var extended = false
    var night = Overnight.off
    var base: TimeInterval { TimeInterval(max(1, minutes) * 60) }

    func source(_ history: QuoteHistory, at now: Date) -> TickSource? {
        guard !history.isIndex else { return nil }
        let phase = TradingSchedule.current(history, at: now).phase
        let us = ["America/New_York", "US/Eastern"].contains(history.timezone) && history.currency == "USD" && !history.symbol.hasSuffix(":TSX")
        switch phase {
        case .regular: return regular ? .minute : nil
        case .preMarket, .afterHours: return extended && us ? .extended : nil
        case .overnight: return night != .off && us ? .alpaca(night) : nil
        default: return nil
        }
    }
}

struct OvernightKeys: Codable, Sendable {
    let id: String
    let secret: String
    static let account = "alpaca.market-data"
    static func load() throws -> Self? {
        guard let value = try Vault.read(account) else { return nil }
        return try JSONDecoder().decode(Self.self, from: Data(value.utf8))
    }
    func save() throws {
        try Vault.save(String(decoding: JSONEncoder().encode(self), as: UTF8.self), for: Self.account)
    }
}

enum TickSource: Equatable, Sendable {
    case minute, extended, alpaca(RefreshOptions.Overnight)
    var delay: TimeInterval { self == .alpaca(.overnight) ? 900 : 0 }
    var isAlpaca: Bool { if case .alpaca = self { return true }; return false }

    func request(_ symbol: String, key: String, credentials: OvernightKeys?) throws -> URLRequest {
        guard let normalized = try? PositionFile.validated([Position(symbol: symbol, shares: 0)]).first,
              normalized.symbol == symbol, !symbol.hasPrefix("^"), !symbol.contains("/") else { throw MarketFailure.invalidData }
        let parts = symbol.components(separatedBy: ":")
        var url = URLComponents()
        url.scheme = "https"
        var headers: [String: String]
        switch self {
        case .alpaca(let feed):
            guard feed != .off, let credentials else { throw MarketFailure.unauthorized }
            url.host = "data.alpaca.markets"
            url.path = "/v2/stocks/trades/latest"
            url.queryItems = [.init(name: "symbols", value: parts[0]), .init(name: "feed", value: feed.rawValue)]
            headers = ["APCA-API-KEY-ID": credentials.id, "APCA-API-SECRET-KEY": credentials.secret]
        case .minute, .extended:
            url.host = "api.twelvedata.com"
            url.path = "/time_series"
            url.queryItems = [.init(name: "symbol", value: parts[0]), .init(name: "interval", value: "1min"),
                              .init(name: "timezone", value: "UTC"), .init(name: "outputsize", value: "480")]
            if parts.count == 2 { url.queryItems?.append(.init(name: "exchange", value: parts[1])) }
            if self == .extended { url.queryItems?.append(.init(name: "prepost", value: "true")) }
            headers = ["Authorization": "apikey " + key]
            guard !key.isEmpty, !key.contains(" ") else { throw MarketFailure.unauthorized }
        }
        guard let target = url.url else { throw MarketFailure.invalidData }
        var request = URLRequest(url: target, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        for (name, value) in headers {
            guard !value.isEmpty, value.utf8.allSatisfy({ (33...126).contains($0) || ($0 == 32 && name == "Authorization") }) else {
                throw MarketFailure.unauthorized
            }
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }

    private struct Minute: Decodable {
        struct Meta: Decodable { let symbol: String; let currency: String; let exchange: String? }
        struct Bar: Decodable { let datetime: String; let close: String }
        let meta: Meta
        let values: [Bar]
        let status: String
    }
    private struct Latest: Decodable {
        struct Trade: Decodable { let p: Double; let t: String }
        let trades: [String: Trade]
        let currency: String?
    }
    private struct ErrorEnvelope: Decodable { let status: String; let code: Int }

    func decode(_ data: Data, response: HTTPURLResponse, history: QuoteHistory, now: Date) throws -> IntradayQuote {
        let decoder = JSONDecoder()
        guard (200..<300).contains(response.statusCode) else {
            throw MarketData.failure(for: response.statusCode, response: response, at: now)
        }
        if let error = try? decoder.decode(ErrorEnvelope.self, from: data), error.status == "error" {
            throw MarketData.failure(for: error.code, response: response, at: now)
        }
        let parts = history.symbol.components(separatedBy: ":")
        let price: Double
        let timestamp: Date
        var minutes: [MinutePoint] = []
        let schedule = TradingSchedule.current(history, at: now)
        switch self {
        case .minute, .extended:
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.timeZone = TimeZone(secondsFromGMT: 0)
            format.dateFormat = "yyyy-MM-dd HH:mm:ss"
            guard let payload = try? decoder.decode(Minute.self, from: data), payload.status == "ok",
                  payload.meta.symbol.uppercased() == parts[0], payload.meta.currency == history.currency,
                  parts.count == 1 || payload.meta.exchange?.uppercased() == parts[1],
                  schedule.interval != nil, payload.values.count <= 480,
                  let bar = payload.values.first, let value = Double(bar.close),
                  let stamp = format.date(from: bar.datetime), format.string(from: stamp) == bar.datetime else {
                throw MarketFailure.invalidData
            }
            price = value
            timestamp = stamp
            // The latest bar still goes through the live-quote checks below. Never promote an older bar.
            var ordered: [(Date, Double)] = []
            for row in payload.values {
                guard let time = format.date(from: row.datetime), format.string(from: time) == row.datetime,
                      schedule.allowsChartPoint(time) else { continue }
                guard time <= stamp, time < (ordered.last?.0 ?? .distantFuture) else { throw MarketFailure.invalidData }
                guard let close = Double(row.close), close.isFinite, close > 0 else { continue }
                ordered.append((time, close))
            }
            var run = 0
            for (time, close) in ordered.reversed() {
                if let last = minutes.last, time.timeIntervalSince(last.time) != 60 { run += 1 }
                minutes.append(MinutePoint(time: time, price: close, run: run))
            }
        case .alpaca(let feed):
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            guard feed != .off, history.currency == "USD", let payload = try? decoder.decode(Latest.self, from: data),
                  payload.currency == nil || payload.currency == history.currency,
                  let trade = payload.trades[parts[0]], let stamp = iso.date(from: trade.t) ?? ISO8601DateFormatter().date(from: trade.t) else {
                throw MarketFailure.invalidData
            }
            price = trade.p
            timestamp = stamp
        }
        guard accepts(schedule.phase), price.isFinite, price > 0, let period = schedule.interval,
              (schedule.phase == .regular || now >= period.start.addingTimeInterval(30)),
              timestamp >= period.start, timestamp < period.end,
              timestamp <= now, now.timeIntervalSince(timestamp) <= 1200 + delay,
              let base = Self.reference(history, at: now, phase: schedule.phase), base > 0, base.isFinite,
              ((price - base) / base * 100).isFinite else { throw MarketFailure.invalidData }
        var quote = IntradayQuote(symbol: history.symbol, currency: history.currency, price: price,
                                  timestamp: timestamp, phase: schedule.phase, base: base, declaredDelay: delay, minutes: minutes)
        if let morning = schedule.morning, let first = minutes.first, first.time < morning.end {
            quote.lunchBreak = DateInterval(start: morning.end, end: period.start)
        }
        return quote
    }

    private func accepts(_ phase: TradingPhase) -> Bool {
        switch self {
        case .minute: phase == .regular
        case .extended: phase == .preMarket || phase == .afterHours
        case .alpaca: phase == .overnight
        }
    }

    static func reference(_ history: QuoteHistory, at now: Date, phase: TradingPhase) -> Double? {
        referenceBar(history, at: now, phase: phase)?.close
    }

    static func referenceBar(_ history: QuoteHistory, at now: Date, phase: TradingPhase) -> DailyPrice? {
        referenceBar(history, session: now, phase: phase, viewedAt: now)
    }

    /// `session` picks the prior session: the live moment, or a recorded tick's timestamp for calendar replay. `viewedAt`
    /// only bounds `history.fetchedAt`, which may be later than the recording but never later than the viewing moment.
    static func referenceBar(_ history: QuoteHistory, session now: Date, phase: TradingPhase, viewedAt: Date) -> DailyPrice? {
        guard history.fetchedAt <= viewedAt, let zone = TimeZone(identifier: history.timezone) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let today = DayStamp.string(from: now, calendar: cal)
        if let market = MarketCalendar(history) {
            let expected: String?
            if let hours = market.hours(on: now), now >= hours.close { expected = today }
            else { expected = market.previousTradingDay(before: now) }
            let date = history.fetchedAt
            guard let expected, let bar = history.bars.last(where: { $0.day == expected }),
                  DayStamp.string(from: date, calendar: cal) >= expected else { return nil }
            if DayStamp.string(from: date, calendar: cal) == expected {
                guard let hours = market.hours(on: date), date >= hours.close + 60 else { return nil }
            }
            return bar
        }
        guard phase == .regular else { return nil }
        let prior: DailyPrice
        switch TradingSchedule.previousTradingDay(history, before: now) {
        case .day(let expected):
            // Shanghai 2026 (SSE, ShanghaiClosures), Tokyo 2026–2027 (JPX, TokyoClosures), Hong Kong 2026–2027 (HKEX,
            // HongKongClosures), Taipei 2026–2027 (TWSE, TaipeiClosures) and Seoul 2026 (KRX, SeoulClosures): require the
            // exact prior session, up to 14 days back. Early January 2026 resolves to the fixed year-end entry (Shanghai
            // 2025-12-31, Tokyo 2025-12-30, Hong Kong the 2025-12-31 half day, Taipei 2025-12-31, Seoul 2025-12-30), never an
            // inferred weekday; 2027-01-04 resolves to Tokyo
            // 2026-12-30, the Hong Kong 2026-12-31 half day and Taipei 2026-12-31. A placeholder bar on a closure day is
            // ignored, and a missing session is never replaced by an older bar.
            guard let bar = history.bars.last(where: { $0.day == expected }) else { return nil }
            prior = bar
        case .unavailable:
            return nil
        case .uncovered:
            // Unlisted years (Seoul 2025 and 2027, Hong Kong and Taipei 2025 and 2028 too) keep the 7-day weekday
            // fallback. A scheduled exchange only accepts a bar on a day with a regular session, so weekend and
            // known-closure placeholders are skipped.
            let scheduled = TradingSchedule.hasExchangeSessions(history)
            guard let bar = history.bars.last(where: {
                      $0.day < today && (!scheduled || TradingSchedule.regularClose(history, onMarketDay: $0.day) != nil)
                  }), let day = DayStamp.ordinal(bar.day),
                  let local = DayStamp.ordinal(today), (1...7).contains(local - day) else { return nil }
            prior = bar
        }
        // A scheduled Asian close must be final: fetched at least 60 seconds after that local close, and for Hong Kong
        // 2026–2027 after the latest closing auction end as well (16:11, 12:11 on a half day, also the fixed 2025-12-31
        // half day before 2026-01-02; `TradingSchedule.closeConfirmation`). Markets without a fixed close (24-hour
        // products) skip this check; North America returns above.
        if let confirmed = TradingSchedule.closeConfirmation(history, onMarketDay: prior.day), history.fetchedAt < confirmed {
            return nil
        }
        return prior
    }
}

extension IntradayQuote {
    /// Review only. Validate against the recorded session, never the current quote window.
    func canReviewClose(for history: QuoteHistory, at now: Date) -> Bool {
        replayBaseDay(for: history, at: now) != nil
    }

    func replayBaseDay(for history: QuoteHistory, at now: Date) -> String? {
        guard phase == .regular, !history.isIndex, symbol == history.symbol, currency == history.currency,
              let close = TradingSchedule.regularClose(history, on: timestamp), timestamp < close, now >= close,
              history.fetchedAt <= now, let zone = TimeZone(identifier: history.timezone),
              declaredDelay == 0, base > 0, price > 0, changePercent.isFinite,
              minutes.last?.time == timestamp, minutes.last?.price == price else { return nil }
        let finalSegment = TradingSchedule.current(history, at: close - 1)
        guard finalSegment.phase == .regular, minutes.allSatisfy({
            $0.price > 0 && $0.price.isFinite && $0.time <= timestamp && finalSegment.allowsChartPoint($0.time)
        }) else { return nil }
        if let market = MarketCalendar(history) {
            guard let next = TradingSchedule.nextOpen(history, after: close), now < next,
                  let previous = market.previousTradingDay(before: timestamp) else { return nil }
            return history.bars.last(where: { $0.day == previous })?.close == base ? previous : nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        // Shanghai (SSE 2026), Tokyo (JPX 2026–2027), Hong Kong (HKEX 2026–2027), Taipei (TWSE 2026–2027) and Seoul (KRX
        // 2026): both the recording day and the viewing day must sit in a verified calendar year. Uncovered years keep the
        // same-day rule below.
        if TradingSchedule.coversSessionCalendar(history, year: calendar.component(.year, from: timestamp)),
           TradingSchedule.coversSessionCalendar(history, year: calendar.component(.year, from: now)) {
            return calendarReplayBaseDay(for: history, close: close, calendar: calendar, at: now)
        }
        guard calendar.isDate(timestamp, inSameDayAs: now) else { return nil }
        guard let bar = TickSource.referenceBar(history, at: now, phase: .regular), bar.close == base else { return nil }
        return bar.day
    }

    /// Calendar replay (Shanghai and Seoul 2026, Tokyo, Hong Kong and Taipei 2026–2027). Eligible from the recorded close (12:00 on a
    /// Hong Kong half day, the end of continuous trading) until the next exact regular open, across weekends and listed
    /// closures; the open itself ends it, so the next lunch break cannot revive an older day. When that open falls in a
    /// year without a verified calendar (Shanghai and Seoul 2027, Tokyo, Hong Kong and Taipei 2028), only the rest of the recording
    /// day qualifies; Tokyo, Hong Kong and Taipei may cross from 2026 into 2027.
    /// The baseline is the recording day's actual previous session, never the viewing day's reference close: the same
    /// exact `referenceBar` lookup and close confirmation as the live quote, evaluated at the recording time (60 s after
    /// the close, Taipei 13:31; Hong Kong 16:11, 12:11 after a half day). Its bar must equal the recorded base. A later daily refresh is
    /// fine as long as it is not later than the viewing moment; closure-day placeholders never qualify.
    private func calendarReplayBaseDay(for history: QuoteHistory, close: Date, calendar: Calendar, at now: Date) -> String? {
        guard let next = TradingSchedule.nextOpen(history, after: close) else { return nil }
        if TradingSchedule.coversSessionCalendar(history, year: calendar.component(.year, from: next)) {
            guard now < next else { return nil }
        } else {
            guard calendar.isDate(timestamp, inSameDayAs: now) else { return nil }
        }
        // The calendar returns the fixed year-end session when the lookup crosses into the unlisted prior year. Only that
        // exact session counts: the weekday fallback of an uncovered lookup never backs a calendar replay.
        guard case .day(let previous) = TradingSchedule.previousTradingDay(history, before: timestamp),
              let bar = TickSource.referenceBar(history, session: timestamp, phase: .regular, viewedAt: now),
              bar.day == previous, bar.close == base else { return nil }
        return previous
    }

    /// A historical chart is allowed during the scheduled break only. Never use it for marks.
    func canReviewMorning(for history: QuoteHistory, at now: Date) -> Bool {
        let schedule = TradingSchedule.current(history, at: now)
        guard schedule.phase == .lunch, let morning = schedule.morning,
              phase == .regular, !history.isIndex, history.symbol == symbol, history.currency == currency,
              declaredDelay == 0, price.isFinite, price > 0, base > 0, changePercent.isFinite,
              timestamp >= morning.start, timestamp < morning.end,
              minutes.last?.time == timestamp, minutes.last?.price == price,
              minutes.allSatisfy({ $0.time >= morning.start && $0.time <= timestamp && $0.price.isFinite && $0.price > 0 })
        else { return false }
        return TickSource.reference(history, at: now, phase: .regular) == base
    }

    func valid(for history: QuoteHistory, at now: Date) -> Bool {
        let schedule = TradingSchedule.current(history, at: now)
        guard !history.isIndex, price.isFinite, price > 0, base.isFinite, base > 0, changePercent.isFinite,
              history.symbol == symbol, history.currency == currency, phase == schedule.phase,
              let window = schedule.interval, timestamp >= window.start, timestamp < window.end,
              timestamp <= now, now.timeIntervalSince(timestamp) <= 1200 + declaredDelay else { return false }
        return TickSource.reference(history, at: now, phase: phase) == base
    }
}
