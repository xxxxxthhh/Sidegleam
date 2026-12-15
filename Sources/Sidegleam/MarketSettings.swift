import SwiftUI

struct PositionExportOptions: View {
    let chinese: Bool
    let count: Int
    let choose: (PositionFile.Export) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text((chinese ? "导出全部自选" : "Export full watchlist") + " · \(count)").font(.headline)
            ForEach(PositionFile.Export.allCases, id: \.self) { mode in
                Divider()
                Button { choose(mode) } label: {
                    if mode == .symbols {
                        Label(chinese ? "仅代码…" : "Symbols only…", systemImage: "list.bullet")
                    } else {
                        Label(chinese ? "代码和持仓…" : "Symbols and holdings…", systemImage: "lock.doc")
                    }
                }
                Text(mode.notice(chinese)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text(chinese ? "两种文件均不含本机名称、指标格式或行情缓存。" : "Both omit local names, indicator formats and cached quotes.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(18).frame(width: 340)
    }
}

struct PositionDraft: Equatable {
    var symbol: String
    var shares: String
    var cost: String
    var since: String

    init(_ position: Position) {
        symbol = position.symbol
        shares = String(position.shares)
        cost = position.cost.map { String($0) } ?? ""
        since = position.since ?? ""
    }

    var destination: String { symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
    var watching: Bool { shares.isEmpty || Double(shares) == 0 }
    var hasHoldingFields: Bool { !watching || !cost.isEmpty || !since.isEmpty }

    mutating func watchOnly() {
        shares = "0"
        cost = ""
        since = ""
    }

    func needsReview(from original: Position) -> Bool {
        !original.symbol.isEmpty && destination != original.symbol && hasHoldingFields &&
            (original.shares != 0 || original.cost != nil || original.since != nil)
    }

    func validated(from original: Position, reviewed: PositionDraft?) throws -> Position {
        guard !needsReview(from: original) || reviewed == self else { throw PositionFile.Issue.invalid }
        let row = Position(symbol: symbol, shares: shares.isEmpty ? 0 : Double(shares) ?? .nan,
                           cost: cost.isEmpty ? nil : (Double(cost) ?? .nan), since: since.isEmpty ? nil : since)
        return try PositionFile.validated([row])[0]
    }

    func saveError(_ error: Error, localName: String, chinese: Bool) -> String {
        switch error {
        case PositionFile.Issue.duplicate:
            return chinese ? "该代码已在自选列表中，请编辑已有标的。" : "This symbol is already on your watchlist. Edit the existing entry."
        case PositionFile.Issue.oversized:
            return chinese ? "自选列表最多可添加 100 个标的。" : "The watchlist can hold up to 100 symbols."
        case PositionFile.Issue.invalid:
            if (try? PositionFile.validated([Position(symbol: symbol, shares: 0)])) == nil {
                return chinese ? "请检查代码格式，例如 AAPL 或 SHOP:TSX。" : "Check the symbol format, for example AAPL or SHOP:TSX."
            }
            do { _ = try Watchlist.checkedName(localName) } catch {
                return chinese ? "请缩短本机名称并移除换行或控制字符。" : "Shorten the local name and remove line breaks or control characters."
            }
            if destination.hasPrefix("^") {
                return chinese ? "指数仅可关注，请将数量设为零并清空成本和日期。" : "Indices are watch-only. Set units to zero and clear cost and date."
            }
            return chinese ? "请检查持仓数量、成本和建仓日期。" : "Check units, cost and opening date."
        default:
            return chinese ? "无法保存到本机。请检查存储空间和写入权限后重试。" : "Could not save locally. Check storage and write access, then retry."
        }
    }
}

struct PositionEditor: View {
    let chinese: Bool
    let original: Position
    let originalName: String
    let save: (Position, String) throws -> Void
    @State private var localName: String
    @Environment(\.dismiss) private var dismiss
    @State private var draft: PositionDraft
    @State private var reviewed: PositionDraft?
    @State private var failure: String?
    @State private var showHolding = false
    private var symbol: String { draft.symbol }
    private var adding: Bool { original.symbol.isEmpty }

    init(chinese: Bool, original: Position, originalName: String, save: @escaping (Position, String) throws -> Void) {
        self.chinese = chinese
        self.original = original
        self.originalName = originalName
        self.save = save
        _draft = State(initialValue: PositionDraft(original))
        _localName = State(initialValue: originalName)
    }
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    @ViewBuilder private func holdingFields(_ gold: Bool) -> some View {
        TextField(gold ? tr("Troy ounces", "金衡盎司") : symbol.contains("/") ? tr("Base units", "基础币数量") : tr("Shares", "股数"), text: $draft.shares, prompt: Text("0"))
        TextField(symbol.contains("/") ? tr("Cost per unit", "单位成本") : tr("Cost per share", "每股成本"), text: $draft.cost, prompt: Text(tr("Optional", "选填")))
        TextField(tr("Opened", "建仓日期"), text: $draft.since, prompt: Text("yyyy-MM-dd"))
    }

    @ViewBuilder private func holdingNotes(_ gold: Bool) -> some View {
        if !draft.since.isEmpty && draft.watching {
            Text(tr("Clear the opening date for a watch-only symbol.", "仅关注的标的请清空建仓日期。")).foregroundStyle(.orange)
        } else if !draft.since.isEmpty && !Position.validStart(draft.since) {
            Text(tr("Enter a valid date as yyyy-MM-dd.", "请按 yyyy-MM-dd 填写有效日期。")).foregroundStyle(.orange)
        }
        Text(tr("Optional for nonzero holdings. This year’s entries use cost for YTD contribution when available. Use the exchange date.", "非零持仓可选填交易所当地建仓日期。当年建仓且有成本时，按成本计算年内贡献。"))
            .font(.callout).fixedSize(horizontal: false, vertical: true)
        Text(gold ? tr("Gold spot in USD per troy ounce. No futures multiplier or roll. Use zero to watch.", "黄金现货以美元/金衡盎司计价，不含期货乘数和换月。填零仅关注。") : symbol.contains("/")
             ? tr("Enter units of the first currency and cost in the second (3 letters). Zero watches only. UTC daily bars only, no leverage or FX conversion.", "斜杠后限三字母币种。填写前一币种数量，按后一币种填写单位成本。零表示仅关注。仅支持 UTC 日线，不计杠杆，不换汇。")
             : tr("Use zero shares to watch, negative shares for shorts. Enter costs in the quote currency. Use a decimal point.", "零股仅关注，负数表示空头。请按报价币种填写每股成本，使用小数点。"))
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(adding ? tr("Add a symbol", "添加标的") : tr("Position", "持仓信息")).font(.title2.bold())
            let gold = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == CurrencyPair.gold
            Form {
                TextField(tr("Symbol", "代码"), text: $draft.symbol, prompt: Text("AAPL, SHOP:TSX, EUR/USD, BTC/USD"))
                TextField(tr("Local name", "本机名称"), text: $localName, prompt: Text(tr("Optional · 64 characters", "选填 · 最多 64 字")))
                    .help(tr("Display only. Never sent with quotes or model requests.", "仅本机展示，不随行情或模型请求发送。"))
                if !adding { holdingFields(gold) }
            }
            if adding {
                if !draft.hasHoldingFields {
                    Text(tr("Enter a symbol and save to watch it without a position.", "输入代码后直接保存即可关注，无需填写持仓。"))
                        .fixedSize(horizontal: false, vertical: true)
                }
                DisclosureGroup(isExpanded: $showHolding) {
                    Form { holdingFields(gold) }.padding(.top, 6)
                } label: {
                    Text(draft.hasHoldingFields ? tr("Holding details · entered", "持仓信息 · 已填写")
                                                : tr("Holding details · optional", "持仓信息 · 选填"))
                }
            }
            if draft.hasHoldingFields {
                Button(tr("Watch only · clear units, cost and date", "改为仅关注 · 清空数量、成本和日期")) { draft.watchOnly() }
                    .controlSize(.small)
            }
            if draft.needsReview(from: original) {
                Toggle(isOn: Binding(get: { reviewed == draft }, set: { reviewed = $0 ? draft : nil })) {
                    Text(tr("I checked the units, cost currency and date for ", "已核对数量、成本币种和建仓日期 · ") + draft.destination)
                        .fixedSize(horizontal: false, vertical: true)
                }.toggleStyle(.checkbox)
            }
            if !adding || showHolding { holdingNotes(gold) }
            Text(tr("Prefix an index provider code with ^. Watch only, with zero units and no cost.",
                    "指数请在数据源代码前加 ^，仅作关注，数量填零，成本留空。"))
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            if let failure { Text(failure).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button(tr("Cancel", "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Save", "保存")) {
                    do {
                        try save(draft.validated(from: original, reviewed: reviewed), localName); dismiss()
                    } catch {
                        if draft.hasHoldingFields { showHolding = true }
                        failure = draft.saveError(error, localName: localName, chinese: chinese)
                    }
                }.keyboardShortcut(.defaultAction)
                .disabled(draft.destination.isEmpty || (draft.needsReview(from: original) && reviewed != draft))
            }
        }.padding(24).frame(width: 430)
        .onChange(of: symbol) { old, new in
            if old.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == original.symbol,
               new.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() != original.symbol,
               localName == originalName { localName = "" }
        }
        .onChange(of: draft) { reviewed = nil; failure = nil }
        .onChange(of: localName) { failure = nil }
    }
}

struct ProviderPanel: View {
    let chinese: Bool
    @Binding var automatic: Bool
    let list: Watchlist
    @State private var settings = RefreshOptions()
    @State private var useTimer = false
    @State private var alpacaID = ""
    @State private var alpacaSecret = ""
    @State private var feedback = ""
    @State private var secret = ""
    @State private var result = ""
    @Environment(\.dismiss) private var dismiss
    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private func apply(_ value: String?) {
        do {
            try Vault.save(value, for: "twelveData")
            automatic = false
            useTimer = false
            list.cancel()
            secret = ""
            result = value == nil ? tr("Key removed", "密钥已删除") : tr("Saved in Keychain", "已保存到钥匙串")
        } catch { result = tr("Keychain operation failed", "钥匙串操作失败") }
    }
    var body: some View {
        ScrollView {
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
            Toggle(tr("Regular-session minute bars", "常规盘分钟行情"), isOn: $settings.regular)
            Toggle(tr("US pre-market and after-hours · Twelve Data Pro+", "美股盘前与盘后 · 需 Twelve Data Pro 或更高订阅"), isOn: $settings.extended)
            Text(tr("Coverage may start at 07:00 ET. Each enabled intraday fetch costs an additional request. Daily close data stays separate.", "实时扩展行情可能从美东 07:00 起提供。每次分时查询额外消耗一次请求。日线收盘价单独保留。"))
                .font(.callout).foregroundStyle(.secondary)
            DisclosureGroup(tr("Optional overnight source · Alpaca", "可选夜盘服务 · Alpaca")) {
                VStack(alignment: .leading, spacing: 8) {
                    Picker(tr("Feed", "数据源"), selection: $settings.night) {
                        Text(tr("Off", "关闭")).tag(RefreshOptions.Overnight.off)
                        Text(tr("Overnight · 15 min delay", "Overnight · 延迟 15 分钟")).tag(RefreshOptions.Overnight.overnight)
                        Text("BOATS · Algo Trader Plus").tag(RefreshOptions.Overnight.boats)
                    }
                    Text(tr("Enabling sends US symbols and separate API credentials to data.alpaca.markets during the overnight window. Use a dedicated data or paper account. No orders. Never use a trading key here.", "开启后，夜盘会向 data.alpaca.markets 发送美股代码及独立的 API 凭据。请使用专用数据或模拟账户，不要填入实盘交易密钥。应用不会下单。"))
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        SecureField("APCA-API-KEY-ID", text: $alpacaID)
                        SecureField("APCA-API-SECRET-KEY", text: $alpacaSecret)
                    }
                    HStack {
                        Button(tr("Save pair", "保存凭据")) { savePair(false) }.disabled(alpacaID.isEmpty || alpacaSecret.isEmpty)
                        Button(tr("Remove pair", "移除凭据"), role: .destructive) { savePair(true) }
                        Text(feedback).font(.caption)
                        Spacer()
                        Link(tr("Coverage", "覆盖范围"), destination: URL(string: "https://docs.alpaca.markets/us/docs/245-trading-for-trading-api")!)
                    }
                }.padding(.top, 6)
            }
            Divider()
            Toggle(tr("Refresh now and adapt to market hours this session", "立即刷新，并在本次个人会话中按交易时段自动刷新"), isOn: $useTimer)
            Picker(tr("Active market interval", "活跃时段刷新间隔"), selection: $settings.minutes) {
                ForEach([1, 2, 5, 15, 30], id: \.self) { n in Text(String(n) + tr(" min", " 分钟")).tag(n) }
            }.pickerStyle(.segmented)
            let requests = list.positions.count * ((settings.regular || settings.extended || settings.night != .off) ? 2 : 1)
            Text(tr("Up to \(requests) requests in the initial pass. Check your plan before enabling automatic refresh.", "首轮最多请求 \(requests) 次，开启自动刷新前请核对订阅额度。"))
                .font(.callout).foregroundStyle(.secondary)
            Text(tr("Hidden symbols refresh less often. Changing symbols or leaving Personal stops the timer. Short intervals can exhaust your quota.", "不可见标的降低频率。更改标的代码或退出个人空间会停止定时刷新。短间隔可能耗尽额度。"))
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(tr("Done", "完成")) {
                    if list.options != settings { list.configure(settings) }
                    automatic = useTimer
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(20)
        }.frame(width: 580, height: 540)
        .onAppear { settings = list.options; useTimer = automatic }
    }

    private func savePair(_ remove: Bool) {
        do {
            if remove {
                try Vault.save(nil, for: OvernightKeys.account)
                settings.night = .off
            } else {
                try OvernightKeys(id: alpacaID, secret: alpacaSecret).save()
            }
            alpacaID = ""
            alpacaSecret = ""
            feedback = remove ? tr("Removed", "已删除") : tr("Saved in Keychain", "已保存到钥匙串")
            automatic = false
            useTimer = false
            var applied = list.options
            if remove { applied.night = .off }
            list.configure(applied)
        } catch { feedback = tr("Keychain error", "钥匙串访问失败") }
    }
}
