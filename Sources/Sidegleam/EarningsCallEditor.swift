import SwiftUI

struct EarningsCallEditor: View {
    let chinese: Bool
    let store: EarningsStore
    @State var draft: EarningsDraft
    let saved: (EarningsEvent) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var failed = false
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private var candidate: EarningsEvent? { draft.standaloneCall(now: .now) }
    private var duplicate: Bool {
        guard let candidate else { return false }
        return candidate.id != draft.originalID && store.event(id: candidate.id) != nil
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(t("Standalone conference call", "独立电话会议")).font(.title2.bold())
            Text(t("Appears in All and on the weekly calendar. The call does not establish a report date.", "会议显示在“全部”和周历中。会议时间不会用作财报发布日期。"))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                GridRow { Text(t("Symbol", "代码")); TextField("DEMO.A", text: $draft.symbol) }
                GridRow { Text(t("Fiscal period", "财报期")); TextField(t("Optional", "选填"), text: $draft.fiscalPeriod) }
                GridRow { Text(t("Call date", "会议日期")); TextField("YYYY-MM-DD", text: $draft.callDay) }
                GridRow { Text(t("Time", "会议时间")); TextField("HH:mm", text: $draft.callClock) }
                GridRow { Text(t("Time zone", "时区")); TextField("America/New_York", text: $draft.callZone) }
                GridRow {
                    Text(t("Status", "会议状态"))
                    Picker(t("Call status", "会议状态"), selection: $draft.callStatus) {
                        ForEach(EarningsCertainty.allCases.filter { $0 != .stale }, id: \.self) { Text($0.label(chinese)).tag($0) }
                    }.labelsHidden()
                }
            }
            if duplicate {
                Text(t("A standalone call already exists for this listing and day.", "该代码当天已有独立会议。")).foregroundStyle(.orange)
            } else if let local = candidate?.callTime?.local(in: .current) {
                Text(t("Local time · ", "本地时间 · ") + local).monospacedDigit()
            } else {
                Text(t("Enter a valid listing and an unambiguous time in an IANA zone or UTC.", "请填写有效代码，并使用 IANA 时区或 UTC 指定无歧义的会议时间。")).foregroundStyle(.secondary)
            }
            if failed { Text(t("Could not save the call. Check calendar storage.", "无法保存会议，请检查日历存储。" )).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button(t("Cancel", "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(t("Save", "保存")) {
                    guard let candidate, !duplicate else { return }
                    guard store.save(edited: candidate, replacing: draft.originalID) else { failed = true; return }
                    saved(candidate)
                }.disabled(candidate == nil || duplicate).keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 470)
    }
}
