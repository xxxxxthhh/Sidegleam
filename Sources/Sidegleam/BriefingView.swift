import SwiftUI

/// Session briefings sheet: generation controls and schedule on the left, the selected briefing on the right.
struct BriefingView: View {
    let chinese: Bool
    let positions: [Position]
    let quotes: [String: QuoteHistory]
    let store: BriefingStore
    let intraday: [String: IntradayQuote]
    /// Fixed clock and display time zone for deterministic previews; nil in the app.
    let previewNow: Date?
    let previewZone: TimeZone?

    init(chinese: Bool, positions: [Position], quotes: [String: QuoteHistory], store: BriefingStore,
         intraday: [String: IntradayQuote] = [:], previewNow: Date? = nil, previewZone: TimeZone? = nil) {
        self.chinese = chinese
        self.positions = positions
        self.quotes = quotes
        self.store = store
        self.intraday = intraday
        self.previewNow = previewNow
        self.previewZone = previewZone
        // Pin what is on screen, so an automatic briefing arriving later never replaces it or the generation target.
        _selection = State(initialValue: store.entries.first?.id)
    }

    @State private var target = BriefingGenerateTarget()
    @State private var selection: BriefingEntry.ID?
    @State private var showSettings = false
    @Environment(\.dismiss) private var dismiss

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private var locale: Locale { Locale(identifier: chinese ? "zh-Hans" : "en_US") }
    private var markets: [BriefingMarket] {
        BriefingMarket.markets(positions: positions, quotes: quotes, includeAsian: true)
    }
    private var selected: BriefingEntry? {
        store.entries.first { $0.id == selection }
    }
    /// Shows an archived briefing and drops any manual market pick, even when the same entry is chosen again.
    private func show(_ id: BriefingEntry.ID?) {
        selection = id
        target.view()
    }

    var body: some View {
        let markets = markets
        VStack(alignment: .leading, spacing: 0) {
            header(markets)
            Divider()
            HStack(spacing: 0) {
                sidebar(markets).frame(width: 270)
                Divider()
                detail.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(minWidth: 780, idealWidth: 900, minHeight: 540, idealHeight: 640)
        .onAppear {
            store.loadIfNeeded()
            if selection == nil { selection = store.entries.first?.id }
        }
        .onChange(of: markets.map(\.id)) { _, ids in target.prune(ids) }
        .sheet(isPresented: $showSettings) {
            BriefingAISheet(chinese: chinese, settings: store.aiSettings, store: store)
        }
    }

    private func header(_ markets: [BriefingMarket]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Label(t("Session briefings", "盘前与盘后简报"), systemImage: "sunrise").font(.title3.weight(.semibold))
                Spacer()
                Button(t("AI settings…", "AI 设置…")) { showSettings = true }
                Button(t("Done", "完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 10) {
                if markets.isEmpty {
                    Text(t("No exchange calendar is known yet. Refresh quotes in Markets first.",
                           "尚无已知的交易所日历。请先在“行情”中刷新报价。"))
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    // The picker and every menu action share this one resolved market.
                    let market = target.market(in: markets.map(\.id), showing: selected?.id.market)
                    Picker(t("Market", "市场"), selection: Binding(get: { market }, set: { target.choose($0) })) {
                        ForEach(markets) { option in Text(option.name(chinese)).tag(Optional(option.id)) }
                    }
                    .fixedSize()
                    Menu(t("Generate now", "立即生成")) {
                        if let market {
                            ForEach(BriefingKind.allCases, id: \.self) { kind in
                                Button(kind.title(chinese) + " · " + marketName(market)) { generate(kind, market: market) }
                            }
                        }
                    }
                    .fixedSize()
                }
                Spacer(minLength: 8)
                Toggle(t("Automatic", "自动生成"), isOn: Binding(get: { store.isAutomatic }, set: { store.setAutomatic($0) }))
                    .toggleStyle(.checkbox)
                    .help(t("While the Personal workspace is open, checks about every 30 seconds and after waking from sleep: within one hour before the open, and from ten minutes to four hours after the close. Briefings are built locally; automatic AI highlights need their own consent in AI settings.",
                            "个人空间打开期间约每 30 秒及唤醒后检查：开盘前一小时内，以及收盘后十分钟至四小时内。简报在本地生成；自动 AI 提要须在 AI 设置中另行授权。"))
            }
            .controlSize(.small)
            if let error = store.storageError {
                Text(error.message(chinese: chinese)).font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if store.newsUnavailable {
                Text(t("The News archive could not be read, so briefings contain no stories.", "无法读取资讯存档，简报中不含新闻。"))
                    .font(.caption).foregroundStyle(.orange)
            }
            if store.earningsUnavailable {
                Text(t("The local Earnings calendar could not be read.", "无法读取本地财报日历。"))
                    .font(.caption).foregroundStyle(.orange)
            }
            let waiting = BriefingMarket.unscheduled(positions: positions, quotes: quotes, includeAsian: true)
            if !waiting.isEmpty, !markets.isEmpty {
                Text(t("Not scheduled (no quotes or unsupported exchange): ", "未排期（无报价或交易所不受支持）：")
                     + waiting.prefix(8).joined(separator: ", ") + (waiting.count > 8 ? " …" : ""))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(16)
    }

    private func sidebar(_ markets: [BriefingMarket]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(t("Schedule · Local time", "时间线 · 本机时间")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        let rows = BriefingTimelineRow.rows(markets: markets, now: previewNow ?? context.date,
                                                            archive: store.archive, chinese: chinese, quotes: quotes)
                        if rows.isEmpty {
                            Text(t("No sessions to show.", "暂无可显示的交易时段。")).font(.caption).foregroundStyle(.secondary)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(rows) { row in timelineRow(row) }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(t("Archive", "历史存档")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    if store.entries.isEmpty {
                        Text(t("No briefings yet. Generate one, or turn on Automatic.", "暂无简报。请手动生成，或开启自动生成。"))
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(store.entries) { entry in
                        Button { show(entry.id) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(entry.id.tradingDay) · \(marketName(entry.id.market))").font(.callout.weight(.medium))
                                Text(entry.id.kind.title(chinese) + " · " + originLabel(entry)).font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(entry.id == selected?.id ? Color.accentColor.opacity(0.16) : Color.clear,
                                        in: .rect(cornerRadius: 6))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(entry.id == selected?.id ? .isSelected : [])
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func timelineRow(_ row: BriefingTimelineRow) -> some View {
        let wait = row.wait?.text(chinese: chinese, marketName: row.marketName, display: previewZone ?? .current)
        let status: (String, Color) = switch row.status {
        case .upcoming: (t("Upcoming", "未开始"), .secondary)
        case .open: (wait?.status ?? t("Window open, automatic off", "窗口已开，自动生成已关闭"), .orange)
        case .generated: (t("Generated automatically", "已自动生成"), .green)
        case .missed: (t("No automatic briefing", "未自动生成"), .secondary)
        }
        return VStack(alignment: .leading, spacing: 1) {
            Text("\(row.marketName) · \(row.id.kind.title(chinese)) · \(row.id.tradingDay)").font(.caption.weight(.medium))
            Text(time(row.window.lowerBound) + " – " + time(row.window.upperBound)).font(.caption2).monospacedDigit()
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Text(status.0).font(.caption2).foregroundStyle(status.1)
                if row.hasEntry {
                    Button(t("View", "查看")) { show(row.id) }.buttonStyle(.link).font(.caption2)
                }
            }
            if let detail = wait?.detail {
                Text(detail).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var detail: some View {
        if let entry = selected {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(marketName(entry.id.market)) · \(entry.id.kind.title(chinese)) · \(entry.id.tradingDay)")
                            .font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        Text(t("Trading day in \(entry.timeZone) · generated \(time(entry.generatedAt)) · \(originLabel(entry)) · revision \(entry.revision)",
                               "交易日时区 \(entry.timeZone) · 生成于 \(time(entry.generatedAt)) · \(originLabel(entry)) · 第 \(entry.revision) 版"))
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    highlights(entry)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(t("Local digest", "本地摘要")).font(.headline)
                        Text(verbatim: entry.digest).font(.callout).lineSpacing(3).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(t("Built offline. Dates follow the exchange. Times are UTC unless labeled otherwise. Amounts use the source currency.",
                               "在本机离线生成。日期按交易所当地日历，时间除另有标注外均为 UTC，金额按来源币种。"))
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Button(t("Delete this briefing", "删除这份简报"), role: .destructive) {
                        store.delete(entry.id)
                        show(store.entries.first?.id)
                    }
                    .controlSize(.small)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(entry.id)
        } else {
            Text(t("Select or generate a briefing.", "请选择或生成一份简报。"))
                .font(.callout).foregroundStyle(.secondary).padding(18)
        }
    }

    @ViewBuilder private func highlights(_ entry: BriefingEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(t("Optional AI highlights", "可选 AI 提要"), systemImage: "sparkles").font(.headline)
            if let text = entry.highlights {
                Text(verbatim: text).font(.callout).lineSpacing(3).textSelection(.enabled)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
                Text(t("Chosen by \(entry.highlightsModel ?? "the model") from the digest lines. Each line is copied verbatim; nothing else from the reply is kept.",
                       "由 \(entry.highlightsModel ?? "模型") 从摘要行中挑选。每行均为逐字照抄，回复中的其他内容不予保留。"))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if entry.highlightsUnavailable {
                Text(t("AI highlights were unavailable. The local digest is kept.", "AI 提要暂不可用，已保留本地摘要。"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !store.aiSettings.enabled {
                Text(t("Off. Turn it on in AI settings. Nothing is sent without your review.", "未启用。可在 AI 设置中开启。未经你检查不会发送任何内容。"))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                // Only this briefing's own preview, request or failure is shown here.
                switch store.phase(for: entry.id) {
                case .preview(let request):
                    requestPreview(request, sending: false)
                case .sending(let request):
                    requestPreview(request, sending: true)
                case .failed(_, let message):
                    Text(message).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    Button(t("Back", "返回")) { store.cancelRequest() }
                case .idle:
                    Text(t("Review the exact request before sending highlights for this briefing.", "发送这份简报的 AI 提要请求前，可先检查完整请求。"))
                        .font(.caption).foregroundStyle(.secondary)
                    Button(t("Prepare highlights request…", "准备提要请求…")) {
                        store.prepareHighlights(for: entry.id, chinese: chinese)
                    }
                    .disabled(entry.manualModelLines.isEmpty)
                }
            }
        }
    }

    private func requestPreview(_ request: BriefingModelRequest, sending: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t("This exact request will be sent:", "将发送以下完整请求：")).font(.callout.weight(.medium))
            Text("POST \(request.endpoint.absoluteString)\nContent-Type: application/json\nAuthorization: Bearer •••• "
                 + t("(briefing key from Keychain)", "（钥匙串中的简报密钥）"))
                .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            ScrollView {
                Text(verbatim: request.bodyPreview).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            .frame(minHeight: 110, maxHeight: 220)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
            HStack {
                Button(sending ? t("Sending…", "发送中…")
                       : t("Send to \(request.endpoint.host ?? "")", "发送到 \(request.endpoint.host ?? "")")) {
                    // Bound to the request on screen; a stale button never sends a newer preview.
                    store.sendPrepared(request, chinese: chinese)
                }
                .buttonStyle(.borderedProminent).disabled(sending)
                Button(t("Cancel", "取消")) { store.cancelRequest() }
                if sending { ProgressView().controlSize(.small) }
            }
        }
    }

    private func generate(_ kind: BriefingKind, market: String) {
        let entry = store.generate(market: market, kind: kind, now: Date(), positions: positions, quotes: quotes,
                                   chinese: chinese, intraday: intraday)
        if let entry { selection = entry.id }
    }

    private func marketName(_ id: String) -> String { BriefingMarket.name(id, chinese: chinese) }

    private func originLabel(_ entry: BriefingEntry) -> String {
        entry.origin == .automatic ? t("automatic", "自动") : t("manual", "手动")
    }

    private func time(_ date: Date) -> String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute().locale(chinese ? locale : Locale(identifier: "en_GB"))
        if let previewZone { style.timeZone = previewZone }
        return date.formatted(style)
    }
}

/// The market **Generate now** acts on: a manual pick while it is still offered, else the market of the briefing on
/// screen when offered, else the first market. Viewing or deleting a briefing clears the pick; an unoffered pick is dropped.
struct BriefingGenerateTarget: Equatable {
    private(set) var pick: String?

    func market(in markets: [String], showing shown: String?) -> String? {
        [pick, shown].compactMap { $0 }.first { markets.contains($0) } ?? markets.first
    }
    mutating func choose(_ market: String?) { pick = market }
    mutating func view() { pick = nil }
    mutating func prune(_ markets: [String]) { if let pick, !markets.contains(pick) { self.pick = nil } }
}

/// Model settings for briefings. Separate from News: its own endpoint, model and Keychain entry.
/// Every edit goes through `BriefingAISettings.edit(_:_:)`, so an endpoint or model change or turning AI off clears the
/// draft's automatic consent at once.
struct BriefingAISheet: View {
    let chinese: Bool
    @State private var settings: BriefingAISettings
    let store: BriefingStore
    @State private var apiKey = ""
    @State private var message: String?
    @Environment(\.dismiss) private var dismiss

    init(chinese: Bool, settings: BriefingAISettings, store: BriefingStore) {
        self.chinese = chinese
        _settings = State(initialValue: settings)
        self.store = store
    }

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    private func field<Value>(_ keyPath: WritableKeyPath<BriefingAISettings, Value>) -> Binding<Value> {
        Binding(get: { settings[keyPath: keyPath] }, set: { settings.edit(keyPath, $0) })
    }

    private var destinationChangesConsent: Bool {
        store.aiSettings.automatic && !settings.hasSameDestination(as: store.aiSettings)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("Briefing AI settings", "简报 AI 设置")).font(.title3.weight(.semibold))
            Toggle(t("Enable optional AI highlights", "启用可选 AI 提要"), isOn: field(\.enabled))
            Text(t("Manual highlights use your API key and the HTTPS endpoint below. The exact preview can include watchlist symbols (zero-share rows included), headlines, daily closes, earnings and intraday snapshots, with their sources and times. Share counts and cost are never sent. Send makes one attempt.",
                   "手动提要使用你的 API 密钥和下方的 HTTPS 接口。完整请求预览可能包含自选代码（含零股）、新闻标题、日线收盘价、财报和盘中快照，以及相应的来源与时间。持股数量和成本不会发送。点击发送只会尝试一次。"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Form {
                TextField(t("Endpoint", "接口地址"), text: field(\.endpoint))
                TextField(t("Model", "模型"), text: field(\.model))
                SecureField(t("API key", "API 密钥"), text: $apiKey)
            }
            HStack {
                Button(t("Save key to Keychain", "保存密钥到钥匙串")) {
                    keyAction(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), done: t("Key saved.", "密钥已保存。"))
                }
                .disabled(apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                Button(t("Remove saved key", "删除已保存密钥"), role: .destructive) {
                    keyAction(nil, done: t("Key removed.", "密钥已删除。"))
                }
            }
            Divider()
            Toggle(t("Allow automatic AI highlights", "允许自动生成 AI 提要"),
                   isOn: Binding(get: { settings.automatic && !destinationChangesConsent },
                                 set: { settings.edit(\.automatic, $0) }))
                .disabled(!settings.enabled || destinationChangesConsent)
            Text(t("Separate consent, off by default. When enabled, US and Canadian briefings may send watchlist symbols (zero-share rows included), feed headlines with source and time, and daily closes to the endpoint above without a per-call preview. Share counts and cost are never sent.",
                   "单独授权，默认关闭。开启后，美国和加拿大简报可将自选代码（含零股）、带来源和时间的订阅标题及日线收盘价发送至上述接口，无需逐次预览。持股数量和成本不会发送。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if destinationChangesConsent {
                Text(t("Save the new endpoint or model, then reopen settings to allow automatic AI highlights again.",
                       "保存新接口或模型后，重新打开设置即可再次授权自动 AI 提要。"))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button(t("Cancel", "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(t("Done", "完成")) {
                    if !settings.enabled || destinationChangesConsent { settings.automatic = false }
                    if (try? BriefingAISettings.validatedEndpoint(settings.endpoint)) == nil {
                        guard !settings.enabled else {
                            message = BriefingModelError.invalidEndpoint.message(chinese: chinese)
                            return
                        }
                        settings.endpoint = BriefingAISettings().endpoint
                    }
                    store.updateAISettings(settings)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 540)
    }

    private func keyAction(_ key: String?, done: String) {
        do {
            try store.saveKey(key, endpoint: settings.endpoint)
            apiKey = ""
            message = done
        } catch let error as BriefingModelError {
            message = error.message(chinese: chinese)
        } catch {
            message = error.localizedDescription
        }
    }
}
