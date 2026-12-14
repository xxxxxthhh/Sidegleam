import SwiftUI

/// The symbols one manual or hourly Earnings request may send: an ordered subset of the full watchlist, 1 to 8.
/// Choosing, searching and cancelling only change this value; nothing reads the key or sends a request.
/// A retry selection is limited to the failed or unrequested symbols of one manual batch, in that batch's order.
struct EarningsFetchSelection: Equatable {
    static let limit = 8
    /// The deduplicated watchlist in its own order, or the retry list still on the watchlist in batch order.
    private(set) var options: [String]
    private(set) var picked: Set<String>
    /// A retry list in batch order. Its options never grow or fall back to the watchlist.
    let isRetry: Bool

    static func watchlist(_ symbols: [String]) -> [String] {
        var seen = Set<String>()
        return symbols.compactMap(EarningsCodec.cleanSymbol).filter { seen.insert($0).inserted }
    }

    /// Starts with the first eight, the previous fixed default.
    init(watch: [String]) {
        options = Self.watchlist(watch)
        picked = Set(options.prefix(Self.limit))
        isRetry = false
    }

    /// Previews and tests: keeps only watchlist symbols, at most eight in watchlist order.
    init(watch: [String], picked chosen: [String]) {
        options = Self.watchlist(watch)
        let wanted = Set(chosen)
        picked = Set(options.filter(wanted.contains).prefix(Self.limit))
        isRetry = false
    }

    /// Retry review: only the given symbols that are still on the watchlist, in the given order, all checked.
    /// An empty list stays empty; it never becomes the first eight of the watchlist.
    init(watch: [String], retry: [String]) {
        isRetry = true
        options = Self.restrict(Array(Self.watchlist(retry).prefix(Self.limit)), to: watch)
        picked = Set(options)
    }

    private static func restrict(_ list: [String], to watch: [String]) -> [String] {
        let watched = Set(watchlist(watch))
        return list.filter(watched.contains)
    }

    /// Selected symbols in watchlist order, as they would be sent.
    var targets: [String] { options.filter(picked.contains) }
    /// Selected symbols that have left the watchlist. They block confirmation and can still be unchecked.
    var missing: [String] { picked.subtracting(options).sorted() }
    var full: Bool { picked.count >= Self.limit }
    var isDefault: Bool { picked == Set(options.prefix(Self.limit)) }

    /// At the limit an unchecked symbol cannot be added; a checked one (including a missing one) can always be removed.
    func canToggle(_ symbol: String) -> Bool {
        picked.contains(symbol) || (options.contains(symbol) && !full)
    }

    mutating func toggle(_ symbol: String) {
        guard canToggle(symbol) else { return }
        if picked.contains(symbol) { picked.remove(symbol) } else { picked.insert(symbol) }
    }

    mutating func clear() { picked = [] }
    mutating func restoreDefault() { picked = Set(options.prefix(Self.limit)) }

    /// A changed watchlist only refreshes the options. New symbols are never added to the selection. Retry options
    /// only shrink: a symbol removed and added back stays out of the list (still blocking if checked).
    mutating func update(watch: [String]) { options = isRetry ? Self.restrict(options, to: watch) : Self.watchlist(watch) }

    /// Final recheck at the moment of the explicit action: access on, 1 to 8 symbols, every one still on the
    /// current watchlist. Returns them in the current watchlist order (a retry keeps its batch order), otherwise nil.
    func confirmed(watch: [String], authorized: Bool) -> [String]? {
        let list = isRetry ? Self.restrict(options, to: watch) : Self.watchlist(watch)
        let chosen = list.filter(picked.contains)
        guard authorized, chosen.count == picked.count, (1...Self.limit).contains(chosen.count) else { return nil }
        return chosen
    }

    /// Local search over the symbol and its local watchlist name. Nothing leaves this Mac.
    static func matches(_ symbol: String, name: String?, query: String) -> Bool {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return true }
        return symbol.localizedCaseInsensitiveContains(text) || (name?.localizedCaseInsensitiveContains(text) ?? false)
    }
}

/// Review sheet for a multi-symbol manual fetch or hourly start. It is the only confirmation: the final button
/// hands the selection back for a recheck, and only then is anything read or sent.
/// In `.retry` it lists only the failed or unrequested symbols of the last manual batch, never the full watchlist.
struct EarningsFetchPicker: View {
    enum Mode: String, Identifiable { case fetch, hourly, retry; var id: String { rawValue } }
    let chinese: Bool
    let mode: Mode
    let watch: [String]
    let name: (String) -> String?
    /// Returns false when access or the watchlist no longer allows the selection; the sheet stays open.
    let confirm: (EarningsFetchSelection) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var selection: EarningsFetchSelection
    @State private var query: String
    @State private var rejected = false

    init(chinese: Bool, mode: Mode, watch: [String], retry: [String] = [], name: @escaping (String) -> String?, previewPicked: [String]? = nil,
         previewQuery: String = "", confirm: @escaping (EarningsFetchSelection) -> Bool) {
        self.chinese = chinese
        self.mode = mode
        self.watch = watch
        self.name = name
        self.confirm = confirm
        if mode == .retry {
            // An empty or stale retry list stays empty; it never falls back to the first eight of the watchlist.
            var start = EarningsFetchSelection(watch: watch, retry: retry)
            if let keep = previewPicked.map(Set.init) { for symbol in start.options where !keep.contains(symbol) { start.toggle(symbol) } }
            _selection = State(initialValue: start)
        } else {
            _selection = State(initialValue: previewPicked.map { EarningsFetchSelection(watch: watch, picked: $0) } ?? EarningsFetchSelection(watch: watch))
        }
        _query = State(initialValue: previewQuery)
    }

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    private func row(_ symbol: String, position: Int?) -> some View {
        Toggle(isOn: Binding(get: { selection.picked.contains(symbol) }, set: { _ in selection.toggle(symbol); rejected = false })) {
            HStack(spacing: 8) {
                Text(position.map { "#\($0)" } ?? "—").monospacedDigit().foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                if let local = name(symbol) {
                    Text(local).lineLimit(1)
                    Text(symbol).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    Text(symbol).lineLimit(1)
                }
                if position == nil { Text(mode == .retry ? t("Removed from this retry", "已退出本次补取") : t("Left the watchlist", "已移出自选")).foregroundStyle(.orange) }
            }
        }
        .toggleStyle(.checkbox)
        .disabled(!selection.canToggle(symbol))
    }

    var body: some View {
        let targets = selection.targets
        let count = targets.count
        let shown = selection.options.enumerated().filter { EarningsFetchSelection.matches($0.element, name: name($0.element), query: query) }
        let firstCount = min(EarningsFetchSelection.limit, selection.options.count)
        let retrying = mode == .retry
        VStack(alignment: .leading, spacing: 10) {
            Text(retrying ? t("Retry failed or unrequested symbols", "补取失败或未请求的代码")
                 : mode == .hourly ? t("Choose symbols for hourly refresh", "选择每小时更新的财报代码") : t("Choose symbols to fetch", "选择要获取的财报代码"))
                .font(.title2.bold())
            Text(retrying
                 ? t("Failed or unrequested watchlist symbols in original batch order · \(selection.options.count) eligible",
                     "上批失败或未请求的自选代码，按原批次顺序排列 · 共 \(selection.options.count) 个")
                 : t("Full watchlist in its own order · \(selection.options.count) symbols · choose 1 to 8", "完整自选，按原顺序 · 共 \(selection.options.count) 个 · 可选 1–8 个"))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField(t("Search local name or symbol", "搜索本地名称或代码"), text: $query).textFieldStyle(.roundedBorder)
            List {
                ForEach(selection.missing, id: \.self) { row($0, position: nil) }
                ForEach(shown, id: \.element) { row($0.element, position: $0.offset + 1) }
                if selection.options.isEmpty && retrying {
                    Text(t("No symbols remain in this retry. Nothing will be sent.", "本次已无可补取的代码，不会发送任何请求。")).foregroundStyle(.secondary)
                } else if shown.isEmpty { Text(t("No local name or symbol matches.", "没有匹配的本地名称或代码。")).foregroundStyle(.secondary) }
            }
            .frame(height: 230)
            HStack {
                Text(retrying ? t("Selected \(count)/\(selection.options.count)", "已选 \(count)/\(selection.options.count)")
                     : t("Selected \(selection.picked.count)/8", "已选 \(selection.picked.count)/8")).font(.callout.bold()).monospacedDigit()
                if selection.full && !retrying { Text(t("Limit reached. Uncheck one to swap.", "已达上限，取消勾选后可换选。")).foregroundStyle(.secondary) }
                Spacer()
                Button(t("Clear", "清空")) { selection.clear(); rejected = false }.disabled(selection.picked.isEmpty)
                Button(retrying ? t("Restore all \(firstCount)", "恢复全部 \(firstCount) 个") : t("Restore first \(firstCount)", "恢复前 \(firstCount) 个")) {
                    selection.restoreDefault(); rejected = false
                }.disabled(selection.isDefault)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(t("Symbols to send, in this order:", "将按此顺序发送的代码：")).font(.callout.bold())
                Text(count == 0 ? t("None selected", "尚未选择") : targets.joined(separator: ", "))
                    .font(.callout.monospaced()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            Text(mode == .hourly
                 ? t("Start hourly fetches now, then hourly across Personal tabs for this fixed list: \(count) request(s) per batch to api.twelvedata.com, one per symbol, each carrying only that symbol and the Twelve Data key saved in Markets. Local names stay on this Mac. Requests may use paid credits. Stops when you choose Stop in Earnings, exit Personal or remove a listed symbol, or after a missing key, provider or storage failure. Adding symbols never expands the list.",
                     "“开始每小时更新”会立即获取一次，之后在本次个人会话中跨页面每小时更新这份固定名单：每批向 api.twelvedata.com 发送 \(count) 个请求，每个代码一个，只含该代码和你在“行情”中保存的 Twelve Data 密钥，本地名称不会发送。可能消耗付费额度。在财报页停止、退出个人空间、移除名单内代码，或密钥缺失、服务商或存储出错时停止；新增自选不会扩大名单。")
                 : retrying
                 ? t("Retry sends \(count) request(s) to api.twelvedata.com once, one per symbol, each carrying only that symbol and the Twelve Data key saved in Markets. Local names stay on this Mac. Requests may use paid credits. Nothing retries automatically.",
                     "“补取”将向 api.twelvedata.com 一次性发送 \(count) 个请求，每个代码一个，只含该代码和你在“行情”中保存的 Twelve Data 密钥，本地名称不会发送。可能消耗付费额度。不会自动重试。")
                 : t("Fetch sends \(count) request(s) to api.twelvedata.com, one per symbol, each carrying only that symbol and the Twelve Data key saved in Markets. Local names stay on this Mac. Requests may use paid credits.",
                     "“获取”将向 api.twelvedata.com 发送 \(count) 个请求，每个代码一个，只含该代码和你在“行情”中保存的 Twelve Data 密钥，本地名称不会发送。可能消耗付费额度。"))
                .fixedSize(horizontal: false, vertical: true)
            Text(t("Choosing, searching or cancelling sends nothing and does not read the key.", "勾选、搜索或取消均不发送请求，也不读取密钥。"))
                .foregroundStyle(.secondary)
            if !selection.missing.isEmpty {
                Text(retrying ? t("Uncheck symbols removed from this retry to continue.", "请先取消勾选已退出本次补取的代码。") : t("Uncheck symbols that left the watchlist before continuing.", "请先取消已移出自选的代码。")).foregroundStyle(.orange)
            }
            if rejected {
                Text(t("Access or the watchlist changed. Nothing was sent. Review the selection again.", "授权或自选已变化，未发送任何请求，请重新核对。")).foregroundStyle(.orange)
            }
            HStack {
                Spacer()
                Button(t("Cancel", "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(mode == .hourly ? t("Start hourly", "开始每小时更新") : retrying ? t("Retry \(count)", "补取 \(count) 个") : t("Fetch \(count)", "获取 \(count) 个")) {
                    if confirm(selection) { dismiss() } else { rejected = true }
                }
                .disabled(count == 0 || !selection.missing.isEmpty || rejected)
            }
        }
        .padding(22).frame(width: 560)
        .onChange(of: watch) { selection.update(watch: watch); rejected = false }
    }
}
