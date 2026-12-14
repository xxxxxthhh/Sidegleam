import Foundation

/// One New York session. Only the session boundaries leave the device.
struct EarningsAfterHoursHistory: Hashable, Sendable {
    let eventID: String
    let period: String?
    let symbol: String
    let day: String
    let publication: Date
    let bell: Date
    let end: Date
    let base: Double

    init?(_ event: EarningsEvent, history: QuoteHistory, now: Date, restoring: Bool = false, tracking: Bool = false) {
        guard event.source != .sample, event.isReported, history.symbol == event.symbol,
              history.supportsExtended, history.timezone == EarningsImpact.newYork,
              let at = event.reportedTime?.instant, restoring || now.timeIntervalSince(at) < 58 * 86400,
              let market = MarketCalendar(history), let hours = market.hours(on: at),
              let finish = hours.extendedClose, at >= hours.close,
              now >= (tracking ? Date(timeIntervalSince1970: (at.timeIntervalSince1970 / 300).rounded(.up) * 300 + 300) : finish),
              at.addingTimeInterval(300) <= finish, history.fetchedAt <= now,
              history.fetchedAt >= hours.close.addingTimeInterval(Double(EarningsImpact.settleMinutes * 60)) else { return nil }
        let stamp = EarningsDay.string(at, in: market.calendar.timeZone)
        guard let close = EarningsImpact.bars(history).first(where: { $0.day == stamp })?.close else { return nil }
        eventID = event.id
        period = event.fiscalPeriod
        symbol = event.symbol
        day = stamp
        publication = at
        bell = hours.close
        end = finish
        base = close
    }

    struct Observation: Equatable, Sendable {
        let price: Double
        let ended: Date
        let complete: Bool
        let change: Double
    }

    private struct Payload: Decodable {
        struct Meta: Decodable { let symbol, currency, interval: String; let exchange: String? }
        struct Bar: Decodable { let datetime: String; let close: String? }
        let meta: Meta
        let values: [Bar]
        let status: String
    }

    func request(key: String, through: Date = .distantFuture) throws -> URLRequest {
        var request = try TickSource.extended.request(symbol, key: key, credentials: nil)
        guard let url = request.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw MarketFailure.invalidData }
        var fields = (parts.queryItems ?? []).filter { !["interval", "outputsize"].contains($0.name) }
        fields.append(.init(name: "interval", value: "5min"))
        fields.append(.init(name: "start_date", value: (bell - 300).ISO8601Format().dropLast().description))
        fields.append(.init(name: "end_date", value: min(end, through).ISO8601Format().dropLast().description))
        parts.queryItems = fields
        guard let target = parts.url else { throw MarketFailure.invalidData }
        request.url = target
        return request
    }

    enum TrackingError: Error, Equatable { case noBars, basisMismatch }

    func fetch(key: String, client: WebClient, through: Date = .distantFuture, distinguishEmpty: Bool = false) async throws -> Observation {
        let (data, response) = try await client.send(request(key: key, through: through))
        try Task.checkCancellation()
        guard response.statusCode == 200 else { throw MarketData.failure(for: response.statusCode, response: response, at: Date()) }
        struct Failure: Decodable { let status: String; let code: Int }
        if let failure = try? JSONDecoder().decode(Failure.self, from: data), failure.status == "error" {
            throw MarketData.failure(for: failure.code, response: response, at: Date())
        }
        do { return try decode(data, through: through) }
        catch MarketFailure.unavailable where through < end || distinguishEmpty { throw TrackingError.noBars }
    }

    func decode(_ data: Data, through: Date = .distantFuture) throws -> Observation {
        let parts = symbol.components(separatedBy: ":")
        guard data.count <= 256_000, let payload = try? JSONDecoder().decode(Payload.self, from: data),
              payload.status == "ok", payload.meta.interval == "5min", payload.meta.currency == "USD",
              payload.meta.symbol.uppercased() == parts[0], parts.count == 1 || payload.meta.exchange?.uppercased() == parts[1],
              payload.values.count <= 100 else { throw MarketFailure.invalidData }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = EarningsDay.utc
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var bars: [Date: Double] = [:]
        for row in payload.values {
            guard let raw = row.close, let price = Double(raw), price.isFinite, price > 0,
                  let start = format.date(from: row.datetime), format.string(from: start) == row.datetime,
                  start.timeIntervalSince1970.truncatingRemainder(dividingBy: 300) == 0,
                  start >= bell - 300, start + 300 <= min(end, through) else { continue }
            bars[start] = price
        }
        if let reference = bars[bell - 300], abs(reference / base - 1) > 0.25 { throw TrackingError.basisMismatch }
        guard let start = bars.keys.max(), start >= publication, let price = bars[start] else { throw MarketFailure.unavailable }
        let change = price / base - 1
        guard change.isFinite else { throw MarketFailure.invalidData }
        return Observation(price: price, ended: start + 300, complete: through >= end && end.timeIntervalSince(start + 300) <= 900, change: change)
    }
}
