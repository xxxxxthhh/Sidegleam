import SwiftUI
import UniformTypeIdentifiers

struct MarketPane: View {
    let chinese: Bool
    let list: Watchlist
    let refresh: () -> Void
    @Binding var automatic: Bool
    @State private var selected: String?
    @State private var editing: Position?
    @State private var imported: [Position] = []
    @State private var error: String?
    @State private var configure = false
    @State private var erase: Position?
    @State private var window = 63
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private var focus: Position? { list.positions.first { $0.symbol == selected } ?? list.positions.first }
    private var status: String { Self.statusText(list, chinese: chinese) }

    /// The Markets status line, also the help of the Overview and Portfolio refresh button.
    static func statusText(_ list: Watchlist, chinese: Bool) -> String {
        func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
        return switch list.status {
        case .missingKey: tr("Set your Twelve Data key first.", "请先设置 Twelve Data 密钥。")
        case .rateLimited: tr("Twelve Data rate limit · retry after ", "Twelve Data 限流 · 可重试时间 ") + (list.retryAfter?.formatted() ?? "—")
        case .denied: tr("Check the API key and plan.", "请检查密钥和订阅权限。")
        case .keyError: tr("Keychain access failed.", "钥匙串访问失败。")
        case .partial: tr("Unavailable. Kept previous data: ", "未能更新，已保留原数据：") + list.failures.union(list.tickFailures.keys).sorted().joined(separator: ", ")
        case .diskError: tr("Cannot read or save markets-v1.json. Original preserved.", "无法读取或保存 markets-v1.json，原文件已保留。")
        case .idle: tr("Refresh sends symbols to enabled sources. Shares and costs stay local.", "刷新会向已启用的数据源发送标的代码。股数和成本留在本机。")
        case .saved: tr("Latest available daily bars saved.", "已保存最新可用日线。")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(tr("Watchlist", "自选行情")).font(.title2.bold())
                Button { editing = Position(symbol: "", shares: 0, cost: nil) } label: {
                    Label(tr("Add", "添加"), systemImage: "plus")
                }.disabled(list.damaged)
                Button(tr("Import…", "导入…"), action: pickFile).disabled(list.damaged)
                Button(tr("Export…", "导出…"), action: export).disabled(list.positions.isEmpty)
                Spacer()
                Button { configure = true } label: { Label("Twelve Data", systemImage: "key") }
                if automatic { Button(tr("Stop auto-refresh", "停止自动刷新")) { automatic = false; list.cancel() } }
                Button(action: refresh) {
                    Label(list.isRefreshing ? tr("Updating…", "更新中…") : tr("Refresh all", "全部刷新"), systemImage: "arrow.clockwise")
                }.buttonStyle(.borderedProminent).disabled(list.isRefreshing || list.positions.isEmpty)
            }
            Text(status).foregroundStyle(.secondary).font(.callout).lineLimit(2).help(status)
            if let position = focus {
                HStack(spacing: 16) {
                    ScrollView {
                        LazyVStack(spacing: 5) {
                            ForEach(list.positions) { item in
                                row(item, active: item.id == position.id)
                            }
                        }.padding(8)
                    }.frame(width: 292).background(.background, in: .rect(cornerRadius: 16))
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(position.symbol).font(.title.bold())
                            Spacer()
                            Button(tr("Edit position", "编辑持仓")) { editing = position }
                            Button(role: .destructive) { erase = position } label: { Image(systemName: "trash") }
                                .help(tr("Remove", "移除"))
                        }
                        if let q = list.quotes[position.symbol], let last = q.bars.last {
                            TimelineView(.periodic(from: .now, by: 60)) { tick in
                                quote(q, last: last, now: tick.date)
                            }
                        } else {
                            ContentUnavailableView(tr("Waiting for prices", "等待行情"), systemImage: "chart.xyaxis.line",
                                description: Text(tr("Set a Twelve Data key, then refresh. No sample prices are used here.", "请设置 Twelve Data 密钥并刷新。个人空间不使用模拟价格。")))
                        }
                    }.padding(22).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(.background, in: .rect(cornerRadius: 16))
                }
            } else {
                ContentUnavailableView {
                    Label(tr("Start your watchlist", "建立你的自选列表"), systemImage: "chart.line.uptrend.xyaxis")
                } description: {
                    Text(tr("Add a symbol or preview a local portfolio JSON. Shares and cost stay on this Mac.", "添加标的或预览本地持仓 JSON。股数和成本仅存储在此 Mac 上。"))
                } actions: {
                    Button(tr("Add a symbol", "添加标的")) { editing = Position(symbol: "", shares: 0, cost: nil) }
                        .buttonStyle(.borderedProminent).disabled(list.damaged)
                }
            }
            HStack {
                Link(tr("Data provided by Twelve Data", "行情由 Twelve Data 提供"), destination: URL(string: "https://twelvedata.com")!)
                Text(tr("Daily data may be delayed. Last bar may be incomplete.", "日线可能延迟，最新一根可能尚未收盘。"))
                Spacer()
                Text(tr("Personal use · local storage", "个人使用 · 本地存储"))
            }.font(.caption).foregroundStyle(.secondary)
        }.padding(22)
        .sheet(item: $editing) { original in
            PositionEditor(chinese: chinese, original: original) { value in
                var next = list.positions
                if let i = next.firstIndex(where: { $0.id == original.id }) { next[i] = value }
                else { next.append(value) }
                try list.replace(next)
                automatic = false
                selected = value.symbol
            }
        }
        .sheet(isPresented: $configure) { ProviderPanel(chinese: chinese, automatic: $automatic, stop: list.cancel) }
        .sheet(isPresented: Binding(get: { !imported.isEmpty }, set: { if !$0 { imported = [] } })) {
            VStack(alignment: .leading, spacing: 16) {
                Text(tr("Import preview", "导入预览")).font(.title2.bold())
                Text(tr("Only new symbols will be added. Existing positions are kept. No credentials, commands or news are imported.", "只添加新标的，已有持仓保持不变。不会导入密钥、命令或新闻。"))
                List(imported) { item in
                    HStack {
                        Text(item.symbol).bold()
                        Spacer()
                        Text(item.shares.formatted() + " @ " + (item.cost?.formatted() ?? "—"))
                        if list.positions.contains(where: { $0.id == item.id }) { Text(tr("Skip", "跳过")) }
                    }
                }
                HStack {
                    Spacer()
                    Button(tr("Cancel", "取消")) { imported = [] }.keyboardShortcut(.cancelAction)
                    Button(tr("Import new symbols", "导入新标的")) {
                        let known = Set(list.positions.map(\.symbol))
                        let merged = list.positions + imported.filter { !known.contains($0.symbol) }
                        imported = []
                        save(merged)
                    }.buttonStyle(.borderedProminent)
                }
            }.padding(22).frame(width: 550, height: 410)
        }
        .alert(tr("Cannot complete request", "操作失败"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(tr("OK", "确定")) { error = nil }
        } message: { Text(error ?? "") }
        .confirmationDialog(tr("Remove position and cached prices?", "移除该持仓和缓存行情？"), isPresented: Binding(get: { erase != nil }, set: { if !$0 { erase = nil } }), titleVisibility: .visible, presenting: erase) { item in
            Button(tr("Remove ", "移除 ") + item.id, role: .destructive) { save(list.positions.filter { $0.id != item.id }) }
        }
    }

    private func row(_ item: Position, active: Bool) -> some View {
        Button { selected = item.symbol } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.symbol).font(.headline)
                    Text(item.shares == 0 ? tr("Watching", "仅关注") : item.shares.formatted() + tr(" shares", " 股")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let q = list.quotes[item.symbol], let last = q.bars.last {
                    VStack(alignment: .trailing) {
                        Text(last.close.formatted() + " " + q.currency).monospacedDigit()
                        Text(last.day).font(.caption).foregroundStyle(.secondary)
                    }
                } else { Text("—") }
            }.padding(12).frame(maxWidth: .infinity).background(active ? Color.teal.opacity(0.14) : .clear, in: .rect(cornerRadius: 10)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func quote(_ q: QuoteHistory, last: DailyPrice, now: Date) -> some View {
        let bars = Array(q.bars.suffix(window))
        let base = MarketData.yearBase(q, at: now)
        let previous = q.bars.dropLast().last?.close
        let change = previous.map { (last.close / $0 - 1) * 100 }
        let ytd = base.map { (last.close / $0 - 1) * 100 }
        let stale = MarketData.isStale(q, at: now)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(last.close.formatted() + " " + q.currency).font(.title.bold()).monospacedDigit()
                Text(tr("Day ", "单日 ") + (change.map { String(format: "%+.2f%%", $0) } ?? "—"))
                Text(tr("YTD ", "年内 ") + (ytd.map { String(format: "%+.2f%%", $0) } ?? "—"))
                Spacer()
                if stale { Label(tr("Stale", "可能过期"), systemImage: "clock.badge.exclamationmark").foregroundStyle(.orange) }
            }
            HStack {
                Text(MarketData.session(q, at: now, chinese: chinese)).foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: $window) {
                    ForEach([21, 63, 252], id: \.self) { n in Text(String(n) + tr("D", "日")).tag(n) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 210)
            }
            PriceChart(prices: bars.map(\.close), tint: last.close >= (bars.first?.close ?? 0) ? .teal : .red, compact: false, chinese: chinese, currency: q.currency, dates: bars.map(\.day)).id(q.symbol + String(window))
            Text(last.day + "  ·  " + q.timezone + tr("  ·  Retrieved ", "  ·  获取于 ") + q.fetchedAt.formatted()).font(.caption).foregroundStyle(.secondary)
        }
    }
    private func save(_ values: [Position]) {
        do { try list.replace(values); automatic = false }
        catch { self.error = tr("Unable to save. Check the 100-symbol limit or local storage.", "无法保存，请检查 100 个标的上限和本地存储。") }
    }
    private func pickFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= 2_000_000 else { throw PositionFile.Issue.oversized }
            imported = try PositionFile.preview(Data(contentsOf: url))
        } catch { self.error = tr("Expected a JSON list or legacy sessions with unique symbols, up to 100 rows and 2 MB.", "请使用 JSON 列表或旧版 sessions 配置，代码不可重复，最多 100 条、2 MB。") }
    }
    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "positions.json"
        panel.message = tr("Contains private holdings and costs. Store securely.", "包含个人持仓与成本，请妥善保存。")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try JSONEncoder().encode(list.positions).write(to: url, options: .atomic) }
        catch { self.error = tr("Export failed.", "导出失败。") }
    }
}
