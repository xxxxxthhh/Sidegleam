import SwiftUI

/// A local snapshot rebuilt on entry. No providers or credentials are consulted.
struct Overview: View {
    let chinese: Bool
    let positions: [Position]
    let quotes: [String: QuoteHistory]
    @Binding var page: SectionID
    @State private var headlines: [NewsItem] = []
    @State private var tasks: [LocalTask] = []
    @State private var issues = false
    @State private var now = Date()
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private var stale: Int { quotes.values.filter { MarketData.isStale($0, at: now) }.count }
    private func card<Content: View>(_ tab: SectionID, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { page = tab } label: {
                HStack {
                    Label(tab.title(chinese), systemImage: tab.icon).font(.headline)
                    Spacer()
                    Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Divider()
            content()
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.background, in: .rect(cornerRadius: 18))
    }

    var body: some View {
        let analysis = PortfolioAnalysis(positions: positions, quotes: quotes)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(now, format: .dateTime.weekday(.wide).month(.wide).day()).font(.title.bold())
                Spacer()
                Text(t("Local snapshot", "本地快照")).foregroundStyle(.secondary)
                Text(now, style: .time).monospacedDigit()
                Button { load() } label: { Image(systemName: "arrow.clockwise") }.help(t("Reload local data", "重新读取本地数据"))
            }
            if issues { Text(t("Some local data could not be read.", "部分本地数据读取失败。")) }
            HStack(spacing: 14) {
                VStack(spacing: 14) {
                    card(.markets) {
                        if positions.isEmpty {
                            Button(t("Add a symbol", "添加自选标的")) { page = .markets }.buttonStyle(.borderedProminent)
                            Text(t("Add positions or import JSON in Markets, then connect a price source.", "在行情页添加持仓或导入 JSON，再连接行情服务。" )).foregroundStyle(.secondary)
                        } else {
                            ScrollView {
                                LazyVStack(spacing: 12) {
                                    ForEach(positions) { p in
                                        HStack {
                                            Text(p.symbol).bold().frame(width: 98, alignment: .leading)
                                            Spacer()
                                            if let q = quotes[p.symbol], let bar = q.bars.last {
                                                let prior = q.bars.dropLast().last?.close
                                                let change = prior.map { (bar.close / $0 - 1) * 100 }
                                                let color: Color = (change ?? 0) >= 0 ? .teal : .red
                                                PriceChart(prices: q.bars.suffix(21).map(\.close), tint: color, compact: true, chinese: chinese, currency: q.currency)
                                                Spacer()
                                                VStack(alignment: .trailing) {
                                                    Text(bar.close.formatted() + " " + q.currency)
                                                    Text(bar.day).font(.caption).foregroundStyle(.secondary)
                                                }
                                                Text(change.map { String(format: "%+.2f%%", $0) } ?? "—").foregroundStyle(color).frame(width: 79, alignment: .trailing)
                                            } else { Text(t("No quote", "暂无报价")).foregroundStyle(.secondary) }
                                        }.monospacedDigit()
                                    }
                                }
                            }
                        }
                        Text(t("\(quotes.count) priced · \(stale) potentially stale", "已报价 \(quotes.count) · 可能过期 \(stale)")).font(.caption).foregroundStyle(.secondary)
                    }
                    card(.portfolio) {
                        if analysis.segments.isEmpty { Text(t("No priced positions yet", "暂无已报价持仓")).foregroundStyle(.secondary) }
                        ScrollView {
                            ForEach(analysis.segments) { segment in
                                HStack {
                                    Text(segment.currency).bold()
                                    Spacer()
                                    Text(segment.netValue?.formatted(.number.precision(.fractionLength(2))) ?? "—").font(.title2.monospacedDigit())
                                }
                            }
                        }
                        if !analysis.unassigned.isEmpty { Text(t("Partial coverage", "仅涵盖部分持仓")).foregroundStyle(.orange) }
                    }.frame(height: 180)
                }
                VStack(spacing: 14) {
                    card(.news) {
                        if headlines.isEmpty { Text(t("Add and refresh an HTTPS feed in News.", "前往资讯页添加并刷新 HTTPS 订阅源。" )).foregroundStyle(.secondary) }
                        ScrollView {
                            ForEach(headlines) { item in
                                Button { page = .news } label: {
                                    VStack(alignment: .leading) {
                                        Text(item.title).font(.headline).lineLimit(2)
                                        Text(item.sourceTitle).font(.caption).foregroundStyle(.secondary)
                                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 8)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    card(.tasks) {
                        if tasks.isEmpty { Text(t("No open local tasks", "没有未完成的本地待办")).foregroundStyle(.secondary) }
                        ScrollView {
                            ForEach(tasks) { task in
                                HStack {
                                    Image(systemName: "circle").foregroundStyle(.secondary)
                                    Text(task.title).lineLimit(1)
                                    Spacer()
                                    Text(task.due ?? "").font(.caption.monospacedDigit())
                                }.padding(.vertical, 3)
                            }
                        }
                    }
                }
            }
        }.padding(20).onAppear(perform: load)
    }

    private func load() {
        now = .now
        issues = false
        do {
            let news = try NewsPersistence.live().load()
            headlines = Array(news.cache.values.flatMap(\.items).sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }.prefix(20))
        } catch { issues = true }
        do {
            let file = try TaskStore.defaultURL()
            let entries = try TaskStore(url: file).load()
            tasks = entries.filter { !$0.isDone }.sorted { ($0.due ?? "9999") < ($1.due ?? "9999") }
        } catch { issues = true }
    }
}
