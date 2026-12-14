import Foundation
import Observation

/// Session-only checks. No reference to a research store, so fetching cannot write local notes.
@MainActor @Observable
final class ResearchPolling {
    enum Pause { case failed, inconsistent }
    /// Interval measured from approval, then from each actual check. Not aligned to calendar days.
    enum Cadence: Equatable, Sendable {
        case hourly, daily
        var interval: TimeInterval { self == .daily ? 86400 : 3600 }
    }
    private(set) var address: String?
    private(set) var cadence: Cadence = .hourly
    /// Identifies one approved session. Stop and every new start issue a fresh value.
    private(set) var reviewID = UUID()
    private(set) var latest: ResearchSnapshot?
    private(set) var next: Date?
    private(set) var paused: Pause?
    private(set) var busy = false
    private(set) var updated = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    private let authorized: () -> Bool
    private let fetch: (String) async throws -> ResearchSnapshot

    init(authorized: @escaping () -> Bool = { WorkspaceAccess.shared.enabled },
         fetch: @escaping (String) async throws -> ResearchSnapshot = { try await ResearchSnapshot.fetch($0, client: .live) }) {
        self.authorized = authorized
        self.fetch = fetch
    }

    func start(address: String, reviewed: ResearchSnapshot, now: Date, cadence: Cadence = .hourly) {
        guard authorized(), self.address == nil, let url = try? ResearchSnapshot.request(address).url else { return }
        self.address = url.absoluteString
        self.cadence = cadence
        reviewID = UUID()
        latest = reviewed
        next = now.addingTimeInterval(cadence.interval)
    }

    func tick(_ now: Date) {
        guard address != nil else { return }
        guard authorized() else { stop(); return }
        guard !busy, let next, now >= next else { return }
        // One request per wake. The next check counts from this one, so missed intervals never replay.
        self.next = now.addingTimeInterval(cadence.interval)
        check(now)
    }

    /// User-initiated single GET to the approved address of a paused session. The pause and its reason stay until a
    /// trusted result arrives; only then do checks resume at the original cadence, counted from this retry.
    func retry(at now: Date) {
        guard address != nil, paused != nil, !busy else { return }
        guard authorized() else { stop(); return }
        check(now)
    }

    /// Shared by scheduled and retried checks. A newer export or the identical retained version is trusted and
    /// schedules the next check from `now`; an older export, a same-time change or a failure pauses without retry.
    private func check(_ now: Date) {
        guard let address else { return }
        busy = true
        let token = generation
        task = Task { [weak self] in
            guard let self, token == generation else { return }
            defer { if token == generation { busy = false; task = nil } }
            guard authorized() else { stop(); return }
            do {
                let incoming = try await fetch(address)
                guard token == generation, let latest else { return }
                guard authorized() else { stop(); return }
                if incoming.exportedAt > latest.exportedAt || Self.same(incoming, latest) {
                    if incoming.exportedAt > latest.exportedAt {
                        self.latest = incoming
                        updated = true
                    }
                    paused = nil
                    self.next = now.addingTimeInterval(cadence.interval)
                } else {
                    paused = .inconsistent
                    self.next = nil
                }
            } catch {
                guard token == generation else { return }
                guard authorized() else { stop(); return }
                paused = .failed
                self.next = nil
            }
        }
    }

    /// Clears the unread marker only for the exact retained version, not another one sharing its timestamp.
    func reviewed(_ snapshot: ResearchSnapshot) {
        if let latest, Self.same(latest, snapshot) { updated = false }
    }

    /// True when a review still belongs to this running session, its normalized source and the retained version.
    func isCurrent(_ snapshot: ResearchSnapshot, address: String, reviewID: UUID) -> Bool {
        guard let current = self.address, let latest, reviewID == self.reviewID else { return false }
        let normalized = try? ResearchSnapshot.request(address).url?.absoluteString
        return (normalized ?? address) == current && Self.same(latest, snapshot)
    }

    private static func same(_ a: ResearchSnapshot, _ b: ResearchSnapshot) -> Bool {
        a.exportedAt == b.exportedAt && a.content == b.content
    }

    func stop() {
        generation = UUID()
        task?.cancel()
        task = nil
        address = nil
        cadence = .hourly
        reviewID = UUID()
        latest = nil
        next = nil
        paused = nil
        updated = false
        busy = false
    }

    var currentCheck: Task<Void, Never>? { task }
}
