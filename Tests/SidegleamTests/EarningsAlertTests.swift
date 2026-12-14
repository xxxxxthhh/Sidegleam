import Foundation
import Testing
@testable import Sidegleam

@MainActor struct EarningsAlertTests {
    private let now = ISO8601DateFormatter().date(from: "2026-03-08T12:00:00Z")!
    private let positions = [Position(symbol: "ABC", shares: 1)]
    private var quotes: [String: QuoteHistory] {
        ["ABC": QuoteHistory(symbol: "ABC", currency: "USD", timezone: "America/New_York", bars: [], fetchedAt: now)]
    }
    private var event: EarningsEvent { EarningsEvent(symbol: "ABC", day: "2026-03-09", session: .beforeOpen, updatedAt: now) }

    @Test func exchangeTimeAndHalfOpenWindow() throws {
        var row = event
        var alerts = EarningsAlerts(enabled: true)
        func check(_ time: Date) { alerts.evaluate([row], newlyReported: [], watched: ["ABC"], quotes: quotes, now: time) }
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        #expect(EarningsPlacement.resolve(row, quote: quotes[row.symbol], local: zone).instant == now + 86400)
        row.day = "2026-03-06"
        #expect(EarningsPlacement.resolve(row, quote: quotes[row.symbol], local: zone).instant == now - 2 * 86400 + 3600)
        row = event
        check(now - 1)
        check(now + 86400)
        #expect(alerts.log.isEmpty)
        check(now)
        check(now + 1)
        #expect(alerts.log.count == 1)
        row.session = .afterClose
        check(now + 9 * 3600)
        #expect(alerts.log.first?.estimate == now + 86400 + 30600)
        #expect(alerts.log.count == 2)
    }

    @Test func exactThenCallAndReceiptWithoutQuotes() throws {
        var row = event
        row.day = "2026-03-08"
        row.releaseTime = EarningsMoment(day: row.day, time: "13:00", zone: "UTC")
        row.callTime = EarningsMoment(day: "2026-03-09", time: "09:00", zone: "Asia/Tokyo")
        var alerts = EarningsAlerts(enabled: true)
        func check(_ time: Date) { alerts.evaluate([row], newlyReported: [row.id], watched: ["ABC"], quotes: [:], now: time) }
        check(now)
        #expect(alerts.log.map(\.scheduleKind) == [.release])
        #expect(alerts.log.first?.estimate == now + 3600)
        check(now + 3600)
        #expect(alerts.log.first?.scheduleKind == .call)
        #expect(alerts.log.first?.estimate == now + 43200)
        row.epsActual = 0
        check(now + 3601)
        check(now + 3602)
        #expect(alerts.log.map(\.scheduleKind) == [nil, .call, .release])
        let copy = try JSONDecoder().decode(EarningsAlerts.self, from: JSONEncoder().encode(alerts))
        #expect(copy == alerts)
    }

    @Test func callAlertFollowsAttachmentButRejectsAmbiguousOrRescheduledCalls() throws {
        let moment = EarningsMoment(day: "2026-03-09", time: "09:00", zone: "UTC")
        let call = EarningsEvent(symbol: "ABC", day: moment.day, callOnly: true, callTime: moment, updatedAt: now)
        var alerts = EarningsAlerts(enabled: true)
        alerts.evaluate([call], newlyReported: [], watched: [call.symbol], quotes: [:], now: now)
        let alert = try #require(alerts.log.first)
        var report = event
        report.day = "2026-03-08"
        report.epsActual = 0
        let linked = try #require(EarningsCallLink(call, report)).merged
        func target(_ rows: [EarningsEvent]) -> String? { alert.calendarDestination(in: rows, quote: nil) }
        #expect(alert.actionLabel(chinese: true) == "查看电话会议")
        #expect(target([linked, call]) == call.id)
        #expect(target([linked]) == linked.id)
        var other = linked
        other.day = "2026-03-07"
        #expect(target([linked, other]) == nil)
        other.symbol = "ABC:TSX"
        #expect(target([other]) == nil)
        other = linked
        other.callTime = EarningsMoment(day: moment.day, time: "09:01", zone: moment.zone)
        #expect(target([other]) == nil)
        other.callTime = nil
        other.releaseTime = moment
        #expect(target([other]) == nil)
        other = linked
        other.source = .sample
        #expect(target([other]) == nil)
    }

    @Test func estimatedReleaseNeedsItsOriginalInstantAndExplicitTimeCannotDowngrade() throws {
        var row = event
        var alerts = EarningsAlerts(enabled: true)
        alerts.evaluate([row], newlyReported: [], watched: [row.symbol], quotes: quotes, now: now)
        let alert = try #require(alerts.log.first)
        let history = quotes[row.symbol]
        #expect(alert.actionLabel(chinese: false) == "Open release schedule")
        #expect(alert.calendarDestination(in: [row], quote: history) == row.id)
        #expect(alert.calendarDestination(in: [row], quote: nil) == nil)
        row.session = .afterClose
        #expect(alert.calendarDestination(in: [row], quote: history) == nil)
        row.releaseTime = EarningsMoment(day: row.day, time: "08:00", zone: "America/New_York")
        #expect(alert.calendarDestination(in: [row], quote: nil) == row.id)
        var explicit = alert
        explicit.timing = .release
        row.epsActual = 1
        #expect(explicit.calendarDestination(in: [row], quote: nil) == row.id)
        row.dateStatus = .stale
        #expect(explicit.calendarDestination(in: [row], quote: history) == nil)
        row.dateStatus = nil
        row.session = .beforeOpen
        row.releaseTime = nil
        #expect(explicit.calendarDestination(in: [row], quote: history) == nil)
    }

    @Test func legacyEstimateAndExactTimeShareKey() throws {
        let legacy = EarningsAlert(id: "old", symbol: "ABC", day: event.day, time: now, estimate: now + 86400)
        let decoded = try JSONDecoder().decode(EarningsAlert.self, from: JSONEncoder().encode(legacy))
        #expect(decoded.scheduleKind == .estimated)
        var row = event
        var alerts = EarningsAlerts(enabled: true)
        alerts.evaluate([row], newlyReported: [], watched: ["ABC"], quotes: quotes, now: now)
        row.releaseTime = EarningsMoment(day: row.day, time: "08:00", zone: "America/New_York")
        alerts.evaluate([row], newlyReported: [], watched: ["ABC"], quotes: [:], now: now)
        #expect(alerts.log.count == 1)
        row.releaseTime = EarningsMoment(day: row.day, time: "07:30", zone: "America/New_York")
        alerts.evaluate([row], newlyReported: [], watched: ["ABC"], quotes: [:], now: now)
        #expect(alerts.log.count == 2)
        #expect(alerts.log.first?.scheduleKind == .release)
    }

    @Test func reportedCallSurvivesScheduleReloadAndDoesNotReplayResult() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var row = event
        row.day = "2026-03-07"
        row.epsActual = 0
        row.callTime = EarningsMoment(day: "2026-03-09", time: "12:00", zone: "UTC")
        try EarningsCodec.encode([row], now: now).write(to: file)
        let alerts = PriceAlertStore(persistence: .memory, notifier: .none, calendar: .current)
        alerts.setEarningsAlerts(true)
        alerts.loadEarningsSchedule(file: file)
        alerts.checkEarnings(positions: positions, quotes: [:], now: now - 1)
        alerts.checkEarnings(positions: [], quotes: [:], now: now)
        #expect(alerts.state.earnings.log.isEmpty)
        alerts.checkEarnings(positions: positions, quotes: [:], now: now)
        alerts.checkEarnings(positions: positions, quotes: [:], now: now + 1)
        #expect(alerts.state.earnings.log.map(\.scheduleKind) == [.call])
        #expect(alerts.delivery == nil)
        #expect(EarningsAlerts.schedule(row, quote: nil, now: now + 86400) == nil)
    }

    @Test func actualClockOverridesRecentCalendarDatesAndWriteTime() throws {
        var row = event
        row.day = "2026-03-08"
        row.reportedTime = EarningsMoment(day: row.day, time: "08:00", zone: "America/New_York")
        row.epsActual = 0
        #expect(row.reportedTime?.instant == now)
        func log(_ delta: TimeInterval) -> [EarningsAlert] {
            var alerts = EarningsAlerts(enabled: true)
            alerts.evaluate([row], newlyReported: [row.id], watched: [row.symbol], quotes: quotes, now: now + delta)
            return alerts.log
        }
        #expect(log(-1).isEmpty)
        #expect(log(0).first?.publishedAt == now)
        #expect(log(86399).first?.time == now + 86399)
        #expect(log(86400).isEmpty)
        #expect(log(86401).isEmpty)
        row.day = "2026-02-28"
        #expect(log(60).count == 1)
        row.source = .sample
        #expect(log(60).isEmpty)
    }

    @Test func openReportPrefersOriginalDayAndFollowsOnlyUniqueCorrectedPublication() throws {
        var row = event
        row.day = "2026-03-08"
        row.reportedTime = EarningsMoment(day: row.day, time: "12:00", zone: "UTC")
        row.fiscalPeriod = "Q1 FY2026"
        row.epsActual = 0
        var alerts = EarningsAlerts(enabled: true)
        alerts.evaluate([row], newlyReported: [], watched: [row.symbol], quotes: [:], now: now)
        let alert = try #require(alerts.log.first)
        var corrected = row
        corrected.day = "2026-03-07"
        corrected.fiscalPeriod = "1Q2026"
        var other = corrected
        other.day = "2026-03-06"
        #expect(alert.reportDestination(in: [corrected, row]) == row.id)
        #expect(alert.reportDestination(in: [corrected, other]) == nil)
        other.symbol = "ABC:TSX"
        #expect(alert.reportDestination(in: [other, corrected]) == corrected.id)
        #expect(alert.reportDestination(in: [other]) == nil)
        corrected.fiscalPeriod = "Q2 FY2026"
        #expect(alert.reportDestination(in: [corrected]) == nil)
        corrected.fiscalPeriod = "Q1"
        #expect(alert.reportDestination(in: [corrected]) == nil)
        row.reportedTime = EarningsMoment(day: row.day, time: "11:00", zone: "UTC")
        #expect(alert.reportDestination(in: [row]) == nil)
        #expect(alert.reportDestination(in: []) == nil)
    }

    @Test func localReceiptRequiresExactDayAndNeverOpensScheduleOrSample() {
        var row = event
        row.revenueActual = 0
        let receipt = EarningsAlert(id: "result|" + row.id, symbol: row.symbol, day: row.day, time: now, estimate: nil)
        let scheduled = EarningsAlert(id: "scheduled", symbol: row.symbol, day: row.day, time: now, estimate: now + 60)
        #expect(receipt.reportDestination(in: [row]) == row.id)
        #expect(scheduled.reportDestination(in: [row]) == nil)
        row.source = .sample
        #expect(receipt.reportDestination(in: [row]) == nil)
        row.source = .manual
        row.revenueActual = nil
        #expect(receipt.reportDestination(in: [row]) == nil)
        row.revenueActual = 0
        row.day = "2026-03-08"
        #expect(receipt.reportDestination(in: [row]) == nil)
    }

    @Test func savedResultCapturesPeriodAndIndependentVerdictsWithoutAmounts() throws {
        var row = event
        row.day = "2026-03-08"
        row.reportedTime = EarningsMoment(day: row.day, time: "12:00", zone: "UTC")
        row.fiscalPeriod = "Q1 2026"
        row.source = .imported
        row.epsActual = 0
        row.revenueActual = 450000000
        row.revenueEstimate = 500000000
        row.consensus = [EarningsConsensusSnapshot(takenAt: now - 1, epsEstimate: -0.05, epsCurrency: "USD")]
        var alerts = EarningsAlerts(enabled: true)
        alerts.evaluate([row], newlyReported: [], watched: [row.symbol], quotes: [:], now: now)
        let snapshot = try #require(alerts.log.first?.result)
        #expect(snapshot.period == row.fiscalPeriod && snapshot.source == .imported)
        #expect(snapshot.comparison(true) == "EPS 超预期（快照） · 营收 不及预期")
        #expect(snapshot.comparison(false) == "EPS Beat (snapshot) · Revenue Miss")
        let bytes = try JSONEncoder().encode(alerts)
        #expect(!String(decoding: bytes, as: UTF8.self).contains("450000000"))
        var reopened = try JSONDecoder().decode(EarningsAlerts.self, from: bytes)
        row.epsActual = -1
        row.revenueActual = 600000000
        reopened.evaluate([row], newlyReported: [], watched: [row.symbol], quotes: [:], now: now + 1)
        #expect(reopened.log == alerts.log)
    }

    @Test func revenueOnlyAlertAndOlderReceiptsDoNotInventVerdicts() throws {
        var row = event
        row.day = "2026-03-08"
        row.revenueActual = 0
        var alerts = EarningsAlerts(enabled: true)
        alerts.evaluate([row], newlyReported: [row.id], watched: [row.symbol], quotes: quotes, now: now)
        let snapshot = try #require(alerts.log.first?.result)
        #expect(snapshot.eps == nil && snapshot.comparison(false) == "Revenue No estimate")
        let legacy = EarningsAlert(id: "old", symbol: row.symbol, day: row.day, time: now, estimate: nil)
        let decoded = try JSONDecoder().decode(EarningsAlert.self, from: JSONEncoder().encode(legacy))
        #expect(decoded.result == nil)
    }

    @Test func legacyPublicationSpellingSurvivesDateCorrectionsAndRestart() throws {
        let publication = EarningsMoment(day: "2026-03-08", time: "11:00", zone: "UTC")
        let epoch = Int(try #require(publication.instant).timeIntervalSince1970)
        let original = "published|ABC|\(epoch)|Q1 FY2026"
        var alerts = EarningsAlerts(enabled: true, seen: ["result|ABC|2026-03-08", original])
        var row = event
        row.epsActual = 0
        row.reportedTime = publication
        for (index, period) in ["1Q2026", "2026-Q1", "q1 fy2026"].enumerated() {
            alerts = try JSONDecoder().decode(EarningsAlerts.self, from: JSONEncoder().encode(alerts))
            row.day = "2026-03-0" + String(7 - index)
            row.fiscalPeriod = period
            alerts.evaluate([row], newlyReported: [], watched: [row.symbol], quotes: [:], now: now)
            #expect(alerts.log.isEmpty)
            #expect(alerts.seen.filter { $0.hasPrefix("published|") } == [original])
            #expect(alerts.seen.contains("result|" + row.id))
        }
    }

    @Test func publicationKeysKeepYearsListingsAndFreeTextDistinct() {
        var alerts = EarningsAlerts(enabled: true)
        var row = event
        row.reportedTime = EarningsMoment(day: "2026-03-08", time: "11:00", zone: "UTC")
        row.revenueActual = 0
        let periods = ["1Q2026", "Q1 FY2026", "Q1 2025", "Q2 2026", "Q1", "1Q", "Q1|guidance", "Q1|final"]
        var rows: [EarningsEvent] = []
        for (index, period) in periods.enumerated() {
            row.day = "2026-03-0" + String(index + 1)
            row.fiscalPeriod = period
            rows.append(row)
        }
        row.symbol = "ABC:TSX"
        row.fiscalPeriod = "Q1 2026"
        rows.append(row)
        alerts.evaluate(rows, newlyReported: [], watched: ["ABC", "ABC:TSX"], quotes: [:], now: now)
        #expect(alerts.log.map(\.day) == ["2026-03-01", "2026-03-03", "2026-03-04", "2026-03-05", "2026-03-07", "2026-03-08", "2026-03-08"])
        #expect(alerts.log.last?.symbol == "ABC:TSX")
        let unchanged = alerts
        alerts.evaluate(rows, newlyReported: [], watched: ["ABC", "ABC:TSX"], quotes: [:], now: now)
        #expect(alerts == unchanged)
    }

    @Test func oldReceiptAndCorrectedDateDoNotReplayPublication() {
        var row = event
        row.day = "2026-03-08"
        row.revenueActual = 0
        row.fiscalPeriod = "Q1 2026"
        var alerts = EarningsAlerts(enabled: true)
        alerts.evaluate([row], newlyReported: [row.id], watched: [row.symbol], quotes: quotes, now: now)
        #expect(alerts.log.first?.publishedAt == nil)
        row.reportedTime = EarningsMoment(day: row.day, time: "12:00", zone: "UTC")
        alerts.evaluate([row], newlyReported: [], watched: [row.symbol], quotes: [:], now: now)
        row.day = "2026-03-07"
        alerts.evaluate([row], newlyReported: [], watched: [row.symbol], quotes: [:], now: now)
        #expect(alerts.log.count == 1)
        row.day = "2026-03-06"
        row.fiscalPeriod = "Q4 2025"
        alerts.evaluate([row], newlyReported: [], watched: [row.symbol], quotes: [:], now: now)
        #expect(alerts.log.count == 2)
    }

    @Test func reloadChecksPublicationOnceAcrossPauseClearAndRestart() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "earnings.json")
        var row = event
        row.reportedTime = EarningsMoment(day: "2026-03-08", time: "11:00", zone: "UTC")
        row.epsActual = 0
        try EarningsCodec.encode([row], now: now).write(to: file)
        func open() -> PriceAlertStore {
            let store = PriceAlertStore(persistence: .file(dir.appending(path: "alerts.json")), notifier: .none, calendar: .current)
            store.setEarningsAlerts(true)
            store.loadEarningsSchedule(file: file)
            return store
        }
        var store = open()
        store.setPaused(true)
        store.checkEarnings(positions: positions, quotes: [:], now: now)
        store.setPaused(false)
        store.checkEarnings(positions: [], quotes: [:], now: now)
        #expect(!store.hasUnread)
        store.checkEarnings(positions: positions, quotes: [:], now: now)
        #expect(store.hasUnread)
        #expect(store.delivery == nil)
        store = open()
        #expect(store.state.earnings.log.first?.publishedAt == now - 3600)
        store.clearLog()
        store = open()
        store.checkEarnings(positions: positions, quotes: [:], now: now + 1)
        #expect(store.state.earnings.log.isEmpty)
    }

    @Test func noGuessedTimesOrOldImports() {
        var alerts = EarningsAlerts(enabled: true)
        var row = event
        alerts.evaluate([row], newlyReported: [], watched: ["ABC"], quotes: [:], now: now)
        for session in [EarningsSession.unknown, .duringMarket] {
            row.session = session
            alerts.evaluate([row], newlyReported: [], watched: ["ABC"], quotes: quotes, now: now)
        }
        row = event
        row.source = .sample
        alerts.evaluate([row], newlyReported: [], watched: ["ABC"], quotes: quotes, now: now)
        row = event
        row.epsActual = 0
        for day in ["2026-03-09", "2026-03-06"] {
            row.day = day
            alerts.evaluate([row], newlyReported: [row.id], watched: ["ABC"], quotes: quotes, now: now)
        }
        #expect(alerts.log.isEmpty)
        row.day = "2026-03-07"
        alerts.evaluate([row], newlyReported: [row.id], watched: ["ABC"], quotes: quotes, now: now)
        #expect(alerts.log.count == 1)
        #expect(alerts.log.first?.estimate == nil)
    }

    @Test func onlySuccessfulNewResultsTriggerAndRestartDoesNotReplay() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "earnings.json")
        func open() -> PriceAlertStore {
            PriceAlertStore(persistence: .file(dir.appending(path: "alerts.json")), notifier: .none, calendar: .current)
        }
        var alerts = open()
        alerts.setEarningsAlerts(true)
        var receipts: [Set<String>] = []
        func calendar(_ url: URL) -> EarningsStore {
            EarningsStore(fileURL: url) { rows, ids in
                receipts.append(ids)
                alerts.checkEarnings(saved: rows, newlyReported: ids, positions: positions, quotes: quotes, now: now)
            }
        }
        var row = event
        row.day = "2026-03-08"
        row.revenueActual = 0
        let blocked = calendar(file.appending(path: "child"))
        try Data("bad".utf8).write(to: file)
        _ = blocked.save(edited: row, replacing: nil, now: now)
        #expect(blocked.storageFailed)
        #expect(receipts.isEmpty)
        alerts.loadEarningsSchedule(file: file)
        #expect(try Data(contentsOf: file) == Data("bad".utf8))
        try EarningsCodec.encode([], now: now).write(to: file)
        let store = calendar(file)
        store.load()
        #expect(store.save(edited: row, replacing: nil, now: now))
        #expect(receipts == [[row.id]])
        #expect(alerts.hasUnread)
        #expect(alerts.delivery == nil)
        alerts.clearLog()
        alerts = open()
        alerts.loadIfNeeded()
        let reopened = calendar(file)
        reopened.load()
        row.epsActual = 3
        #expect(reopened.save(edited: row, replacing: row.id, now: now))
        #expect(receipts.last?.isEmpty == true)
        let originalID = row.id
        row.day = "2026-03-07"
        #expect(reopened.save(edited: row, replacing: originalID, now: now))
        #expect(receipts.last?.isEmpty == true)
        #expect(alerts.state.earnings.log.isEmpty)
        #expect(alerts.state.earnings.seen.count == 1)
    }
}
