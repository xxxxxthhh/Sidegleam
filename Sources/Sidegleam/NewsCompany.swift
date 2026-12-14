import SwiftUI

/// Company links are derived only from original feed titles, never generated summaries.
enum NewsCompany {
    /// Presentation only. Navigation, copy and external requests keep their original inputs.
    static func label(_ symbol: String, names: [String: String], compact: Bool = false) -> String {
        guard let name = names[symbol], !name.isEmpty, name.caseInsensitiveCompare(symbol) != .orderedSame else { return symbol }
        let display = compact && name.count > 16 ? String(name.prefix(16)) + "…" : name
        return symbol + " · " + display
    }

    static func symbols(_ title: String) -> [String] {
        Array(Set(NewsAlerts.symbols(in: title).filter { EarningsCodec.cleanSymbol($0) == $0 })).sorted()
    }

    static func symbols(_ event: NewsRankedEvent) -> [String] {
        Array(Set(event.members.flatMap { symbols($0.title) })).sorted()
    }
}

/// Markets jump for news company codes. Only exact watched codes qualify (`MarketSelection.canReveal(news:)`); the
/// workspace rechecks its latest watchlist at the click. Absent in Demo and previews without a jump.
struct NewsChartLinks {
    let positions: [Position]
    let open: (String) -> Void

    func symbols(_ codes: [String]) -> [String] {
        codes.filter { MarketSelection.canReveal(news: $0, positions: positions) }
    }
}

struct NewsCompanyLinks: View {
    let chinese: Bool
    let symbols: [String]
    let open: ((String) -> Void)?
    var names: [String: String] = [:]
    var menu = false
    /// Chart actions appear only for watched codes: one opens directly, several share one compact menu. Company
    /// details stay available for every code.
    var chart: NewsChartLinks? = nil

    var body: some View {
        let charted = chart?.symbols(symbols) ?? []
        if !symbols.isEmpty, open != nil || !charted.isEmpty {
            if menu {
                if let open {
                    ForEach(symbols, id: \.self) { symbol in
                        let label = NewsCompany.label(symbol, names: names, compact: true)
                        Button(chinese ? "查看 \(label) 详情" : "View \(label) details") { open(symbol) }
                    }
                }
                chartMenu(charted)
            } else {
                ViewThatFits(in: .horizontal) {
                    companyRow(charted, showNames: true)
                    companyRow(charted, showNames: false)
                    HStack {
                        if let open {
                            Menu((chinese ? "公司详情 · " : "Company · ") + String(symbols.count)) {
                                ForEach(symbols, id: \.self) { symbol in
                                    Button(NewsCompany.label(symbol, names: names)) { open(symbol) }
                                }
                            }.controlSize(.small)
                        }
                        chartButton(charted)
                    }
                }
            }
        }
    }

    private func companyRow(_ charted: [String], showNames: Bool) -> some View {
        HStack {
            if let open {
                Label(chinese ? "公司详情" : "Company", systemImage: "building.2").font(.caption).foregroundStyle(.secondary)
                ForEach(symbols, id: \.self) { symbol in
                    let label = NewsCompany.label(symbol, names: names)
                    Button(showNames ? NewsCompany.label(symbol, names: names, compact: true) : symbol) { open(symbol) }
                        .controlSize(.small).help(label).accessibilityLabel(label)
                }
            }
            chartButton(charted)
        }.fixedSize()
    }

    private func chartHelp(_ symbol: String) -> String {
        chinese ? "在“行情”日线图中查看 \(symbol)" : "Show \(symbol) on the Markets daily chart"
    }

    @ViewBuilder private func chartMenu(_ charted: [String]) -> some View {
        if let chart, let only = charted.first {
            if charted.count == 1 {
                Button(chinese ? "查看 \(only) 行情" : "Open \(only) in Markets") { chart.open(only) }
            } else {
                Menu(chinese ? "查看行情" : "Open in Markets") {
                    ForEach(charted, id: \.self) { symbol in
                        Button(NewsCompany.label(symbol, names: names, compact: true)) { chart.open(symbol) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func chartButton(_ charted: [String]) -> some View {
        if let chart, let only = charted.first {
            if charted.count == 1 {
                Button { chart.open(only) } label: {
                    Label((chinese ? "行情 · " : "Markets · ") + only, systemImage: "chart.xyaxis.line")
                }.controlSize(.small).fixedSize().help(chartHelp(only)).accessibilityLabel(chartHelp(only))
            } else {
                Menu {
                    ForEach(charted, id: \.self) { symbol in
                        Button(NewsCompany.label(symbol, names: names, compact: true)) { chart.open(symbol) }.help(chartHelp(symbol))
                    }
                } label: {
                    Label((chinese ? "行情 · " : "Markets · ") + String(charted.count), systemImage: "chart.xyaxis.line")
                }.controlSize(.small).fixedSize()
                .help(chinese ? "自选中的代码：" + charted.joined(separator: "、") : "Watched codes: " + charted.joined(separator: ", "))
            }
        }
    }
}
