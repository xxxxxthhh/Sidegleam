import SwiftUI

/// Personal workspace price alerts. Mounted only after the user switches to Personal.
struct AlertsView: View {

    enum HistoryCategory: CaseIterable {
        case all, price, news, earnings, research, feed

        func label(_ chinese: Bool) -> String {
            switch self {
            case .all: chinese ? "全部类别" : "All types"
            case .price: chinese ? "价格" : "Prices"
            case .news: chinese ? "重要新闻" : "News"
            case .earnings: chinese ? "财报" : "Earnings"
            case .research: chinese ? "研究立场" : "Research"
            case .feed: chinese ? "订阅故障" : "Feed failures"
            }
        }
    }

    enum Entry: Identifiable {
        var category: HistoryCategory {
            switch self {
            case .price: .price
            case .news: .news
            case .research: .research
            case .feed: .feed
            case .earnings: .earnings
            }
        }

        /// Filters type, date and unread state before the 100-row cap, so hidden older rows never crowd out matches.
        static func visible(_ records: [Entry], category: HistoryCategory, allDates: Bool, now: Date, unreadOnly: Bool = false) -> [Entry] {
            let cutoff = now.addingTimeInterval(-7 * 86400)
            let matches = records.filter {
                (category == .all || $0.category == category) && (allDates || ($0.time > cutoff && $0.time <= now)) && (!unreadOnly || $0.unread)
            }
                .sorted { $0.time == $1.time ? $0.id < $1.id : $0.time > $1.time }
            return allDates ? matches : Array(matches.prefix(100))
        }
        case price(AlertEvent), research(StanceChange), feed(FeedWarning), news(NewsAlert), earnings(EarningsAlert)
        var id: String {
            switch self { case .price(let e): "price:" + e.id; case .research(let e): "research:" + e.id; case .feed(let e): "feed:" + e.id; case .news(let e): "news:" + e.id; case .earnings(let e): "earnings:" + e.id }
        }
        var time: Date {
            switch self { case .price(let e): e.firedAt; case .research(let e): e.time; case .feed(let e): e.time; case .news(let e): e.time; case .earnings(let e): e.time }
        }
        /// Price events store read as nil; the other four types use false.
        var unread: Bool {
            switch self { case .price(let e): e.unread == true; case .research(let e): e.unread; case .feed(let e): e.unread; case .news(let e): e.unread; case .earnings(let e): e.unread }
        }
    }
    let chinese: Bool
    let positions: [Position]
    let quotes: [String: QuoteHistory]

    @Environment(PriceAlertStore.self) private var store
    @State private var symbol = ""
    @State private var kind: AlertKind = .crossesAbove
    @State private var threshold: Double?

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    private var symbols: [String] {
        Array(Set(positions.map { $0.symbol.uppercased() })).sorted()
    }

    private func quote(_ symbol: String) -> QuoteHistory? {
        quotes.first { $0.key.uppercased() == symbol }?.value
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let error = store.storageError { storageBanner(error) }
            HStack(alignment: .top, spacing: 16) {
                rulesPane.frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
                logPane.frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(16)
        }
        .frame(minWidth: 1100, maxWidth: .infinity, minHeight: 585, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.locale, Locale(identifier: chinese ? "zh-Hans" : "en_US"))
        .onAppear {
            store.loadIfNeeded()
            store.chinese = chinese
            if symbol.isEmpty { symbol = symbols.first ?? "" }
        }
        .onChange(of: chinese) { _, value in store.chinese = value }
    }

    // MARK: Storage

    private func storageBanner(_ error: AlertStorageError) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(error.message(chinese)).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if error.locksArchive {
                Button(tr("Retry", "重试")) { store.retryLoad() }
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(Color.orange.opacity(0.12))
        .accessibilityElement(children: .combine)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Price alerts", "价格提醒")).font(.title2.weight(.semibold))
                Text(tr("Checked on daily closes when quotes refresh. Nothing runs in the background.",
                        "仅在行情刷新时按日收盘价检查，不在后台运行。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            quietControls
            Divider().frame(height: 28)
            notificationControl
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }

    private var notificationControl: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Toggle(tr("macOS notifications", "macOS 通知"), isOn: Binding(
                get: { store.state.notificationsOn },
                set: { value in Task { await store.setNotifications(value) } }))
                .toggleStyle(.switch)
                .help(tr("Asks macOS for permission only when you switch this on.",
                         "仅在你打开此开关时请求 macOS 通知权限。"))
            if store.permissionDenied {
                Text(tr("Permission not granted. Allow it in System Settings › Notifications.",
                        "未获授权，请在“系统设置 › 通知”中允许。"))
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private var quietControls: some View {
        HStack(spacing: 8) {
            Toggle(tr("Quiet hours", "免打扰时段"), isOn: quietBinding(\.enabled)).toggleStyle(.switch)
            DatePicker("", selection: minuteBinding(\.startMinute), displayedComponents: .hourAndMinute)
                .labelsHidden().disabled(!store.state.quietHours.enabled)
            Text("–").foregroundStyle(.secondary)
            DatePicker("", selection: minuteBinding(\.endMinute), displayedComponents: .hourAndMinute)
                .labelsHidden().disabled(!store.state.quietHours.enabled)
        }
        .help(tr("Alerts are still logged during quiet hours, without a notification.",
                 "免打扰时段内提醒仍会记录，但不发送通知。"))
    }

    private func quietBinding(_ path: WritableKeyPath<QuietHours, Bool>) -> Binding<Bool> {
        Binding(get: { store.state.quietHours[keyPath: path] },
                set: { var q = store.state.quietHours; q[keyPath: path] = $0; store.setQuietHours(q) })
    }

    private func minuteBinding(_ path: WritableKeyPath<QuietHours, Int>) -> Binding<Date> {
        let calendar = Calendar.current
        return Binding(
            get: {
                let m = store.state.quietHours[keyPath: path]
                return calendar.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
            },
            set: { date in
                let parts = calendar.dateComponents([.hour, .minute], from: date)
                var q = store.state.quietHours
                q[keyPath: path] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                store.setQuietHours(q)
            })
    }

    // MARK: Rules

    private var rulesPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Rules", "规则")).font(.headline)
            if symbols.isEmpty {
                placeholder(tr("Add holdings to the Personal workspace to create alerts.",
                               "请先在个人工作区添加持仓，再创建提醒。"))
            } else {
                form
                if store.rules.isEmpty {
                    placeholder(tr("No rules yet. Alerts only fire for rules you add.",
                                   "尚无规则。只有你添加的规则才会触发提醒。"))
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) { ForEach(store.rules) { ruleRow($0) } }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(.background.secondary, in: .rect(cornerRadius: 14))
    }

    private var valid: Bool {
        guard let threshold, !symbol.isEmpty else { return false }
        return AlertRule.isValid(kind: kind, threshold: threshold)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Picker(tr("Symbol", "代码"), selection: $symbol) {
                    ForEach(symbols, id: \.self) { Text($0).tag($0) }
                }
                .frame(width: 170)
                Picker(tr("Rule", "条件"), selection: $kind) {
                    ForEach(AlertKind.allCases, id: \.self) { Text($0.title(chinese)).tag($0) }
                }
                .frame(width: 210)
                TextField(kind.isPercent ? tr("Percent", "百分比") : tr("Price", "价格"),
                          value: $threshold, format: .number)
                    .textFieldStyle(.roundedBorder).frame(width: 90)
                Text(kind.isPercent ? "%" : (quote(symbol)?.currency ?? "")).foregroundStyle(.secondary)
                Button(tr("Add", "添加")) { add() }
                    .buttonStyle(.borderedProminent).disabled(!valid)
                    .keyboardShortcut(.defaultAction)
            }
            Text(hint).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var hint: String {
        var text = kind.isPercent
            ? tr("Compares the latest daily close with the previous close.", "比较最新日收盘价与前一日收盘价。")
            : tr("Fires when the daily close crosses the price.", "日收盘价穿越该价格时触发。")
        if let q = quote(symbol), let last = q.bars.last {
            text += " " + tr("Latest close", "最新收盘") + " " + PriceAlertStore.formatted(last.close) + " "
                + q.currency + " (" + last.day + ")"
        }
        return text
    }

    private func add() {
        guard let threshold, valid else { return }
        if store.add(AlertRule(symbol: symbol, kind: kind, threshold: threshold)) {
            self.threshold = nil
            store.evaluate(positions: positions, quotes: quotes, now: Date())
        }
    }

    private func ruleRow(_ rule: AlertRule) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { rule.enabled }, set: { store.setEnabled(rule.id, $0) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
            Text(rule.symbol).font(.body.weight(.semibold).monospaced()).frame(width: 80, alignment: .leading)
            Text(PriceAlertStore.describe(kind: rule.kind, threshold: rule.threshold,
                                          currency: quote(rule.symbol)?.currency, chinese: chinese))
            Spacer()
            status(rule)
            Button { store.remove(rule.id) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help(tr("Delete rule", "删除规则"))
                .accessibilityLabel(tr("Delete rule", "删除规则"))
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: 9))
        .opacity(rule.enabled ? 1 : 0.55)
    }

    @ViewBuilder private func status(_ rule: AlertRule) -> some View {
        if !rule.enabled {
            Text(tr("Paused", "已暂停")).font(.caption).foregroundStyle(.secondary)
        } else if let skip = store.skipped[rule.id] {
            Label(skip.title(chinese), systemImage: skip == .stale ? "clock.badge.exclamationmark" : "minus.circle")
                .font(.caption).foregroundStyle(skip == .stale ? .orange : .secondary)
        } else if store.lastEvaluated != nil {
            Text(tr("Watching", "监控中")).font(.caption).foregroundStyle(.green)
        } else {
            Text(tr("Waiting for quotes", "等待行情")).font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Log

    private var logPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("Recent alerts", "最近提醒")).font(.headline)
                Spacer()
                Button(tr("Clear", "清空")) { store.clearLog() }
                    .buttonStyle(.borderless).disabled(store.log.isEmpty)
            }
            if store.log.isEmpty {
                placeholder(tr("Fired alerts appear here, at most once per rule per trading day.",
                               "触发的提醒会显示在这里，每条规则每个交易日最多一次。"))
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) { ForEach(store.log) { logRow($0) } }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(.background.secondary, in: .rect(cornerRadius: 14))
    }

    private func logRow(_ event: AlertEvent) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(event.symbol).font(.body.weight(.semibold).monospaced())
                Text(PriceAlertStore.describe(kind: event.kind, threshold: event.threshold,
                                              currency: event.currency, chinese: chinese))
                Spacer()
                if event.quiet {
                    Label(tr("Quiet", "免打扰"), systemImage: "moon").font(.caption).foregroundStyle(.secondary)
                } else if event.notified {
                    Label(tr("Notified", "已通知"), systemImage: "bell").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 12) {
                Text(event.day)
                Text(PriceAlertStore.formatted(event.previousClose) + " → " + PriceAlertStore.formatted(event.close)
                     + " " + event.currency)
                Text((event.percent >= 0 ? "+" : "") + PriceAlertStore.formatted(event.percent) + "%")
                    .foregroundStyle(event.percent >= 0 ? .green : .red)
                Spacer()
                Text(event.firedAt, format: .dateTime.month().day().hour().minute())
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: 9))
    }

    private func placeholder(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 80)
            .multilineTextAlignment(.center)
    }
}
