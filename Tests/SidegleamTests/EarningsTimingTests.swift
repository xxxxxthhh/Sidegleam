import Foundation
import Testing
@testable import Sidegleam

struct EarningsTimingTests {
    let release = EarningsMoment(day: "2026-10-22", time: "16:05", zone: "America/New_York")
    let call = EarningsMoment(day: "2026-10-23", time: "09:00", zone: "Asia/Tokyo")

    @Test func callNoticeUsesScheduledZoneAndKeepsRawDatesUnchanged() throws {
        var event = EarningsEvent(symbol: "DEMO", day: release.day, releaseTime: release, callTime: call, updatedAt: .now)
        // 09:00 Tokyo on the 23rd is 20:00 New York on the 22nd.
        #expect(event.callDateNote(chinese: false) == nil)
        event.callTime = EarningsMoment(day: call.day, time: "14:00", zone: call.zone)
        let note = try #require(event.callDateNote(chinese: true))
        #expect(note.contains(release.day) && note.contains(call.day) && note.contains(release.zone))
        #expect(event.day == release.day && event.callTime?.day == call.day)
        event.callTime = EarningsMoment(day: release.day, time: "23:30", zone: "America/Los_Angeles")
        #expect(event.callDateNote(chinese: false)?.contains("2026-10-23") == true)
        event.releaseTime = nil
        #expect(event.callDateNote(chinese: true) == nil)
        event.callTime = call
        #expect(event.callDateNote(chinese: false)?.contains("unverified") == true)
        event.dateStatus = .stale
        #expect(event.callDateNote(chinese: false) == nil)
        event.dateStatus = .estimated
        event.callStatus = .stale
        #expect(event.callDateNote(chinese: true) == nil)
        event.callStatus = .confirmed
        event.callOnly = true
        #expect(event.callDateNote(chinese: false) == nil)
    }

    @Test func localSlotsUseViewerHourWithoutInventingClockTimes() throws {
        let utc = try #require(TimeZone(identifier: "UTC"))
        let singapore = try #require(TimeZone(identifier: "Asia/Singapore"))
        let now = try Date("2026-10-22T12:00:00Z", strategy: .iso8601)
        var event = EarningsEvent(symbol: "ABC", day: release.day, session: .afterClose, updatedAt: now)
        let quote = QuoteHistory(symbol: "ABC", currency: "USD", timezone: release.zone, bars: [], fetchedAt: now)
        let estimated = EarningsPlacement.resolve(event, quote: quote, local: singapore)
        #expect(estimated.slot == .morning && estimated.day == call.day && estimated.clock == nil)
        #expect(!estimated.caption(chinese: false).contains(":"))
        #expect(EarningsPlacement.resolve(event, quote: nil, local: singapore).slot == nil)
        for (time, slot) in [("11:59", EarningsPlacement.Slot.morning), ("12:00", .afternoon), ("17:59", .afternoon), ("18:00", .evening)] {
            event.releaseTime = EarningsMoment(day: event.day, time: time, zone: "UTC")
            let position = EarningsPlacement.resolve(event, quote: nil, local: utc)
            #expect(position.slot == slot && position.clock == time)
        }
        event.callTime = call
        event.callStatus = .stale
        event.releaseTime = nil
        #expect(EarningsPlacement.resolve(event, quote: quote, local: singapore).source == .estimated)
        event.callOnly = true
        #expect(EarningsAlerts.schedule(event, quote: nil, now: now) == nil)
        #expect(EarningsWeek().agenda([event], today: event.day, local: utc).rows.isEmpty)
        event.callStatus = .confirmed
        #expect(EarningsPlacement.resolve(event, quote: nil, local: nil).slot == nil)
        #expect(EarningsPlacement.resolve(event, quote: nil, local: utc).slot == .morning)
    }

    @Test func independentLocalClocksAndCountdown() throws {
        let singapore = try #require(TimeZone(identifier: "Asia/Singapore"))
        #expect(release.local(in: singapore) == "2026-10-23 04:05")
        #expect(call.local(in: singapore) == "2026-10-23 08:00")
        let at = try #require(release.instant)
        #expect(release.remainingMinutes(at: at.addingTimeInterval(-61)) == 2)
        #expect(release.remainingMinutes(at: at) == nil)
        #expect(call.remainingMinutes(at: at) == 235)
        let event = EarningsEvent(symbol: "DEMO", day: release.day, releaseTime: release, callTime: call, updatedAt: at)
        #expect(event.outcome(today: call.day, now: at.addingTimeInterval(-1)) == .upcoming)
        #expect(event.outcome(today: release.day, now: at) == .awaiting)
        #expect(EarningsMath.stats([event], today: release.day, now: at).awaiting == 1)
        #expect(EarningsWeek().buckets([event], today: release.day, now: at).first?.awaiting == 1)
    }

    @Test func independentCertaintyRoundTripAndEdits() throws {
        let at = try #require(release.instant)
        let event = EarningsEvent(symbol: "ABC", day: release.day, dateStatus: .estimated, callStatus: .confirmed,
                                  releaseTime: release, callTime: call, updatedAt: at)
        var draft = EarningsDraft(event: event, zone: EarningsDay.utc)
        let copy = try draft.build(now: at, zone: EarningsDay.utc).get()
        let bytes = try EarningsCodec.encode([copy], now: at)
        let result = try #require(EarningsCodec.decode(bytes).events.first)
        #expect(result.dateStatus == .estimated && result.callStatus == .confirmed)
        draft.date += 86400
        #expect(draft.dateStatus == .unknown && draft.callStatus == .confirmed)
        draft.dateStatus = .confirmed
        draft.callZone = "UTC"
        #expect(draft.dateStatus == .confirmed && draft.callStatus == .unknown)
        draft.callStatus = .confirmed
        draft.symbol = "DEF"
        #expect(draft.dateStatus == .unknown && draft.callStatus == .unknown)
        var invalid = event
        invalid.callTime = nil
        #expect(EarningsCodec.normalized(invalid) == nil)
    }

    @Test func omittedAndCorrectedStatusOnMerge() throws {
        let now = try #require(release.instant)
        let old = EarningsEvent(symbol: "ABC", day: release.day, fiscalPeriod: "Q2", dateStatus: .confirmed,
                                callStatus: .confirmed, callTime: call, updatedAt: now)
        var new = EarningsEvent(symbol: "ABC", day: release.day, source: .imported, updatedAt: now)
        let legacy = try #require(EarningsCodec.decode(EarningsCodec.encode([new], now: now)).events.first)
        #expect(legacy.dateStatus == nil && legacy.callStatus == nil)
        func merged(_ incoming: EarningsEvent) -> EarningsEvent {
            EarningsMath.merge(existing: [old], incoming: [incoming]).events[0]
        }
        #expect(merged(new).dateStatus == .confirmed && merged(new).callStatus == .confirmed)
        new.callTime = EarningsMoment(day: call.day, time: "10:00", zone: call.zone)
        #expect(merged(new).callStatus == nil && merged(new).dateStatus == .confirmed)
        new.fiscalPeriod = "Q3"
        #expect(merged(new).dateStatus == nil)
        new.dateStatus = .estimated
        #expect(merged(new).dateStatus == .estimated)
        let protected = EarningsEvent(symbol: "ABC", day: release.day, dateStatus: .recorded, source: .twelveData, updatedAt: now)
        #expect(!EarningsMath.providerOnly(protected))
    }

    @Test func staleReleaseStaysOutOfCalendarAndRemindersUntilRestored() throws {
        let now = try #require(release.instant) - 3600
        let item = EarningsEvent(symbol: "ABC", day: release.day, session: .afterClose, dateStatus: .stale,
                                 releaseTime: release, updatedAt: now)
        let copy = try #require(EarningsCodec.decode(EarningsCodec.encode([item], now: now)).events.first)
        #expect(copy.staleDate && copy.outcome(today: release.day, now: now) == .stale)
        let stats = EarningsMath.stats([copy], today: release.day, now: now)
        #expect(stats.upcoming == 0 && stats.awaiting == 0 && stats.next == nil)
        #expect(EarningsWeek().agenda([copy], today: release.day, now: now).rows.isEmpty)
        #expect(EarningsAlerts.schedule(copy, quote: nil, now: now) == nil)
        #expect(CompanyContext(events: [copy]).nextReport(item.symbol, today: release.day) == nil)
        let coverage = EarningsScheduleCoverage(symbols: [item.symbol], events: [copy], quotes: [:], today: release.day, now: now)
        #expect(coverage.missing == 1 && coverage.rows.first?.state == .stale)
        var draft = EarningsDraft(event: copy)
        draft.fiscalPeriod = "Q4"
        #expect(draft.dateStatus == .stale)
        var incoming = item
        incoming.dateStatus = nil
        incoming.fiscalPeriod = "Q4"
        #expect(EarningsMath.merge(existing: [copy], incoming: [incoming]).events[0].staleDate)
        incoming.dateStatus = .confirmed
        let restored = EarningsMath.merge(existing: [copy], incoming: [incoming]).events[0]
        #expect(restored.outcome(today: release.day, now: now) == .upcoming)
        #expect(EarningsAlerts.schedule(restored, quote: nil, now: now)?.1 == .release)
    }

    @Test func staleReleaseKeepsIndependentCallOnly() throws {
        let now = try #require(release.instant) - 3600
        var item = EarningsEvent(symbol: "ABC", day: release.day, dateStatus: .stale, callStatus: .confirmed,
                                 releaseTime: release, callTime: call, updatedAt: now)
        let original = EarningsWeek().agenda([item], today: release.day, now: now)
        #expect(original.placements[item.id]?.day == call.day)
        #expect(original.days[1].callsOnly == 1 && original.days[1].upcoming == 0)
        let west = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let local = EarningsWeek().agenda([item], today: release.day, now: now, local: west)
        #expect(local.placements[item.id]?.day == release.day && local.placements[item.id]?.source == .call)
        var alerts = EarningsAlerts(enabled: true)
        alerts.evaluate([item], newlyReported: [], watched: [item.symbol], quotes: [:], now: now)
        #expect(alerts.log.count == 1 && alerts.log.first?.scheduleKind == .call)
        #expect(alerts.log.first?.estimate == call.instant && alerts.log.first?.day == call.day)
        item.callStatus = .stale
        #expect(EarningsCodec.normalized(item) == nil)
    }

    @Test func standaloneCallDoesNotSupplyReportDay() throws {
        let now = try #require(call.instant) - 3600
        var draft = EarningsDraft(symbol: "ABC", today: release.day)
        draft.callDay = call.day
        draft.callZone = call.zone
        draft.callClock = call.time
        draft.callStatus = .confirmed
        let event = try #require(draft.standaloneCall(now: now))
        let data = try EarningsCodec.encode([event], now: now)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try #require(json["events"] as? [[String: Any]])
        #expect(rows[0]["day"] == nil)
        let copy = try #require(EarningsCodec.decode(data, markAs: .imported).events.first)
        #expect(copy.callOnly && copy.callTime == call && copy.callStatus == .confirmed)
        #expect(EarningsDraft(event: copy).standaloneCall(now: now)?.id == event.id)
        let stats = EarningsMath.stats([copy], today: release.day, now: now)
        #expect(stats.next == nil && stats.upcoming == 0 && stats.awaiting == 0)
        #expect(CompanyContext(events: [copy]).nextReport("ABC", today: release.day) == nil)
        let coverage = EarningsScheduleCoverage(symbols: ["ABC"], events: [copy], quotes: [:], today: release.day, now: now, months: ["ABC": "2026-11"])
        #expect(coverage.rows.first?.state == .month && coverage.missing == 1)
        let west = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let agenda = EarningsWeek().agenda([copy], today: release.day, now: now, local: west)
        #expect(agenda.days[0].callsOnly == 1 && agenda.days[0].upcoming == 0)
        #expect(agenda.placements[copy.id]?.day == release.day)
        draft.callClock = "25:00"
        #expect(draft.standaloneCall(now: now) == nil)
    }

    @Test func standaloneAndReportCoexistWithOneCallAlert() throws {
        let now = try #require(call.instant) - 3600
        var event = EarningsEvent(symbol: "ABC", day: call.day, callOnly: true, callTime: call, updatedAt: now)
        let report = EarningsEvent(symbol: "ABC", day: call.day, callTime: call, updatedAt: now)
        #expect(event.id != report.id)
        let combined = EarningsMath.merge(existing: [event], incoming: [report]).events
        #expect(combined.count == 2)
        var alerts = EarningsAlerts(enabled: true)
        alerts.evaluate([event], newlyReported: [], watched: ["ABC"], quotes: [:], now: now)
        alerts.evaluate(combined, newlyReported: [], watched: ["ABC"], quotes: [:], now: now)
        #expect(alerts.log.count == 1 && alerts.log.first?.scheduleKind == .call)
        event.epsActual = 0
        #expect(EarningsCodec.normalized(event) == nil)
        event.epsActual = nil
        event.releaseTime = call
        #expect(EarningsCodec.normalized(event) == nil)
        event.releaseTime = nil
        event.callTime = nil
        #expect(EarningsCodec.normalized(event) == nil)
    }

    @Test func daylightSavingAndInvalidClocks() {
        for (day, time) in [("2026-03-08", "02:30"), ("2026-11-01", "01:30"), ("2026-11-01", "24:00"), ("2026-02-29", "12:00")] {
            #expect(EarningsMoment(day: day, time: time, zone: release.zone).instant == nil)
        }
        #expect(EarningsMoment(day: release.day, time: "09:00", zone: "EST").instant == nil)
        #expect(EarningsMoment(day: "2026-12-01", time: "16:05", zone: release.zone).local(in: EarningsDay.utc) == "2026-12-01 21:05")
    }

    @Test func separateTimesSurviveEditExchangeAndRefresh() throws {
        let at = try #require(release.instant)
        let event = EarningsEvent(symbol: "DEMO", day: release.day, releaseTime: release, callTime: call, source: .twelveData, updatedAt: at)
        var draft = EarningsDraft(event: event)
        let edited = try draft.build(now: at).get()
        let encoded = try EarningsCodec.encode([edited], now: at)
        let copy = try #require(EarningsCodec.decode(encoded).events.first)
        #expect(copy.callTime == call)
        #expect(copy.releaseTime == release)
        #expect(!EarningsMath.providerOnly(event))
        var fetched = event
        fetched.callTime = nil
        fetched.releaseTime = nil
        let merged = EarningsMath.merge(existing: [event], incoming: [fetched]).events.first
        #expect(merged?.releaseTime == release)
        #expect(merged?.callTime == call)
        draft.releaseZone = ""
        #expect(draft.build(now: at) == .failure(.timing))
        draft.releaseClock = ""
        let callOnly = try draft.build(now: at).get()
        #expect(callOnly.releaseTime == nil)
        #expect(callOnly.callTime == call)
        fetched.releaseTime = call
        #expect(EarningsCodec.normalized(fetched) == nil)
    }
}
