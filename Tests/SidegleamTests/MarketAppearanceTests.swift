import Testing
@testable import Sidegleam

struct MarketAppearanceTests {
    @Test func eachPaletteKeepsFlatMissingAndNonfiniteNeutral() {
        for colors in MarketColors.allCases {
            let style = MarketAppearance(colors: colors)
            #expect(style.tone(0) == .neutral)
            #expect(style.tone(nil) == .neutral)
            #expect(style.tone(.nan) == .neutral)
            #expect(style.tone(.infinity) == .neutral)
            #expect(style.tone(1) != style.tone(-1))
            #expect(style.heat(0, basis: .day) == 0)
        }
        #expect(MarketAppearance().tone(1) == .green)
        #expect(MarketAppearance(colors: .redUp).tone(1) == .red)
        #expect(MarketAppearance(colors: .redUp).tone(-1) == .green)
        #expect(MarketAppearance(colors: .blueUp).tone(1) == .blue)
        #expect(MarketAppearance(colors: .blueUp).tone(-1) == .orange)
    }

    @Test func dayAndYearHeatUsePercentagePoints() {
        let style = MarketAppearance()
        #expect(style.heat(-0.99, basis: .day) == 0.05)
        #expect(style.heat(1, basis: .day) == 0.08)
        #expect(style.heat(-3, basis: .day) == 0.12)
        #expect(style.heat(7.99, basis: .year) == 0.05)
        #expect(style.heat(-8, basis: .year) == 0.08)
        #expect(style.heat(24, basis: .year) == 0.12)
        #expect(MarketAppearance(dark: true).heat(24, basis: .year) == 0.08)
        #expect(style.heat(10, basis: .day, stale: true) == 0)
        #expect(MarketAppearance(look: .minimal).heat(10, basis: .day) == 0)
        #expect(MarketAppearance(differentiate: true).heat(10, basis: .day) == 0)
    }
}
