import SwiftUI

/// Local calendar evidence only. No issuer status or date is inferred from an absent entry.
struct EarningsScheduleCoverage {
    enum State: Int { case stale, month, unknown, callOnly, awaiting, previous, empty, upcoming }
    struct Row: Identifiable {
        let id: String
        let state: State
        let event: EarningsEvent?
        let call: EarningsEvent?
    }
    struct Forecast: Equatable {
        let symbol: String
        let month: String
        func accepts(_ day: String) -> Bool {
            (unknown || day.hasPrefix(month + "-")) && EarningsDay.date(day) != nil
        }
        var unknown: Bool { month == EarningsCodec.unknownMonth }
        func label(_ chinese: Bool) -> String {
            unknown ? (chinese ? "月份未知" : "Month unknown") : month
        }
    }
    func forecast(for row: Row) -> Forecast? {
        guard row.state == .month || row.state == .unknown, let month = months[row.id] else { return nil }
        return Forecast(symbol: row.id, month: month)
    }
    enum Filter: CaseIterable {
        case gaps, stale, month, unknown, calls, all
        func includes(_ row: Row) -> Bool {
            switch self {
            case .gaps: row.state != .upcoming
            case .stale: row.state == .stale
            case .month: row.state == .month
            case .unknown: row.state == .unknown
            case .calls: row.call != nil
            case .all: true
            }
        }
    }
    let rows: [Row]
    let months: [String: String]
    var missing: Int { rows.filter { $0.state != .upcoming }.count }

    init(symbols: [String], events: [EarningsEvent], quotes: [String: QuoteHistory], today: String, now: Date, months: [String: String] = [:]) {
        self.months = months
        let bySymbol = Dictionary(grouping: events.filter { $0.source != .sample }, by: \.symbol)
        var entries: [Row] = []
        for symbol in Set(symbols.compactMap(EarningsCodec.cleanSymbol)) {
            if let history = quotes[symbol], history.isIndex || history.isPair ||
                ["etf", "mutual fund", "fund", "commodity"].contains(history.instrumentType?.lowercased() ?? "") { continue }
            let all = bySymbol[symbol] ?? []
            let records = all.filter { !$0.callOnly }
            let calls = all.filter(\.callOnly)
            let nextCall = calls.compactMap { row -> (EarningsEvent, Date)? in
                guard let at = row.scheduledCall?.instant, at > now else { return nil }
                return (row, at)
            }.min { ($0.1, $0.0.id) < ($1.1, $1.0.id) }?.0
            let call = nextCall ?? calls.max { $0.day < $1.day }
            if let next = EarningsPlacement.nextRelease(records, today: today, now: now, quote: quotes[symbol]) {
                entries.append(Row(id: symbol, state: .upcoming, event: next, call: call))
            } else if months[symbol] != nil {
                entries.append(Row(id: symbol, state: months[symbol] == EarningsCodec.unknownMonth ? .unknown : .month, event: nil, call: call))
            } else if let latest = records.max(by: { $0.day < $1.day }) {
                entries.append(Row(id: symbol, state: latest.staleDate ? .stale : latest.isReported ? .previous : .awaiting, event: latest, call: call))
            } else {
                entries.append(Row(id: symbol, state: call == nil ? .empty : .callOnly, event: nil, call: call))
            }
        }
        rows = entries.sorted { ($0.state.rawValue, $0.id) < ($1.state.rawValue, $1.id) }
    }
}

extension EarningsEvent {
    var needsReleaseReview: Bool { source != .sample && !callOnly && !isReported && staleDate }
}

/// Review the full calendar independently of watchlist and week filters.
struct EarningsDateReview {
    let stale: [EarningsEvent]
    let months: [EarningsScheduleCoverage.Forecast]

    init(events: [EarningsEvent], months: [String: String]) {
        stale = events.filter(\.needsReleaseReview)
            .sorted { $0.symbol == $1.symbol ? $0.day > $1.day : $0.symbol < $1.symbol }
        self.months = months.map { .init(symbol: $0.key, month: $0.value) }
            .sorted { ($0.month, $0.symbol) < ($1.month, $1.symbol) }
    }
}

struct EarningsDateReviewBar: View {
    let review: EarningsDateReview
    let chinese: Bool
    let open: (EarningsEvent) -> Void
    let month: (String) -> Void

    var body: some View {
        if !review.stale.isEmpty || !review.months.isEmpty {
            HStack {
                Text(chinese ? "全部日历" : "Entire calendar").foregroundStyle(.secondary)
                if !review.stale.isEmpty {
                    Menu((chinese ? "待更新 · " : "Stale dates · ") + String(review.stale.count)) {
                        ForEach(review.stale) { event in
                            Button(event.symbol + (chinese ? " · 原日期 " : " · Previous date ") + event.day) { open(event) }
                        }
                    }.fixedSize()
                }
                if !review.months.isEmpty {
                    Menu((chinese ? "日期未定 · " : "Undated · ") + String(review.months.count)) {
                        ForEach(review.months, id: \.symbol) { forecast in
                            Button(forecast.symbol + " · " + forecast.label(chinese)) { month(forecast.symbol) }
                        }
                    }.fixedSize()
                }
                Spacer()
            }.font(.caption).controlSize(.small)
        }
    }
}

struct EarningsCoverageSheet: View {
    let chinese: Bool
    let coverage: EarningsScheduleCoverage
    let open: (EarningsEvent) -> Void
    let add: (String) -> Void
    let resolve: (EarningsScheduleCoverage.Forecast, String) -> Bool
    @State var resolving: EarningsScheduleCoverage.Forecast?
    @State private var day = ""
    @State private var issue = false
    @Environment(\.dismiss) private var dismiss
    @State private var filter: EarningsScheduleCoverage.Filter = .gaps
    private func title(_ choice: EarningsScheduleCoverage.Filter) -> String {
        switch choice {
        case .gaps: t("Missing dates", "缺少排期")
        case .stale: t("Stale dates", "日期失效")
        case .month: t("Month only", "仅月份")
        case .unknown: t("Month unknown", "月份未知")
        case .calls: t("Standalone calls", "独立会议")
        case .all: t("All", "全部")
        }
    }
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private func reason(_ row: EarningsScheduleCoverage.Row) -> String {
        let day = row.event?.day ?? ""
        switch row.state {
        case .unknown: return t("Month and day unknown", "月份和日期均未定")
        case .month: return t("Day unknown · ", "具体日期待定 · ") + (coverage.months[row.id] ?? "")
        case .stale: return t("Stale release date", "原发布日期已失效") + " · " + day
        case .awaiting: return t("Plan passed · No result saved", "计划已过 · 未录入结果") + " · " + day
        case .previous: return t("Last reported entry", "上次有结果的记录") + " · " + day
        case .callOnly: return t("Call only · No release date", "仅电话会 · 发布日期未定")
        case .empty: return t("No calendar entry", "本机无财报记录")
        case .upcoming: return t("Next planned date", "下次计划日期") + " · " + day
        }
    }
    var body: some View {
        let missing = coverage.missing
        let rows = coverage.rows.filter(filter.includes)
        VStack(alignment: .leading, spacing: 14) {
            Text(t("Watchlist earnings dates", "自选财报排期")).font(.title2.bold())
            Text(t("Checks the entire local calendar, excluding samples. Dates are shown as recorded. A missing entry says nothing about whether an issuer has announced a date.", "检查本机全部日历，排除示例，日期按记录原样展示。本机缺少排期，不代表公司尚未公布日期。"))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(t("No next date · ", "无下次排期 · ") + "\(missing) / \(coverage.rows.count)").bold()
                Spacer()
                Picker(t("Show", "显示"), selection: $filter) {
                    ForEach(EarningsScheduleCoverage.Filter.allCases, id: \.self) { choice in
                        Text(title(choice) + " (" + String(coverage.rows.filter(choice.includes).count) + ")").tag(choice)
                    }
                }.fixedSize()
            }
            List(rows) { row in
                HStack(spacing: 10) {
                    Text(row.id).bold().frame(width: 110, alignment: .leading)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(reason(row)).foregroundStyle(.secondary).monospacedDigit()
                        if let call = row.call, let time = call.callTime {
                            Text(time.day + " " + time.time + " · " + time.zone)
                                .font(.caption).monospacedDigit()
                            Text(t("Call · ", "电话会 · ") + (call.callStatus ?? .unknown).label(chinese))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let call = row.call {
                        Button(t("Call", "会议")) { open(call) }
                            .accessibilityLabel(row.id + t(" · Open standalone call", " · 打开独立会议"))
                    }
                    if let event = row.event {
                        Button(t("Open", "打开")) { open(event) }
                            .accessibilityLabel(row.id + t(" · Open entry", " · 打开记录"))
                    }
                    if let forecast = coverage.forecast(for: row) {
                        Button(t("Set day…", "补日期…")) {
                            day = forecast.unknown ? "" : forecast.month + "-"
                            issue = false
                            resolving = forecast
                        }.accessibilityLabel(row.id + t(" · Set release date", " · 补充发布日期"))
                    }
                    if row.state != .upcoming {
                        Button(t("Add…", "添加…")) { add(row.id) }
                            .accessibilityLabel(row.id + t(" · Add date", " · 添加排期"))
                    }
                }.controlSize(.small).buttonStyle(.bordered).padding(.vertical, 3)
            }.frame(height: 255).overlay {
                if rows.isEmpty {
                    Text(coverage.rows.isEmpty ? t("No eligible watchlist listings", "没有适用的自选标的") : filter == .gaps ? t("Every listed symbol has a planned date", "全部所列标的均有排期") : t("No matching entries", "没有符合条件的记录"))
                        .foregroundStyle(.secondary)
                }
            }
            if let forecast = resolving {
                let changed = coverage.months[forecast.symbol] != forecast.month
                VStack(alignment: .leading, spacing: 6) {
                    Text(t("Replace forecast with a release date", "将预测转换为发布日期")).bold()
                    HStack {
                        Text(forecast.symbol + " · " + forecast.label(chinese)).monospacedDigit()
                        TextField(forecast.unknown ? "YYYY-MM-DD" : forecast.month + "-DD", text: $day).frame(width: 115)
                            .accessibilityLabel(t("Release date", "发布日期"))
                        Spacer()
                        Button(t("Cancel", "取消")) { resolving = nil }
                        Button(t("Replace", "转换")) {
                            if resolve(forecast, day) { resolving = nil } else { issue = true }
                        }.disabled(changed || !forecast.accepts(day))
                    }
                    if changed {
                        Text(t("Forecast changed. Select it again.", "预测已变动，请重新选择。")).foregroundStyle(.orange)
                    } else if issue {
                        Text(t("Could not save. Check for a duplicate date, storage or calendar limits.", "未保存，请检查同日记录、存储或日历容量。")).foregroundStyle(.orange)
                    }
                }.font(.callout)
            }
            HStack {
                Text(t("Local check only · No requests", "仅本地检查 · 不联网")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(t("Close", "关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(22).frame(width: 612)
    }
}
