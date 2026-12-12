import SwiftUI

struct PositionEditor: View {
    let chinese: Bool
    let original: Position
    let save: (Position) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var symbol = ""
    @State private var shares = ""
    @State private var cost = ""
    @State private var failed = false
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(tr("Position", "持仓信息")).font(.title2.bold())
            Form {
                TextField(tr("Symbol", "代码"), text: $symbol, prompt: Text("AAPL / SHOP:TSX"))
                TextField(tr("Shares", "股数"), text: $shares, prompt: Text("0"))
                TextField(tr("Cost per share", "每股成本"), text: $cost, prompt: Text(tr("Optional", "选填")))
            }
            Text(tr("Use zero shares to watch, negative shares for shorts. Enter costs in the quote currency. Use a decimal point.", "零股仅关注，负数表示空头。请按报价币种填写每股成本，使用小数点。"))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if failed { Text(tr("Check for duplicate symbols, invalid values or a storage error.", "请检查代码是否重复、数值格式和本地存储。" )).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button(tr("Cancel", "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Save", "保存")) {
                    do {
                        let parsed = try PositionFile.validated([Position(symbol: symbol, shares: shares.isEmpty ? 0 : Double(shares) ?? .nan,
                                                                        cost: cost.isEmpty ? nil : (Double(cost) ?? .nan))])
                        try save(parsed[0]); dismiss()
                    } catch { failed = true }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 430)
        .onAppear {
            symbol = original.symbol
            shares = String(original.shares)
            cost = original.cost.map { String($0) } ?? ""
        }
    }
}

struct ProviderPanel: View {
    let chinese: Bool
    @Binding var automatic: Bool
    let stop: () -> Void
    @State private var secret = ""
    @State private var result = ""
    @Environment(\.dismiss) private var dismiss
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private func apply(_ value: String?) {
        do {
            try Vault.save(value, for: "twelveData")
            automatic = false
            stop()
            secret = ""
            result = value == nil ? tr("Key removed", "密钥已删除") : tr("Saved in Keychain", "已保存到钥匙串")
        } catch { result = tr("Keychain operation failed", "钥匙串操作失败") }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Twelve Data").font(.title2.bold())
            Text(tr("Use your own key for daily prices and earnings. Prices send all watchlist symbols, never shares or costs. Results are cached locally. Your plan determines access, limits and fees.", "使用自己的密钥查询日线和财报。刷新会发送全部自选代码，不发送股数或成本。结果缓存在本机。可用功能、限额和费用取决于订阅方案。"))
            Link(tr("Review provider terms", "阅读服务条款"), destination: URL(string: "https://twelvedata.com/terms")!)
            SecureField(tr("New API key", "新 API 密钥"), text: $secret)
            HStack {
                Button(tr("Save key", "保存密钥")) { apply(secret.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    .disabled(secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button(tr("Remove key", "删除密钥"), role: .destructive) { apply(nil) }
                Text(result).foregroundStyle(.secondary)
            }
            Divider()
            Toggle(tr("Refresh now and every 30 minutes in this personal session", "立即刷新，并在本次个人空间会话中每 30 分钟刷新"), isOn: $automatic)
            Text(tr("Changing the list or returning to Demo turns this off. One API request per symbol per round.", "更改列表或返回演示会关闭自动刷新。每次每个标的一条请求。"))
                .foregroundStyle(.secondary)
            HStack { Spacer(); Button(tr("Done", "完成")) { dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 495).fixedSize(horizontal: false, vertical: true)
    }
}
