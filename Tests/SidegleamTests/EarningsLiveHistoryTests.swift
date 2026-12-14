import Foundation
import Testing
@testable import Sidegleam

@MainActor struct EarningsLiveHistoryTests {
    let fixture = EarningsAfterHoursHistoryTests()
    typealias Window = EarningsAfterHoursHistory
    @Test(arguments: ["full", "earlier", "partial", "throttle", "stop", "sparse"])
    func tracking(_ mode: String) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = EarningsStore(fileURL: folder.appending(path: "events.json"))
        store.load()
        let clock = EarningsHistoryRetryTests.Clock(fixture.instant("16:15"))
        let event = EarningsEvent(symbol: fixture.symbol, day: fixture.day,
                                  reportedTime: EarningsMoment(day: fixture.day, time: "16:12", zone: fixture.zone),
                                  epsActual: 1, updatedAt: clock.now)
        #expect(store.save(edited: event, replacing: nil, now: clock.now))
        let history = QuoteHistory(symbol: fixture.symbol, currency: "USD", timezone: fixture.zone,
                                   bars: [DailyPrice(day: fixture.day, close: 100)], fetchedAt: clock.now)
        #expect(Window(event, history: history, now: fixture.instant("16:19"), tracking: true) == nil)
        clock.now = fixture.instant("16:20")
        let item = try #require(Window(event, history: history, now: clock.now, tracking: true))
        #expect(Window(event, history: history, now: clock.now) == nil)
        let early = try fixture.data([("20:10", "99"), ("20:15", "101"), ("20:20", "111"), ("23:55", "125")])
        let closing = try fixture.data([(mode == "earlier" ? "20:15" : mode == "partial" ? "23:30" : "23:55", "106")])
        let empty = try fixture.data([])
        let web = WebClient { request in
            let url = request.url!
            let range = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "end_date" }?.value
            let final = range == "2026-10-16T00:00:00"
            let first = range == "2026-10-15T20:20:00"
            let data = final ? closing : (mode == "sparse" && first ? empty : early)
            return (data, HTTPURLResponse(url: url, statusCode: mode == "throttle" ? 429 : 200, httpVersion: nil, headerFields: nil)!)
        }
        let retry = EarningsHistoryRetry(current: { _ in history }, allowed: { true }, readKey: { "test" }, clock: { clock.now }, liveClient: web)
        retry.track(item, store: store)
        await retry.tick(clock.now)?.value
        #expect(store.historyArchive.count == 0)
        if mode == "throttle" { #expect(retry.reason == .failed); return }
        #expect(retry.provisional?.price == (mode == "sparse" ? nil : 101))
        if mode == "stop" { retry.stop(); #expect(retry.provisional == nil && retry.window == nil); return }
        clock.now += 899
        #expect(retry.tick(clock.now) == nil)
        clock.now += 1
        await retry.tick(clock.now)?.value
        #expect(retry.provisional?.price == 111)
        let live = EarningsPriceDisplay.resolve(event, history: history, quote: nil, archive: store.historyArchive, retry: retry, now: clock.now)
        #expect(live.source == .tracking && live.label(chinese: true) == "盘后暂报 +11.0%")
        let delayed = EarningsPriceDisplay.resolve(event, history: history, quote: nil, archive: store.historyArchive, retry: retry, now: item.end + 60)
        #expect(delayed.waiting && delayed.headline.kind == .lagging && delayed.headline.change == nil)
        clock.now = item.end + 599
        #expect(retry.tick(clock.now) == nil)
        #expect(retry.next == item.end + 600 && store.historyArchive.count == 0)
        clock.now += 1
        await retry.tick(clock.now)?.value
        #expect(retry.attempts == 3 && retry.window == nil)
        if mode == "earlier" {
            #expect(retry.reason == .unconfirmed && store.historyArchive.count == 0)
        } else {
            #expect(retry.reason == (mode == "partial" ? .partial : .complete))
            #expect(store.historyArchive.reading(item)?.price == 106)
        }
    }
}
