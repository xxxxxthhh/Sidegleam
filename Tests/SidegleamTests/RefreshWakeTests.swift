import Foundation
import Testing
@testable import Sidegleam

// Synthetic only: no network, no keychain and no real sleep or NSWorkspace wake. `RefreshWake.signal()` stands in
// for the didWake notification the personal workspace forwards while automatic refresh is on. The Watchlist cases
// drive the same `refresh(authorized:dueOnly:)` the workspace loop calls, so close confirmation and the provider
// cooldown keep their existing schedule; a wake only decides *when* the next due check runs.

private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

@MainActor private final class WakeClock {
    var now: Date
    init(_ stamp: String) { now = at(stamp) }
    func set(_ stamp: String) { now = at(stamp) }
}

@MainActor private final class CheckLog {
    var checks: [Bool] = []
}

/// Polls `condition` on the main actor for up to five seconds of real time.
@MainActor private func until(_ label: String, _ condition: () -> Bool) async {
    var rounds = 0
    while !condition(), rounds < 5000 {
        rounds += 1
        try? await Task.sleep(for: .milliseconds(1))
    }
    #expect(condition(), "\(label)")
}

/// Synthetic Twelve Data daily responses for one Shanghai listing; minute requests are counted and refused.
private actor WakeFeed {
    private var rows: [(String, Double)] = []
    private var scripted: [Int] = []
    private(set) var daily = 0
    private(set) var minutes = 0

    func serve(_ bars: [(String, Double)]) { rows = bars }
    func fail(_ code: Int) { scripted.append(code) }

    func handle(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        let url = try #require(request.url)
        let fields = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func reply(_ text: String, _ code: Int = 200) -> (Data, HTTPURLResponse) {
            (Data(text.utf8), HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: ["Retry-After": "300"])!)
        }
        if fields.first(where: { $0.name == "interval" })?.value == "1min" {
            minutes += 1
            return reply("", 503)
        }
        daily += 1
        if !scripted.isEmpty { return reply("", scripted.removeFirst()) }
        let values = rows.sorted { $0.0 > $1.0 }.map { #"{"datetime":"\#($0.0)","close":"\#($0.1)"}"# }.joined(separator: ",")
        let meta = #"{"symbol":"600000","currency":"CNY","exchange_timezone":"Asia/Shanghai","type":"Common Stock"}"#
        return reply(#"{"status":"ok","meta":\#(meta),"values":[\#(values)]}"#)
    }
}

private let march: [(String, Double)] = [("2026-03-06", 10.0), ("2026-03-09", 10.1)]
private let intraday = march + [("2026-03-10", 10.2)]
private let settled = march + [("2026-03-10", 10.5)]

@MainActor private func watchlist(_ feed: WakeFeed, _ clock: WakeClock) throws -> Watchlist {
    let list = Watchlist(file: nil, client: WebClient { try await feed.handle($0) }, clock: { clock.now },
                         overnightKeys: { Issue.record("overnight credentials read"); return nil },
                         key: { "fixture" })
    try list.replace([Position(symbol: "600000", shares: 100)])
    list.configure(RefreshOptions(minutes: 1))
    return list
}

@MainActor struct RefreshWakeTests {
    @Test func cancellingOldLoopDoesNotClearReplacementWait() async {
        let wake = RefreshWake()
        let log = CheckLog()
        let old = Task { await wake.repeatChecks(interval: .seconds(600)) { _ in true } }
        await until("original wait") { wake.waiting }
        old.cancel()
        // Restart immediately, before the cancelled loop has finished unwinding.
        let replacement = Task {
            await wake.repeatChecks(interval: .seconds(600)) { dueOnly in
                log.checks.append(dueOnly)
                return true
            }
        }
        await old.value
        await until("replacement wait") { log.checks == [false] && wake.waiting }
        wake.signal()
        await until("replacement due check") { log.checks == [false, true] && wake.waiting }
        replacement.cancel()
        await replacement.value
        #expect(!wake.waiting)
    }

    @Test func cancellingTheWaitThrowsAndCancelsItsSleep() async {
        let wake = RefreshWake()
        let waiter = Task { try await wake.wait(for: .seconds(600)) }
        await until("sleeping") { wake.waiting }
        waiter.cancel()
        await #expect(throws: CancellationError.self) { try await waiter.value }
        #expect(!wake.waiting)
    }

    @Test func wakesDuringACheckRunOneFollowUpAndNoReplay() async {
        let wake = RefreshWake()
        let log = CheckLog()
        let loop = Task {
            await wake.repeatChecks(interval: .seconds(600)) { dueOnly in
                log.checks.append(dueOnly)
                if log.checks.count == 1 { wake.signal(); wake.signal(); wake.signal() }
                return true
            }
        }
        await until("follow-up then full wait") { log.checks.count == 2 && wake.waiting }
        #expect(log.checks == [false, true])
        loop.cancel()
        await loop.value
        #expect(log.checks == [false, true])
        #expect(!wake.waiting)
    }

    @Test func wakeDuringTheWaitRunsTheNextDueCheckNow() async {
        let wake = RefreshWake()
        let log = CheckLog()
        let loop = Task {
            await wake.repeatChecks(interval: .seconds(600)) { dueOnly in
                log.checks.append(dueOnly)
                return true
            }
        }
        await until("first wait") { log.checks.count == 1 && wake.waiting }
        wake.signal()
        await until("woken check, then a fresh wait") { log.checks.count == 2 && wake.waiting }
        #expect(log.checks == [false, true])
        loop.cancel()
        await loop.value
    }

    @Test func aCheckConsumesWakesReceivedBeforeIt() async {
        // Task.sleep keeps counting through system sleep, so the wait may already be over when the wake arrives.
        // That wake belongs to the check now starting, never to a second one.
        let wake = RefreshWake()
        let log = CheckLog()
        wake.signal()
        let loop = Task {
            await wake.repeatChecks(interval: .seconds(600)) { dueOnly in
                log.checks.append(dueOnly)
                return true
            }
        }
        await until("one check, then a full wait") { log.checks.count == 1 && wake.waiting }
        loop.cancel()
        await loop.value
        #expect(log.checks == [false])
    }

    @Test func stoppingEndsTheLoopAndARestartBeginsWithAFullCheck() async {
        let wake = RefreshWake()
        let log = CheckLog()
        let first = Task {
            await wake.repeatChecks(interval: .seconds(600)) { dueOnly in
                log.checks.append(dueOnly)
                return true
            }
        }
        await until("waiting") { wake.waiting }
        first.cancel()
        await first.value
        #expect(!wake.waiting && log.checks == [false])
        // A check that declines to continue (automatic switched off, key missing) ends without waiting.
        let declined = Task {
            await wake.repeatChecks(interval: .seconds(600)) { dueOnly in
                log.checks.append(dueOnly)
                return false
            }
        }
        await declined.value
        #expect(!wake.waiting && log.checks == [false, false])
    }

    @Test func wakeKeepsTheCloseConfirmationSchedule() async throws {
        let feed = WakeFeed()
        await feed.serve(intraday)
        let clock = WakeClock("2026-03-10T06:59:00Z")
        let list = try watchlist(feed, clock)
        let wake = RefreshWake()
        let log = CheckLog()
        let loop = Task {
            await wake.repeatChecks(interval: .seconds(600)) { dueOnly in
                log.checks.append(dueOnly)
                // The first full round is still running when the wake arrives.
                await list.refresh(authorized: true, dueOnly: dueOnly) { if log.checks.count == 1 { wake.signal() } }
                return true
            }
        }
        await until("full round, one follow-up") { log.checks.count == 2 && wake.waiting }
        // The follow-up due check finds nothing due yet and sends nothing.
        #expect(await feed.daily == 1)
        #expect(list.deadline(for: "600000", visible: true, at: clock.now) > clock.now)

        // Asleep through the close: waking at 15:01 fetches the confirmation once, in the same loop.
        await feed.serve(settled)
        clock.set("2026-03-10T07:01:00Z")
        wake.signal()
        await until("close check") { log.checks.count == 3 && wake.waiting }
        #expect(await feed.daily == 2)
        #expect(list.quotes["600000"]?.bars.last?.close == 10.5)

        // Another wake after the confirmation: nothing due, no repeat, ordinary closed cadence.
        clock.set("2026-03-10T07:01:30Z")
        wake.signal()
        await until("settled check") { log.checks.count == 4 && wake.waiting }
        #expect(await feed.daily == 2)
        #expect(await feed.minutes == 0)
        #expect(list.deadline(for: "600000", visible: true, at: clock.now) == at("2026-03-10T07:31:00Z"))
        #expect(log.checks == [false, true, true, true])
        loop.cancel()
        await loop.value
    }

    @Test func wakeKeepsTheProviderCooldown() async throws {
        let feed = WakeFeed()
        await feed.serve(intraday)
        let clock = WakeClock("2026-03-10T02:00:00Z")
        let list = try watchlist(feed, clock)
        let wake = RefreshWake()
        let log = CheckLog()
        let loop = Task {
            await wake.repeatChecks(interval: .seconds(600)) { dueOnly in
                log.checks.append(dueOnly)
                await list.refresh(authorized: true, dueOnly: dueOnly)
                return true
            }
        }
        await until("full round") { log.checks.count == 1 && wake.waiting }
        #expect(await feed.daily == 1)

        // Due again; the provider answers 429 with Retry-After 300.
        clock.now = list.deadline(for: "600000", visible: true, at: clock.now)
        await feed.fail(429)
        wake.signal()
        await until("limited check") { log.checks.count == 2 && wake.waiting }
        #expect(await feed.daily == 2)
        #expect(list.status == .rateLimited)
        let retry = try #require(list.retryAfter)
        #expect(retry == clock.now.addingTimeInterval(300))

        // A wake inside the cooldown sends nothing.
        clock.now = retry.addingTimeInterval(-1)
        wake.signal()
        await until("cooldown check") { log.checks.count == 3 && wake.waiting }
        #expect(await feed.daily == 2)
        #expect(list.status == .rateLimited)

        // Once it ends, the next wake requests again, once.
        clock.now = retry
        wake.signal()
        await until("recovered check") { log.checks.count == 4 && wake.waiting }
        #expect(await feed.daily == 3)
        #expect(log.checks == [false, true, true, true])
        loop.cancel()
        await loop.value
    }
}
