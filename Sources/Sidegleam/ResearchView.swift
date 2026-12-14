import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Personal research workspace. Mounted only after the user opens it from Personal. Opening it reads the
// local research file; nothing is written, fetched, or sent until the user acts, and no network is used.

struct ResearchPalette {
    let dark: Bool
    var accent: Color { dark ? Color(red: 0.43, green: 0.88, blue: 0.74) : Color(red: 0.02, green: 0.43, blue: 0.34) }
    var negative: Color { dark ? Color(red: 1, green: 0.55, blue: 0.51) : Color(red: 0.76, green: 0.22, blue: 0.18) }
    var warn: Color { dark ? Color(red: 0.98, green: 0.78, blue: 0.42) : Color(red: 0.62, green: 0.4, blue: 0.02) }
    var ink: Color { dark ? Color(white: 0.94) : Color(red: 0.08, green: 0.17, blue: 0.18) }
    var surface: Color { dark ? Color(red: 0.085, green: 0.125, blue: 0.14) : .white }
    var backdrop: Color { dark ? Color(red: 0.041, green: 0.078, blue: 0.09) : Color(red: 0.945, green: 0.955, blue: 0.95) }
    var muted: Color { ink.opacity(0.6) }

    func color(_ s: ResearchStance) -> Color {
        switch s {
        case .constructive: accent
        case .neutralWatch: muted
        case .cautious: warn
        case .bearishAvoid: negative
        }
    }

    func color(_ s: ResearchMonitorStatus) -> Color {
        switch s {
        case .breached: negative
        case .overdue: warn
        case .dueSoon: warn.opacity(0.85)
        case .unread, .ok: s == .ok ? accent : muted
        }
    }

    func signed(_ v: Double?) -> Color {
        guard let v else { return muted }
        return v > 0 ? accent : (v < 0 ? negative : ink)
    }
}

enum ResearchTab: Hashable { case verdicts, monitoring, macro }
enum ResearchSort: Hashable { case recent, excess, name }

/// How an explicit open from a company, Earnings or a stance alert resolves against the loaded records.
enum ResearchFocus: Equatable {
    case select(String, ResearchVisibility, updated: Bool)
    /// The alert's verdict is gone or no longer matches it.
    case alertUnavailable
    /// The named verdict is missing, under another symbol, sample, future-dated, stale or archived.
    case verdictUnavailable
    /// A symbol alone without a usable verdict opens a new draft.
    case draft
    /// As `draft`, but the research file could not be read, so no draft opens.
    case blank

    /// Nil without any explicit target. Never substitutes another verdict for a named one.
    static func resolve(symbol: String?, id: String?, alert: StanceChange?, in verdicts: [ResearchVerdict],
                        today: String, canDraft: Bool) -> ResearchFocus? {
        if let alert {
            guard let target = alert.destination(in: verdicts, today: today) else { return .alertUnavailable }
            return .select(target.verdict.id, target.visibility, updated: target.updated)
        }
        guard let symbol else { return nil }
        let usable = { (v: ResearchVerdict) in v.symbol == symbol && v.active && !v.sample && v.stanceDay <= today }
        if let id {
            guard let exact = verdicts.first(where: { $0.id == id }), usable(exact) else { return .verdictUnavailable }
            return .select(exact.id, .active, updated: false)
        }
        if let latest = verdicts.filter(usable).max(by: { ($0.stanceDay, $0.id) < ($1.stanceDay, $1.id) }) {
            return .select(latest.id, .active, updated: false)
        }
        return canDraft ? .draft : .blank
    }

    /// The monitored item an Earnings edit link names, found again only inside the verdict this focus selected. Nil when
    /// the verdict did not resolve or no longer holds that item ID; never an item from another verdict.
    static func monitor(_ item: String, focus: ResearchFocus?, in verdicts: [ResearchVerdict]) -> (verdict: String, item: ResearchMonitorItem)? {
        guard case .select(let id, _, _) = focus,
              let found = verdicts.first(where: { $0.id == id })?.monitoring.first(where: { $0.id == item }) else { return nil }
        return (id, found)
    }
}

/// Where Research reopens after its sheet closed during the current Personal session. In memory only; never written to
/// disk and holds no record content, unsaved benchmark, observation text, draft, sheet or approval.
struct ResearchReturnPoint: Equatable {
    var tab = ResearchTab.verdicts
    var visibility = ResearchVisibility.active
    var stanceFilter: ResearchStance?
    var sort = ResearchSort.excess
    var attentionOnly = false
    var verdict: String?
    var indicator: String?

    // A failed verdict link does not prevent a deliberate switch to Monitoring or Macro.
    func forReopening(after previous: Self?, unresolved: Bool) -> Self? {
        guard unresolved else { return self }
        guard tab != .verdicts else { return nil }
        var point = previous ?? Self()
        point.tab = tab
        point.indicator = indicator
        point.attentionOnly = attentionOnly
        return point
    }

    /// An explicit target opens Verdicts with no stance filter, in the target's status (Active otherwise). A missing
    /// target selects nothing, even if this point remembered another verdict. Sort, Monitoring and Macro choices stay.
    func focused(_ focus: ResearchFocus?) -> ResearchReturnPoint {
        var point = self
        point.tab = .verdicts
        point.stanceFilter = nil
        point.visibility = .active
        point.verdict = nil
        if case .select(let id, let visibility, _) = focus {
            point.verdict = id
            point.visibility = visibility
        }
        return point
    }

    /// The verdict the detail panel shows. Ordinary browsing falls back to the first visible row; `exact` (an explicit
    /// target that failed or is pending, or any stance alert) shows only the selected row, otherwise nothing.
    static func shown(_ rows: [ResearchVerdict], selected: String?, exact: Bool) -> ResearchVerdict? {
        let match = rows.first { $0.id == selected }
        return exact ? match : match ?? rows.first
    }
}

typealias ResearchReturnMemory = SessionMemory<ResearchReturnPoint>

private struct ResearchNotice: Equatable {
    let en: String
    let zh: String
    var isError = false
}

private enum ResearchSheet: Identifiable {
    case verdict(ResearchVerdictDraft)
    case evidence(String, ResearchEvidenceDraft)
    case monitor(String, ResearchMonitorDraft)
    case indicator(ResearchIndicatorDraft)

    var id: UUID {
        switch self {
        case .verdict(let d): d.id
        case .evidence(_, let d): d.id
        case .monitor(_, let d): d.id
        case .indicator(let d): d.id
        }
    }
}

private enum ResearchPending: Identifiable {
    case verdict(ResearchVerdict)
    case indicator(ResearchIndicator)
    case evidence(String, ResearchEvidence)
    case monitor(String, ResearchMonitorItem)
    case clearAll

    var id: String {
        switch self {
        case .verdict(let v): "v:" + v.id
        case .indicator(let i): "i:" + i.id
        case .evidence(let v, let e): "e:" + v + "/" + e.id
        case .monitor(let v, let m): "m:" + v + "/" + m.id
        case .clearAll: "all"
        }
    }
}

struct ResearchView: View {
    let chinese: Bool
    let positions: [Position]
    let quotes: [String: QuoteHistory]
    private let today: String
    private let snapshotTime: Date
    private let focusSymbol: String?
    private let focusID: String?
    /// Monitored item ID inside `focusID` whose existing editor opens after loading; nil for every ordinary open.
    private let focusMonitor: String?
    private let stanceAlert: StanceChange?
    /// Opens Earnings for a symbol; the second value is the exact report entry id when a date was clicked, nil for the general button.
    private let openEarnings: ((String, String?) -> Void)?
    /// Symbol the still-mounted Earnings calendar opened this sheet for. Its Earnings button dismisses back instead.
    private let calendarSymbol: String?
    private let openMarket: ((ResearchVerdict) -> Bool)?
    /// Opens the local company drawer inside this sheet for an exact listing; nil in Demo, previews without a drawer and tests.
    private let openCompany: ((String) -> Void)?
    private let previewOnly: Bool
    private let polling: ResearchPolling?
    private let staleChanged: ((ResearchVerdict) -> Void)?
    /// Session return point; nil in Demo, previews and tests.
    private let returning: ResearchReturnMemory?
    @State private var returnSession: Int
    /// True while an explicit target is pending or failed: the detail shows only a row the user or target selected, never
    /// the first row, and the return point is not overwritten until the user chooses a verdict.
    @State private var exactOnly: Bool
    @State private var company = CompanyContext()

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var store: ResearchStore
    @State private var tab = ResearchTab.verdicts
    @State private var selectedVerdict: String?
    @State private var selectedIndicator: String?
    @State private var visibility = ResearchVisibility.active
    @State private var stanceFilter: ResearchStance?
    @State private var sort = ResearchSort.excess
    @State private var attentionOnly = false
    @State private var sheet: ResearchSheet?
    @State private var pending: ResearchPending?
    @State private var notice: ResearchNotice?
    @State private var benchmarkText = ""
    @State private var remotePreview = false
    @State private var obsDay = ""
    @State private var obsValue = ""

    /// `storeURL` and `now` exist for tests and previews; the app passes neither.
    init(chinese: Bool, positions: [Position], quotes: [String: QuoteHistory], storeURL: URL? = nil, now: Date = Date(),
         staleChanged: ((ResearchVerdict) -> Void)? = nil, previewVisibility: ResearchVisibility = .active, coveragePreview: CompanyContext? = nil, polling: ResearchPolling? = nil, focusSymbol: String? = nil, focusID: String? = nil, focusMonitor: String? = nil, stanceAlert: StanceChange? = nil, openMarket: ((ResearchVerdict) -> Bool)? = nil, openEarnings: ((String, String?) -> Void)? = nil, calendarSymbol: String? = nil, openCompany: ((String) -> Void)? = nil,
         returning: ResearchReturnMemory? = nil) {
        self.focusSymbol = focusSymbol
        self.focusID = focusID
        self.focusMonitor = focusID == nil ? nil : focusMonitor
        self.stanceAlert = stanceAlert
        self.openEarnings = openEarnings
        self.calendarSymbol = calendarSymbol
        self.openMarket = openMarket
        self.openCompany = openCompany
        self.previewOnly = storeURL != nil
        self.polling = polling
        self.staleChanged = staleChanged
        self.chinese = chinese
        self.positions = positions
        self.quotes = quotes
        snapshotTime = now
        today = ResearchDay.string(now)
        let memory = storeURL == nil ? returning : nil
        self.returning = memory
        _returnSession = State(initialValue: memory?.session ?? 0)
        let focusing = focusSymbol != nil || stanceAlert != nil
        _exactOnly = State(initialValue: focusing)
        // An explicit target never starts from the remembered Verdicts filters or selection; it resolves after loading.
        let start = focusing ? (memory?.point ?? ResearchReturnPoint()).focused(nil) : memory?.point ?? ResearchReturnPoint()
        _tab = State(initialValue: start.tab)
        _visibility = State(initialValue: start.visibility)
        _stanceFilter = State(initialValue: start.stanceFilter)
        _sort = State(initialValue: start.sort)
        _attentionOnly = State(initialValue: start.attentionOnly)
        _selectedVerdict = State(initialValue: start.verdict)
        _selectedIndicator = State(initialValue: start.indicator)
        let archive = ResearchStore(fileURL: storeURL ?? ResearchStore.defaultFileURL())
        if storeURL != nil {
            archive.load()
            _benchmarkText = State(initialValue: archive.benchmark)
            _visibility = State(initialValue: previewVisibility)
        }
        if let coveragePreview, storeURL != nil {
            _company = State(initialValue: coveragePreview)
            // Coverage previews open Monitoring; one given Earnings links previews the verdict detail row instead.
            _tab = State(initialValue: openEarnings == nil ? .monitoring : .verdicts)
        }
        _store = State(initialValue: archive)
        _obsDay = State(initialValue: ResearchDay.string(now))
    }

    private var palette: ResearchPalette { ResearchPalette(dark: scheme == .dark) }
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    private var held: [String: Double] {
        var m: [String: Double] = [:]
        for p in positions where p.shares.isFinite { m[p.symbol.uppercased(), default: 0] += p.shares }
        return m
    }

    private func excessLabel(_ value: Double?) -> String {
        guard value != nil else { return "—" }
        return ResearchFormat.percent(value).replacingOccurrences(of: "%", with: tr(" pp", " 个百分点"))
    }

    private func comparisonNote(_ p: ResearchPerformance) -> Text {
        let name = store.benchmark
        if p.daysHeld == nil { return Text(tr("Stance date has not arrived.", "尚未到立场日期。")) }
        guard let end = p.lastDay else {
            return Text(tr("Excess requires a dated close. Manual prices have no date.", "超额收益需要有日期的收盘价，手动价格没有日期。"))
        }
        guard let start = p.benchmarkStart else {
            return Text(tr("No \(name) close on or before the stance date.", "立场日及之前没有 \(name) 收盘价。"))
        }
        if p.benchmarkChangePct == nil {
            return Text(tr("No usable \(name) close for \(end). Latest · \(p.benchmarkLatest ?? "—")", "\(end) 缺少可用的 \(name) 收盘价。最新日期 · \(p.benchmarkLatest ?? "—")"))
        }
        return Text(tr("Benchmark closes · ", "基准收盘区间 · ") + name + "  " + start + " → " + end)
    }

    private func perf(_ v: ResearchVerdict) -> ResearchPerformance {
        ResearchMath.performance(of: v, quotes: quotes, benchmark: store.benchmark, today: today)
    }

    private var visibleVerdicts: [ResearchVerdict] {
        let rows = store.verdicts.filter { visibility.includes($0) && (stanceFilter == nil || $0.stance == stanceFilter) }
        switch sort {
        case .recent: return rows
        case .name: return rows.sorted { ($0.company.lowercased(), $0.id) < ($1.company.lowercased(), $1.id) }
        case .excess:
            return ResearchMath.rankedByExcess(rows, quotes: quotes, benchmark: store.benchmark, today: today)
        }
    }

    private var current: ResearchVerdict? {
        ResearchReturnPoint.shown(visibleVerdicts, selected: selectedVerdict, exact: exactOnly || stanceAlert != nil)
    }

    private var returnPoint: ResearchReturnPoint {
        ResearchReturnPoint(tab: tab, visibility: visibility, stanceFilter: stanceFilter, sort: sort,
                            attentionOnly: attentionOnly, verdict: selectedVerdict, indicator: selectedIndicator)
    }

    private func apply(_ point: ResearchReturnPoint) {
        tab = point.tab
        visibility = point.visibility
        stanceFilter = point.stanceFilter
        sort = point.sort
        attentionOnly = point.attentionOnly
        selectedVerdict = point.verdict
        selectedIndicator = point.indicator
    }

    /// A verdict the user chose (row, Monitoring, saved editor) ends a failed target's empty detail.
    private func select(_ id: String) {
        selectedVerdict = id
        exactOnly = false
    }

    private var currentIndicator: ResearchIndicator? { store.indicators.first { $0.id == selectedIndicator } ?? store.indicators.first }

    // MARK: Body

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let polling, let address = polling.address {
                HStack {
                    Label(URL(string: address)?.host ?? "HTTPS", systemImage: "clock.arrow.circlepath").lineLimit(1)
                    if let reason = polling.paused {
                        Text(reason == .failed ? tr("Checks paused · fetch failed", "检查已暂停 · 获取失败") : tr("Checks paused · conflicting export", "检查已暂停 · 导出版本冲突")).foregroundStyle(.orange)
                        if polling.busy { ProgressView().controlSize(.small) }
                    }
                    else if polling.busy { ProgressView().controlSize(.small) }
                    else if let next = polling.next {
                        if polling.cadence == .daily {
                            // Every 24 hours from approval. Include the date so tomorrow's check is not read as today's.
                            Text(tr("Every 24 hours · Next check", "每 24 小时 · 下次检查"))
                            Text(next.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: chinese ? "zh_Hans_CN" : "en_US"))))
                        } else {
                            Text(tr("Hourly · Next check", "每小时 · 下次检查")); Text(next, style: .time)
                        }
                    }
                    Spacer()
                    if polling.paused != nil {
                        // The review sheet shows the pause reason and offers a one-time retry.
                        Button(tr("Review and retry…", "查看并重试…")) { remotePreview = true }
                            .help(tr("Open the snapshot review to see why checks paused and retry once.", "打开快照审阅，查看暂停原因并可重试一次。"))
                    } else {
                        Button(polling.updated ? tr("Review new snapshot", "查看新快照") : tr("Review snapshot", "查看快照")) { remotePreview = true }
                    }
                    Button(tr("Stop and clear", "停止并清除缓存")) { polling.stop() }
                }.font(.callout)
            }
            if let notice { banner(notice) }
            if store.verdicts.isEmpty && store.indicators.isEmpty {
                emptyState
            } else {
                strip
                switch tab {
                case .verdicts: verdictsBody
                case .monitoring: monitoringBody
                case .macro: macroBody
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.backdrop)
        .foregroundStyle(palette.ink)
        .task {
            store.load()
            if !previewOnly && WorkspaceAccess.shared.enabled {
                company = CompanyContext.read(research: nil, earnings: EarningsStore.defaultFileURL(), today: today)
            }
            if let focus = ResearchFocus.resolve(symbol: focusSymbol, id: focusID, alert: stanceAlert, in: store.verdicts,
                                                 today: today, canDraft: !store.storageFailed) {
                apply(returnPoint.focused(focus))
                switch focus {
                case .select(_, _, let updated):
                    exactOnly = false
                    if updated {
                        notice = ResearchNotice(en: "The stance has changed since this alert. Showing the current record.",
                                                zh: "提醒后立场或日期已有更新，当前显示最新记录。")
                    }
                    // Earnings edit link: the existing editor after loading, inside the sheet's first presentation.
                    if let focusMonitor {
                        if let target = ResearchFocus.monitor(focusMonitor, focus: focus, in: store.verdicts) {
                            sheet = .monitor(target.verdict, ResearchMonitorDraft(editing: target.item))
                        } else {
                            notice = ResearchNotice(en: "This monitored item is no longer in the verdict. Nothing was changed.",
                                                    zh: "该判断中已找不到此跟踪项，未做任何更改。", isError: true)
                        }
                    }
                case .alertUnavailable:
                    notice = ResearchNotice(en: "The original verdict is unavailable. Select another record to review.",
                                            zh: "原研究判断已不可用，请手动选择其他记录核对。", isError: true)
                case .verdictUnavailable:
                    notice = ResearchNotice(en: "The selected verdict is unavailable. Check its status or listing.", zh: "指定判断已不可用，请检查判断状态和标的代码。", isError: true)
                case .draft:
                    sheet = .verdict(ResearchVerdictDraft(symbol: focusSymbol ?? "", today: today))
                case .blank:
                    break
                }
            }
            benchmarkText = store.benchmark
            if store.storageFailed {
                notice = store.recoveredCorruptFile
                    ? ResearchNotice(en: "The saved research file could not be read. It was kept as research.corrupt.json and a new workspace was started.",
                                     zh: "已保存的研究文件无法读取，已另存为 research.corrupt.json，并开始了新的工作区。", isError: true)
                    : ResearchNotice(en: "The saved research file could not be read and could not be moved aside. Changes are kept in memory only until you clear the workspace.",
                                     zh: "已保存的研究文件无法读取，也无法移开。在清空工作区之前，改动只保留在内存中。", isError: true)
            }
        }
        .onChange(of: returnPoint, initial: true) { _, point in
            if let returning, let next = point.forReopening(after: returning.point, unresolved: exactOnly) {
                returning.remember(next, session: returnSession)
            }
        }
        .sheet(isPresented: $remotePreview) {
            ResearchSnapshotView(chinese: chinese, store: store, polling: polling, staleChanged: staleChanged) {
                notice = ResearchNotice(en: "Reviewed snapshot changes saved locally.", zh: "复核的快照变更已保存到本机。")
            }
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .verdict(let d):
                ResearchVerdictEditor(chinese: chinese, draft: d, onSave: { v, old in
                    if let saved = store.save(v, replacing: old) { select(saved.id); tab = .verdicts }
                    reportStorage()
                    sheet = nil
                }, onCancel: { sheet = nil })
            case .evidence(let vid, let d):
                ResearchEvidenceEditor(chinese: chinese, draft: d, onSave: { e in
                    mutate(vid) { v in
                        if let i = v.evidence.firstIndex(where: { $0.id == e.id }) { v.evidence[i] = e } else { v.evidence.append(e) }
                    }
                    sheet = nil
                }, onCancel: { sheet = nil })
            case .monitor(let vid, let d):
                ResearchMonitorEditor(chinese: chinese, draft: d, onSave: { m in
                    mutate(vid) { v in
                        if let i = v.monitoring.firstIndex(where: { $0.id == m.id }) { v.monitoring[i] = m } else { v.monitoring.append(m) }
                    }
                    sheet = nil
                }, onCancel: { sheet = nil })
            case .indicator(let d):
                ResearchIndicatorEditor(chinese: chinese, draft: d, onSave: { i, old in
                    if let saved = store.save(i, replacing: old) { selectedIndicator = saved.id; tab = .macro }
                    reportStorage()
                    sheet = nil
                }, onCancel: { sheet = nil })
            }
        }
        .alert(pendingTitle, isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { item in
            Button(tr("Delete", "删除"), role: .destructive) { confirm(item) }
            Button(tr("Cancel", "取消"), role: .cancel) {}
        } message: { item in Text(pendingMessage(item)) }
    }

    private var pendingTitle: String {
        switch pending {
        case .clearAll?: tr("Clear the whole research workspace?", "清空整个研究工作区？")
        case .indicator?: tr("Delete this indicator?", "删除这个指标？")
        case .evidence?: tr("Delete this evidence?", "删除这条证据？")
        case .monitor?: tr("Delete this monitored item?", "删除这个跟踪项？")
        default: tr("Delete this verdict?", "删除这个判断？")
        }
    }

    private func pendingMessage(_ item: ResearchPending) -> String {
        switch item {
        case .clearAll: tr("All \(store.verdicts.count) verdicts and \(store.indicators.count) indicators will be removed from this Mac. Export first if you want a copy.",
                           "将从本机移除全部 \(store.verdicts.count) 个判断和 \(store.indicators.count) 个指标。如需保留，请先导出。")
        case .verdict(let v): tr("\(v.symbol), with its evidence and monitored items, will be removed from this Mac.", "将从本机移除 \(v.symbol) 及其证据和跟踪项。")
        case .indicator(let i): tr("\(i.name) and its \(i.observations.count) observations will be removed from this Mac.", "将从本机移除 \(i.name) 及其 \(i.observations.count) 条观测。")
        case .evidence(_, let e): tr("“\(e.title)” will be removed from this Mac.", "将从本机移除“\(e.title)”。")
        case .monitor(_, let m): tr("“\(m.metric)” will be removed from this Mac.", "将从本机移除“\(m.metric)”。")
        }
    }

    private func confirm(_ item: ResearchPending) {
        switch item {
        case .clearAll: store.removeAll(); selectedVerdict = nil; selectedIndicator = nil; benchmarkText = ""
        case .verdict(let v): store.deleteVerdict(id: v.id)
        case .indicator(let i): store.deleteIndicator(id: i.id)
        case .evidence(let vid, let e): mutate(vid) { $0.evidence.removeAll { $0.id == e.id } }
        case .monitor(let vid, let m): mutate(vid) { $0.monitoring.removeAll { $0.id == m.id } }
        }
        reportStorage()
    }

    private func mutate(_ id: String, _ change: (inout ResearchVerdict) -> Void) {
        guard var v = store.verdict(id: id) else { return }
        change(&v)
        store.save(v, replacing: id)
        reportStorage()
    }

    private func reportStorage() {
        if store.capacityExceeded {
            notice = ResearchNotice(en: "The combined archive exceeds the limit. No entries were imported.",
                                    zh: "合并后存档超出容量限制，本次没有导入任何条目。", isError: true)
        } else if store.storageFailed {
            notice = ResearchNotice(en: "The change could not be saved to disk. It is kept in memory until the window closes.",
                                    zh: "改动无法写入磁盘，仅保留在内存中，关闭窗口后会丢失。", isError: true)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Research", "研究")).font(.system(size: 20, weight: .semibold))
                Text(tr("Local notes · Optional import", "本地笔记 · 可选导入"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Picker("", selection: $tab) {
                Text(tr("Verdicts", "判断")).tag(ResearchTab.verdicts)
                Text(tr("Monitoring", "跟踪")).tag(ResearchTab.monitoring)
                Text(tr("Macro", "宏观")).tag(ResearchTab.macro)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 250)
            Spacer(minLength: 8)
            Button { addPrimary() } label: {
                Label(tab == .macro ? tr("Add indicator", "添加指标") : tr("Add verdict", "添加判断"), systemImage: "plus")
            }
            Button(action: importFile) { Label(tr("Import JSON…", "导入 JSON…"), systemImage: "square.and.arrow.down") }
            Menu {
                Button(tr("Fetch HTTPS snapshot…", "获取 HTTPS 快照…")) { remotePreview = true }.disabled(previewOnly)
                Button(tr("Export workspace…", "导出工作区…")) { exportFile(sample: false) }.disabled(store.verdicts.isEmpty && store.indicators.isEmpty)
                Button(tr("Save sample file…", "保存示例文件…")) { exportFile(sample: true) }
                Divider()
                Button(tr("Load synthetic sample", "载入合成示例")) { loadSample() }
                if store.hasSamples {
                    Button(tr("Remove sample entries", "移除示例条目")) { store.removeSamples(); reportStorage() }
                }
                Divider()
                Button(tr("Add the other kind…", "添加另一类…")) { addOther() }
                Button(tr("Clear workspace…", "清空工作区…"), role: .destructive) { pending = .clearAll }
                    .disabled(store.verdicts.isEmpty && store.indicators.isEmpty)
            } label: { Label(tr("Export & more", "导出与更多"), systemImage: "ellipsis.circle") }
            .fixedSize()
        }
        .frame(height: 40)
    }

    private func addPrimary() {
        if tab == .macro { sheet = .indicator(ResearchIndicatorDraft()) } else { sheet = .verdict(ResearchVerdictDraft(symbol: "", today: today)) }
    }

    private func addOther() {
        if tab == .macro { sheet = .verdict(ResearchVerdictDraft(symbol: "", today: today)) } else { sheet = .indicator(ResearchIndicatorDraft()) }
    }

    private func banner(_ item: ResearchNotice) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: item.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(item.isError ? palette.negative : palette.accent)
            Text(chinese ? item.zh : item.en).font(.system(size: 12)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button { notice = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(tr("Dismiss", "关闭"))
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(palette.surface, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke((item.isError ? palette.negative : palette.accent).opacity(0.35)))
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .background(palette.surface, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.ink.opacity(0.075)))
    }

    private func stat(_ title: String, _ value: String, _ detail: String, tint: Color? = nil) -> some View {
        card {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                Text(value).font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundStyle(tint ?? palette.ink).lineLimit(1).minimumScaleFactor(0.7)
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Summary strip

    private var strip: some View {
        HStack(spacing: 12) {
            if tab == .macro {
                macroStrip
            } else {
                let s = ResearchMath.summary(store.verdicts, quotes: quotes, positions: positions, benchmark: store.benchmark, today: today)
                stat(tr("Open verdicts", "进行中的判断"), "\(s.open)",
                     tr("\(s.byStance[.constructive] ?? 0) constructive · \(s.byStance[.cautious] ?? 0) cautious · \(s.byStance[.bearishAvoid] ?? 0) avoid",
                        "积极 \(s.byStance[.constructive] ?? 0) · 谨慎 \(s.byStance[.cautious] ?? 0) · 回避 \(s.byStance[.bearishAvoid] ?? 0)"))
                stat(tr("Needs attention", "需要关注"), "\(s.overdue + s.breached)",
                     tr("\(s.breached) breached · \(s.overdue) overdue", "已触发 \(s.breached) · 逾期 \(s.overdue)"),
                     tint: s.overdue + s.breached > 0 ? palette.warn : nil)
                stat(tr("Average since stance", "立场以来平均"), ResearchFormat.percent(s.averageChangePct),
                     tr("Only verdicts with a price", "仅含有价格的判断"), tint: s.averageChangePct.map { palette.signed($0) })
                stat(store.benchmark.isEmpty ? tr("Versus benchmark", "相对基准") : tr("Versus \(store.benchmark)", "相对 \(store.benchmark)"),
                     excessLabel(s.averageRelativePct),
                     s.heldAgainstStance > 0 ? tr("\(s.heldAgainstStance) held against an Avoid stance", "\(s.heldAgainstStance) 个持仓与“回避”立场冲突")
                                             : tr("Matched closes · \(s.comparable)/\(s.open)", "同日可比 · \(s.comparable)/\(s.open)"),
                     tint: s.averageRelativePct.map { palette.signed($0) })
            }
        }
        .frame(height: 64)
    }

    private var macroStrip: some View {
        let trends = store.indicators.compactMap { i in
            ResearchMath.trend(of: ResearchMath.series(of: i, quotes: quotes), unit: i.unit, decimals: i.decimals, today: today)
        }
        let stale = trends.filter { ($0.staleDays ?? 0) > 7 }.count
        return Group {
            stat(tr("Indicators", "指标"), "\(store.indicators.count)", tr("\(trends.count) with data", "\(trends.count) 个有数据"))
            stat(tr("Rising", "上行"), "\(trends.filter { $0.direction == .up }.count)", tr("30-day change, else last step", "30 天变化，不足则看最近一步"))
            stat(tr("Falling", "下行"), "\(trends.filter { $0.direction == .down }.count)", tr("Flat: \(trends.filter { $0.direction == .flat }.count)", "持平：\(trends.filter { $0.direction == .flat }.count)"))
            stat(tr("Not updated for 7+ days", "超过 7 天未更新"), "\(stale)", tr("Latest observation vs today", "最新观测与今天相比"), tint: stale > 0 ? palette.warn : nil)
        }
    }

    // MARK: Empty state

    private var emptyState: some View {
        card {
            VStack(spacing: 14) {
                Image(systemName: "text.book.closed").font(.system(size: 40)).foregroundStyle(palette.accent)
                Text(tr("Your research workspace is empty", "研究工作区还是空的")).font(.system(size: 18, weight: .semibold))
                Text(tr("Record a verdict with its thesis, evidence and the items you will keep checking. Track macro indicators by typing observations. Everything stays on this Mac, and nothing is loaded until you add or import it.",
                        "记录判断及其论点、证据，以及你将持续检查的事项；手动录入观测来跟踪宏观指标。所有内容保存在本机，在你添加或导入之前不会载入任何数据。"))
                    .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 580)
                HStack(spacing: 10) {
                    Button(tr("Add verdict", "添加判断")) { sheet = .verdict(ResearchVerdictDraft(symbol: "", today: today)) }
                    Button(tr("Add indicator", "添加指标")) { sheet = .indicator(ResearchIndicatorDraft()) }
                    Button(tr("Import JSON…", "导入 JSON…"), action: importFile)
                    Button(tr("Load synthetic sample", "载入合成示例")) { loadSample() }
                    Button(tr("Save sample file…", "保存示例文件…")) { exportFile(sample: true) }
                }
                Text(tr("The sample uses invented companies (SMPL.A, SMPL.B, SMPL.C) and indicators, and can be removed at any time.",
                        "示例使用虚构公司（SMPL.A、SMPL.B、SMPL.C）和指标，可随时移除。"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Verdicts

    private var verdictsBody: some View {
        HStack(alignment: .top, spacing: 12) {
            verdictList
            detail.frame(width: 410)
        }
    }

    private var verdictList: some View {
        let rows = visibleVerdicts
        let cur = current?.id
        return card {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Picker("", selection: $sort) {
                        Text(tr("Recent", "最近")).tag(ResearchSort.recent)
                        Text(tr("Excess", "超额")).tag(ResearchSort.excess)
                        Text(tr("Name", "名称")).tag(ResearchSort.name)
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 190)
                    Picker("", selection: $stanceFilter) {
                        Text(tr("All stances", "全部立场")).tag(ResearchStance?.none)
                        ForEach(ResearchStance.allCases, id: \.self) { Text($0.label(chinese: chinese)).tag(ResearchStance?.some($0)) }
                    }
                    .labelsHidden().frame(width: 114)
                    Picker(tr("Status", "状态"), selection: $visibility) {
                        ForEach(ResearchVisibility.allCases, id: \.self) { state in
                            Text(state.label(chinese) + " · " + String(store.verdicts.count(where: state.includes))).tag(state)
                        }
                    }.labelsHidden().frame(width: 112)
                    Spacer(minLength: 4)
                    Text(tr("Base", "基准")).font(.system(size: 11)).foregroundStyle(.secondary).help(tr("Benchmark", "比较基准"))
                    TextField("SMH", text: $benchmarkText)
                        .textFieldStyle(.roundedBorder).frame(width: 74)
                        .onSubmit { store.setBenchmark(benchmarkText); benchmarkText = store.benchmark; reportStorage() }
                        .help(tr("A quote symbol the app already has daily prices for. Press Return to save. Empty means none.",
                                 "应用已有日线价格的行情代码。按回车保存，留空表示不使用。"))
                }
                .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
                verdictColumns(tr("Company", "公司"), tr("Stance", "立场"), tr("Since", "以来"), tr("Excess (pp)", "超额(点)"), tr("Days", "天数"))
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 20).padding(.bottom, 4)
                Divider().opacity(0.5)
                if rows.isEmpty {
                    Text(store.verdicts.isEmpty ? tr("No verdicts yet. Add one, or import a file.", "还没有判断。请添加或导入文件。")
                                                : visibility == .active && store.verdicts.contains(where: ResearchVisibility.stale.includes)
                                                ? tr("No active matches. Choose Stale to review expired verdicts.", "没有匹配的进行中判断。切换到“已过期”可复核过期判断。")
                                                : tr("No verdicts match the filters.", "没有符合筛选条件的判断。"))
                        .font(.system(size: 13)).foregroundStyle(.secondary).padding(20)
                    Spacer(minLength: 0)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(rows) { verdictRow($0, selected: $0.id == cur).id($0.id) }
                            }.padding(6)
                        }
                        // An alert target, an explicit target or a restored selection is scrolled into view.
                        .onAppear { if let cur, stanceAlert != nil || selectedVerdict == cur { proxy.scrollTo(cur, anchor: .center) } }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func verdictColumns(_ a: String, _ b: String, _ c: String, _ d: String, _ e: String) -> some View {
        HStack(spacing: 8) {
            Text(a).frame(maxWidth: .infinity, alignment: .leading)
            Text(b).frame(width: 96, alignment: .leading)
            Text(c).frame(width: 58, alignment: .trailing)
            Text(d).frame(width: 72, alignment: .trailing)
            Text(e).frame(width: 42, alignment: .trailing)
        }.lineLimit(1)
    }

    private func stanceChip(_ s: ResearchStance) -> some View {
        Text(s.label(chinese: chinese)).font(.system(size: 11, weight: .medium)).foregroundStyle(palette.color(s)).lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 7).padding(.vertical, 2).background(palette.color(s).opacity(0.14), in: .capsule)
    }

    private func verdictRow(_ v: ResearchVerdict, selected: Bool) -> some View {
        let p = perf(v)
        let attention = v.active && v.monitoring.contains { ResearchMath.status(of: $0, today: today).needsAttention }
        return Button { select(v.id) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(v.company).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        if attention { Image(systemName: "exclamationmark.circle.fill").font(.system(size: 11)).foregroundStyle(palette.warn) }
                        if v.stale == true { Image(systemName: "clock.badge.exclamationmark").foregroundStyle(palette.warn).help(tr("Stale verdict", "判断已过期")) }
                        if v.archived { Image(systemName: "archivebox").font(.system(size: 10)).foregroundStyle(.secondary) }
                    }
                    Text(v.symbol).font(.system(size: 10)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                stanceChip(v.stance).frame(width: 96, alignment: .leading)
                Text(ResearchFormat.percent(p.changePct)).foregroundStyle(palette.signed(p.changePct)).frame(width: 58, alignment: .trailing)
                Text(ResearchFormat.percent(p.relativePct).replacingOccurrences(of: "%", with: "")).foregroundStyle(palette.signed(p.relativePct)).frame(width: 72, alignment: .trailing)
                Text(p.daysHeld.map(String.init) ?? "—").foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
            }
            .font(.system(size: 12)).monospacedDigit().lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(selected ? palette.accent.opacity(0.13) : Color.clear, in: .rect(cornerRadius: 9))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(v.symbol), \(v.stance.label(chinese: chinese))")
        .contextMenu {
            Button(tr("Edit…", "编辑…")) { sheet = .verdict(ResearchVerdictDraft(editing: v)) }
            Button(v.archived ? tr("Reopen", "重新打开") : tr("Archive", "归档")) { store.setArchived(!v.archived, id: v.id); reportStorage() }
            Button(tr("Delete…", "删除…"), role: .destructive) { pending = .verdict(v) }
        }
    }

    // MARK: Verdict detail

    private func section(_ title: String, count: Int? = nil, add: (() -> Void)? = nil) -> some View {
        HStack {
            Text(title + (count.map { " \($0)" } ?? "")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            Spacer()
            if let add { Button(action: add) { Label(tr("Add", "添加"), systemImage: "plus").font(.system(size: 11)) }.buttonStyle(.borderless) }
        }
    }

    private func cell(_ title: String, _ value: String, tint: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(tint ?? palette.ink).lineLimit(1).minimumScaleFactor(0.75)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var detail: some View {
        card {
            if let v = current { verdictDetail(v) } else {
                Text(tr("Select a verdict.", "请选择一个判断。")).font(.system(size: 13)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// The research symbol opened from the Earnings page, whose calendar stays mounted under the sheet; nil elsewhere.
    static func calendarSource(page: SectionID, symbol: String?) -> String? { page == .earnings ? symbol : nil }
    /// True only for the listing the calendar opened; any other listing opens Earnings explicitly.
    nonisolated static func returnsToCalendar(_ symbol: String, calendarSymbol: String?) -> Bool { calendarSymbol == symbol }
    /// The exact listing the Company button opens: any real verdict (watchlist or not, stale or archived), never a sample.
    static func companyListing(_ v: ResearchVerdict) -> String? { v.sample ? nil : v.symbol }

    /// A report date opens exactly that entry, even when the calendar underneath shows the same symbol.
    private func reportLink(_ event: EarningsEvent, symbol: String, open: @escaping (String, String?) -> Void) -> some View {
        Button { open(symbol, event.id) } label: {
            Text(verbatim: event.day).foregroundStyle(palette.accent).underline()
        }
            .buttonStyle(.plain)
            .help(tr("Open this report in Earnings", "在财报中打开这一场"))
            .accessibilityHint(tr("Opens Earnings and selects this report", "打开财报并选中这一场"))
    }

    private func earningsRow(_ v: ResearchVerdict, now: Date, openEarnings: @escaping (String, String?) -> Void) -> some View {
        let today = EarningsDay.string(now)
        return HStack {
            if let report = company.lastReport(v.symbol, today: today),
               let count = company.readingsSinceReport(v, today: today) {
                HStack(spacing: 0) {
                    Text(tr("Readings after ", "财报后更新 · "))
                    reportLink(report, symbol: v.symbol, open: openEarnings)
                    Text("  ·  \(count)/\(v.monitoring.count)")
                }
            }
            if let next = company.nextReport(v.symbol, today: today, now: now, quote: quotes[v.symbol]) {
                HStack(spacing: 0) {
                    Text(tr("Next ", "下次财报 "))
                    reportLink(next, symbol: v.symbol, open: openEarnings)
                }
            }
            if company.unavailable { Text(tr("Calendar unavailable", "日历不可用")).foregroundStyle(.orange) }
            Spacer()
            if Self.returnsToCalendar(v.symbol, calendarSymbol: calendarSymbol) {
                Button(tr("Back to calendar", "返回日历")) { dismiss() }
            } else {
                Button(tr("Earnings", "查看财报")) { openEarnings(v.symbol, nil) }
            }
        }.font(.caption).controlSize(.small)
    }

    private func verdictDetail(_ v: ResearchVerdict) -> some View {
        let p = perf(v)
        let shares = held[v.symbol] ?? 0
        let againstStance = shares > 0 && v.stance == .bearishAvoid
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(v.company).font(.system(size: 16, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                        Text("\(v.symbol) · \(v.currency)").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 6)
                    stanceChip(v.stance)
                }
                HStack(spacing: 8) {
                    Button(tr("Edit…", "编辑…")) { sheet = .verdict(ResearchVerdictDraft(editing: v)) }
                    Button(v.archived ? tr("Reopen", "重新打开") : tr("Archive", "归档")) { store.setArchived(!v.archived, id: v.id); reportStorage() }
                    Button(tr("Delete…", "删除…"), role: .destructive) { pending = .verdict(v) }
                }.controlSize(.small)
                HStack {
                    if v.stale == true {
                        Label(tr("Stale · Monitoring paused", "已过期 · 暂停跟踪"), systemImage: "clock.badge.exclamationmark")
                            .foregroundStyle(palette.warn)
                    }
                    Button(v.stale == true ? tr("Clear stale flag", "清除过期标记") : tr("Mark stale", "标记为过期")) {
                        store.setStale(v.stale != true, id: v.id)
                        if !store.storageFailed { staleChanged?(v) }
                        reportStorage()
                    }.controlSize(.small)
                }.font(.caption)
                if !v.sample, openMarket != nil || openCompany != nil {
                    HStack {
                        if let openMarket {
                            if MarketSelection.canReveal(v, positions: positions) {
                                Button {
                                    if !openMarket(v) {
                                        notice = ResearchNotice(en: "Listing unavailable. Check the watchlist.", zh: "该标的已不可用，请检查自选列表。", isError: true)
                                    }
                                } label: {
                                    Label(tr("Open in Markets", "查看行情"), systemImage: "chart.xyaxis.line")
                                }.controlSize(.small)
                                Text(v.symbol).bold()
                            } else {
                                Label(tr("Exact listing outside watchlist", "该标的未加入自选") + " · " + v.symbol, systemImage: "eye.slash")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if let openCompany, let listing = Self.companyListing(v) {
                            Spacer(minLength: 6)
                            // Local, read-only company detail for this exact code; never adds it to the watchlist.
                            Button { openCompany(listing) } label: {
                                Label(tr("Company", "公司详情"), systemImage: "building.2")
                            }.controlSize(.small).help(tr("Local company detail for ", "查看本机公司详情 · ") + listing)
                        }
                    }.font(.caption)
                }
                if let openEarnings, !v.sample {
                    if previewOnly {
                        earningsRow(v, now: snapshotTime, openEarnings: openEarnings)
                    } else {
                        TimelineView(.everyMinute) { time in
                            earningsRow(v, now: time.date, openEarnings: openEarnings)
                        }
                    }
                }
                if shares > 0 {
                    Label(againstStance ? tr("You hold \(ResearchFormat.shares(shares)) shares against an Avoid stance.", "你持有 \(ResearchFormat.shares(shares)) 股，与“回避”立场冲突。")
                                        : tr("You hold \(ResearchFormat.shares(shares)) shares.", "你持有 \(ResearchFormat.shares(shares)) 股。"),
                          systemImage: againstStance ? "exclamationmark.triangle.fill" : "briefcase")
                        .font(.system(size: 12)).foregroundStyle(againstStance ? palette.warn : palette.muted)
                }
                if p.currencyMismatch {
                    Label(tr("The quote uses a different currency, so it was not used.", "行情币种与判断不同，未使用。"), systemImage: "exclamationmark.triangle")
                        .font(.system(size: 11)).foregroundStyle(palette.warn)
                }
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                    GridRow {
                        cell(tr("Stance date", "立场日期"), ResearchFormat.day(v.stanceDay, chinese: chinese))
                        cell(tr("Days held", "持有天数"), p.daysHeld.map(String.init) ?? "—")
                        cell(tr("Conviction", "信心"), v.conviction.label(chinese: chinese))
                    }
                    GridRow {
                        cell(tr("Price at stance", "立场时价格"), ResearchFormat.number(v.priceAtStance))
                        cell(p.source == .quote ? tr("Last close", "最新收盘") : tr("Last price (manual)", "最新价格（手动）"), ResearchFormat.number(p.last))
                        cell(tr("As of", "截至"), p.lastDay ?? "—")
                    }
                    GridRow {
                        cell(tr("Since stance", "立场以来"), ResearchFormat.percent(p.changePct), tint: palette.signed(p.changePct))
                        cell(store.benchmark.isEmpty ? tr("Benchmark", "基准") : store.benchmark, ResearchFormat.percent(p.benchmarkChangePct), tint: palette.signed(p.benchmarkChangePct))
                        cell(tr("Excess", "超额"), excessLabel(p.relativePct), tint: palette.signed(p.relativePct))
                    }
                }
                if !store.benchmark.isEmpty {
                    comparisonNote(p).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if !v.thesis.isEmpty {
                    Text(tr("Thesis", "论点")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    Text(v.thesis).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                Divider().opacity(0.5)
                section(tr("Evidence", "证据"), count: v.evidence.count) { sheet = .evidence(v.id, ResearchEvidenceDraft(today: today)) }
                if !v.evidence.isEmpty {
                    let up = v.evidence.filter { $0.direction == .supports }.count, down = v.evidence.filter { $0.direction == .contradicts }.count
                    Text(tr("\(up) supporting · \(down) contradicting · \(v.evidence.count - up - down) context", "支持 \(up) · 反驳 \(down) · 背景 \(v.evidence.count - up - down)"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                ForEach(v.evidence) { evidenceRow($0, in: v) }
                Divider().opacity(0.5)
                section(tr("Monitored items", "跟踪项"), count: v.monitoring.count) { sheet = .monitor(v.id, ResearchMonitorDraft(today: today)) }
                ForEach(v.monitoring) { monitorCard($0, in: v) }
            }
            .padding(14)
        }
        .scrollIndicators(.never)
    }

    private func evidenceRow(_ e: ResearchEvidence, in v: ResearchVerdict) -> some View {
        let icon = e.direction == .supports ? "arrow.up.right.circle.fill" : e.direction == .contradicts ? "arrow.down.right.circle.fill" : "circle.dashed"
        let tint = e.direction == .supports ? palette.accent : e.direction == .contradicts ? palette.negative : palette.muted
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).foregroundStyle(tint).font(.system(size: 13)).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.title).font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                Text("\(e.direction.label(chinese: chinese)) · \(ResearchFormat.day(e.day, chinese: chinese))" + (e.source.isEmpty ? "" : " · \(e.source)"))
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                if !e.detail.isEmpty { Text(e.detail).font(.system(size: 11)).foregroundStyle(palette.ink.opacity(0.8)).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 4)
            Menu {
                Button(tr("Edit…", "编辑…")) { sheet = .evidence(v.id, ResearchEvidenceDraft(editing: e)) }
                Button(tr("Delete…", "删除…"), role: .destructive) { pending = .evidence(v.id, e) }
            } label: { Image(systemName: "ellipsis") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
    }

    private func monitorCard(_ m: ResearchMonitorItem, in v: ResearchVerdict) -> some View {
        let status = ResearchMath.status(of: m, today: today)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(status.label(chinese: chinese)).font(.system(size: 10, weight: .semibold)).foregroundStyle(palette.color(status))
                    .padding(.horizontal, 6).padding(.vertical, 2).background(palette.color(status).opacity(0.14), in: .capsule)
                Text(m.thesis.label(chinese: chinese) + (m.theme.isEmpty ? "" : " · " + m.theme)).font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                monitorMenu(m, in: v)
            }
            Text(m.metric).font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            if !m.trigger.isEmpty { Text(tr("Trigger: ", "触发：") + m.trigger).font(.system(size: 11)).foregroundStyle(palette.ink.opacity(0.8)).fixedSize(horizontal: false, vertical: true) }
            if !m.latest.isEmpty { Text(tr("Latest: ", "当前：") + m.latest).font(.system(size: 11)).foregroundStyle(palette.ink.opacity(0.8)).fixedSize(horizontal: false, vertical: true) }
            if let source = m.sourceReading {
                Text(tr("Source reading · ", "来源读数 · ") + source.day + " · " + source.reading.label(chinese: chinese))
                    .font(.caption.bold()).foregroundStyle(.secondary)
                Text(source.latest).font(.callout).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            Text(monitorFootnote(m)).font(.system(size: 10)).foregroundStyle(.secondary)
            if !v.sample { coverage(m, symbol: v.symbol) }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.ink.opacity(0.04), in: .rect(cornerRadius: 9))
    }

    @ViewBuilder private func coverage(_ item: ResearchMonitorItem, symbol: String) -> some View {
        if let report = company.lastReport(symbol, today: today) {
            let personal = ResearchCoverage.assess(item, report: report, today: today)
            let source = ResearchCoverage.assessSource(item, report: report, today: today)
            coverageLine(personal, prefix: source == nil ? "" : tr("Personal · ", "个人 · "), day: item.readingAsOf, report: report)
            if let source {
                coverageLine(source, prefix: tr("Source · ", "来源 · "), day: item.sourceReading?.day, report: report)
            }
        }
    }

    private func coverageLine(_ status: ResearchCoverage, prefix: String, day: String?, report: EarningsEvent) -> some View {
        let label = prefix + status.label(chinese: chinese) + " · " + (report.fiscalPeriod ?? report.day) + (day.map { " · " + $0 } ?? "")
        return Text(label).font(.system(size: 11, weight: .medium))
            .foregroundStyle(status == .matched ? palette.accent : status == .predates ? Color.orange : Color.secondary)
            .fixedSize(horizontal: false, vertical: true).help(tr("Report date ", "财报发布日 ") + report.day + " · " + label)
    }

    private func monitorFootnote(_ m: ResearchMonitorItem) -> String {
        var parts: [String] = []
        parts.append(tr("Next check ", "下次检查 ") + (m.nextCheck ?? "—"))
        if let r = m.reading { parts.append(tr("Your reading: ", "你的读数：") + r.label(chinese: chinese) + (m.readingAsOf.map { " (\($0))" } ?? "")) }
        return parts.joined(separator: " · ")
    }

    private func monitorMenu(_ m: ResearchMonitorItem, in v: ResearchVerdict) -> some View {
        Menu {
            ForEach(ResearchReading.allCases, id: \.self) { r in
                Button(tr("Mark ", "标记为") + r.label(chinese: chinese)) { store.setReading(r, item: m.id, in: v.id, day: today); reportStorage() }
            }
            Button(tr("Clear reading", "清除读数")) { store.setReading(nil, item: m.id, in: v.id, day: today); reportStorage() }.disabled(m.reading == nil)
            Divider()
            Button(tr("Edit…", "编辑…")) { sheet = .monitor(v.id, ResearchMonitorDraft(editing: m)) }
            Button(tr("Delete…", "删除…"), role: .destructive) { pending = .monitor(v.id, m) }
        } label: { Image(systemName: "ellipsis") }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    // MARK: Monitoring tab

    private var monitoringBody: some View {
        let all = ResearchMath.monitoringRows(store.verdicts, today: today)
        let rows = attentionOnly ? all.filter { $0.status.needsAttention || $0.status == .dueSoon } : all
        return card {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Toggle(tr("Only breached, overdue or due within 7 days", "仅显示已触发、逾期或 7 天内到期"), isOn: $attentionOnly).toggleStyle(.checkbox).font(.system(size: 12))
                    Spacer()
                    Text(tr("\(rows.count) of \(all.count) items · active verdicts only", "\(rows.count) / \(all.count) 项 · 仅进行中的判断"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }.padding(.horizontal, 14).padding(.vertical, 10)
                HStack(spacing: 8) {
                    Text(tr("Status", "状态")).frame(width: 118, alignment: .leading)
                    Text(tr("Verdict", "判断")).frame(width: 150, alignment: .leading)
                    Text(tr("Watching", "跟踪")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(tr("Next check", "下次检查")).frame(width: 84, alignment: .leading)
                    Text(tr("Your reading", "你的读数")).frame(width: 96, alignment: .leading)
                    Color.clear.frame(width: 22, height: 1)
                }
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.bottom, 4)
                Divider().opacity(0.5)
                if rows.isEmpty {
                    Text(all.isEmpty ? tr("No monitored items yet. Add them from a verdict.", "还没有跟踪项。请在判断中添加。") : tr("Nothing needs attention.", "没有需要关注的事项。"))
                        .font(.system(size: 13)).foregroundStyle(.secondary).padding(20)
                    Spacer(minLength: 0)
                } else {
                    ScrollView { LazyVStack(spacing: 2) { ForEach(rows) { monitorRow($0) } }.padding(6) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func monitorRow(_ r: ResearchMonitorRow) -> some View {
        HStack(spacing: 8) {
            Text(r.status.label(chinese: chinese)).font(.system(size: 10, weight: .semibold)).foregroundStyle(palette.color(r.status))
                .padding(.horizontal, 6).padding(.vertical, 2).background(palette.color(r.status).opacity(0.14), in: .capsule)
                .lineLimit(1).minimumScaleFactor(0.75).frame(width: 118, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(r.symbol).font(.system(size: 12, weight: .semibold))
                Text(r.company).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }.frame(width: 150, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(r.item.metric).font(.system(size: 12)).lineLimit(1)
                if store.verdict(id: r.verdictID)?.sample == false { coverage(r.item, symbol: r.symbol) }
                Text(r.item.trigger.isEmpty ? r.item.theme : r.item.trigger).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(r.item.nextCheck ?? "—").font(.system(size: 12)).monospacedDigit().frame(width: 84, alignment: .leading)
            Text(r.item.reading.map { $0.label(chinese: chinese) } ?? "—").font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
            Menu {
                Button(tr("Open verdict", "打开判断")) { select(r.verdictID); visibility = .active; stanceFilter = nil; tab = .verdicts }
                Divider()
                ForEach(ResearchReading.allCases, id: \.self) { rd in
                    Button(tr("Mark ", "标记为") + rd.label(chinese: chinese)) { store.setReading(rd, item: r.item.id, in: r.verdictID, day: today); reportStorage() }
                }
                Button(tr("Clear reading", "清除读数")) { store.setReading(nil, item: r.item.id, in: r.verdictID, day: today); reportStorage() }.disabled(r.item.reading == nil)
            } label: { Image(systemName: "ellipsis") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 22)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .contentShape(.rect)
        .onTapGesture { select(r.verdictID); visibility = .active; stanceFilter = nil; tab = .verdicts }
    }

    // MARK: Macro tab

    private var macroBody: some View {
        HStack(alignment: .top, spacing: 12) {
            indicatorList.frame(width: 400)
            indicatorDetail
        }
    }

    private func trendColor(_ d: ResearchDirectionOfTrend) -> Color { d == .up ? palette.accent : d == .down ? palette.negative : palette.muted }
    private func trendIcon(_ d: ResearchDirectionOfTrend) -> String { d == .up ? "arrow.up.right" : d == .down ? "arrow.down.right" : d == .flat ? "arrow.right" : "questionmark" }

    private var indicatorList: some View {
        let cur = currentIndicator?.id
        return card {
            if store.indicators.isEmpty {
                VStack(spacing: 10) {
                    Text(tr("No macro indicators yet.", "还没有宏观指标。")).font(.system(size: 13)).foregroundStyle(.secondary)
                    Button(tr("Add indicator", "添加指标")) { sheet = .indicator(ResearchIndicatorDraft()) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(store.indicators) { i in
                                let series = ResearchMath.series(of: i, quotes: quotes)
                                let t = ResearchMath.trend(of: series, unit: i.unit, decimals: i.decimals, today: today)
                                Button { selectedIndicator = i.id } label: {
                                    HStack(spacing: 8) {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(i.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                            Text(t.map { ResearchFormat.day($0.latest.day, chinese: chinese) } ?? tr("No data", "无数据")).font(.system(size: 10)).foregroundStyle(.secondary)
                                        }.frame(maxWidth: .infinity, alignment: .leading)
                                        ResearchSparkline(values: series.suffix(40).map(\.value), color: t.map { trendColor($0.direction) } ?? palette.muted)
                                            .frame(width: 64, height: 22)
                                        VStack(alignment: .trailing, spacing: 1) {
                                            Text(ResearchFormat.number(t?.latest.value, decimals: i.decimals)).font(.system(size: 13, weight: .medium)).monospacedDigit()
                                            HStack(spacing: 3) {
                                                Image(systemName: trendIcon(t?.direction ?? .unknown)).font(.system(size: 9))
                                                Text(ResearchFormat.change(t?.windowChange ?? t?.sinceLast, unit: i.unit, decimals: i.decimals)).monospacedDigit()
                                            }
                                            .font(.system(size: 10)).foregroundStyle(trendColor(t?.direction ?? .unknown))
                                        }.frame(width: 92, alignment: .trailing)
                                    }
                                    .padding(.horizontal, 8).padding(.vertical, 6)
                                    .background(i.id == cur ? palette.accent.opacity(0.13) : Color.clear, in: .rect(cornerRadius: 9))
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                .id(i.id)
                            }
                        }.padding(6)
                    }
                    .onAppear { if let cur, selectedIndicator == cur { proxy.scrollTo(cur, anchor: .center) } }
                }
            }
        }
    }

    @ViewBuilder private var indicatorDetail: some View {
        card {
            if let i = currentIndicator { indicatorDetailBody(i) } else {
                Text(tr("Select an indicator.", "请选择一个指标。")).font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func indicatorDetailBody(_ i: ResearchIndicator) -> some View {
        let series = ResearchMath.series(of: i, quotes: quotes)
        let t = ResearchMath.trend(of: series, unit: i.unit, decimals: i.decimals, today: today)
        let tint = t.map { trendColor($0.direction) } ?? palette.muted
        let linked = i.symbol.flatMap { ResearchMath.bars(for: $0, in: quotes) } != nil
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(i.name).font(.system(size: 16, weight: .semibold))
                        Text(i.unit.label(chinese: chinese) + (i.symbol.map { " · " + $0 } ?? "") + (linked ? tr(" · prices supplied", " · 已有价格") : ""))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(tr("Edit…", "编辑…")) { sheet = .indicator(ResearchIndicatorDraft(editing: i)) }.controlSize(.small)
                    Button(tr("Delete…", "删除…"), role: .destructive) { pending = .indicator(i) }.controlSize(.small)
                }
                if let t {
                    ResearchChart(values: series.suffix(120).map(\.value), color: tint, decimals: i.decimals,
                                  startLabel: series.suffix(120).first.map { ResearchFormat.day($0.day, chinese: chinese) } ?? "",
                                  endLabel: ResearchFormat.day(t.latest.day, chinese: chinese))
                        .frame(height: 150)
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                        GridRow {
                            cell(tr("Latest", "最新"), ResearchFormat.number(t.latest.value, decimals: i.decimals))
                            cell(tr("Since previous", "较上一条"), ResearchFormat.change(t.sinceLast, unit: i.unit, decimals: i.decimals), tint: trendColor(dir(t.sinceLast, i)))
                            cell(tr("30-day change", "30 天变化"), t.windowChange == nil ? tr("Not enough history", "历史不足") : ResearchFormat.change(t.windowChange, unit: i.unit, decimals: i.decimals), tint: trendColor(dir(t.windowChange, i)))
                        }
                        GridRow {
                            cell(tr("High / low", "最高 / 最低"), "\(ResearchFormat.number(t.high, decimals: i.decimals)) / \(ResearchFormat.number(t.low, decimals: i.decimals))")
                            cell(tr("Observations", "观测数"), "\(series.count)")
                            cell(tr("Age of latest", "最新距今"), t.staleDays.map { tr("\($0) days", "\($0) 天") } ?? "—", tint: (t.staleDays ?? 0) > 7 ? palette.warn : nil)
                        }
                    }
                } else {
                    Text(tr("No observations yet. Add one below.", "还没有观测，请在下方添加。")).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                if !i.note.isEmpty { Text(i.note).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                Divider().opacity(0.5)
                HStack(spacing: 8) {
                    TextField("yyyy-MM-dd", text: $obsDay).textFieldStyle(.roundedBorder).frame(width: 120)
                    TextField(tr("Value", "数值"), text: $obsValue).textFieldStyle(.roundedBorder).frame(width: 110)
                        .onSubmit { addObservation(i) }
                    Button(tr("Add observation", "添加观测")) { addObservation(i) }
                    Spacer()
                }
                Text(tr("One value per day; adding the same day replaces it. Enter the value exactly as published, in the unit you chose.", "每天一个数值；重复日期会覆盖。请按公布值原样录入，单位与所选一致。"))
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                ForEach(i.observations.suffix(12).reversed(), id: \.day) { o in
                    HStack {
                        Text(ResearchFormat.day(o.day, chinese: chinese)).font(.system(size: 12))
                        Spacer()
                        Text(ResearchFormat.number(o.value, decimals: i.decimals)).font(.system(size: 12)).monospacedDigit()
                        Button { store.removeObservation(day: o.day, from: i.id); reportStorage() } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).accessibilityLabel(tr("Delete observation", "删除观测"))
                    }
                }
                if i.observations.count > 12 { Text(tr("Showing the latest 12 manual observations.", "仅显示最近 12 条手动观测。")).font(.system(size: 10)).foregroundStyle(.secondary) }
            }
            .padding(14)
        }
        .scrollIndicators(.never)
    }

    private func dir(_ c: Double?, _ i: ResearchIndicator) -> ResearchDirectionOfTrend {
        guard let c else { return .unknown }
        let flat: Double = i.unit == .pct ? 0.005 : i.unit == .bp ? 0.5 : 0.5 * pow(10, -Double(i.decimals))
        return abs(c) < flat ? .flat : (c > 0 ? .up : .down)
    }

    private func addObservation(_ i: ResearchIndicator) {
        let text = obsValue.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "")
        guard let value = Double(text), value.isFinite, ResearchDay.isValid(obsDay.trimmingCharacters(in: .whitespaces)) else {
            notice = ResearchNotice(en: "Enter a real date as yyyy-MM-dd and a numeric value.", zh: "请输入真实日期（yyyy-MM-dd）和数字。", isError: true)
            return
        }
        if store.addObservation(ResearchObservation(day: obsDay.trimmingCharacters(in: .whitespaces), value: value), to: i.id) {
            obsValue = ""
            notice = nil
            reportStorage()
        }
    }

    // MARK: Import and export

    private func loadSample() {
        let incoming = ResearchImport(verdicts: ResearchSample.verdicts(today: today), indicators: ResearchSample.indicators(today: today), benchmark: nil, skipped: 0)
        let s = store.merge(incoming)
        selectedVerdict = nil
        notice = ResearchNotice(en: "Loaded the synthetic sample: \(s.verdictsAdded + s.verdictsUpdated) verdicts and \(s.indicatorsAdded + s.indicatorsUpdated) indicators.",
                                zh: "已载入合成示例：\(s.verdictsAdded + s.verdictsUpdated) 个判断，\(s.indicatorsAdded + s.indicatorsUpdated) 个指标。")
        reportStorage()
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = tr("Choose a Sidegleam research JSON file", "选择 Sidegleam 研究 JSON 文件")
        panel.prompt = tr("Import", "导入")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= ResearchCodec.maxBytes else { throw ResearchCodecError.tooLarge }
            let result = try ResearchCodec.decode(Data(contentsOf: url), markAsSample: false)
            let s = store.merge(result)
            benchmarkText = store.benchmark
            notice = ResearchNotice(
                en: "Imported \(result.verdicts.count) verdicts (\(s.verdictsAdded) new, \(s.verdictsUpdated) replaced) and \(result.indicators.count) indicators (\(s.indicatorsAdded) new, \(s.indicatorsUpdated) merged); \(result.skipped) skipped as invalid.",
                zh: "已导入 \(result.verdicts.count) 个判断（新增 \(s.verdictsAdded)，替换 \(s.verdictsUpdated)）和 \(result.indicators.count) 个指标（新增 \(s.indicatorsAdded)，合并 \(s.indicatorsUpdated)）；因无效跳过 \(result.skipped)。",
                isError: result.verdicts.isEmpty && result.indicators.isEmpty && result.skipped > 0)
            reportStorage()
        } catch let e as ResearchCodecError {
            notice = ResearchNotice(en: e.message(chinese: false), zh: e.message(chinese: true), isError: true)
        } catch {
            notice = ResearchNotice(en: "The file could not be read.", zh: "无法读取该文件。", isError: true)
        }
    }

    private func exportFile(sample: Bool) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = sample ? "sidegleam-research-sample.json" : "sidegleam-research.json"
        panel.message = sample ? tr("Save a synthetic sample you can edit and import", "保存可编辑并导入的合成示例") : tr("Export your research workspace", "导出你的研究工作区")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = sample
                ? try ResearchCodec.encode(verdicts: ResearchSample.verdicts(today: today), indicators: ResearchSample.indicators(today: today), benchmark: "", now: Date())
                : try store.exportData(now: Date())
            try data.write(to: url, options: .atomic)
            notice = ResearchNotice(en: "Saved \(url.lastPathComponent).", zh: "已保存 \(url.lastPathComponent)。")
        } catch {
            notice = ResearchNotice(en: "The file could not be saved.", zh: "无法保存该文件。", isError: true)
        }
    }
}

// MARK: - Charts

struct ResearchSparkline: View {
    let values: [Double]
    let color: Color

    var body: some View {
        GeometryReader { geo in
            Path { p in
                guard values.count > 1, let lo = values.min(), let hi = values.max() else { return }
                let span = hi - lo == 0 ? 1 : hi - lo
                for (n, v) in values.enumerated() {
                    let pt = CGPoint(x: geo.size.width * CGFloat(n) / CGFloat(values.count - 1), y: geo.size.height * (1 - CGFloat((v - lo) / span)))
                    n == 0 ? p.move(to: pt) : p.addLine(to: pt)
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

struct ResearchChart: View {
    let values: [Double]
    let color: Color
    let decimals: Int
    let startLabel: String
    let endLabel: String

    var body: some View {
        VStack(spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                GeometryReader { geo in
                    let lo = values.min() ?? 0, hi = values.max() ?? 1
                    let span = hi - lo == 0 ? 1 : hi - lo
                    let point: (Int, Double) -> CGPoint = { n, v in
                        CGPoint(x: values.count > 1 ? geo.size.width * CGFloat(n) / CGFloat(values.count - 1) : geo.size.width / 2,
                                y: geo.size.height * (1 - CGFloat((v - lo) / span)) * 0.9 + geo.size.height * 0.05)
                    }
                    ZStack {
                        Path { p in
                            for f in [0.05, 0.5, 0.95] { p.move(to: CGPoint(x: 0, y: geo.size.height * f)); p.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height * f)) }
                        }.stroke(Color.primary.opacity(0.08), lineWidth: 1)
                        if values.count > 1 {
                            Path { p in
                                for (n, v) in values.enumerated() { n == 0 ? p.move(to: point(n, v)) : p.addLine(to: point(n, v)) }
                                p.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height)); p.addLine(to: CGPoint(x: 0, y: geo.size.height)); p.closeSubpath()
                            }.fill(color.opacity(0.1))
                            Path { p in for (n, v) in values.enumerated() { n == 0 ? p.move(to: point(n, v)) : p.addLine(to: point(n, v)) } }
                                .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        }
                        if let last = values.last {
                            let pt = point(values.count - 1, last)
                            Circle().fill(color).frame(width: 7, height: 7).position(pt)
                        }
                    }
                }
                VStack {
                    Text(ResearchFormat.number(values.max(), decimals: decimals))
                    Spacer()
                    Text(ResearchFormat.number(values.min(), decimals: decimals))
                }
                .font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary).frame(width: 58, alignment: .trailing)
            }
            HStack {
                Text(startLabel); Spacer(); Text(endLabel)
            }
            .font(.system(size: 10)).foregroundStyle(.secondary).padding(.trailing, 64)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(startLabel) – \(endLabel)")
    }
}
