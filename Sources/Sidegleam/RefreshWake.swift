import Foundation

/// The wait between automatic Markets due checks, which a system wake can cut short. `repeatChecks` runs the first
/// check, then one due-only check after each `interval` or wake, in one loop, so a wake never starts a second request,
/// never restarts the first full round and never cancels a check in progress.
///
/// - A wake during the wait ends it at once: the next due check runs now, and the following wait counts from it.
/// - A wake while a check (or its alert evaluation) is running is remembered once: the next wait returns
///   immediately for a single follow-up due check. Repeated wakes coalesce; nothing missed is replayed.
/// - Every check consumes earlier wakes. `Task.sleep` keeps counting through system sleep, so the wait has often
///   already expired when the wake arrives; that wake then belongs to the check now starting, not to another one.
///   A follow-up after a check that already ran finds nothing newly due and makes no request.
/// - Cancelling the waiting task (stop, exit, manual refresh, settings change) cancels the sleep with it.
/// - A briefing waits until the latest wake has been handled, including any coalesced follow-up.
@MainActor final class RefreshWake {
    private var pending = false
    private var sleeper: Task<Void, Never>?
    private(set) var briefingPending = false

    var waiting: Bool { sleeper != nil }

    func signal() {
        if let sleeper {
            self.sleeper = nil
            sleeper.cancel()
        } else {
            pending = true
        }
    }

    /// Returns true when the briefing can use cached quotes immediately.
    @discardableResult
    func wake(refreshing: Bool, briefing: Bool) -> Bool {
        briefingPending = refreshing && briefing
        if refreshing { signal() }
        return briefing && !refreshing
    }

    func cancelBriefing() { briefingPending = false }

    /// Waits `duration` unless a wake is pending or arrives first. Throws only when the calling task is cancelled.
    func wait(for duration: Duration) async throws {
        try Task.checkCancellation()
        if pending {
            pending = false
            return
        }
        let sleeper = Task<Void, Never> { try? await Task.sleep(for: duration) }
        self.sleeper = sleeper
        await withTaskCancellationHandler { await sleeper.value } onCancel: { sleeper.cancel() }
        if self.sleeper == sleeper { self.sleeper = nil }
        try Task.checkCancellation()
    }

    /// Runs `check(false)`, then `check(true)` after each wait, until `check` returns false or the task is cancelled.
    /// Run `answered` once after the refresh requested by the most recent wake.
    func repeatChecks(interval: Duration, check: (_ dueOnly: Bool) async -> Bool, answered: () -> Void = {}) async {
        var dueOnly = false
        while !Task.isCancelled {
            pending = false
            let more = await check(dueOnly)
            // A wake during this check set pending. Let its follow-up finish first.
            if briefingPending, !pending, !Task.isCancelled {
                briefingPending = false
                answered()
            }
            guard more, !Task.isCancelled else { return }
            dueOnly = true
            do { try await wait(for: interval) } catch { return }
        }
    }
}
