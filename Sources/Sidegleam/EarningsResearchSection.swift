import SwiftUI

struct EarningsResearchSection: View {
    let chinese: Bool
    let monitoring: CompanyContext.Monitoring
    var upcoming = false
    /// Opens the existing Research editor for a monitored item ID; nil (no callback, sample, no valid link) stays read-only.
    var edit: ((String) -> Void)? = nil
    @State private var showing = false
    /// Chosen inside Full text: runs only after the popover has gone, so the Research sheet never races it.
    @State private var pendingEdit: String?
    /// Set only by the unmatched shortcut; plain Full text always opens every item.
    @State private var unmatchedOnly = false

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        let unmatched = monitoring.unmatchedPersonal.count
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(upcoming ? t("Next release checklist", "下次发布跟踪项") : t("Current research", "当前研究跟踪")).font(.system(size: 12, weight: .semibold))
                Spacer()
                Button(t("Full text", "查看全文") + " · " + String(monitoring.rows.count)) { unmatchedOnly = false; showing = true }
                    .controlSize(.small)
                    .modifier(EarningsActivityHold(active: showing))
                    .popover(isPresented: $showing) {
                        EarningsResearchFullText(chinese: chinese, monitoring: monitoring, upcoming: upcoming, unmatchedOnly: $unmatchedOnly,
                                                 edit: edit.map { _ in { (id: String) in pendingEdit = id; showing = false } })
                            .frame(width: 425, height: 380)
                            .onDisappear {
                                unmatchedOnly = false
                                guard let id = pendingEdit else { return }
                                pendingEdit = nil
                                edit?(id)
                            }
                    }
            }
            EarningsResearchNote(chinese: chinese, stanceDay: monitoring.stanceDay)
            if unmatched > 0 {
                Button { unmatchedOnly = true; showing = true } label: {
                    Label(t("Unmatched personal readings · ", "个人未匹配 ") + String(unmatched), systemImage: "line.3.horizontal.decrease.circle")
                }.buttonStyle(.borderless).controlSize(.small).font(.system(size: 11))
                    .help(EarningsResearchFullText.scope(chinese: chinese))
            }
            ForEach(monitoring.rows.prefix(2)) { EarningsEvidenceRow(chinese: chinese, upcoming: upcoming, row: $0, full: false, edit: edit) }
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(.secondary.opacity(0.08), in: .rect(cornerRadius: 9))
    }
}

/// Full text body for the popover and previews. The personal filter keeps row order and each row's own edit target.
struct EarningsResearchFullText: View {
    let chinese: Bool
    let monitoring: CompanyContext.Monitoring
    var upcoming = false
    @Binding var unmatchedOnly: Bool
    var edit: ((String) -> Void)? = nil

    static func scope(chinese: Bool) -> String {
        chinese ? "个人读数早于发布日，或尚未核实所属财报期。来源匹配不影响此筛选。"
            : "Personal readings predate the release or lack a verified reporting period. Source matches do not affect this filter."
    }

    var body: some View {
        let unmatched = monitoring.unmatchedPersonal
        let filtered = unmatchedOnly && !unmatched.isEmpty
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if !unmatched.isEmpty {
                    Picker(chinese ? "显示" : "Show", selection: $unmatchedOnly) {
                        Text((chinese ? "全部 " : "All ") + String(monitoring.rows.count)).tag(false)
                        Text((chinese ? "个人未匹配 " : "Unmatched · ") + String(unmatched.count)).tag(true)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                EarningsResearchNote(chinese: chinese, stanceDay: monitoring.stanceDay)
                if filtered { Text(Self.scope(chinese: chinese)).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                ForEach(filtered ? unmatched : monitoring.rows) { EarningsEvidenceRow(chinese: chinese, upcoming: upcoming, row: $0, full: true, edit: edit) }
            }.padding(16).textSelection(.enabled)
        }
    }
}

private struct EarningsResearchNote: View {
    let chinese: Bool
    let stanceDay: String

    var body: some View {
        Text((chinese ? "判断日期 " : "Stance ") + stanceDay + (chinese ? " · 当前笔记可能含事后编辑，触发条件未自动判定。" : " · Current notes may include later edits. Triggers are not evaluated."))
            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct EarningsEvidenceRow: View {
    let chinese: Bool
    let upcoming: Bool
    let row: CompanyContext.Evidence
    let full: Bool
    let edit: ((String) -> Void)?
    @Environment(\.colorScheme) private var scheme
    private var matchedColor: Color { scheme == .dark ? .mint : .accentColor }

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        let item = row.item
        let pending = t("Awaiting result", "等待财报结果")
        let prefix = item.sourceReading == nil ? "" : t("Personal · ", "个人 · ")
        let label = prefix + (row.coverage?.label(chinese: chinese) ?? pending)
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(item.metric).fontWeight(.semibold).lineLimit(full ? nil : 1)
                if let edit {
                    Spacer(minLength: 4)
                    Button { edit(item.id) } label: { Label(t("Edit", "编辑"), systemImage: "square.and.pencil") }
                        .buttonStyle(.borderless).controlSize(.small).font(.system(size: 11))
                        .help(t("Edit this monitored item in Research", "在“研究”中编辑此跟踪项"))
                        .accessibilityLabel(t("Edit monitored item · ", "编辑跟踪项 · ") + item.metric)
                }
            }
            Text(label + (item.readingAsOf.map { " · " + $0 } ?? ""))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(row.coverage == .matched ? matchedColor : row.coverage == .predates ? Color.orange : Color.secondary)
            if !item.trigger.isEmpty { Text(t("Trigger · ", "触发条件 · ") + item.trigger).lineLimit(full ? nil : 1) }
            if !item.latest.isEmpty { Text(t("Latest · ", "当前记录 · ") + item.latest).lineLimit(full ? nil : 1) }
            if let source = item.sourceReading {
                Text(t("Source · ", "来源 · ") + (row.sourceCoverage?.label(chinese: chinese) ?? pending) + " · " + source.day)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(row.sourceCoverage == .matched ? matchedColor : row.sourceCoverage == .predates ? Color.orange : Color.secondary)
                let prior = upcoming ? t("Prior source note · ", "此前来源记录 · ") : ""
                Text(prior + source.reading.label(chinese: chinese) + " · " + source.latest).lineLimit(full ? nil : 1)
            }
        }.font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
    }
}
