import SwiftUI

// Detail-panel block for pre-report consensus: EPS and revenue estimate changes, analyst coverage,
// revision counts, notes and the snapshot list. Up and down use neutral text; red and green stay
// reserved for price moves.

struct EarningsConsensusSection: View {
    let chinese: Bool
    let palette: EarningsPalette
    let event: EarningsEvent
    let now: Date
    /// Records the current estimates as a snapshot; returns what happened.
    let onRecord: (() -> EarningsSnapshotOutcome)?
    @State private var showAll = false
    @State private var outcome: EarningsSnapshotOutcome?

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private var locale: Locale { Locale(identifier: chinese ? "zh_Hans_CN" : "en_US") }

    private func stamp(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale))
    }

    private var canRecord: Bool {
        !event.isReported && (event.epsEstimate != nil || event.revenueEstimate != nil)
            && (EarningsConsensus.reportCutoff(event.day).map { now < $0 } ?? false)
    }

    private func money(_ value: Double?, _ currency: String?, _ metric: EarningsConsensusMetric) -> String {
        guard let value else { return "—" }
        guard let currency else { return EarningsConsensusText.value(value, metric, chinese: chinese) + tr(" (currency unknown)", "（币种未知）") }
        return metric == .eps ? EarningsFormat.eps(value, currency: currency) : EarningsFormat.amount(value, currency: currency, chinese: chinese)
    }

    var body: some View {
        let summary = EarningsConsensus.summary(for: event, now: now)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(tr("Pre-report consensus", "发布前一致预期")).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if let summary {
                    Text(summary.frozenAt == nil ? tr("Tracking", "跟踪中") : tr("Frozen", "已冻结"))
                        .font(.system(size: 10, weight: .semibold)).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(palette.ink.opacity(0.08), in: .capsule)
                }
            }
            if let summary {
                metricRow(.eps, summary.eps)
                metricRow(.revenue, summary.revenue)
                if let counts = summary.counts {
                    ForEach([7, 30], id: \.self) { window in
                        if let text = EarningsConsensusText.counts(counts, window: window, chinese: chinese) {
                            Text(text).font(.system(size: 12)).monospacedDigit()
                        }
                    }
                }
                Text(EarningsConsensusText.analysts(eps: summary.epsAnalysts, revenue: summary.revenueAnalysts, chinese: chinese))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                ForEach(Array(summary.notes.enumerated()), id: \.offset) { _, note in
                    Label(EarningsConsensusText.note(note, chinese: chinese), systemImage: "info.circle")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                snapshots(summary.snapshots)
                Text(footnote(summary)).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(tr("No consensus detail yet. Add an EPS trend, analyst counts or snapshots with Edit, import them in JSON, or record the current estimate.",
                        "暂无一致预期详情。可以在“编辑”中填写 EPS 趋势、分析师数或快照，通过 JSON 导入，或记录当前预期。"))
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let onRecord {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Button { outcome = onRecord() } label: { Label(tr("Record current estimate", "记录当前预期"), systemImage: "camera.metering.center.weighted") }
                        .disabled(!canRecord)
                        .help(tr("Stores the current EPS and revenue estimates as a snapshot taken now. Only before the report day.",
                                 "把当前的每股收益和营收预期存为此刻的快照。仅限报告日之前。"))
                    if let outcome {
                        Text(outcome.message(chinese: chinese)).font(.system(size: 11))
                            .foregroundStyle(outcome == .recorded ? palette.accent : palette.warn).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(10)
        .background(palette.ink.opacity(0.04), in: .rect(cornerRadius: 10))
        .onChange(of: event.id) {
            outcome = nil
            showAll = false
        }
    }

    private func metricRow(_ metric: EarningsConsensusMetric, _ lines: [EarningsConsensusLine]) -> some View {
        let first = lines.compactMap(\.change).first
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(metric.label(chinese: chinese)).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 58, alignment: .leading)
            Text(EarningsConsensusText.line(lines, metric, chinese: chinese)).font(.system(size: 12)).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Text(EarningsConsensusText.direction(first?.direction, chinese: chinese)).font(.system(size: 11, weight: .medium))
                .foregroundStyle(first == nil ? palette.ink.opacity(0.5) : palette.ink)
        }
    }

    private func snapshots(_ rows: [EarningsConsensusSnapshot]) -> some View {
        let ordered = Array(rows.reversed())
        let shown = showAll ? ordered : Array(ordered.prefix(4))
        return VStack(alignment: .leading, spacing: 4) {
            if !rows.isEmpty {
                HStack {
                    Text(tr("Snapshots (\(rows.count))", "快照（\(rows.count) 条）")).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    Spacer()
                    if rows.count > 4 {
                        Button(showAll ? tr("Show fewer", "收起") : tr("Show all", "全部显示")) { showAll.toggle() }
                            .buttonStyle(.link).font(.system(size: 11))
                    }
                }
                ForEach(Array(shown.enumerated()), id: \.offset) { _, s in
                    HStack(spacing: 6) {
                        Text(stamp(s.takenAt)).foregroundStyle(.secondary).frame(width: 130, alignment: .leading)
                        Text(money(s.epsEstimate, s.epsCurrency, .eps)).frame(maxWidth: .infinity, alignment: .trailing)
                        Text(money(s.revenueEstimate, s.revenueCurrency, .revenue)).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .font(.system(size: 11)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                }
            }
        }
    }

    private func footnote(_ s: EarningsConsensusSummary) -> String {
        let state: String
        if let frozen = s.frozenAt {
            if EarningsConsensus.publication(event, now: now) != nil {
                state = tr("Actual release · Only snapshots before \(stamp(frozen)) count",
                           "按实际发布时刻冻结，仅采用 \(stamp(frozen)) 之前的快照")
            } else {
                state = tr("Conservative report-day cutoff · Before \(stamp(frozen))",
                           "按报告日保守冻结，仅采用 \(stamp(frozen)) 之前的快照")
            }
        } else if let asOf = s.asOf {
            state = tr("Tracking before the report, as of \(stamp(asOf))", "发布前跟踪中，截至 \(stamp(asOf))")
        } else {
            state = tr("Tracking before the report", "发布前跟踪中")
        }
        let source = s.epsFromTrend
            ? tr("EPS uses the supplied trend (nominal days)", "EPS 使用提供的趋势（名义天数）")
            : tr("EPS uses local snapshots (actual gaps)", "EPS 使用本机快照（实际间隔）")
        let revenue = tr("revenue uses local snapshots", "营收使用本机快照")
        let rule = tr("Only this entry and the same currency are compared.", "只比较本条目、同一币种。")
        return chinese ? "\(state)；\(source)，\(revenue)。\(rule)" : "\(state). \(source); \(revenue). \(rule)"
    }
}
