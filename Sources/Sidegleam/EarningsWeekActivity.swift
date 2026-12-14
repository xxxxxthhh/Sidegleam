import SwiftUI

/// A local activity clock. Pointer motion does not invalidate the calendar view.
@MainActor
final class EarningsWeekActivity {
    typealias Instant = ContinuousClock.Instant
    private var last: Instant
    private var holds: Set<UUID> = []

    init(now: Instant = .now) { last = now }

    func touch(at now: Instant = .now) { last = now }

    func hold(_ id: UUID, active: Bool, at now: Instant = .now) {
        if active { holds.insert(id) }
        else if holds.remove(id) != nil { touch(at: now) }
    }

    func shouldReturn(_ week: EarningsWeek, at now: Instant = .now) -> Bool {
        week.page != 0 && !week.pinned && holds.isEmpty && last.duration(to: now) > .seconds(180)
    }
}

extension EnvironmentValues {
    @Entry var earningsActivity: EarningsWeekActivity? = nil
}

struct EarningsActivityHold: ViewModifier {
    @Environment(\.earningsActivity) private var activity
    @State private var id = UUID()
    let active: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: active, initial: true) { activity?.hold(id, active: active) }
            .onDisappear { activity?.hold(id, active: false) }
    }
}

struct EarningsScrollActivity: ViewModifier {
    @Environment(\.earningsActivity) private var activity
    @State private var scrolling = false

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in scrolling = phase != .idle }
            .modifier(EarningsActivityHold(active: scrolling))
    }
}
