import SwiftUI
import Charts

struct TreasuryView: View {
    let chinese: Bool
    let preview: Bool
    @Binding var days: [TreasuryDay]
    @Binding var metric: TreasuryMetric
    @Binding var pins: String
    @State private var request: UUID?
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private func bp(_ value: Int?) -> String { value.map { String(format: "%+d bp", $0) } ?? "—" }
    private var pinControl: some View {
        let pinned = TreasuryMetric.pins(pins).contains(metric)
        return Button { pins = metric.toggle(pins) } label: {
            Label(pinned ? t("Unpin", "取消固定") : t("Pin", "固定到指标栏"), systemImage: pinned ? "pin.slash" : "pin")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(t("US Treasury yields", "美国国债收益率")).font(.title2.bold())
                Spacer()
                if request != nil { ProgressView().controlSize(.small) }
                Button(t("Refresh", "刷新")) { request = UUID() }.disabled(preview || request != nil)
                Button(t("Done", "完成")) { request = nil; dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(t("Refresh requests daily par yields for this year and last from home.treasury.gov. No account or watchlist data is sent.", "刷新将从 home.treasury.gov 获取今年和上年的每日平价收益率。不会发送账户或自选信息。"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if failed { Text(t("Refresh failed. Any previous readings are retained.", "刷新失败，已保留此前读数。" )).foregroundStyle(.orange) }
            if let last = days.last {
                let previous = days.dropLast().last
                HStack {
                    Text(t("Published date ", "数据日期 ") + last.day)
                    Spacer()
                    pinControl
                }
                HStack(spacing: 10) {
                    ForEach(TreasuryMetric.allCases) { item in
                        Button { metric = item } label: {
                            VStack(spacing: 5) {
                                Text(item.label(chinese)).foregroundStyle(.secondary)
                                Text(item.text(last)).font(.title2.bold())
                                Text(bp(item.change(last, since: previous))).font(.callout)
                            }.padding(10).frame(maxWidth: .infinity)
                                .background(.secondary.opacity(0.07), in: .rect(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(item == metric ? Color.accentColor : .clear, lineWidth: 2))
                        }.buttonStyle(.plain)
                    }
                }
                let window = Array(days.suffix(63))
                Text(metric.label(chinese) + (metric == .spread ? t(" · Spread (bp)", " · 利差（基点）") : t(" · Daily yield (%)", "期 · 每日收益率（%）"))).font(.headline)
                Chart(window) { row in
                    if let value = metric.reading(row) {
                        PointMark(x: .value("Date", row.day), y: .value("Yield", value)).symbolSize(18).foregroundStyle(.teal)
                    }
                }.chartYScale(domain: .automatic(includesZero: false)).chartXAxis(.hidden)
                HStack {
                    Text(window.first?.day ?? "")
                    Spacer()
                    if let previous { Text(t("Changes since ", "变动对比日 ") + previous.day) }
                    Spacer()
                    Text(last.day)
                }.font(.caption).foregroundStyle(.secondary)
            } else {
                HStack {
                    Picker(t("Series", "指标"), selection: $metric) {
                        ForEach(TreasuryMetric.allCases) { item in Text(item.label(chinese)).tag(item) }
                    }.pickerStyle(.segmented)
                    pinControl
                }
                ContentUnavailableView(t("Refresh to load daily yields", "点击刷新获取每日收益率"), systemImage: "chart.xyaxis.line")
            }
            Text(t("US Department of the Treasury · Daily observations only · 1 bp = 0.01 percentage point", "美国财政部 · 仅日值 · 1 基点 = 0.01 个百分点"))
                .font(.caption).foregroundStyle(.secondary)
        }.padding(24).monospacedDigit().frame(width: 770, height: 520)
        .task(id: request) {
            guard let id = request, !preview, WorkspaceAccess.shared.enabled else { return }
            failed = false
            do {
                let rows = try await TreasuryRates.fetch(client: .live, now: .now)
                guard !Task.isCancelled, request == id, WorkspaceAccess.shared.enabled else { return }
                days = rows
            } catch {
                guard !Task.isCancelled, request == id else { return }
                failed = true
            }
            request = nil
        }
    }
}
