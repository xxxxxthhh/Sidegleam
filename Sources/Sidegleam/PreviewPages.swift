import SwiftUI

/// Lock-protected clock that lets a preview store load at one instant and render at a later one.
private final class PreviewClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    init(_ date: Date) { current = date }
    var now: Date { lock.withLock { current } }
    func set(_ date: Date) { lock.withLock { current = date } }
}

/// Scripted offline replies for the health-retry fixture: which symbols fail their next daily or minute request with
/// HTTP 503. Every other request gets a fixed synthetic series. Nothing leaves the process.
private final class HealthRetryScript: @unchecked Sendable {
    private let lock = NSLock()
    private var daily: Set<String> = []
    private var minute: Set<String> = []
    func fail(daily: Set<String> = [], minute: Set<String> = []) { lock.withLock { self.daily = daily; self.minute = minute } }
    func reply(_ request: URLRequest, at now: Date) throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let symbol = fields.first(where: { $0.name == "symbol" })?.value ?? ""
        let isMinute = fields.contains { $0.name == "interval" && $0.value == "1min" }
        let failing = lock.withLock { isMinute ? minute.contains(symbol) : daily.contains(symbol) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:00"
        let body = failing ? "" : isMinute
            ? #"{"status":"ok","meta":{"symbol":"\#(symbol)","currency":"USD"},"values":[{"datetime":"\#(formatter.string(from: now))","close":"101.5"}]}"#
            : #"{"status":"ok","meta":{"symbol":"\#(symbol)","currency":"USD","exchange_timezone":"America/New_York"},"values":[{"datetime":"2026-12-11","close":"101"},{"datetime":"2026-12-10","close":"100"}]}"#
        return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: failing ? 503 : 200, httpVersion: nil, headerFields: nil)!)
    }
}

/// Regression fixtures for views that normally load personal archives.
/// Only temporary files created here are opened. All transports and notifications are disabled.
@MainActor struct PreviewPages {
    static var sampleYields: [TreasuryDay] {
        (0..<63).map { i -> TreasuryDay in
            let offset = (62 - i) + (62 - i) / 5 * 2
            let date = Date(timeIntervalSince1970: 1_797_024_600 - Double(offset) * 86400)
            let ten = 4.2 + 0.17 * sin(Double(i) / 6) + 0.03 * cos(Double(i))
            let two = ten - 0.18 - 0.29 * sin(Double(i) / 9)
            let rates = [2: two, 5: ten - 0.11, 10: ten, 30: ten + 0.42].mapValues { ($0 * 100).rounded() / 100 }
            return TreasuryDay(day: String(date.ISO8601Format().prefix(10)), rates: rates)
        }
    }

    /// Synthetic health-retry watchlist on Monday 2026-12-14, New York regular session, driven through the real refresh
    /// paths with a scripted in-process client (fixed key text, no network, no saved archive):
    /// 10:20:45 EST everything loads; 10:30:45 READY's daily request and DUAL's minute request fail (HTTP 503, one-minute
    /// symbol backoff each); 10:31:30 DUAL's single daily request fails too (backoff to 10:32:30). Viewed at 10:32:00:
    /// READY daily and DUAL intraday may retry, DUAL daily still waits; CALM is healthy. Two symbols count, DUAL once.
    static func healthRetryModel() async -> (model: Watchlist, now: Date) {
        let opened = try! Date("2026-12-14T15:20:45Z", strategy: .iso8601)
        let clock = PreviewClock(opened)
        let script = HealthRetryScript()
        let model = Watchlist(file: nil, client: WebClient { try script.reply($0, at: clock.now) }, clock: { clock.now },
                              overnightKeys: { nil }, key: { "fixture" })
        try! model.replace([Position(symbol: "DUAL", shares: 10, cost: 100), Position(symbol: "READY", shares: 10, cost: 100),
                            Position(symbol: "CALM", shares: 5, cost: 90)])
        model.configure(RefreshOptions(minutes: 1, regular: true))
        await model.refresh(authorized: true)
        clock.set(opened + 600)
        script.fail(daily: ["READY"], minute: ["DUAL"])
        await model.refresh(authorized: true)
        clock.set(opened + 645)
        script.fail(daily: ["DUAL"])
        _ = await model.refreshDaily("DUAL", authorized: true)
        script.fail()
        clock.set(opened + 675)
        return (model, opened + 675)
    }
}
