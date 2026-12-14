import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Personal-workspace earnings calendar. Mounted only after the user switches to Personal.
// Opening it reads the local calendar file; nothing is written, read from the key store
// or sent over the network until the user presses a button that says so.

struct EarningsPalette {
    let dark: Bool
    var accent: Color { dark ? Color(red: 0.43, green: 0.88, blue: 0.74) : Color(red: 0.02, green: 0.43, blue: 0.34) }
    var negative: Color { dark ? Color(red: 1, green: 0.55, blue: 0.51) : Color(red: 0.76, green: 0.22, blue: 0.18) }
    var warn: Color { dark ? Color(red: 0.98, green: 0.78, blue: 0.42) : Color(red: 0.62, green: 0.4, blue: 0.02) }
    var ink: Color { dark ? Color(white: 0.94) : Color(red: 0.08, green: 0.17, blue: 0.18) }
    var surface: Color { dark ? Color(red: 0.085, green: 0.125, blue: 0.14) : .white }
    var backdrop: Color { dark ? Color(red: 0.041, green: 0.078, blue: 0.09) : Color(red: 0.945, green: 0.955, blue: 0.95) }

    func color(_ outcome: EarningsOutcome) -> Color {
        switch outcome {
        case .beat: accent
        case .miss: negative
        case .callOnly: accent
        case .awaiting, .stale: warn
        case .inline, .noEstimate: ink.opacity(0.6)
        case .upcoming: ink.opacity(0.85)
        }
    }

    func color(_ verdict: EarningsVerdict?) -> Color {
        switch verdict {
        case .beat?: accent
        case .miss?: negative
        default: ink.opacity(0.6)
        }
    }
}

enum EarningsScope: Hashable { case upcoming, reported, all, week }

private struct EarningsNotice: Equatable {
    let en: String
    let zh: String
    var isError = false
}

struct EarningsView: View {
    let chinese: Bool
    let symbols: [String]
    private let client: WebClient?
    private let today: String

    @Environment(\.colorScheme) private var scheme
    @State private var store: EarningsStore
    @State private var scope = EarningsScope.upcoming
    @State private var symbolFilter = ""
    @State private var watchOnly = false
    @State private var selection: String?
    @State private var draft: EarningsDraft?
    @State private var pendingDelete: EarningsEvent?
    @State private var askClear = false
    @State private var askFetch = false
    @State private var fetchTargets: [String] = []
    @State private var fetching = false
    @State private var fetchTask: Task<Void, Never>?
    @State private var notice: EarningsNotice?

    /// `client` defaults to the shared live client, resolved only when the user confirms a fetch.
    init(chinese: Bool, symbols: [String], client: WebClient? = nil, storeURL: URL? = nil, now: Date = Date()) {
        self.chinese = chinese
        self.symbols = symbols
        self.client = client
        today = EarningsDay.string(now)
        _store = State(initialValue: EarningsStore(fileURL: storeURL ?? EarningsStore.defaultFileURL()))
    }

    private var palette: EarningsPalette { EarningsPalette(dark: scheme == .dark) }
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    private var watch: [String] {
        var seen = Set<String>()
        return symbols.compactMap(EarningsCodec.cleanSymbol).filter { seen.insert($0).inserted }
    }

    private var pool: [EarningsEvent] {
        let watched = Set(watch)
        return store.events.filter { (symbolFilter.isEmpty || $0.symbol == symbolFilter) && (!watchOnly || watched.contains($0.symbol)) }
    }

    private func isUpcoming(_ e: EarningsEvent) -> Bool { e.outcome(today: today) == .upcoming }

    private var visible: [EarningsEvent] {
        switch scope {
        case .upcoming: pool.filter(isUpcoming)
        case .reported: Array(pool.filter { !isUpcoming($0) }.reversed())
        case .all, .week: Array(pool.reversed())
        }
    }

    private var selected: EarningsEvent? {
        let rows = visible
        return rows.first { $0.id == selection } ?? rows.first
    }

    private var symbolOptions: [String] { Array(Set(store.events.map(\.symbol)).union(watch)).sorted() }

    // MARK: Body

    var body: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 14) {
                header
                if let notice { banner(notice) }
                if store.events.isEmpty {
                    emptyState
                } else {
                    statStrip
                    HStack(alignment: .top, spacing: 14) {
                        listPanel
                        detailPanel.frame(width: min(440, max(360, geo.size.width * 0.34)))
                    }
                }
            }
            .padding(18)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .background(palette.backdrop)
        .foregroundStyle(palette.ink)
        .task {
            store.load()
            if store.storageFailed {
                let name = store.corruptBackupName ?? "earnings.corrupt.json"
                notice = store.recoveredCorruptFile
                    ? EarningsNotice(en: "The saved calendar could not be read. It was kept as \(name) and a new calendar was started.",
                                     zh: "已保存的日历无法读取，已另存为 \(name)，并开始了新的日历。", isError: true)
                    : EarningsNotice(en: "The saved calendar could not be read and could not be moved aside, so nothing will be written over it.",
                                     zh: "已保存的日历无法读取，也无法另存，因此不会覆盖该文件。", isError: true)
            }
        }
        .onDisappear { fetchTask?.cancel() }
        .sheet(item: $draft) { item in
            EarningsEditor(chinese: chinese, palette: palette, takenIDs: Set(store.events.map(\.id)), draft: item,
                           onSave: { event, oldID in
                               if store.save(edited: event, replacing: oldID) {
                                   selection = event.id
                                   scope = isUpcoming(event) ? .upcoming : .reported
                                   if !symbolFilter.isEmpty, symbolFilter != event.symbol { symbolFilter = "" }
                                   reportStorage()
                               }
                               draft = nil
                           },
                           onCancel: { draft = nil })
        }
        .alert(tr("Delete this entry?", "删除这条记录？"), isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), presenting: pendingDelete) { event in
            Button(tr("Delete", "删除"), role: .destructive) {
                store.delete(id: event.id)
                reportStorage()
            }
            Button(tr("Cancel", "取消"), role: .cancel) {}
        } message: { event in
            Text(tr("\(event.symbol) on \(EarningsFormat.dayShort(event.day, chinese: false)) and its revision history will be removed from this Mac.",
                    "将从本机移除 \(event.symbol) 在 \(EarningsFormat.dayShort(event.day, chinese: true)) 的条目及其修订记录。"))
        }
        .alert(tr("Clear the whole calendar?", "清空整个日历？"), isPresented: $askClear) {
            Button(tr("Clear", "清空"), role: .destructive) {
                store.removeAll()
                reportStorage()
            }
            Button(tr("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(tr("All \(store.events.count) entries and \(store.months.count) forecasts will be removed from this Mac. Export first if you want a copy.",
                    "将从本机移除全部 \(store.events.count) 条记录及 \(store.months.count) 条月份预测。如需保留，请先导出。"))
        }
        .alert(tr("Fetch earnings from Twelve Data?", "从 Twelve Data 获取财报数据？"), isPresented: $askFetch) {
            Button(tr("Fetch", "获取")) { runFetch(fetchTargets) }
            Button(tr("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(tr("Sidegleam will send \(fetchTargets.count) request(s) to api.twelvedata.com, one per symbol: \(fetchTargets.joined(separator: ", ")). Each request carries only the symbol and the Twelve Data key you saved in Markets. Nothing is sent unless you choose Fetch.",
                    "Sidegleam 将向 api.twelvedata.com 发送 \(fetchTargets.count) 个请求，每个代码一个：\(fetchTargets.joined(separator: "、"))。每个请求只包含代码和你在“行情”中保存的 Twelve Data 密钥。只有选择“获取”才会发送。"))
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Earnings calendar", "财报日历")).font(.system(size: 20, weight: .semibold))
                Text(tr("Stored on this Mac. Online only when you ask.", "数据保存在本机，仅在你主动操作时联网。"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button { draft = EarningsDraft(symbol: symbolFilter.isEmpty ? (watch.first ?? "") : symbolFilter, today: today) } label: {
                Label(tr("Add", "添加"), systemImage: "plus")
            }
            Button(action: importFile) { Label(tr("Import JSON…", "导入 JSON…"), systemImage: "square.and.arrow.down") }
            Menu {
                Button(tr("Export calendar…", "导出日历…")) { exportFile(sample: false) }.disabled(store.events.isEmpty)
                Button(tr("Save sample file…", "保存示例文件…")) { exportFile(sample: true) }
                Divider()
                Button(tr("Load synthetic sample", "载入合成示例")) { loadSample() }
                if store.events.contains(where: { $0.source == .sample }) {
                    Button(tr("Remove sample entries", "移除示例条目")) {
                        store.remove(source: .sample)
                        reportStorage()
                    }
                }
                Divider()
                Button(tr("Clear calendar…", "清空日历…"), role: .destructive) { askClear = true }.disabled(store.events.isEmpty)
            } label: {
                Label(tr("Export & more", "导出与更多"), systemImage: "ellipsis.circle")
            }
            .fixedSize()
            Button(action: prepareFetch) {
                if fetching {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(tr("Fetching…", "获取中…"))
                    }
                } else {
                    Label(tr("Fetch from Twelve Data…", "从 Twelve Data 获取…"), systemImage: "arrow.down.circle")
                }
            }
            .disabled(fetching)
            .help(tr("Asks before sending anything. Uses the key saved in Markets.", "发送前会先询问。使用在“行情”中保存的密钥。"))
        }
        .frame(height: 38)
    }

    private func banner(_ item: EarningsNotice) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: item.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(item.isError ? palette.negative : palette.accent)
            Text(chinese ? item.zh : item.en).font(.system(size: 12)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button { notice = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel(tr("Dismiss", "关闭"))
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(palette.surface, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke((item.isError ? palette.negative : palette.accent).opacity(0.35)))
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .background(palette.surface, in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(palette.ink.opacity(0.075)))
    }

    private func stat(_ title: String, _ value: String, _ detail: String, tint: Color? = nil) -> some View {
        card {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                Text(value).font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundStyle(tint ?? palette.ink).lineLimit(1).minimumScaleFactor(0.7)
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var statStrip: some View {
        let s = EarningsMath.stats(pool, today: today)
        return HStack(spacing: 14) {
            if let next = s.next {
                stat(tr("Next report", "下一场财报"), next.symbol,
                     "\(EarningsFormat.dayShort(next.day, chinese: chinese)) · \(EarningsFormat.relative(next.day, today: today, chinese: chinese))")
            } else {
                stat(tr("Next report", "下一场财报"), "—", tr("Nothing scheduled", "暂无安排"))
            }
            stat(tr("Upcoming", "待发布"), "\(s.upcoming)", tr("\(s.upcomingSoon) within 14 days", "14 天内 \(s.upcomingSoon) 场"))
            stat(tr("EPS beat rate", "每股收益超预期比例"), s.beatRate.map { String(format: "%.0f%%", $0) } ?? "—",
                 tr("\(s.beats) beat · \(s.misses) miss · \(s.inline) in line", "超 \(s.beats) · 不及 \(s.misses) · 符合 \(s.inline)"))
            stat(tr("Average EPS surprise", "平均每股收益意外"), EarningsFormat.percent(s.averageSurprisePercent),
                 s.awaiting > 0 ? tr("\(s.awaiting) past entries lack a result", "\(s.awaiting) 条已过期记录缺少结果") : tr("Actual vs estimate", "实际值对比预期"),
                 tint: s.averageSurprisePercent.map { $0 < 0 ? palette.negative : palette.accent })
        }
        .frame(height: 68)
    }

    // MARK: Empty state

    private var emptyState: some View {
        card {
            VStack(spacing: 14) {
                Image(systemName: "calendar.badge.clock").font(.system(size: 40)).foregroundStyle(palette.accent)
                Text(tr("Your earnings calendar is empty", "财报日历还是空的")).font(.system(size: 18, weight: .semibold))
                Text(tr("Add report dates by hand, import a JSON file, or fetch per symbol from Twelve Data with the key you saved in Markets. Nothing leaves this Mac until you choose to fetch.",
                        "可以手动添加发布日期、导入 JSON 文件，或使用在“行情”中保存的密钥按代码从 Twelve Data 获取。在你选择获取之前，任何数据都不会离开本机。"))
                    .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 560)
                HStack(spacing: 10) {
                    Button(tr("Add entry", "添加条目")) { draft = EarningsDraft(symbol: watch.first ?? "", today: today) }
                    Button(tr("Import JSON…", "导入 JSON…"), action: importFile)
                    Button(tr("Load synthetic sample", "载入合成示例")) { loadSample() }
                    Button(tr("Save sample file…", "保存示例文件…")) { exportFile(sample: true) }
                }
                Text(tr("The sample uses invented companies (SMPL.A, SMPL.B, SMPL.C) and can be removed at any time.",
                        "示例使用虚构公司（SMPL.A、SMPL.B、SMPL.C），可随时移除。"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .padding(30)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: List

    private func scopeLabel(_ scope: EarningsScope) -> String {
        switch scope {
        case .upcoming: tr("Upcoming", "待发布") + " \(pool.filter(isUpcoming).count)"
        case .reported: tr("Past", "已过期") + " \(pool.filter { !isUpcoming($0) }.count)"
        case .all, .week: tr("All", "全部") + " \(pool.count)"
        }
    }

    private var listPanel: some View {
        let rows = visible
        let current = selected?.id
        return card {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Picker("", selection: $scope) {
                        Text(scopeLabel(.upcoming)).tag(EarningsScope.upcoming)
                        Text(scopeLabel(.reported)).tag(EarningsScope.reported)
                        Text(scopeLabel(.all)).tag(EarningsScope.all)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 330)
                    Spacer(minLength: 4)
                    if !watch.isEmpty {
                        Toggle(tr("Watchlist only", "仅自选"), isOn: $watchOnly).toggleStyle(.checkbox).font(.system(size: 12))
                    }
                    Picker("", selection: $symbolFilter) {
                        Text(tr("All symbols", "全部代码")).tag("")
                        ForEach(symbolOptions, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().frame(width: 130)
                }
                .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 10)
                columns(date: tr("Date", "日期"), symbol: tr("Symbol", "代码"), period: tr("Period", "财报期"), estimate: tr("EPS est.", "预期"),
                        actual: tr("EPS act.", "实际"), surprise: tr("Surprise", "意外"), status: tr("Result", "结果"))
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 14).padding(.bottom, 6)
                Divider().opacity(0.6)
                if rows.isEmpty {
                    Text(scope == .upcoming ? tr("No upcoming reports match. Add one, import a file or fetch.", "没有符合条件的待发布财报。可以添加、导入或获取。")
                                            : tr("No entries match the current filters.", "没有符合当前筛选条件的条目。"))
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(rows) { event in row(event, selected: event.id == current) }
                        }
                        .padding(6)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func columns(date: String, symbol: String, period: String, estimate: String, actual: String, surprise: String, status: String) -> some View {
        HStack(spacing: 8) {
            Text(date).frame(width: 118, alignment: .leading)
            Text(symbol).frame(maxWidth: .infinity, alignment: .leading)
            Text(period).frame(width: 74, alignment: .leading)
            Text(estimate).frame(width: 62, alignment: .trailing)
            Text(actual).frame(width: 62, alignment: .trailing)
            Text(surprise).frame(width: 60, alignment: .trailing)
            Text(status).frame(width: 84, alignment: .trailing)
        }
        .lineLimit(1)
    }

    private func badge(_ outcome: EarningsOutcome) -> some View {
        let tint = palette.color(outcome)
        return Text(outcome.label(chinese: chinese))
            .font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .foregroundStyle(tint)
            .background(tint.opacity(0.14), in: .capsule)
    }

    private func row(_ e: EarningsEvent, selected: Bool) -> some View {
        let outcome = e.outcome(today: today)
        return Button { selection = e.id } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(EarningsFormat.dayShort(e.day, chinese: chinese)).font(.system(size: 13, weight: .medium)).monospacedDigit()
                    Text(EarningsFormat.relative(e.day, today: today, chinese: chinese)).font(.system(size: 10)).foregroundStyle(.secondary)
                }
                .frame(width: 118, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    Text(e.symbol).font(.system(size: 13, weight: .semibold))
                    Text(e.session.label(chinese: chinese)).font(.system(size: 10)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(e.fiscalPeriod ?? "—").font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 74, alignment: .leading)
                Text(EarningsFormat.eps(e.epsEstimate, currency: e.currency)).frame(width: 62, alignment: .trailing)
                Text(EarningsFormat.eps(e.epsActual, currency: e.currency)).frame(width: 62, alignment: .trailing)
                Text(EarningsFormat.percent(e.epsSurprisePercent)).foregroundStyle(palette.color(outcome)).frame(width: 60, alignment: .trailing)
                badge(outcome).frame(width: 84, alignment: .trailing)
            }
            .font(.system(size: 12)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(selected ? palette.accent.opacity(0.13) : Color.clear, in: .rect(cornerRadius: 9))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(e.symbol), \(EarningsFormat.dayLong(e.day, chinese: chinese)), \(outcome.label(chinese: chinese))")
        .contextMenu {
            Button(tr("Edit…", "编辑…")) { draft = EarningsDraft(event: e) }
            Button(tr("Delete…", "删除…"), role: .destructive) { pendingDelete = e }
        }
    }

    // MARK: Detail

    private func section(_ title: String) -> some View {
        Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
    }

    private func cell(_ title: String, _ value: String, tint: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(tint ?? palette.ink).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func comparison(_ title: String, estimate: String, actual: String, difference: String, percent: String, verdict: EarningsVerdict?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                section(title)
                Spacer()
                if let verdict {
                    let outcome: EarningsOutcome = verdict == .beat ? .beat : (verdict == .miss ? .miss : .inline)
                    badge(outcome)
                }
            }
            HStack(spacing: 8) {
                cell(tr("Estimate", "预期"), estimate)
                cell(tr("Actual", "实际"), actual)
                cell(tr("Difference", "差额"), difference, tint: verdict == nil ? nil : palette.color(verdict))
                cell(tr("Surprise", "意外"), percent, tint: verdict == nil ? nil : palette.color(verdict))
            }
        }
        .padding(10)
        .background(palette.ink.opacity(0.04), in: .rect(cornerRadius: 10))
    }

    private func change(_ now: Double?, _ before: Double?) -> (String, Color) {
        guard let now, let before, now != before else { return ("", palette.ink) }
        return (now > before ? "▲" : "▼", now > before ? palette.accent : palette.negative)
    }

    private func revisions(_ e: EarningsEvent) -> some View {
        let history = e.estimateHistory()
        return VStack(alignment: .leading, spacing: 6) {
            section(tr("Estimate revisions", "预期修订记录"))
            if history.count < 2 {
                Text(history.isEmpty ? tr("No estimate recorded.", "尚无预期数据。")
                                     : tr("No revisions yet. A changed estimate keeps the earlier value here.", "暂无修订。预期变动后，原值会保留在这里。"))
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(Array(history.enumerated()), id: \.offset) { index, item in
                    let previous = index > 0 ? history[index - 1] : nil
                    let eps = change(item.epsEstimate, previous?.epsEstimate)
                    let revenue = change(item.revenueEstimate, previous?.revenueEstimate)
                    HStack(spacing: 6) {
                        Text(index == history.count - 1 ? tr("Current", "当前") : EarningsFormat.dayShort(item.asOf, chinese: chinese))
                            .foregroundStyle(index == history.count - 1 ? palette.ink : palette.ink.opacity(0.65))
                            .frame(width: 96, alignment: .leading)
                        Text(EarningsFormat.eps(item.epsEstimate, currency: e.currency)).frame(width: 58, alignment: .trailing)
                        Text(eps.0).foregroundStyle(eps.1).frame(width: 12)
                        Spacer(minLength: 2)
                        Text(EarningsFormat.amount(item.revenueEstimate, currency: e.currency, chinese: chinese))
                        Text(revenue.0).foregroundStyle(revenue.1).frame(width: 12)
                    }
                    .font(.system(size: 12)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                }
            }
        }
    }

    private func bar(_ value: Double?, peak: Double, tint: Color) -> some View {
        let height: CGFloat = value.map { peak > 0 ? max(2, 50 * abs($0) / peak) : 2 } ?? 0
        return RoundedRectangle(cornerRadius: 2).fill(tint.opacity((value ?? 0) < 0 ? 0.5 : 1)).frame(width: 9, height: height)
    }

    private func trackRecord(_ e: EarningsEvent) -> some View {
        let history = Array(store.events.filter { $0.symbol == e.symbol && $0.epsActual != nil }.suffix(8))
        let peak = history.flatMap { [abs($0.epsActual ?? 0), abs($0.epsEstimate ?? 0)] }.max() ?? 0
        return VStack(alignment: .leading, spacing: 6) {
            section(tr("\(e.symbol) EPS track record", "\(e.symbol) 每股收益历史"))
            if history.isEmpty {
                Text(tr("No reported results for this symbol yet.", "该代码暂无已发布的结果。")).font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(history) { item in
                        VStack(spacing: 3) {
                            HStack(alignment: .bottom, spacing: 2) {
                                bar(item.epsEstimate, peak: peak, tint: palette.ink.opacity(0.28))
                                bar(item.epsActual, peak: peak, tint: palette.color(item.outcome(today: today)))
                            }
                            .frame(height: 50, alignment: .bottom)
                            Text(EarningsFormat.percent(item.epsSurprisePercent)).font(.system(size: 9)).monospacedDigit()
                                .foregroundStyle(palette.color(item.outcome(today: today)))
                            Text(String(item.day.prefix(7))).font(.system(size: 9)).foregroundStyle(.secondary)
                        }
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                    }
                }
                Text(tr("Grey: estimate. Colour: actual. Heights use absolute EPS; losses are drawn lighter.", "灰色为预期，彩色为实际。柱高取每股收益绝对值，亏损以浅色显示。"))
                    .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func detail(_ e: EarningsEvent) -> some View {
        let outcome = e.outcome(today: today)
        let epsVerdict = EarningsMath.verdict(actual: e.epsActual, estimate: e.epsEstimate, tolerance: EarningsMath.epsTolerance)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(e.symbol).font(.system(size: 22, weight: .semibold))
                if let period = e.fiscalPeriod { Text(period).font(.system(size: 13)).foregroundStyle(.secondary) }
                Spacer()
                badge(outcome)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("\(EarningsFormat.dayLong(e.day, chinese: chinese)) · \(e.session.label(chinese: chinese))").font(.system(size: 13, weight: .medium))
                Text("\(EarningsFormat.relative(e.day, today: today, chinese: chinese)) · \(tr("exchange-local date", "交易所当地日期")) · \(e.currency)")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                if outcome == .awaiting {
                    Text(tr("This date has passed and no result is recorded. Edit the entry or fetch again.", "该日期已过但没有记录结果。可以编辑条目或重新获取。"))
                        .font(.system(size: 11)).foregroundStyle(palette.warn).fixedSize(horizontal: false, vertical: true)
                }
            }
            comparison(tr("Earnings per share", "每股收益"),
                       estimate: EarningsFormat.eps(e.epsEstimate, currency: e.currency), actual: EarningsFormat.eps(e.epsActual, currency: e.currency),
                       difference: EarningsFormat.signedEps(e.epsSurprise, currency: e.currency), percent: EarningsFormat.percent(e.epsSurprisePercent), verdict: epsVerdict)
            comparison(tr("Revenue", "营收"),
                       estimate: EarningsFormat.amount(e.revenueEstimate, currency: e.currency, chinese: chinese),
                       actual: EarningsFormat.amount(e.revenueActual, currency: e.currency, chinese: chinese),
                       difference: EarningsFormat.amount(e.revenueSurprise, currency: e.currency, chinese: chinese, signed: true),
                       percent: EarningsFormat.percent(e.revenueSurprisePercent), verdict: e.revenueVerdict)
            revisions(e)
            trackRecord(e)
            Text(tr("Source: \(e.source.label(chinese: false)) · updated \(EarningsFormat.dayShort(EarningsDay.string(e.updatedAt), chinese: false)). “—” means the value was not supplied. EPS basis (GAAP or adjusted) is as supplied.",
                    "来源：\(e.source.label(chinese: true)) · 更新于 \(EarningsFormat.dayShort(EarningsDay.string(e.updatedAt), chinese: true))。“—”表示未提供该数值。每股收益口径（GAAP 或调整后）以来源为准。"))
                .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var detailPanel: some View {
        card {
            VStack(alignment: .leading, spacing: 0) {
                if let e = selected {
                    ScrollView { detail(e).padding(16) }
                    Divider().opacity(0.6)
                    HStack {
                        Button { draft = EarningsDraft(event: e) } label: { Label(tr("Edit…", "编辑…"), systemImage: "pencil") }
                        Spacer()
                        Button(role: .destructive) { pendingDelete = e } label: { Label(tr("Delete…", "删除…"), systemImage: "trash") }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                } else {
                    Text(tr("Select an entry to see actual vs estimate and its revision history.", "选择一条记录，查看实际与预期对比及修订记录。"))
                        .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: Actions

    private func reportStorage() {
        if let rejection = store.lastRejection {
            notice = EarningsNotice(en: rejection.storeMessage(chinese: false), zh: rejection.storeMessage(chinese: true), isError: true)
        } else if store.storageFailed {
            notice = EarningsNotice(en: "The calendar could not be saved to this Mac. Your change is kept only until the app closes.",
                                    zh: "日历无法保存到本机。本次修改仅保留到应用关闭。", isError: true)
        }
    }

    private func loadSample() {
        let summary = store.merge(EarningsSample.events(today: today))
        scope = .all
        notice = EarningsNotice(en: "Loaded the synthetic sample (\(summary.added) new entries). Remove it any time from Export & more.",
                                zh: "已载入合成示例（新增 \(summary.added) 条）。可随时在“导出与更多”中移除。")
        reportStorage()
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = tr("Choose a Sidegleam earnings JSON file", "选择 Sidegleam 财报 JSON 文件")
        panel.prompt = tr("Import", "导入")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= EarningsCodec.maxBytes else { throw EarningsCodecError.tooLarge }
            let result = try EarningsCodec.decode(Data(contentsOf: url), markAs: .imported)
            let priorMonths = store.months.count
            let summary = store.merge(import: result)
            let addedMonths = store.months.count - priorMonths
            scope = .all
            let conflicts = summary.periodConflicts
            let accepted = result.events.count - conflicts.count
            let warning = conflicts.first.map { "Skipped \(conflicts.count) quarter conflict(s), first \($0). " } ?? ""
            let warningZH = conflicts.first.map { "财季冲突跳过 \(conflicts.count) 条，首条 \($0)。" } ?? ""
            notice = EarningsNotice(
                en: warning + "Imported \(accepted) entries: \(summary.added) new, \(summary.updated) updated, \(summary.revised) estimate revisions, \(result.skipped) skipped as invalid. New forecasts: \(addedMonths)/\(result.months.count).",
                zh: warningZH + "已导入 \(accepted) 条：新增 \(summary.added)，更新 \(summary.updated)，预期修订 \(summary.revised)，因无效跳过 \(result.skipped)。新增预测 \(addedMonths)/\(result.months.count)。",
                isError: !conflicts.isEmpty || (result.events.isEmpty && result.months.isEmpty && result.skipped > 0))
            reportStorage()
            if store.lastRejection != nil { return }
        } catch let error as EarningsCodecError {
            notice = EarningsNotice(en: error.message(chinese: false), zh: error.message(chinese: true), isError: true)
        } catch {
            notice = EarningsNotice(en: "The file could not be read.", zh: "无法读取该文件。", isError: true)
        }
    }

    private func exportFile(sample: Bool) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = sample ? "sidegleam-earnings-sample.json" : "sidegleam-earnings.json"
        panel.message = sample ? tr("Save a synthetic sample you can edit and import", "保存可编辑并导入的合成示例")
                               : tr("Export your earnings calendar", "导出你的财报日历")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let events = sample ? EarningsSample.events(today: today) : store.events
            let months = sample ? [:] : store.months
            try EarningsCodec.encode(EarningsCodec.withoutLinks(events), now: Date(), months: months).write(to: url, options: .atomic)
            notice = EarningsNotice(en: "Saved \(events.count) entries and \(months.count) forecasts to \(url.lastPathComponent).", zh: "已将 \(events.count) 条记录及 \(months.count) 条月份预测保存到 \(url.lastPathComponent)。")
        } catch {
            notice = EarningsNotice(en: "The file could not be saved.", zh: "无法保存该文件。", isError: true)
        }
    }

    private func prepareFetch() {
        let targets = symbolFilter.isEmpty ? Array(watch.prefix(8)) : [symbolFilter]
        guard !targets.isEmpty else {
            notice = EarningsNotice(en: "There is no symbol to fetch. Add symbols to your watchlist or pick one in the symbol filter.",
                                    zh: "没有可获取的代码。请先添加自选，或在代码筛选中选择一个。", isError: true)
            return
        }
        fetchTargets = targets
        askFetch = true
    }

    /// Runs only after the user confirmed the dialog. The key is read here, at that moment, and never stored by this view.
    private func runFetch(_ targets: [String]) {
        let key: String
        do {
            guard let saved = try Vault.read("twelveData"), !saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                notice = EarningsNotice(en: EarningsFetchError.missingKey.message(chinese: false), zh: EarningsFetchError.missingKey.message(chinese: true), isError: true)
                return
            }
            key = saved
        } catch {
            notice = EarningsNotice(en: "The saved Twelve Data key could not be read.", zh: "无法读取已保存的 Twelve Data 密钥。", isError: true)
            return
        }
        let provider = TwelveDataEarnings(client: client ?? .live)
        let day = today
        fetching = true
        fetchTask = Task {
            var done = 0
            var total = EarningsMergeSummary()
            var failure: (symbol: String, error: EarningsFetchError)?
            for symbol in targets {
                if Task.isCancelled { break }
                do {
                    let events = try await provider.fetch(symbol: symbol, key: key)
                    if Task.isCancelled { break }
                    let summary = store.reconcile(fetched: events, symbol: symbol, today: day)
                    total.added += summary.added
                    total.updated += summary.updated
                    total.revised += summary.revised
                    done += 1
                } catch {
                    let known = error as? EarningsFetchError ?? .network
                    if failure == nil { failure = (symbol, known) }
                    if known.stopsBatch { break }
                }
            }
            fetching = false
            if Task.isCancelled { return }
            var en = "Twelve Data: \(done) of \(targets.count) symbols fetched (\(total.added) new, \(total.updated) updated, \(total.revised) estimate revisions)."
            var zh = "Twelve Data：已获取 \(done)/\(targets.count) 个代码（新增 \(total.added)，更新 \(total.updated)，预期修订 \(total.revised)）。"
            if let failure {
                en += " \(failure.symbol): \(failure.error.message(chinese: false))."
                zh += " \(failure.symbol)：\(failure.error.message(chinese: true))。"
            }
            notice = EarningsNotice(en: en, zh: zh, isError: failure != nil)
            if done > 0 { scope = .all }
            reportStorage()
        }
    }
}
