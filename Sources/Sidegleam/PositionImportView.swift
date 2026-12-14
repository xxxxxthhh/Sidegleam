import SwiftUI

struct PositionImportView: View {
    let chinese: Bool
    @State var review: PositionImport
    let existing: [Position]
    /// Symbols already on the indicator bar; their pin-only choice stays disabled.
    var pinned: Set<String> = []
    let cancel: () -> Void
    let save: (PositionImport.Plan) throws -> Void
    @State private var failed = false
    @State private var focus = 0
    @State private var reveal = 0
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    private func label(_ status: PositionImport.Status) -> String {
        switch status {
        case .invalid: t("Invalid row", "记录无效")
        case .future: t("Futures unsupported", "暂不支持期货")
        case .needsCode: t("Check symbol", "请核对代码")
        case .needsReview: t("Check holding", "请核对持仓")
        case .existing: t("Already held", "已有标的")
        case .pinOnly: t("Pin only", "仅固定")
        case .duplicate: t("Duplicate", "本批重复")
        case .skipped: t("Not selected", "未勾选")
        case .ready: t("Add", "将新增")
        case .pinWithAddition: t("Pins with new", "随新增固定")
        }
    }

    private func group(_ row: PositionImport.Row) -> String {
        if row.suggested && row.group == .stock { return t("Watchlist", "自选") }
        return switch row.group {
        case .stock, .flat: t("Position", "持仓")
        case .crypto: t("Crypto", "加密资产")
        case .index: t("Index list", "指数列表")
        case .macro: t("Macro", "宏观")
        }
    }

    private func name(_ group: PositionImport.Suggestion) -> String {
        switch group {
        case .asia: t("Asia session stocks and indices", "亚洲时段股票及指数")
        case .us: t("US session stocks and indices", "美国时段股票及指数")
        case .crypto: t("Crypto", "加密资产")
        case .macro: t("Macro indicators", "宏观指标")
        }
    }

    /// Placeholder format for an empty provider field, by row kind only. It never names or infers an exchange.
    private func codeFormat(_ row: PositionImport.Row) -> String {
        if row.group == .crypto || row.original.hasSuffix("-USD") || row.original.hasSuffix("=X") { return t("BASE/QUOTE", "基础/计价") }
        if row.original.hasPrefix("^") { return t("^Index[:EXCHANGE]", "^指数[:交易所]") }
        return t("Ticker[:EXCHANGE]", "代码[:交易所]")
    }

    var body: some View {
        let plan = review.plan(existing: existing, pinned: pinned)
        VStack(alignment: .leading, spacing: 12) {
            Text(t("Review import", "核对导入")).font(.title2.bold())
            Text(t("Verify each provider symbol before selecting it. Rows starting with ^ require index data. Index, crypto and macro lists are watch-only. No online lookup.",
                   "请核实数据源代码后再勾选。^ 开头的代码需返回指数数据。指数、加密资产与宏观列表仅作关注。不会联网查询。"))
            Text(t("New indicators default to percent. Check Format to keep a local label, unit and precision. Verify yields are quoted in %.",
                   "新增指标默认按百分比显示。勾选“格式”可保留本地名称、单位和小数位。基点仅适用于以百分数报价的收益率。"))
                .foregroundStyle(.secondary)
            if review.offersSuggestions {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(t("For lists this legacy file omits, DeskBoard shows built-in defaults. Add a group to review it: built-in, not file content, unchecked and watch-only. Unclear codes stay blank.",
                           "此旧配置缺少的清单，DeskBoard 会显示内置默认项。可按组加入复核：内置内容，非原文件，默认不勾选，仅关注；不明代码留空待填。"))
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Menu(t("DeskBoard defaults", "DeskBoard 内置清单")) {
                        ForEach(review.suggestions, id: \.self) { item in
                            let added = review.firstRow(of: item) != nil
                            let full = !added && !review.canAdd(item)
                            Button((added ? t("Show · ", "定位 · ") : "") + name(item) + t(" · \(item.count) rows", " · \(item.count) 项")
                                   + (full ? t(" · over 500 rows", " · 超出 500 行上限") : "")) {
                                guard let id = review.reveal(item) else { return }
                                focus = id
                                reveal += 1
                            }.disabled(full)
                        }
                    }.fixedSize()
                }
            }
            ScrollViewReader { proxy in
            List($review.rows) { $row in
                let status = plan.statuses[row.id]
                let chosen = status == .ready || status == .pinWithAddition
                VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 12) {
                    Toggle(isOn: Binding(get: { chosen }, set: { review.select(row.id, enabled: $0) })) {
                        Text(row.original.isEmpty ? "—" : row.original).help(row.original)
                    }
                        .toggleStyle(.checkbox).lineLimit(1).frame(width: 160, alignment: .leading)
                        .disabled(!chosen && status != .skipped && status != .duplicate)
                    Text(group(row)).foregroundStyle(.secondary).frame(width: 85, alignment: .leading)
                    if row.review && !row.invalid && status != .future {
                        TextField(t("Provider symbol", "数据源代码"), text: Binding(get: { row.target }, set: {
                            row.target = String($0.prefix(PositionImport.codeLimit)); row.selected = false
                        }), prompt: Text(codeFormat(row))).frame(width: 156)
                    } else { Color.clear.frame(width: 156, height: 1) }
                    Text(row.invalid ? "—" : status == .pinWithAddition ? t("Units from holding", "数量随持仓")
                         : row.watchOnly || row.suggested || row.group == .macro ? t("Watch only", "仅关注") : row.shares.formatted() + " @ " + (row.cost?.formatted() ?? "—"))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    Spacer()
                    Text(label(status)).foregroundStyle(chosen || status == .pinOnly ? Color.teal : .secondary)
                }
                if status == .pinWithAddition, let symbol = row.position?.symbol {
                    Text(symbol + t(" · Pins the new holding to the indicator bar · one slot, units, cost and date from its row",
                                    " · 随本批新增持仓固定到指标栏 · 只占一个名额，数量、成本和日期以持仓行为准"))
                        .foregroundStyle(.secondary).font(.callout).lineLimit(1).minimumScaleFactor(0.8)
                }
                if row.group == .macro, let symbol = row.position?.symbol, status == .existing || status == .pinOnly {
                    let already = pinned.contains(symbol)
                    Toggle(isOn: Binding(get: { status == .pinOnly }, set: { review.pinOnly(row.id, enabled: $0) })) {
                        Text(symbol + (already ? t(" · Already pinned · keeps its unit and precision", " · 已在指标栏 · 保留原单位与精度")
                                               : t(" · Pin existing to the indicator bar only · no new row, holding unchanged", " · 仅固定到指标栏 · 不新建或修改持仓")))
                    }.toggleStyle(.checkbox).disabled(already).font(.callout)
                }
                if let item = row.suggestion {
                    Text(t("DeskBoard built-in · ", "DeskBoard 内置建议 · ") + name(item) + t(" · not in the selected file", " · 非原文件内容"))
                        .foregroundStyle(.secondary).font(.callout)
                }
                if row.ambiguousDollarCode && !row.original.hasPrefix("^") && !row.invalid {
                    Text(t("Keep the hyphen for the original code. For a currency pair, enter a slash code such as BTC/USD.",
                           "保留连字符可按原代码导入。若为货币对，请输入带斜杠的代码，例如 BTC/USD。"))
                        .foregroundStyle(.secondary).font(.callout)
                }
                if row.carriesHolding && !row.invalid && status != .existing && status != .future {
                    Toggle(t("Watch only · omit units, cost and opening date", "仅关注 · 不导入数量、成本和建仓日期"), isOn: $row.watchOnly)
                        .toggleStyle(.checkbox).font(.callout)
                    if row.remapped && !row.watchOnly, let target = row.position?.symbol {
                        Toggle(isOn: $row.confirmedHolding) {
                            Text(target + t(" · I checked the units, cost currency and opening date. No conversion.",
                                            " · 已核对数量、成本币种及建仓日期，按原值导入，不换算。"))
                        }.toggleStyle(.checkbox).font(.callout)
                    }
                }
                if let since = row.since, !row.watchOnly {
                    Text(t("Position opened · ", "建仓日期 · ") + since).font(.callout).monospacedDigit()
                }
                if let name = row.localName, status != .existing {
                    Toggle(isOn: $row.keepName) {
                        Text(t("Keep local name · ", "保留本机名称 · ") + name).lineLimit(1).help(name)
                    }.toggleStyle(.checkbox).disabled(status != .ready).font(.callout)
                }
                if row.hasFormat && status != .future && status != .existing && status != .invalid {
                    if let format = row.format {
                        Toggle(isOn: $row.useFormat) {
                            Text([t("Format", "格式"), format.name ?? row.original, format.unit.label(chinese),
                                  String(format.decimals) + t(" decimals", " 位小数")].joined(separator: " · "))
                        }.toggleStyle(.checkbox).disabled(!chosen && status != .pinOnly).font(.callout)
                    } else {
                        Text(t("Invalid format ignored. Uses percent.", "无效格式已忽略，将使用百分比。"))
                            .foregroundStyle(.orange).font(.callout)
                    }
                }
                }.padding(.vertical, 5)
            }
            .onChange(of: reveal) {
                DispatchQueue.main.async { withAnimation { proxy.scrollTo(focus, anchor: .top) } }
            }
            }
            if failed { Text(t("Could not save. Your selection is preserved.", "保存失败，已保留选择。" )).foregroundStyle(.red) }
            HStack {
                let shared = plan.statuses.filter { $0 == .pinWithAddition }.count
                Text(t("New \(plan.additions.count) · Free slots \(plan.available)", "新增 \(plan.additions.count) · 可用名额 \(plan.available)")
                     + (shared == 0 ? "" : t(" · Pins with new \(shared)", " · 随新增固定 \(shared)"))
                     + (plan.pins.isEmpty ? "" : t(" · Pin only \(plan.pins.count)", " · 仅固定 \(plan.pins.count)")))
                    .foregroundStyle(plan.additions.count > plan.available ? Color.orange : .secondary)
                Spacer()
                if !plan.names.isEmpty {
                    Text(t("Local names · ", "本机名称 · ") + String(plan.names.count)).font(.callout)
                }
                Button(t("Cancel", "取消"), action: cancel).keyboardShortcut(.cancelAction)
                Button(t("Import selected", "导入所选")) {
                    do { try save(plan) } catch { failed = true }
                }.disabled(!plan.canSave).buttonStyle(.borderedProminent)
            }
        }.padding(22).frame(width: 840, height: 510)
    }
}
