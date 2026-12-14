import SwiftUI

struct MarketResearchRow: Identifiable {
    let verdict: ResearchVerdict
    let performance: ResearchPerformance
    let overdue: Int
    var id: String { verdict.id }

    static func rows(company: CompanyContext, quotes: [String: QuoteHistory], today: String, recent: Bool) -> [Self] {
        company.marketVerdicts.map { v in
            Self(verdict: v, performance: ResearchMath.performance(of: v, quotes: quotes, benchmark: company.benchmark, today: today),
                 overdue: v.monitoring.count { ResearchMath.status(of: $0, today: today) == .overdue })
        }.sorted { a, b in
            if !recent {
                let left = a.performance.relativePct ?? -.infinity
                let right = b.performance.relativePct ?? -.infinity
                if left != right { return left > right }
            }
            if a.verdict.stanceDay != b.verdict.stanceDay { return a.verdict.stanceDay > b.verdict.stanceDay }
            if a.verdict.company != b.verdict.company { return a.verdict.company < b.verdict.company }
            return a.id < b.id
        }
    }
}

struct MarketResearchBoard: View {
    let chinese: Bool
    let company: CompanyContext
    let quotes: [String: QuoteHistory]
    let today: String
    let positions: [Position]
    let chart: (ResearchVerdict) -> Void
    let open: (String?, String?) -> Void
    @State private var recent = false
    @Environment(\.colorScheme) private var scheme
    private var palette: ResearchPalette { ResearchPalette(dark: scheme == .dark) }
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        let rows = MarketResearchRow.rows(company: company, quotes: quotes, today: today, recent: recent)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(t("Active verdicts", "进行中的判断") + " · \(rows.count)").font(.headline)
                Spacer()
                Picker(t("Sort", "排序"), selection: $recent) {
                    Text(t("Excess", "超额")).tag(false)
                    Text(t("Recent", "最近")).tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 166)
                Button(t("Open research", "打开研究")) { open(nil, nil) }
            }
            if company.unavailable {
                Label(t("Some local research could not be read.", "部分本地研究记录无法读取。"), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if rows.isEmpty {
                ContentUnavailableView(t("No active verdicts", "暂无进行中的判断"), systemImage: "doc.text.magnifyingglass",
                    description: Text(t("Open Research to review stale or archived verdicts or add a new one.", "打开研究以复核过期、归档的判断或新增判断。")))
            } else {
                HStack(spacing: 12) {
                    Text(t("Company", "公司")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(t("Stance / Conviction", "立场 / 信心")).frame(width: 128, alignment: .leading)
                    Text(t("Since / Days", "立场日 / 天数")).frame(width: 104, alignment: .trailing)
                    Text(t("Return", "涨跌幅")).frame(width: 86, alignment: .trailing)
                    Text(t("Excess (pp)", "超额（百分点）")).frame(width: 108, alignment: .trailing)
                    Text(t("Close date", "收盘日期")).frame(width: 110, alignment: .trailing)
                    Color.clear.frame(width: 24, height: 1)
                    Text(t("Chart", "行情")).frame(width: 44)
                }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 12)
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(rows) { row in
                            HStack(spacing: 12) {
                                entry(row)
                                let available = MarketSelection.canReveal(row.verdict, positions: positions)
                                Button { chart(row.verdict) } label: {
                                    Image(systemName: "chart.xyaxis.line").frame(width: 30, height: 24)
                                }.frame(width: 44).disabled(!available)
                                    .accessibilityLabel(t("Open in Markets", "查看行情") + " " + row.verdict.symbol)
                                    .help(available ? t("Show chart", "查看行情") : t("Outside watchlist", "未加入自选"))
                            }.padding(.trailing, 12)
                        }
                    }
                }
            }
            Text(t("Local daily closes · Benchmark ", "本机日线 · 基准 ") + (company.benchmark.isEmpty ? "—" : company.benchmark) + t(" · Excess requires matching close dates.", " · 仅用同日收盘价计算超额。"))
                .font(.caption).foregroundStyle(.secondary)
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.background, in: .rect(cornerRadius: 16))
    }

    private func entry(_ row: MarketResearchRow) -> some View {
        let v = row.verdict
        let p = row.performance
        return Button { open(v.symbol, v.id) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(v.company.isEmpty ? v.symbol : v.company).fontWeight(.semibold).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Text(v.symbol).foregroundStyle(.secondary)
                        if row.overdue > 0 { Text(t("Overdue", "监测逾期") + " · \(row.overdue)").foregroundStyle(palette.warn) }
                    }.font(.caption)
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 4) {
                    Text(v.stance.label(chinese: chinese)).foregroundStyle(palette.color(v.stance)).bold()
                    Text(v.conviction.label(chinese: chinese)).font(.caption).foregroundStyle(.secondary)
                }.frame(width: 128, alignment: .leading)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(v.stanceDay)
                    Text(p.daysHeld.map(String.init) ?? "—").font(.caption).foregroundStyle(.secondary)
                }.frame(width: 104, alignment: .trailing)
                Text(ResearchFormat.percent(p.changePct)).foregroundStyle(palette.signed(p.changePct)).frame(width: 86, alignment: .trailing)
                Text(ResearchFormat.percent(p.relativePct).replacingOccurrences(of: "%", with: "")).foregroundStyle(palette.signed(p.relativePct)).frame(width: 108, alignment: .trailing)
                Text(p.lastDay ?? (p.source == .manual ? t("Manual", "手动价格") : "—")).foregroundStyle(.secondary).frame(width: 110, alignment: .trailing)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary).frame(width: 12)
            }.lineLimit(1).monospacedDigit().padding(12).background(.secondary.opacity(0.07), in: .rect(cornerRadius: 9)).contentShape(Rectangle())
        }.buttonStyle(.plain).help(v.company + " · " + v.id)
    }
}
