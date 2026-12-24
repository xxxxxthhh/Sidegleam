import SwiftUI

/// Both snapshots are checked again when the user confirms.
struct EarningsCallLink: Identifiable, Equatable {
    let call: EarningsEvent
    let report: EarningsEvent
    var id: String { report.id }

    init?(_ call: EarningsEvent, _ report: EarningsEvent) {
        guard call.callOnly, !report.callOnly, call.symbol == report.symbol,
              call.source != .sample, report.source != .sample,
              let moment = call.callTime, let instant = moment.instant,
              report.callTime == nil || report.callTime?.instant == instant else { return nil }
        if let a = call.fiscalPeriod, let b = report.fiscalPeriod, a != b {
            guard let meeting = EarningsQuarter(a), let release = EarningsQuarter(b),
                  !meeting.conflicts(with: release) else { return nil }
        }
        if let a = call.callStatus, let b = report.callStatus, a != .unknown, b != .unknown, a != b { return nil }
        self.call = call
        self.report = report
    }

    var needsYearReview: Bool {
        guard let meeting = EarningsQuarter(call.fiscalPeriod), let release = EarningsQuarter(report.fiscalPeriod) else { return false }
        return meeting.year == nil || release.year == nil
    }

    var merged: EarningsEvent {
        var result = report
        result.callTime = report.callTime ?? call.callTime
        if report.callStatus == nil || report.callStatus == .unknown { result.callStatus = call.callStatus }
        if report.fiscalPeriod == nil || (needsYearReview && EarningsQuarter(call.fiscalPeriod)?.year != nil) {
            result.fiscalPeriod = call.fiscalPeriod
        }
        result.retainLocalEvidence(from: report)
        if let moment = call.callTime {
            result.callOrigin = EarningsCallOrigin(source: call.source, updatedAt: call.updatedAt, moment: moment)
        }
        // Keep the report's timestamp. Consensus history uses it to date the prior estimate.
        return result
    }
}

struct EarningsCallLinkSheet: View {
    let chinese: Bool
    let store: EarningsStore
    let call: EarningsEvent
    let saved: (String) -> Void
    @State var selected: EarningsCallLink?
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    var body: some View {
        let options = store.events.reversed().compactMap { EarningsCallLink(call, $0) }
        let selectedUnavailable = selected.map { !options.contains($0) } ?? false
        return VStack(alignment: .leading, spacing: 12) {
            Text(t("Attach call to report", "将会议关联到财报") + " · " + call.symbol).font(.title2.bold())
            if let time = call.callTime {
                let status = (call.callStatus ?? .unknown).label(chinese)
                let fields: [String?] = [time.day, time.time, time.zone, status, call.fiscalPeriod]
                Text(fields.compactMap { $0 }.joined(separator: " · ")).font(.callout).monospacedDigit()
            }
            Text(t("Standalone source · ", "独立会议来源 · ") + call.source.label(chinese: chinese)).font(.caption)
            Text(t("Choose a report for this listing. Samples, conflicting periods, different meetings and conflicting call statuses are excluded.", "请选择同一代码的财报。示例、财报期冲突、已有其他会议或会议状态冲突的条目已排除。"))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            List(options) { option in
                let event = option.report
                Button {
                    selected = option
                    failed = false
                } label: {
                    HStack {
                        Image(systemName: selected == option ? "checkmark.circle.fill" : "circle")
                        Text(event.day).monospacedDigit()
                        Text(event.fiscalPeriod ?? t("Period unknown", "财报期未知"))
                        Spacer()
                        Text((event.dateStatus ?? .unknown).label(chinese))
                        if event.callTime != nil { Text(t("Same call", "同一会议")) }
                    }.padding(.vertical, 4).contentShape(.rect)
                }.buttonStyle(.plain)
            }.frame(height: 155).overlay {
                if options.isEmpty { Text(t("No compatible report", "没有可关联的财报")).foregroundStyle(.secondary) }
            }
            if let selected {
                let result = selected.merged
                let reportLabel = t("Report day · ", "财报原始日期 · ")
                let callLabel = t("Call day · ", "会议原始日期 · ")
                let callDay = result.callTime?.day ?? "—"
                Text("\(reportLabel)\(result.day)   /   \(callLabel)\(callDay)").fontWeight(.medium)
                if let period = result.fiscalPeriod {
                    Text(t("Period after linking · ", "关联后财报期 · ") + period).font(.callout)
                }
                if selected.needsYearReview {
                    Label(t("A quarter has no year. Verify both records refer to the same fiscal year.", "季度缺少年份，请核对两条记录是否属于同一财年。"), systemImage: "calendar.badge.exclamationmark")
                        .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                if result.day != result.callTime?.day {
                    Label(t("Dates differ. Check the period and time zone.", "日期不同，请核对财报期和时区。"), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
            Text(t("Attaching removes the standalone row. The report retains its date, release status, results and notes. The call may supply a missing period or year.", "关联后移除独立会议行。原财报日期、发布状态、结果和研究关联均保留。会议可补全缺失的财报期或年份。"))
                .fixedSize(horizontal: false, vertical: true)
            if failed || store.event(id: call.id) != call || selectedUnavailable {
                Text(t("Records changed or could not be saved. Reopen to review.", "记录已变化或无法保存，请重新打开核对。" )).foregroundStyle(.orange)
            }
            HStack {
                Spacer()
                Button(t("Cancel", "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(t("Attach and remove standalone row", "关联并移除独立行")) {
                    guard let selected, store.attachCall(selected) else { failed = true; return }
                    saved(selected.id)
                }.disabled(selected == nil || selectedUnavailable || store.event(id: call.id) != call)
            }
        }.padding(22).frame(width: 560)
    }
}
