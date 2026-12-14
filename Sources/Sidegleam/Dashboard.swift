import SwiftUI

struct Dashboard: View {
    @Environment(\.colorScheme) private var systemScheme
    @State private var scheme: ColorScheme?
    @State private var chinese: Bool
    @State private var selected = 0
    @State private var period = 252
    @State private var done: Set<Int> = [0]
    @State private var story: Int?
    @State private var details = false
    @State private var demoInfo = false
    private let items = DemoMarket.instruments

    let openPersonal: (Bool, ColorScheme?) -> Void
    @State private var confirm = false

    init(chinese: Bool, scheme: ColorScheme? = nil, openPersonal: @escaping (Bool, ColorScheme?) -> Void) {
        _chinese = State(initialValue: chinese)
        _scheme = State(initialValue: scheme)
        self.openPersonal = openPersonal
    }
    private var stock: Instrument { items[selected] }
    private var dark: Bool { (scheme ?? systemScheme) == .dark }
    private var accent: Color { dark ? Color(red: 0.43, green: 0.88, blue: 0.74) : Color(red: 0.02, green: 0.43, blue: 0.34) }
    private var ink: Color { dark ? Color(white: 0.94) : Color(red: 0.08, green: 0.17, blue: 0.18) }
    private var surface: Color { dark ? Color(red: 0.085, green: 0.125, blue: 0.14) : .white }
    private var backdrop: Color { dark ? Color(red: 0.041, green: 0.078, blue: 0.09) : Color(red: 0.945, green: 0.955, blue: 0.95) }
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private func trend(_ n: Double?) -> Color {
        guard let n else { return .secondary }
        return n < 0 ? (dark ? Color(red: 1, green: 0.55, blue: 0.51) : Color(red: 0.76, green: 0.22, blue: 0.18)) : accent
    }
    private func usd(_ n: Double) -> String {
        n.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
    }
    private func pct(_ n: Double?) -> String {
        guard let n else { return "—" }
        return String(format: "%+.2f%%", n)
    }
    private func panel<Content: View>(@ViewBuilder _ body: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: body)
            .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(surface, in: .rect(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(ink.opacity(0.075)))
    }
    private func heading(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon).font(.system(size: 16, weight: .semibold))
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > 1450
            let gap: CGFloat = wide ? 22 : 14
            VStack(spacing: gap) {
                header.frame(height: 42)
                HStack(spacing: gap) {
                    VStack(spacing: gap) {
                        portfolio.frame(height: wide ? 167 : 139)
                        watchlist
                    }.frame(width: min(475, geo.size.width * 0.311))
                    VStack(spacing: gap) {
                        market
                        HStack(spacing: gap) {
                            news
                            tasks.frame(width: geo.size.width * 0.242)
                        }.frame(height: min(340, max(205, geo.size.height * 0.29)))
                    }
                }
            }.padding(wide ? 32 : 20)
        }
        .foregroundStyle(ink).background(backdrop)
        .buttonStyle(.plain)
        .tint(accent)
        .environment(\.colorScheme, dark ? .dark : .light)
        .environment(\.locale, Locale(identifier: chinese ? "zh-Hans" : "en_US"))
        .focusedSceneValue(\.appearanceControl, AppearanceControl(scheme: $scheme, chinese: chinese))
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "rays").font(.system(size: 24, weight: .medium)).foregroundStyle(accent)
            Text("Sidegleam").font(.system(size: 24, weight: .bold, design: .rounded))
            Button { demoInfo.toggle() } label: {
                Label(tr("Offline demo", "离线演示"), systemImage: "circle.fill")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(accent)
                    .padding(.horizontal, 12).padding(.vertical, 6).background(accent.opacity(0.11), in: Capsule())
            }.popover(isPresented: $demoInfo) {
                Text(tr("All prices, holdings, news and tasks are fictional. Nothing is sent or saved. Restart to reset the demo.", "行情、持仓、新闻和待办均为模拟数据。演示内容不会外发或保存，重启即可还原。"))
                    .frame(width: 250, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding()
            }
            Spacer()
            Text(tr("Simulated data  ·  USD", "模拟数据  ·  美元")).font(.callout).foregroundStyle(.secondary)
            Button { confirm = true } label: {
                Label(tr("Personal workspace", "个人空间"), systemImage: "person.crop.circle")
                    .font(.callout.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7)
                    .background(accent.opacity(0.14), in: Capsule())
            }
            .confirmationDialog(tr("Enter personal workspace?", "进入个人空间？"), isPresented: $confirm, titleVisibility: .visible) {
                Button(tr("Continue", "继续")) { openPersonal(chinese, scheme) }
            } message: {
                Text(tr("Personal lists and caches are stored on this Mac. External services require separate action. Leaving the demo resets its sample tasks.", "个人列表和缓存保存在此 Mac 上。外部服务需另行启用。离开演示会重置模拟待办。"))
            }
            Divider().frame(height: 18)
            Button(chinese ? "English" : "简体中文") { chinese.toggle() }.font(.body.weight(.medium))
            Button { scheme = dark ? .light : .dark } label: {
                Image(systemName: dark ? "sun.max" : "moon.stars").font(.title3).frame(width: 35, height: 35)
                    .background(ink.opacity(0.06), in: Circle())
            }.help(tr("Switch appearance", "切换外观"))
        }
    }

    private var portfolio: some View {
        panel {
            HStack {
                heading("wallet.bifold", tr("Portfolio", "投资组合"))
                Spacer()
                Button { details.toggle() } label: { Image(systemName: "arrow.up.right.circle").font(.title2) }
                    .help(tr("View positions", "查看持仓"))
                    .popover(isPresented: $details) { positions }
            }
            Spacer()
            Text(Portfolio.totalValue(items).map(usd) ?? "—").font(.system(size: 32, weight: .semibold, design: .rounded)).monospacedDigit()
            Spacer()
            HStack {
                Text(tr("Unrealized P&L", "浮动盈亏")).foregroundStyle(.secondary)
                if let gain = Portfolio.totalGain(items) {
                    Text((gain > 0 ? "+" : "") + usd(gain)).foregroundStyle(trend(gain)).bold()
                } else { Text("—") }
            }.font(.callout)
        }
    }
    private var positions: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Holdings · shares × price", "持仓 · 股数 × 现价")).font(.headline)
            ForEach(items.filter { $0.shares != 0 }) { item in
                HStack {
                    Text(item.symbol).bold().frame(width: 65, alignment: .leading)
                    Text(item.shares.formatted() + " × " + usd(item.price))
                    Spacer()
                    Text(item.marketValue.map(usd) ?? "—")
                }.monospacedDigit()
            }
        }.frame(width: 360).padding(20)
    }
    private var watchlist: some View {
        panel {
            HStack {
                heading("star", tr("Watchlist", "自选行情"))
                Spacer()
                Text(tr("21D trend · Today", "21 日走势 · 今日")).font(.caption).foregroundStyle(.secondary)
            }.padding(.bottom, 10)
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]
                Button { selected = index } label: {
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.symbol).font(.system(size: 15, weight: .semibold))
                            Text(item.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }.frame(minWidth: 76, alignment: .leading)
                        Spacer(minLength: 0)
                        PriceChart(prices: Array(item.prices.suffix(21)), tint: trend(item.dayPercent), compact: true, chinese: chinese)
                            .frame(width: 76, height: 30).allowsHitTesting(false)
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(usd(item.price)).font(.system(size: 14, weight: .medium))
                            Text(pct(item.dayPercent)).font(.callout.weight(.medium)).foregroundStyle(trend(item.dayPercent))
                        }.monospacedDigit().fixedSize()
                    }.padding(.horizontal, 10).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(index == selected ? accent.opacity(0.115) : .clear, in: .rect(cornerRadius: 11))
                        .contentShape(Rectangle())
                }.accessibilityAddTraits(index == selected ? .isSelected : [])
            }
        }
    }

    private var news: some View {
        let headlines = [tr("Chipmakers lead the morning rally", "芯片股领涨早盘"), tr("Retailers prepare for holiday demand", "零售商备战假日消费季"), tr("Cloud spending takes center stage", "云服务支出成为市场焦点")]
        let summaries = [tr("A rebound in chip demand lifts the sector. Watch for updates on capacity in the next earnings cycle.", "芯片需求回暖带动板块反弹，下一轮财报可关注产能变化。"), tr("Retailers are adding inventory ahead of the holidays. Shipping costs remain a concern.", "零售商节前增加库存，运输成本仍值得关注。"), tr("Investors are looking for signs that cloud infrastructure investment is translating into revenue.", "投资者关注云基础设施投入能否带来收入增长。")]
        return panel {
            heading("newspaper", tr("Briefing", "市场简报")).padding(.bottom, 6)
            ForEach(0..<3, id: \.self) { i in
                Button { story = i } label: {
                    HStack(spacing: 12) {
                        Text(["10:35", "09:50", "09:15"][i]).font(.caption.monospacedDigit()).foregroundStyle(accent)
                        Text(headlines[i]).font(.system(size: 14, weight: .medium)).lineLimit(2)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.frame(maxHeight: .infinity).contentShape(Rectangle())
                }.popover(isPresented: Binding(get: { story == i }, set: { if !$0 { story = nil } })) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(tr("Fictional briefing", "模拟简报")).foregroundStyle(.secondary)
                        Text(headlines[i]).font(.headline)
                        Text(summaries[i]).fixedSize(horizontal: false, vertical: true)
                    }.frame(width: 295, alignment: .leading).padding(20)
                }
                if i < 2 { Divider() }
            }
        }
    }
    private var tasks: some View {
        let labels = [tr("Review earnings", "复核财报"), tr("Update watchlist", "更新自选列表"), tr("Plan tomorrow", "安排明日计划")]
        return panel {
            HStack {
                heading("checklist", tr("Today", "今日待办"))
                Spacer()
                Text("\(done.count) / 3").font(.callout.monospacedDigit()).foregroundStyle(accent)
            }.padding(.bottom, 6)
            ForEach(labels.indices, id: \.self) { i in
                Button {
                    if !done.insert(i).inserted { done.remove(i) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: done.contains(i) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(done.contains(i) ? accent : ink.opacity(0.4)).font(.title3)
                        Text(labels[i]).font(.system(size: 14)).strikethrough(done.contains(i)).opacity(done.contains(i) ? 0.58 : 1)
                        Spacer(minLength: 0)
                    }.frame(maxHeight: .infinity).contentShape(Rectangle())
                }.accessibilityValue(done.contains(i) ? tr("Done", "已完成") : tr("Open", "未完成"))
                if i < 2 { Divider() }
            }
        }
    }

    private var market: some View {
        let samples = Array(stock.prices.suffix(period))
        let change = samples.first.flatMap { $0 > 0 ? (stock.price / $0 - 1) * 100 : nil }
        return panel {
            HStack {
                Text(stock.symbol).font(.system(size: 20, weight: .bold))
                Text(stock.name).font(.title3).foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 2) {
                    ForEach([21, 63, 252], id: \.self) { n in
                        Button(tr("\(n)D", "\(n)日")) { period = n }
                            .font(.callout.weight(.semibold)).frame(width: 56, height: 28)
                            .background(period == n ? surface : .clear, in: .rect(cornerRadius: 7))
                            .foregroundStyle(period == n ? accent : ink.opacity(0.65))
                            .accessibilityAddTraits(period == n ? .isSelected : [])
                    }
                }.padding(3).background(ink.opacity(0.055), in: .rect(cornerRadius: 10))
            }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(usd(stock.price)).font(.system(size: 35, weight: .semibold, design: .rounded)).monospacedDigit()
                Text(pct(change)).foregroundStyle(trend(change)).font(.headline)
                Text(tr("in range", "区间涨跌")).foregroundStyle(.secondary)
                Spacer()
                Text(tr("YTD", "年初至今")).foregroundStyle(.secondary)
                Text(pct(stock.ytdPercent)).foregroundStyle(trend(stock.ytdPercent)).bold()
            }.padding(.vertical, 9)
            PriceChart(prices: samples, tint: trend(change), compact: false, chinese: chinese)
                .id(stock.symbol + String(period))
        }
    }
}
