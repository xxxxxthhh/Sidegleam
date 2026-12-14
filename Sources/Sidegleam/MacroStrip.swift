import SwiftUI

extension EnvironmentValues {
    @Entry var indicatorChartFormat: IndicatorFormat? = nil
}

struct IndicatorFormat: Codable, Equatable {
    let name: String?
    let unit: IndicatorUnit
    let decimals: Int

    init?(name: String?, code: String?, decimals: Int?) {
        let label = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard label.utf8.count <= 80, label.count <= 24,
              label.unicodeScalars.allSatisfy({ !$0.properties.isBidiControl && !CharacterSet.controlCharacters.contains($0)
                  && !CharacterSet.newlines.contains($0) }), (0...8).contains(decimals ?? 2) else { return nil }
        switch code ?? "pct" {
        case "bp": unit = .basisPoints
        case "pt": unit = .points
        case "pct": unit = .percent
        default: return nil
        }
        self.name = label.isEmpty ? nil : label
        self.decimals = decimals ?? 2
    }

    init?(name: String, unit: IndicatorUnit, decimals: Int) {
        let code = switch unit { case .basisPoints: "bp"; case .points: "pt"; case .percent: "pct" }
        self.init(name: name, code: code, decimals: decimals)
    }

    func priceText(_ price: Double) -> String {
        price.formatted(.number.precision(.fractionLength(min(8, max(0, decimals)))))
    }
}

enum IndicatorUnit: String, Codable, CaseIterable, Identifiable {
    case percent, points, basisPoints
    var id: Self { self }
    func label(_ zh: Bool) -> String {
        switch self {
        case .percent: zh ? "百分比" : "Percent"
        case .points: zh ? "点数" : "Points"
        case .basisPoints: zh ? "基点（报价为百分数）" : "Basis points (yield in %)"
        }
    }
    func delta(price: Double, base: Double?) -> Double? {
        guard let base, base.isFinite, base > 0, price.isFinite, price > 0 else { return nil }
        let value = switch self {
        case .percent: (price / base - 1) * 100
        case .points: price - base
        case .basisPoints: ((price - base) * 100).rounded()
        }
        guard value.isFinite else { return nil }
        return value == 0 ? 0 : value
    }
    func text(_ value: Double?, decimals: Int = 2, compactYear: Bool = false) -> String {
        guard let value else { return "—" }
        switch self {
        case .percent: return String(format: compactYear && abs(value) >= 10 ? "%+.1f%%" : "%+.2f%%", value)
        case .points: return String(format: "%+.*f pt", min(8, max(0, decimals)), value)
        case .basisPoints: return String(format: "%+.0f bp", value)
        }
    }
}

struct IndicatorReadout {
    let unit: IndicatorUnit
    let format: IndicatorFormat?

    @MainActor init(list: Watchlist, symbol: String, inspecting: String?) {
        let selected = inspecting == symbol ? list.indicatorUnits[symbol] : nil
        unit = selected ?? .percent
        format = selected == nil ? nil : list.indicatorFormats[symbol]
    }

    func change(price: Double, base: Double?) -> String {
        unit.text(unit.delta(price: price, base: base), decimals: format?.decimals ?? 2)
    }
}

struct IndicatorEditor: View {
    let symbol: String
    let chinese: Bool
    let save: (IndicatorFormat) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var unit: IndicatorUnit
    @State private var decimals: Int
    @State private var failed = false

    init(symbol: String, chinese: Bool, unit: IndicatorUnit, format: IndicatorFormat?, save: @escaping (IndicatorFormat) throws -> Void) {
        self.symbol = symbol
        self.chinese = chinese
        self.save = save
        _name = State(initialValue: format?.name ?? "")
        _unit = State(initialValue: unit)
        _decimals = State(initialValue: format?.decimals ?? 2)
    }

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        let format = IndicatorFormat(name: name, unit: unit, decimals: decimals)
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("Indicator format", "指标格式") + " · " + symbol).font(.title2.bold())
            TextField(tr("Display name (optional)", "显示名称（可选）"), text: $name)
            Picker(tr("Change", "变动单位"), selection: $unit) {
                ForEach(IndicatorUnit.allCases) { Text($0.label(chinese)).tag($0) }
            }
            Stepper(tr("Price decimals", "报价小数位") + " · \(decimals)", value: $decimals, in: 0...8)
            if let format {
                let price = unit == .basisPoints ? 4.35 : 18.75
                let delta = unit.delta(price: price, base: unit == .basisPoints ? 4.20 : 17.5)
                HStack {
                    Text(tr("Example", "示例")).foregroundStyle(.secondary)
                    Spacer()
                    Text(verbatim: format.name ?? symbol).bold().lineLimit(1)
                    Text(format.priceText(price) + "  " + unit.text(delta, decimals: decimals)).monospacedDigit()
                }.padding(12).background(.quaternary, in: .rect(cornerRadius: 8))
            } else {
                Text(tr("Use up to 24 characters and 80 bytes without control characters.", "名称最多 24 个字符、80 字节，不能包含控制字符。")).foregroundStyle(.orange)
            }
            Text(tr("Pins this symbol locally. Use basis points only for yields quoted in percent. The chart and alerts keep their original units.",
                    "保存后固定到本机指标栏。仅对以百分数报价的收益率使用基点。图表和预警仍使用原单位。"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if failed { Text(tr("Could not save. Check that the symbol is still listed.", "保存失败，请核对标的是否仍在自选中。")).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button(tr("Cancel", "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Save and pin", "保存并固定")) {
                    guard let format else { return }
                    do { try save(format); dismiss() } catch { failed = true }
                }.disabled(format == nil).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 460)
    }
}
