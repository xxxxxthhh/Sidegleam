import SwiftUI
import Charts

enum MinuteClock {
    static func label(_ date: Date, zone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
    }
}

enum MinuteInspection {
    static func leading(at x: CGFloat, in plot: CGRect, width: CGFloat) -> CGFloat {
        let target = x + 12 + width <= plot.maxX ? x + 12 : x - 12 - width
        return max(plot.minX, min(target, plot.maxX - width))
    }

    static func step(_ points: [MinutePoint], from date: Date?, forward: Bool) -> Date? {
        guard let date else { return forward ? points.first?.time : points.last?.time }
        if forward { return points.first(where: { $0.time > date })?.time ?? points.last?.time }
        return points.last(where: { $0.time < date })?.time ?? points.first?.time
    }

    /// Change of one minute price against this chart's own base, in the Markets detail's readout unit and precision.
    /// Without a readout (company drawer) it stays a percentage; the drawer's chart format only sets price precision.
    static func change(_ price: Double, base: Double, readout: IndicatorReadout?) -> String {
        readout?.change(price: price, base: base) ?? IndicatorUnit.percent.text(delta(price, base: base, readout: nil))
    }

    static func delta(_ price: Double, base: Double, readout: IndicatorReadout?) -> Double? {
        (readout?.unit ?? .percent).delta(price: price, base: base)
    }
}

extension IntradayQuote {
    var dataGapCount: Int { max(0, (minutes.last?.run ?? 0) - (lunchBreak == nil ? 0 : 1)) }

    /// Regular replay only: the scheduled regular close of the recording day when the last recorded minute ends before the
    /// session's final minute (close − 60 s), e.g. a US replay whose last bar is 15:30 against the 16:00 close. Nil when the
    /// recording reaches the final minute (an HKEX half day ending 11:59 against 12:00), for other phases, or when the
    /// schedule does not know that day (`TradingSchedule.regularClose`). The chart labels the gap; it never fills it.
    func missingReplayTailClose(for history: QuoteHistory) -> Date? {
        guard phase == .regular, symbol == history.symbol, minutes.last?.time == timestamp,
              let close = TradingSchedule.regularClose(history, on: timestamp),
              timestamp < close.addingTimeInterval(-60) else { return nil }
        return close
    }

    func nearestMinute(to date: Date) -> MinutePoint? {
        if let lunchBreak, date >= lunchBreak.start, date < lunchBreak.end { return nil }
        let closest = minutes.min { abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date)) }
        guard let closest, abs(closest.time.timeIntervalSince(date)) <= 30 else { return nil }
        return closest
    }
}
