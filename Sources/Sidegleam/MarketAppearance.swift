import SwiftUI

enum MarketLook: String, CaseIterable, Identifiable {
    case standard, terminal, minimal
    var id: Self { self }
    func label(_ zh: Bool) -> String {
        switch self {
        case .standard: zh ? "标准" : "Standard"
        case .terminal: zh ? "终端" : "Terminal"
        case .minimal: zh ? "极简" : "Minimal"
        }
    }
}

enum MarketColors: String, CaseIterable, Identifiable {
    case greenUp, redUp, blueUp
    var id: Self { self }
    func label(_ zh: Bool) -> String {
        switch self {
        case .greenUp: zh ? "绿涨红跌" : "Green up, red down"
        case .redUp: zh ? "红涨绿跌" : "Red up, green down"
        case .blueUp: zh ? "蓝涨橙跌" : "Blue up, orange down"
        }
    }
}

struct MarketAppearance: Equatable {
    enum Tone { case green, red, blue, orange, neutral }
    var look = MarketLook.standard
    var colors = MarketColors.greenUp
    var dark = false
    var differentiate = false
    func tone(_ change: Double?) -> Tone {
        guard let change, change.isFinite, change != 0 else { return .neutral }
        switch colors {
        case .greenUp: return change > 0 ? .green : .red
        case .redUp: return change > 0 ? .red : .green
        case .blueUp: return change > 0 ? .blue : .orange
        }
    }
    func signed(_ change: Double?) -> Color {
        switch tone(change) {
        case .green: dark ? Color(red: 0.25, green: 0.83, blue: 0.65) : Color(red: 0.01, green: 0.40, blue: 0.28)
        case .red: dark ? Color(red: 1, green: 0.49, blue: 0.49) : Color(red: 0.72, green: 0.13, blue: 0.16)
        case .blue: dark ? Color(red: 0.4, green: 0.75, blue: 1) : Color(red: 0.04, green: 0.31, blue: 0.72)
        case .orange: dark ? Color(red: 1, green: 0.69, blue: 0.29) : Color(red: 0.63, green: 0.29, blue: 0.01)
        case .neutral: .secondary
        }
    }
    func chart(_ change: Double?) -> Color { look == .minimal ? .primary : signed(change) }
    func heat(_ percent: Double?, basis: MarketBasis, stale: Bool = false) -> Double {
        guard !stale, !differentiate, look != .minimal, let percent, tone(percent) != .neutral else { return 0 }
        let threshold = basis == .day ? 1.0 : 8.0
        let level = abs(percent) < threshold ? 0 : (abs(percent) < 3 * threshold ? 1 : 2)
        return dark ? [0.035, 0.055, 0.08][level] : [0.05, 0.08, 0.12][level]
    }
}

extension EnvironmentValues {
    @Entry var marketAppearance = MarketAppearance()
}
