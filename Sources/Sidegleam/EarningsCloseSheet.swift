import SwiftUI

struct EarningsCloseSheet: View {
    let chinese: Bool
    let store: EarningsStore
    let session: EarningsCloseRefresh
    private let options: [EarningsEvent]
    private let reasons: [String: EarningsImpact.Reason]
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Set<String>
    @State private var changed = false

    init(chinese: Bool, store: EarningsStore, session: EarningsCloseRefresh, watch: Set<String>,
         quotes: [String: QuoteHistory], now: Date, previewSelection: Set<String> = []) {
        self.chinese = chinese
        self.store = store
        self.session = session
        let rows = store.events.filter { watch.contains($0.symbol) && EarningsCloseRefresh.eligible($0, history: quotes[$0.symbol], now: now) }
        options = rows.sorted { $0.day == $1.day ? $0.symbol < $1.symbol : $0.day > $1.day }
        var byID: [String: EarningsImpact.Reason] = [:]
        for row in rows { byID[row.id] = EarningsImpact.reaction(row, history: quotes[row.symbol], now: now).reason }
        reasons = byID
        _picked = State(initialValue: previewSelection)
    }
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    var body: some View {
        let chosen = options.filter { picked.contains($0.id) }
        let listings = Set(chosen.map(\.symbol)).count
        let budget = listings * EarningsCloseRefresh.limit
        VStack(alignment: .leading, spacing: 12) {
            Text(t("Check first closing prices", "自动补取首日收盘价")).font(.title2.bold())
            Text(t("Choose up to 8 reported watchlist entries. Checks run across Personal tabs for 7 days. Each listing shares up to 4 daily requests to Twelve Data with your saved key. May use credits and updates Markets.", "最多选择 8 场已公布的自选财报。跨个人空间标签页运行 7 天，同一代码共用最多 4 次 Twelve Data 日线请求，附已存密钥，可能消耗额度并更新本机行情。"))
                .fixedSize(horizontal: false, vertical: true)
            Text(t("Starts when due. At least 1 hour between requests per listing, 6 hours for gaps. Stop in Earnings or leave Personal.", "到期即补取。同一代码最短间隔 1 小时，日线缺口为 6 小时。可在财报页停止或退出个人空间。"))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if options.isEmpty {
                Text(t("No eligible results with an actual publication time.", "没有符合条件且已记录实际公布时间的财报。"))
            } else {
                List(options) { item in
                    HStack {
                        Toggle(item.symbol, isOn: Binding(get: { picked.contains(item.id) }, set: { on in
                            if on { picked.insert(item.id) } else { picked.remove(item.id) }
                        })).disabled(picked.count >= EarningsCloseRefresh.selectionLimit && !picked.contains(item.id))
                            .frame(width: 145, alignment: .leading)
                        Text(item.day).monospacedDigit()
                        Spacer()
                        Text(reasons[item.id]?.label(chinese: chinese) ?? "—").foregroundStyle(.secondary)
                    }
                }.frame(height: 204)
            }
            if changed { Text(t("Selection changed. Close and review again.", "所选条目已变化，请关闭后重新核对。")).foregroundStyle(.orange) }
            HStack {
                Text(t("\(chosen.count) reports · \(listings) listings · Up to \(budget) requests", "\(chosen.count) 场 · \(listings) 个代码 · 最多 \(budget) 次请求")).font(.callout.bold())
                Spacer()
                Button(t("Close", "关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(t("Start checks", "开启补取")) {
                    session.start(chosen, store: store)
                    if session.calendar === store { dismiss() } else { changed = true }
                }.disabled(chosen.isEmpty || session.calendar != nil || changed)
            }
        }.padding(22).frame(width: 550)
    }
}
