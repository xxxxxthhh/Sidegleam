import Foundation
import Observation

/// A confirmed set is fixed for this Personal session. No automatic enrollment, catch-up batches or retries.
@MainActor @Observable
final class EarningsPolling {
    enum Halt: Equatable { case removed, storage, provider(EarningsFetchError) }
    private(set) var targets: [String] = []
    /// The confirmed order a provider or storage stop ended, kept in memory only so it can be re-enabled unchanged.
    /// Cleared by a manual stop, a removed target, exiting Personal and any new start.
    private(set) var stopped: [String] = []
    private(set) var next: Date?
    private(set) var halt: Halt?
    private(set) var busy = false
    private(set) var calendar: EarningsStore?
    var active: Bool { !targets.isEmpty }
    @ObservationIgnored private var request: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    private let authorized: () -> Bool
    private let readKey: () throws -> String?
    private let fetch: (String, String) async throws -> [EarningsEvent]
    private let watched: () -> [String]

    init(watched: @escaping () -> [String], authorized: @escaping () -> Bool = { WorkspaceAccess.shared.enabled },
         readKey: @escaping () throws -> String? = { try Vault.read("twelveData") },
         fetch: @escaping (String, String) async throws -> [EarningsEvent] = { symbol, key in
             try await TwelveDataEarnings(client: .live).fetch(symbol: symbol, key: key)
         }) {
        self.watched = watched
        self.authorized = authorized
        self.readKey = readKey
        self.fetch = fetch
    }

    func start(_ symbols: [String], calendar: EarningsStore, now: Date) {
        guard authorized(), !active, (1...8).contains(symbols.count), Set(symbols).count == symbols.count,
              symbols.allSatisfy({ EarningsCodec.cleanSymbol($0) == $0 }) else { return }
        self.calendar = calendar
        targets = symbols
        stopped = []
        halt = nil
        next = now
        tick(now)
    }

    /// Re-enabling needs the whole stopped list still on the watchlist, access and a writable calendar.
    var canResume: Bool {
        !active && !stopped.isEmpty && authorized() && watching(stopped) && writable
    }

    /// Restarts exactly the list the user just confirmed, through `start`, if it is still the stopped one.
    func resume(_ confirmed: [String], now: Date) {
        guard canResume, confirmed == stopped, let calendar else { return }
        start(confirmed, calendar: calendar, now: now)
    }

    func stop(_ reason: Halt? = nil) {
        switch reason {
        case .storage, .provider: if active { stopped = targets }
        case .removed, nil: stopped = []
        }
        generation = UUID()
        request?.cancel()
        request = nil
        busy = false
        targets = []
        next = nil
        halt = reason
    }

    @discardableResult func validate() -> Bool {
        guard active else {
            if !stopped.isEmpty { if !authorized() { stop() } else if !watching(stopped) { stop(.removed) } }
            return false
        }
        guard authorized() else { stop(); return false }
        guard watching(targets) else { stop(.removed); return false }
        guard writable else { stop(.storage); return false }
        return true
    }

    private func watching(_ symbols: [String]) -> Bool {
        Set(symbols).isSubset(of: Set(watched().compactMap(EarningsCodec.cleanSymbol)))
    }

    private var writable: Bool {
        guard let calendar else { return false }
        return calendar.loaded && !calendar.writeBlocked && !calendar.storageFailed
    }

    func tick(_ now: Date) {
        guard validate(), !busy, let next, now >= next, let calendar else { return }
        busy = true
        self.next = now.addingTimeInterval(3600)
        let token = generation
        request = Task { [weak self] in
            guard let self, token == generation, validate() else { return }
            defer { if token == generation { busy = false; request = nil } }
            let key: String
            do {
                guard let value = try readKey(), !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    stop(.provider(.missingKey)); return
                }
                key = value
            } catch { stop(.provider(.missingKey)); return }
            for symbol in targets {
                guard token == generation, validate() else { return }
                do {
                    let rows = try await fetch(symbol, key)
                    guard token == generation, validate() else { return }
                    guard !rows.isEmpty, rows.allSatisfy({ $0.symbol == symbol && $0.source == .twelveData }) else {
                        throw EarningsFetchError.malformed
                    }
                    _ = calendar.reconcile(fetched: rows, symbol: symbol, today: EarningsDay.string(now), now: now)
                    if calendar.storageFailed || calendar.lastRejection != nil { stop(.storage); return }
                } catch {
                    if token == generation { stop(.provider(error as? EarningsFetchError ?? .network)) }
                    return
                }
            }
        }
    }

    func waitForBatch() async { await request?.value }
}
