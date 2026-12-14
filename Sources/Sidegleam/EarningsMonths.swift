import SwiftUI

struct EarningsMonths: View {
    let store: EarningsStore
    let chinese: Bool
    let today: String
    @Environment(\.dismiss) private var dismiss
    init(store: EarningsStore, chinese: Bool, today: String, selected: String? = nil) {
        self.store = store
        self.chinese = chinese
        self.today = today
        if let selected, let saved = store.months[selected] {
            _code = State(initialValue: selected)
            _month = State(initialValue: saved == EarningsCodec.unknownMonth ? "" : saved)
        }
    }
    @State private var code = ""
    @State private var month = ""
    @State private var date = ""
    @State private var issue = false
    @State private var deleting = false
    private var symbol: String? { EarningsCodec.cleanSymbol(code) }
    private var saved: String? { symbol.flatMap { store.months[$0] } }
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private func select(_ key: String) {
        code = key
        month = store.months[key] == EarningsCodec.unknownMonth ? "" : store.months[key] ?? ""
        date = ""
        issue = false
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(t("Undated earnings", "日期未定的财报")).font(.title2.bold())
            Text(t("Leave the month blank to save just the listing. Select it later to add a month or a release date. Undated forecasts stay off the weekly calendar and do not trigger reminders.", "月份未知时可留空，只保存代码。之后可选择该记录，补充预计月份或发布日期。未定记录不进入周历，也不会触发提醒。"))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            List(store.months.keys.sorted(), id: \.self) { key in
                let value = store.months[key] ?? ""
                Button { select(key) } label: {
                    HStack {
                        Text(key).bold().frame(width: 130, alignment: .leading)
                        Text(value == EarningsCodec.unknownMonth ? t("Month unknown", "月份未知") : value).monospacedDigit()
                        Spacer()
                        if value < String(today.prefix(7)) {
                            Text(t("Month passed", "月份已过")).foregroundStyle(.orange)
                        } else { Text(t("Day unknown", "具体日期待定")).foregroundStyle(.secondary) }
                        Image(systemName: "chevron.right")
                    }.contentShape(.rect).padding(.vertical, 4)
                }.buttonStyle(.plain)
            }.frame(height: 175).overlay {
                if store.months.isEmpty { Text(t("No forecasts saved", "暂无月份预测")).foregroundStyle(.secondary) }
            }
            HStack {
                TextField(t("Symbol", "代码"), text: $code).frame(width: 130)
                    .onChange(of: code) { date = ""; issue = false }
                TextField(t("Month (YYYY-MM)", "月份 (YYYY-MM)"), text: $month)
                Button(saved == nil ? t("Save month", "保存月份") : t("Update month", "更新月份")) {
                    if let symbol { issue = !store.setMonth(month, symbol: symbol) }
                }.disabled(symbol == nil || !EarningsCodec.validMonth(month) || saved == month)
                Button(t("Remove…", "移除…"), role: .destructive) { deleting = true }.disabled(saved == nil)
            }
            if saved == nil {
                Button(t("Save without a month", "暂不填月份，保存代码")) {
                    if let symbol { issue = !store.addUndated(symbol) }
                }.disabled(symbol == nil || !month.isEmpty)
            }
            if let saved, let symbol {
                let forecast = EarningsScheduleCoverage.Forecast(symbol: symbol, month: saved)
                HStack {
                    Text(symbol + " · " + forecast.label(chinese)).bold()
                    TextField(forecast.unknown ? "YYYY-MM-DD" : saved + "-DD", text: $date)
                    Button(t("Replace with date", "转换为具体日期")) {
                        issue = !store.resolveMonth(saved, symbol: symbol, day: date, now: .now)
                        if !issue { select("") }
                    }.disabled(!forecast.accepts(date))
                }
            }
            if issue { Text(t("Check for a duplicate date, changed forecast, storage error or calendar limit.", "请检查同日记录、预测变动、存储错误或日历容量。" )).foregroundStyle(.orange) }
            HStack { Spacer(); Button(t("Close", "关闭")) { dismiss() }.keyboardShortcut(.cancelAction) }
        }.padding(22).frame(width: 565)
        .alert(t("Remove this forecast?", "移除此月份预测？"), isPresented: $deleting) {
            Button(t("Remove", "移除"), role: .destructive) {
                if let symbol { issue = !store.setMonth(nil, symbol: symbol); if !issue { select("") } }
            }
            Button(t("Cancel", "取消"), role: .cancel) {}
        } message: { Text((symbol ?? "") + " · " + (saved == EarningsCodec.unknownMonth ? t("Month unknown", "月份未知") : saved ?? "")) }
    }
}
