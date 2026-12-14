import SwiftUI

struct CompanyResearch {
    let verdict: ResearchVerdict
    let benchmark: String
    let performance: ResearchPerformance
    let overdue: Int
    let breached: Int

    init?(_ verdict: ResearchVerdict?, benchmark: String, quotes: [String: QuoteHistory], now: Date) {
        let today = ResearchDay.string(now)
        guard let verdict, verdict.active, !verdict.sample, verdict.stanceDay <= today else { return nil }
        self.verdict = verdict
        self.benchmark = benchmark
        performance = ResearchMath.performance(of: verdict, quotes: quotes.filter { $0.value.fetchedAt <= now },
                                               benchmark: benchmark, today: today)
        let statuses = verdict.monitoring.map { ResearchMath.status(of: $0, today: today) }
        overdue = statuses.count { $0 == .overdue }
        breached = statuses.count { $0 == .breached }
    }
}

struct CompanyStaleResearch: View {
    let verdict: ResearchVerdict
    let chinese: Bool
    @State var expanded = false
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 8) {
                Text(verdict.company).bold()
                Text(t("Previous stance · ", "原立场 · ") + verdict.stance.label(chinese: chinese)
                     + t(" · Conviction · ", " · 信心 · ") + verdict.conviction.label(chinese: chinese))
                if !verdict.thesis.isEmpty { Text(verbatim: verdict.thesis) }
                if !verdict.evidence.isEmpty {
                    Divider()
                    Text(t("Recorded evidence", "已记录的证据")).font(.headline)
                    ForEach(verdict.evidence.sorted { ($0.day, $0.id) > ($1.day, $1.id) }) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.day + " · " + item.direction.label(chinese: chinese)).font(.caption).foregroundStyle(.secondary)
                            Text(verbatim: item.title).bold()
                            if !item.detail.isEmpty { Text(verbatim: item.detail) }
                            if !item.source.isEmpty { Text(verbatim: item.source).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6).textSelection(.enabled)
        } label: {
            Label(t("Review stale verdict · ", "回看已过期判断 · ") + verdict.stanceDay, systemImage: "clock.badge.exclamationmark")
                .foregroundStyle(.orange)
        }.padding(10).background(.secondary.opacity(0.08), in: .rect(cornerRadius: 9))
    }
}

struct CompanyResearchSection: View {
    let summary: CompanyResearch
    let chinese: Bool
    @Environment(\.colorScheme) private var scheme
    private var palette: ResearchPalette { ResearchPalette(dark: scheme == .dark) }
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        let v = summary.verdict
        let p = summary.performance
        VStack(alignment: .leading, spacing: 8) {
            Text(v.company).bold()
            Text([v.stance.label(chinese: chinese), v.conviction.label(chinese: chinese), v.stanceDay,
                  p.daysHeld.map { String($0) + t($0 == 1 ? " day" : " days", " 天") }].compactMap { $0 }.joined(separator: " · "))
                .foregroundStyle(palette.color(v.stance))
            if summary.overdue + summary.breached > 0 {
                Label(t("Overdue ", "监测逾期 ") + String(summary.overdue) + t(" · Triggered ", " · 已触发 ") + String(summary.breached),
                      systemImage: "exclamationmark.circle").foregroundStyle(palette.warn)
            }
            LabeledContent(t("Since stance", "立场以来")) {
                Text(ResearchFormat.percent(p.changePct)).foregroundStyle(palette.signed(p.changePct))
            }
            if !summary.benchmark.isEmpty {
                LabeledContent(t("Excess vs ", "相对 ") + summary.benchmark) {
                    Text(p.relativePct.map { String(format: "%+.2f", $0) + t(" pp", " 个百分点") } ?? "—")
                        .foregroundStyle(palette.signed(p.relativePct))
                }
            }
            Group {
                if let date = p.lastDay { Text(t("Daily price · ", "日线价格 · ") + date) }
                else if p.source == .manual { Text(t("Manual price", "手动价格")) }
                if let start = p.benchmarkStart, let end = p.lastDay, p.relativePct != nil {
                    Text(t("Benchmark · ", "基准 · ") + start + " → " + end)
                } else if !summary.benchmark.isEmpty && p.changePct != nil {
                    Text(t("No comparable benchmark period", "暂无可比基准区间"))
                }
            }.font(.caption).foregroundStyle(.secondary)
            if p.currencyMismatch { Text(t("Quote currency mismatch", "行情币种不符")).font(.caption).foregroundStyle(palette.warn) }
            if !v.thesis.isEmpty { Text(v.thesis).lineLimit(4).help(v.thesis) }
        }.monospacedDigit()
    }
}
