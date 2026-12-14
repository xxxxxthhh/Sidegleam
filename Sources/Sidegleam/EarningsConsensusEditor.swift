import SwiftUI

// Editor pieces for consensus detail: EPS trend, analyst coverage, revision counts and the
// pre-report snapshot list. The values live in EarningsDraft; this file only adds the form.

/// One editable pre-report snapshot. Untouched values keep their recorded currency and any analyst
/// count or trend that came with them; changed or new values take the entry's metric currency.
struct EarningsSnapshotDraft: Identifiable, Equatable {
    let id = UUID()
    var takenAt: Date
    var eps: String
    /// Typed in millions of the revenue currency.
    var revenue: String
    private var original: EarningsConsensusSnapshot?
    private var originalEps = ""
    private var originalRevenue = ""

    init(takenAt: Date, eps: String = "", revenue: String = "") {
        self.takenAt = takenAt
        self.eps = eps
        self.revenue = revenue
    }

    init(snapshot: EarningsConsensusSnapshot) {
        takenAt = snapshot.takenAt
        eps = EarningsDraft.text(snapshot.epsEstimate, scale: 1)
        revenue = EarningsDraft.text(snapshot.revenueEstimate, scale: 1e6)
        original = snapshot
        originalEps = eps
        originalRevenue = revenue
    }

    /// nil when both values are empty (the row is dropped).
    func build(epsCurrency: String, revenueCurrency: String) -> Result<EarningsConsensusSnapshot?, EarningsDraftIssue> {
        guard let epsValue = EarningsDraft.number(eps), let revenueValue = EarningsDraft.number(revenue) else { return .failure(.number) }
        guard epsValue != nil || revenueValue != nil else { return .success(nil) }
        var s = original ?? EarningsConsensusSnapshot(takenAt: takenAt)
        s.takenAt = Date(timeIntervalSince1970: floor(takenAt.timeIntervalSince1970))
        if original == nil || eps != originalEps {
            s.epsEstimate = epsValue
            s.epsCurrency = epsValue == nil ? nil : epsCurrency
            if epsValue != original?.epsEstimate { s.epsTrend = nil }
        }
        if original == nil || revenue != originalRevenue {
            s.revenueEstimate = revenueValue.map { $0 * 1e6 }
            s.revenueCurrency = revenueValue == nil ? nil : revenueCurrency
        }
        return .success(s)
    }
}

struct EarningsConsensusEditorSection: View {
    let chinese: Bool
    @Binding var draft: EarningsDraft
    @State private var expanded: Bool

    init(chinese: Bool, draft: Binding<EarningsDraft>) {
        self.chinese = chinese
        _draft = draft
        _expanded = State(initialValue: draft.wrappedValue.hasConsensusDetail)
    }

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    private func field(_ title: String, _ text: Binding<String>, prompt: String = "—") -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            TextField(prompt, text: text).textFieldStyle(.roundedBorder)
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private var locale: Locale { Locale(identifier: chinese ? "zh_Hans_CN" : "en_US") }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("EPS trend (consensus N days ago)", "EPS 趋势（N 天前的一致预期）")).font(.system(size: 12, weight: .semibold))
                HStack(alignment: .bottom, spacing: 10) {
                    field(tr("7 days ago", "7 天前"), $draft.trend7)
                    field(tr("30 days ago", "30 天前"), $draft.trend30)
                    field(tr("60 days ago", "60 天前"), $draft.trend60)
                    field(tr("90 days ago", "90 天前"), $draft.trend90)
                }
                caption(tr("In the EPS currency. The current value is the EPS estimate above; a trend that no longer matches it is shown as not used.",
                           "使用每股收益币种。趋势的“当前”值就是上方的每股收益预期；与其对不上的趋势会标为未采用。"))
                Text(tr("Coverage and revisions", "覆盖与修订")).font(.system(size: 12, weight: .semibold))
                HStack(alignment: .bottom, spacing: 10) {
                    field(tr("EPS analysts", "EPS 分析师数"), $draft.epsAnalysts)
                    field(tr("Revenue analysts", "营收分析师数"), $draft.revenueAnalysts)
                }
                HStack(alignment: .bottom, spacing: 10) {
                    field(tr("Raised, 7 days", "近 7 天上调"), $draft.upLast7Days)
                    field(tr("Cut, 7 days", "近 7 天下调"), $draft.downLast7Days)
                    field(tr("Raised, 30 days", "近 30 天上调"), $draft.upLast30Days)
                    field(tr("Cut, 30 days", "近 30 天下调"), $draft.downLast30Days)
                }
                caption(tr("Counts of analysts who raised or cut their EPS estimate. Empty means unknown; 0 analysts is treated as unknown.",
                           "上调或下调每股收益预期的分析师家数。留空表示未知；分析师数为 0 视为未知。"))
                snapshotList
            }
            .padding(.top, 8)
        } label: {
            Text(tr("Consensus detail: trend, coverage, revisions, snapshots", "一致预期详情：趋势、覆盖、修订、快照"))
                .font(.system(size: 13, weight: .semibold))
        }
    }

    private var snapshotList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(tr("Pre-report snapshots", "发布前快照")).font(.system(size: 12, weight: .semibold))
                Spacer()
                Button {
                    draft.snapshots.append(EarningsSnapshotDraft(takenAt: Date(), eps: draft.epsEstimate, revenue: draft.revenueEstimate))
                } label: { Label(tr("Add snapshot", "添加快照"), systemImage: "plus") }
            }
            if draft.snapshots.isEmpty {
                caption(tr("None yet. Saving this entry before its report day records the current estimates automatically.",
                           "暂无。在报告日之前保存本条目，会自动记录当前预期。"))
            } else {
                HStack(spacing: 8) {
                    Text(tr("Taken at", "记录时间")).frame(width: 190, alignment: .leading)
                    Text(tr("EPS estimate", "每股收益预期")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(tr("Revenue (millions)", "营收（百万）")).frame(maxWidth: .infinity, alignment: .leading)
                    Spacer().frame(width: 22)
                }
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                ForEach($draft.snapshots) { $row in
                    HStack(spacing: 8) {
                        DatePicker("", selection: $row.takenAt, displayedComponents: [.date, .hourAndMinute])
                            .labelsHidden().environment(\.locale, locale).frame(width: 190, alignment: .leading)
                        TextField("—", text: $row.eps).textFieldStyle(.roundedBorder)
                        TextField("—", text: $row.revenue).textFieldStyle(.roundedBorder)
                        Button { draft.snapshots.removeAll { $0.id == row.id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).frame(width: 22)
                            .accessibilityLabel(tr("Remove snapshot", "删除快照"))
                    }
                }
                caption(tr("Snapshots on or after the report day are ignored. Only the same currency is compared.",
                           "报告日开始后的快照不计入。只比较同一币种。"))
            }
        }
    }
}
