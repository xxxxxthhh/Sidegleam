import SwiftUI

/// A supplied local wall time, never guessed from the market session.
struct EarningsMoment: Codable, Hashable, Sendable {
    let day: String
    let time: String
    let zone: String

    var instant: Date? {
        guard let base = EarningsDay.date(day), time.utf8.count == 5,
              time.range(of: #"^([01][0-9]|2[0-3]):[0-5][0-9]$"#, options: .regularExpression) != nil,
              let hour = Int(time.prefix(2)), let minute = Int(time.suffix(2)),
              zone == "UTC" || (zone.contains("/") && Self.zones.contains(zone)),
              let tz = TimeZone(identifier: zone) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        var parts = EarningsDay.calendar.dateComponents([.year, .month, .day], from: base)
        parts.hour = hour
        parts.minute = minute
        parts.second = 0
        let start = base.addingTimeInterval(-86400)
        // A skipped minute has no strict match. A repeated minute has two possible instants.
        guard let first = cal.nextDate(after: start, matching: parts, matchingPolicy: .strict, repeatedTimePolicy: .first),
              first == cal.nextDate(after: start, matching: parts, matchingPolicy: .strict, repeatedTimePolicy: .last)
        else { return nil }
        return first
    }

    private static let zones = Set(TimeZone.knownTimeZoneIdentifiers)

    func local(in destination: TimeZone) -> String? {
        guard let instant else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = destination
        let clock = calendar.dateComponents([.hour, .minute], from: instant)
        return EarningsDay.string(instant, in: destination) + String(format: " %02d:%02d", clock.hour ?? 0, clock.minute ?? 0)
    }

    func remainingMinutes(at now: Date) -> Int? {
        guard let instant, instant > now else { return nil }
        return Int(ceil(instant.timeIntervalSince(now) / 60))
    }
}

extension EarningsEvent {
    /// Compare scheduled dates only. The viewer's time zone never determines this note.
    func callDateNote(chinese: Bool) -> String? {
        guard hasReleaseDay, callStatus != .stale, let call = callTime, let instant = call.instant else { return nil }
        if let release = releaseTime, release.day == day, release.instant != nil,
           let zone = TimeZone(identifier: release.zone) {
            let localDay = EarningsDay.string(instant, in: zone)
            guard localDay != day else { return nil }
            return chinese ? "按发布地日期，计划发布 \(day)，电话会 \(localDay)（\(release.zone)）。"
                : "Scheduled release \(day), call \(localDay) in \(release.zone)."
        }
        guard call.day != day else { return nil }
        return chinese ? "发布日 \(day) 与会议原始日期 \(call.day) 不同，发布时区未核实。"
            : "Release \(day) and call source date \(call.day) differ. Release time zone unverified."
    }
}

struct EarningsTiming: View {
    static func localStamp(_ date: Date, chinese: Bool) -> String {
        date.formatted(Date.FormatStyle(date: .numeric, time: .shortened).locale(Locale(identifier: chinese ? "zh_CN" : "en_US")))
    }

    let event: EarningsEvent
    let now: Date
    let chinese: Bool
    var showCountdown = true

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t("Local time · ", "本地时间 · ") + TimeZone.current.identifier).font(.caption).foregroundStyle(.secondary)
            if let result = event.reportedTime { row(t("Published", "实际公布"), result, reported: true) }
            if !event.staleDate, let release = event.releaseTime { row(t("Scheduled", "计划发布"), release, reported: event.isReported) }
            if let call = event.callTime {
                row(t("Conference call", "电话会议"), call, reported: false)
                Text(t("Call status · ", "会议状态 · ") + (event.callStatus ?? .unknown).label(chinese)).foregroundStyle(.secondary)
                if let origin = event.callOrigin {
                    Text(t("Attached from · ", "原会议来源 · ") + origin.source.label(chinese: chinese))
                    if origin.updatedAt.timeIntervalSince1970 > 0 {
                        Text(t("Original entry updated · ", "原会议记录更新于 · ") + Self.localStamp(origin.updatedAt, chinese: chinese))
                    }
                    if origin.moment != call {
                        Text([origin.moment.day, origin.moment.time, origin.moment.zone].joined(separator: " · ")).foregroundStyle(.secondary)
                    }
                }
                if let note = event.callDateNote(chinese: chinese) {
                    Label(note, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }.font(.system(size: 11)).frame(maxWidth: .infinity, alignment: .leading)
            .padding(9).background(.secondary.opacity(0.08), in: .rect(cornerRadius: 8))
    }

    private func row(_ name: String, _ moment: EarningsMoment, reported: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(name).fontWeight(.medium)
                Text(moment.local(in: .current) ?? "—").monospacedDigit()
                Spacer(minLength: 1)
                if reported { Text(t("Reported", "已公布")) }
                else if showCountdown {
                    if let minutes = moment.remainingMinutes(at: now) {
                        Text(countdown(minutes)).foregroundStyle(minutes <= 60 ? Color.orange : Color.accentColor)
                    } else { Text(t("Time passed", "时间已过")).foregroundStyle(.secondary) }
                }
            }
            Text(moment.day + " " + moment.time + " · " + moment.zone).foregroundStyle(.secondary)
        }
    }

    private func countdown(_ minutes: Int) -> String {
        let days = minutes / 1440, hours = minutes / 60 % 24
        let amount = (days > 0 ? String(days) + t("d ", "天") : "") + (hours > 0 ? String(hours) + t("h ", "时") : "") + String(minutes % 60) + t("m", "分")
        return t("In ", "还剩") + amount
    }
}
