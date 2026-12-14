import SwiftUI

/// Only display a session-validated tick or two confirmed consecutive closes.
struct NewsMarket {
    var quotes: [String: QuoteHistory] = [:]
    var ticks: [String: IntradayQuote] = [:]

    struct Move {
        let percent: Double
        let phase: TradingPhase?
        let delay: TimeInterval
        /// Exchange-local dates of the confirmed close pair (prior → latest); both nil for an intraday move.
        let previousCloseDay: String?
        let closeDay: String?
        /// Exchange-local trade date and time, trading day and base close day of a valid US overnight quote, read with
        /// `OvernightDates.resolve(validated:history:at:)` from the tick `MarketMark` already accepted. Nil for every
        /// other session, for a daily move (including the fallback after an expired tick) and when the dates do not resolve.
        /// Display only: the percent, phase, delay and fallback rules never read it.
        var overnightDates: OvernightDates? = nil
    }

    enum Warning: Equatable {
        case expired, unverified

        func label(_ zh: Bool) -> String {
            switch self {
            case .expired: zh ? "分时过期" : "Tick expired"
            case .unverified: zh ? "行情未核实" : "Unverified quote"
            }
        }
    }

    func warning(_ symbol: String, move: Move?, at now: Date) -> Warning? {
        guard move?.phase == nil, let history = quotes[symbol], history.symbol == symbol,
              !history.isIndex, !history.isPair else { return nil }
        if history.fetchedAt > now { return .unverified }
        if let tick = ticks[symbol], tick.symbol == symbol, tick.currency == history.currency {
            let current = TradingSchedule.current(history, at: now)
            if current.phase == tick.phase, let window = current.interval,
               tick.timestamp >= window.start, tick.timestamp < window.end,
               now.timeIntervalSince(tick.timestamp) > 1200 + tick.declaredDelay { return .expired }
        }
        return move == nil ? .unverified : nil
    }

    /// Tooltip and VoiceOver wording for one ticker tag, beside the company name and the company-details hint. A valid
    /// tick keeps its session and declared delay; a daily change names both exchange-local close dates of the confirmed
    /// pair, prior → latest (from `MarketData.confirmedCloseDays`, the same rows as the percent), marked as a fallback
    /// after an expired tick. A valid overnight tick also names its exchange-local trade date, time and zone, the trading
    /// day it belongs to and the base close day (`Move.overnightDates`). Every shown change is a cached market move, not
    /// attributed to the news. Without a change no date is named. Empty when the tag shows only its code.
    static func detail(_ move: Move?, warning: Warning?, chinese zh: Bool) -> String {
        var parts: [String] = []
        if let move {
            if let phase = move.phase {
                var line = zh ? "分时行情（\(phase.label(chinese: true))），相对参考收盘价" : "Intraday quote (\(phase.label(chinese: false))) vs the reference close"
                if move.delay > 0 {
                    let minutes = Int((move.delay / 60).rounded())
                    line += minutes > 0 ? (zh ? "，报价延迟 \(minutes) 分钟" : ", delayed \(minutes) min") : (zh ? "，延迟报价" : ", delayed")
                }
                parts.append(line + (zh ? "。" : "."))
                if phase == .overnight, let night = move.overnightDates {
                    parts.append(zh ? "成交于 \(night.traded) \(night.zone)（交易所当地时间），计入 \(night.session) 交易日，基准为 \(night.baseClose) 收盘。"
                                    : "Traded \(night.traded) \(night.zone) (exchange-local), counts toward trading day \(night.session), base close \(night.baseClose).")
                }
            } else if let previous = move.previousCloseDay, let day = move.closeDay {
                if warning == .expired { parts.append(zh ? "分时已过期，改用已确认日线收盘。" : "Tick expired. Showing confirmed daily closes.") }
                parts.append(zh ? "前收日 \(previous)，最新确认收盘日 \(day)（交易所当地日期）。"
                                : "Previous close \(previous), latest confirmed close \(day) (exchange-local dates).")
            }
            parts.append(zh ? "涨跌幅按缓存行情计算，不能归因于该新闻。"
                            : "This change uses cached quotes and cannot be attributed to this news.")
        } else if let warning {
            parts.append(warning == .expired ? (zh ? "分时已过期，缺少可核实的两次收盘价。" : "Tick expired. Two confirmed closes are unavailable.")
                                             : (zh ? "行情未核实，不显示涨跌。" : "Quote unverified. No change shown."))
        }
        return parts.joined(separator: zh ? "" : " ")
    }

    func move(_ symbol: String, at now: Date) -> Move? {
        guard let history = quotes[symbol], history.symbol == symbol, history.fetchedAt <= now, !history.isIndex, !history.isPair,
              let mark = MarketMark(history, tick: ticks[symbol], now: now) else { return nil }
        // A valid tick keeps priority. Without one (or once it expires) only the confirmed close pair counts, and the
        // percent and both dates come from that same pair (Shanghai and Seoul 2026, Tokyo, Hong Kong and Taipei 2026–2027: the displayed
        // tail with placeholders skipped and the exact previous session; North America: its calendar pair).
        if let phase = mark.phase {
            guard let percent = mark.percent(.day) else { return nil }
            // `MarketMark` priced off this tick, so it already passed `valid(for:at:)`: only the overnight dates are read.
            let night = phase == .overnight ? ticks[symbol].flatMap { OvernightDates.resolve(validated: $0, history: history, at: now) } : nil
            return Move(percent: percent, phase: phase, delay: ticks[symbol]?.declaredDelay ?? 0, previousCloseDay: nil, closeDay: nil,
                        overnightDates: night)
        }
        guard let closes = MarketData.confirmedCloseDays(history, at: now) else { return nil }
        let percent = (closes.price / closes.base - 1) * 100
        guard percent.isFinite else { return nil }
        return Move(percent: percent, phase: nil, delay: 0, previousCloseDay: closes.previousDay, closeDay: closes.day)
    }
}

struct NewsTickerLine: View {
    let symbols: [String]
    let market: NewsMarket
    let now: Date
    let chinese: Bool
    let open: ((String) -> Void)?
    var names: [String: String] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.marketAppearance) private var settings
    @Environment(\.colorScheme) private var scheme
    private var appearance: MarketAppearance {
        var result = settings
        result.dark = scheme == .dark
        return result
    }

    var body: some View {
        if !symbols.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(symbols, id: \.self) { symbol in
                        let label = NewsCompany.label(symbol, names: names)
                        let move = market.move(symbol, at: now)
                        let warning = market.warning(symbol, move: move, at: now)
                        let detail = NewsMarket.detail(move, warning: warning, chinese: chinese)
                        Button { open?(symbol) } label: {
                            HStack(spacing: 4) {
                                Text(symbol).fontWeight(.semibold).accessibilityLabel(label)
                                if let warning {
                                    Text(warning.label(chinese)).foregroundStyle(.secondary)
                                }
                                if let move {
                                    Text(move.percent / 100, format: .percent.precision(.fractionLength(1)).sign(strategy: .always()))
                                        .fontWeight(.semibold)
                                        .foregroundStyle(appearance.signed(move.percent))
                                        .contentTransition(reduceMotion ? .identity : .numericText(value: move.percent))
                                    if let phase = move.phase {
                                        Text(phase.label(chinese: chinese)).foregroundStyle(.secondary)
                                        if move.delay > 0 { Text(chinese ? "延迟" : "Delayed").foregroundStyle(.secondary) }
                                        if let night = move.overnightDates {
                                            Text((chinese ? "交易日 " : "Trading day ") + night.session).foregroundStyle(.secondary)
                                        }
                                    } else if let day = move.closeDay {
                                        Text((chinese ? "收盘 " : "Close ") + day).foregroundStyle(.secondary)
                                    }
                                }
                            }.font(.caption.monospacedDigit()).fixedSize()
                        }.buttonStyle(.plain).disabled(open == nil)
                        .help((chinese ? "查看公司详情 " : "Company details · ") + label + (detail.isEmpty ? "" : "\n" + detail))
                        .accessibilityHint([detail, open == nil ? "" : (chinese ? "打开公司详情。" : "Opens company details.")]
                            .filter { !$0.isEmpty }.joined(separator: chinese ? "" : " "))
                    }
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
    }
}
