import Foundation

/// The four explicit rule kinds. Every rule compares the two most recent daily closes
/// of one symbol, in the quote's own currency.
enum AlertKind: String, Codable, CaseIterable, Hashable, Sendable {
    /// Previous close below the threshold, latest close at or above it.
    case crossesAbove
    /// Previous close above the threshold, latest close at or below it.
    case crossesBelow
    /// Latest close is at least threshold percent above the previous close.
    case dailyGain
    /// Latest close is at least threshold percent below the previous close.
    case dailyLoss

    var isPercent: Bool { self == .dailyGain || self == .dailyLoss }

    func title(_ chinese: Bool) -> String {
        switch self {
        case .crossesAbove: chinese ? "向上突破" : "Crosses above"
        case .crossesBelow: chinese ? "向下跌破" : "Crosses below"
        case .dailyGain: chinese ? "日涨幅达到" : "Daily gain of"
        case .dailyLoss: chinese ? "日跌幅达到" : "Daily loss of"
        }
    }
}

struct AlertRule: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var symbol: String
    var kind: AlertKind
    /// A price in the quote currency for crossings, or a positive percent for daily moves.
    var threshold: Double
    var enabled: Bool

    init(id: UUID = UUID(), symbol: String, kind: AlertKind, threshold: Double, enabled: Bool = true) {
        self.id = id
        self.symbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.kind = kind
        self.threshold = threshold
        self.enabled = enabled
    }

    /// Thresholds must be finite and positive; daily percent is capped at 100.
    static func isValid(kind: AlertKind, threshold: Double) -> Bool {
        guard threshold.isFinite, threshold > 0 else { return false }
        return kind.isPercent ? threshold <= 100 : true
    }

    var isValid: Bool { !symbol.isEmpty && Self.isValid(kind: kind, threshold: threshold) }
}

/// A fired alert. The id is the dedupe key: one event per rule and exchange trading day.
struct AlertEvent: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let ruleID: UUID
    let symbol: String
    let kind: AlertKind
    let threshold: Double
    let previousClose: Double
    let close: Double
    let percent: Double
    let day: String
    let currency: String
    let firedAt: Date
    /// True when quiet hours suppressed the local notification. The event is still logged.
    var quiet: Bool
    var notified: Bool

    static func key(rule: UUID, day: String) -> String { "\(rule.uuidString)|\(day)" }
}

/// Local-time window in which notifications are suppressed. Minutes since local midnight.
/// A window whose start is after its end wraps past midnight (for example 22:00 to 07:00).
struct QuietHours: Codable, Hashable, Sendable {
    var enabled: Bool = false
    var startMinute: Int = 22 * 60
    var endMinute: Int = 7 * 60

    func contains(_ date: Date, calendar: Calendar) -> Bool {
        guard enabled, startMinute != endMinute else { return false }
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        if startMinute < endMinute { return minute >= startMinute && minute < endMinute }
        return minute >= startMinute || minute < endMinute
    }
}

enum AlertSkip: String, Codable, Hashable, Sendable {
    case notHeld, noQuote, tooFewBars, invalidPrice, stale

    func title(_ chinese: Bool) -> String {
        switch self {
        case .notHeld: chinese ? "不在持仓中" : "Not in holdings"
        case .noQuote: chinese ? "暂无行情" : "No quote"
        case .tooFewBars: chinese ? "数据不足两日" : "Fewer than two days of data"
        case .invalidPrice: chinese ? "价格无效" : "Invalid price"
        case .stale: chinese ? "数据过期，未判断" : "Stale data, not checked"
        }
    }
}

struct AlertEvaluation: Sendable {
    var events: [AlertEvent] = []
    var skipped: [UUID: AlertSkip] = [:]
}

/// Pure, deterministic rule evaluation. No clock, storage or notification access.
enum AlertEvaluator {
    /// A quote fetched longer ago than this is stale.
    static let maxFetchAge: TimeInterval = 36 * 3600
    /// The latest bar may lag today's exchange-local date by this many calendar days
    /// (weekend plus a holiday) before it counts as stale.
    static let maxBarLagDays = 4

    static func isStale(_ quote: QuoteHistory, now: Date) -> Bool {
        let age = now.timeIntervalSince(quote.fetchedAt)
        if age > maxFetchAge || age < -3600 { return true }
        guard let last = quote.bars.last, let lag = dayLag(last.day, now: now, timezone: quote.timezone) else {
            return true
        }
        return lag > maxBarLagDays || lag < 0 || !MarketData.confirmedPair(quote, at: now)
    }

    /// Calendar days between day (yyyy-MM-dd) and now, both in the exchange time zone.
    static func dayLag(_ day: String, now: Date, timezone: String) -> Int? {
        guard let zone = TimeZone(identifier: timezone) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let barDate = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { return nil }
        let today = calendar.startOfDay(for: now)
        return calendar.dateComponents([.day], from: barDate, to: today).day
    }

    static func evaluate(rules: [AlertRule], positions: [Position], quotes: [String: QuoteHistory],
                         now: Date, alreadyFired: Set<String>) -> AlertEvaluation {
        let held = Set(positions.map { $0.symbol.uppercased() })
        let byUpper = Dictionary(quotes.map { ($0.key.uppercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
        var result = AlertEvaluation()
        var seen = alreadyFired
        for rule in rules where rule.enabled && rule.isValid {
            guard held.contains(rule.symbol) else { result.skipped[rule.id] = .notHeld; continue }
            guard let quote = byUpper[rule.symbol] else { result.skipped[rule.id] = .noQuote; continue }
            guard quote.bars.count >= 2 else { result.skipped[rule.id] = .tooFewBars; continue }
            let prev = quote.bars[quote.bars.count - 2].close
            let last = quote.bars[quote.bars.count - 1]
            guard prev.isFinite, last.close.isFinite, prev > 0, last.close > 0 else {
                result.skipped[rule.id] = .invalidPrice; continue
            }
            // Stale data is never marked as checked, so recovery on fresh data still fires once.
            guard !isStale(quote, now: now) else { result.skipped[rule.id] = .stale; continue }
            let percent = (last.close - prev) / prev * 100
            let hit: Bool = switch rule.kind {
            case .crossesAbove: prev < rule.threshold && last.close >= rule.threshold
            case .crossesBelow: prev > rule.threshold && last.close <= rule.threshold
            case .dailyGain: percent >= rule.threshold
            case .dailyLoss: -percent >= rule.threshold
            }
            let key = AlertEvent.key(rule: rule.id, day: last.day)
            guard hit, !seen.contains(key) else { continue }
            seen.insert(key)
            result.events.append(AlertEvent(
                id: key, ruleID: rule.id, symbol: rule.symbol, kind: rule.kind, threshold: rule.threshold,
                previousClose: prev, close: last.close, percent: percent, day: last.day,
                currency: quote.currency, firedAt: now, quiet: false, notified: false))
        }
        return result
    }
}

/// Persisted alert state. Version 1.
struct AlertState: Codable, Hashable, Sendable {
    var version = 1
    var rules: [AlertRule] = []
    var log: [AlertEvent] = []
    /// Dedupe keys, kept for longer than the visible log.
    var fired: [String] = []
    var quietHours = QuietHours()
    /// The user turned on local notifications. Permission is requested only when this is switched on.
    var notificationsOn = false

    static let currentVersion = 1
    static let logLimit = 100
    static let firedLimit = 2000

    mutating func record(_ events: [AlertEvent]) {
        log = Array((events.reversed() + log).prefix(Self.logLimit))
        fired = Array((fired + events.map(\.id)).suffix(Self.firedLimit))
    }

    /// Distinguishes a corrupt archive from a well-formed archive written by another version.
    static func decode(_ data: Data) -> AlertArchiveLoad {
        struct Header: Decodable { let version: Int? }
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else { return .corrupt }
        guard let version = header.version else { return .corrupt }
        guard version == currentVersion else { return .unsupportedVersion(version) }
        guard let state = try? JSONDecoder().decode(AlertState.self, from: data) else { return .corrupt }
        return .loaded(state)
    }
}

/// Result of reading the alert archive. Anything other than missing or loaded locks the archive:
/// the store keeps working in memory but never writes over the unreadable file.
enum AlertArchiveLoad: Equatable, Sendable {
    case missing
    case loaded(AlertState)
    case corrupt
    case unsupportedVersion(Int)
    case unreadable(String)
}

enum AlertStorageError: Equatable, Sendable {
    case corrupt
    case unsupportedVersion(Int)
    case unreadable(String)
    case writeFailed(String)

    /// True when the archive on disk must not be overwritten.
    var locksArchive: Bool {
        if case .writeFailed = self { return false }
        return true
    }

    func message(_ chinese: Bool) -> String {
        switch self {
        case .corrupt:
            chinese ? "提醒存档已损坏，未加载也不会被覆盖。本次更改不会保存。"
                : "The alert archive is damaged. It was not loaded and will not be overwritten. Changes are not saved."
        case .unsupportedVersion(let v):
            chinese ? "提醒存档来自不支持的版本（\(v)），未加载也不会被覆盖。本次更改不会保存。"
                : "The alert archive uses unsupported version \(v). It was not loaded and will not be overwritten. Changes are not saved."
        case .unreadable(let detail):
            chinese ? "无法读取提醒存档（\(detail)），不会被覆盖。本次更改不会保存。"
                : "The alert archive could not be read (\(detail)) and will not be overwritten. Changes are not saved."
        case .writeFailed(let detail):
            chinese ? "保存提醒失败：\(detail)" : "Saving alerts failed: \(detail)"
        }
    }
}

/// Where alert state lives. The live store reads or writes its JSON file only after the
/// Personal alerts UI or an evaluation first touches it.
struct AlertPersistence: Sendable {
    let load: @Sendable () -> AlertArchiveLoad
    let save: @Sendable (AlertState) throws -> Void

    static let memory = AlertPersistence(load: { .missing }, save: { _ in })

    static func file(_ url: URL) -> AlertPersistence {
        AlertPersistence(
            load: {
                let data: Data
                do { data = try Data(contentsOf: url) } catch {
                    if !FileManager.default.fileExists(atPath: url.path) { return .missing }
                    let code = (error as NSError).code
                    return .unreadable("\((error as NSError).domain) \(code)")
                }
                return AlertState.decode(data)
            },
            save: { state in
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                let data = try encoder.encode(state)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try data.write(to: url, options: [.atomic])
            })
    }

    static var live: AlertPersistence {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return file(base.appendingPathComponent("Sidegleam", isDirectory: true)
            .appendingPathComponent("PriceAlerts.json"))
    }
}
