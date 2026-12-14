import Foundation
import Observation

/// Session briefings for the Personal workspace. The local digest is always built offline.
/// A model is contacted only after its own opt-in: per call from the Send button, or for
/// automatic briefings after a second, separate consent.
@MainActor @Observable final class BriefingStore {
    enum ModelPhase: Equatable {
        case idle
        case preview(BriefingModelRequest)
        case sending(BriefingModelRequest)
        /// A manual failure belongs to the briefing it was prepared or sent for, never to the others.
        case failed(BriefingEntry.ID, String)
    }

    private(set) var archive = BriefingArchive()
    private(set) var phase: ModelPhase = .idle
    private(set) var storageError: BriefingStorageError?
    /// True when the News archive could not be read. The digest then has no stories.
    private(set) var newsUnavailable = false
    private(set) var earningsUnavailable = false

    @ObservationIgnored private let persistence: BriefingPersistence
    @ObservationIgnored private let news: @Sendable () throws -> [NewsItem]
    @ObservationIgnored private let earnings: @Sendable () throws -> [EarningsEvent]
    @ObservationIgnored private let client: WebClient
    @ObservationIgnored private let readKey: @Sendable (URL) throws -> String?
    @ObservationIgnored private let writeKey: @Sendable (String?, URL) throws -> Void
    @ObservationIgnored private let access: @MainActor () -> Bool
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var epoch = 0
    /// The in-flight model request, exposed so tests can await it.
    @ObservationIgnored private(set) var modelTask: Task<Void, Never>?

    nonisolated static let automaticCooldown: TimeInterval = 15 * 60
    nonisolated static let automaticFallbackLead: TimeInterval = 15 * 60

    /// No disk, Keychain or network access happens here. The archive is read on first use,
    /// and only while the Personal workspace is active. News is read, never written.
    convenience init() {
        self.init(persistence: .live,
                  news: { try NewsPersistence.live().load().cache.values.flatMap(\.items) },
                  client: .live,
                  readKey: { try Vault.read(BriefingAISettings.account(for: $0)) },
                  writeKey: { try Vault.save($0, for: BriefingAISettings.account(for: $1)) },
                  access: { WorkspaceAccess.shared.enabled },
                  earnings: { try Self.readEarnings(at: EarningsStore.defaultFileURL()) })
    }

    init(persistence: BriefingPersistence, news: @escaping @Sendable () throws -> [NewsItem], client: WebClient,
         readKey: @escaping @Sendable (URL) throws -> String?,
         writeKey: @escaping @Sendable (String?, URL) throws -> Void = { _, _ in },
         access: @escaping @MainActor () -> Bool = { true },
         earnings: @escaping @Sendable () throws -> [EarningsEvent] = { [] }) {
        self.persistence = persistence
        self.news = news
        self.earnings = earnings
        self.client = client
        self.readKey = readKey
        self.writeKey = writeKey
        self.access = access
    }

    var entries: [BriefingEntry] { archive.entries }
    var isAutomatic: Bool { archive.automatic }
    var aiSettings: BriefingAISettings { archive.ai }
    var archiveLocked: Bool { storageError?.locksArchive == true }

    /// Reads the archive once per Personal session. Outside Personal it does nothing.
    func loadIfNeeded() {
        guard access(), !loaded else { return }
        loaded = true
        do {
            guard let bytes = try persistence.load() else { return }
            var saved = try JSONDecoder().decode(BriefingArchive.self, from: bytes)
            guard saved.version <= BriefingArchive.currentVersion else {
                storageError = .unsupportedVersion(saved.version)
                return
            }
            saved.entries = Array(saved.entries.prefix(BriefingArchive.historyLimit))
            archive = saved
        } catch {
            storageError = .unreadable
        }
    }

    /// Minute tick from the workspace. Produces at most one automatic briefing per call, one per
    /// market, trading day and phase, with a global cooldown. The digest is local; a model is
    /// called only when both the model opt-in and the automatic consent are on.
    func tick(now: Date, positions: [Position], quotes: [String: QuoteHistory], chinese: Bool,
              intraday: [String: IntradayQuote] = [:]) {
        guard access() else { return }
        loadIfNeeded()
        guard archive.automatic else { return }
        if let last = archive.lastAutomaticAt,
           (0..<Self.automaticCooldown).contains(now.timeIntervalSince(last)) { return }
        let done = Set(archive.automaticDone)
        let markets = BriefingMarket.markets(positions: positions, quotes: quotes, includeAsian: true)
        var due: [BriefingSlot] = []
        for slot in BriefingSlot.slots(markets: markets, around: now, offsets: -1...1) {
            if slot.window.contains(now), !done.contains(slot.id) { due.append(slot) }
        }
        guard !due.isEmpty else { return }
        let items = loadNews()
        let events = loadEarnings()
        for slot in due {
            let digest = BriefingDigest(slot: slot, now: now, news: items, quotes: quotes, chinese: chinese,
                                        intraday: intraday, earnings: events, watchlist: positions.map(\.symbol))
            guard !digest.isEmpty else { continue }
            // Wait for a confirmed close. Near the end of the window, publish what is known.
            let fallback = slot.window.upperBound.addingTimeInterval(-Self.automaticFallbackLead)
            guard !digest.quotes.isEmpty || now >= fallback else { continue }
            archive.lastAutomaticAt = now
            archive.automaticDone = Array((archive.automaticDone + [slot.id]).suffix(BriefingArchive.automaticKeyLimit))
            let entry = record(slot, digest: digest, at: now, origin: .automatic)
            if archive.ai.enabled, archive.ai.automatic, phase == .idle,
               let request = try? BriefingModelRequest.make(entry: entry, settings: archive.ai, automatic: true) {
                send(request, chinese: chinese, automatic: true)
            }
            return
        }
    }

    /// A manual preview targets the next open; a manual recap targets the latest completed session.
    /// It replaces the stored briefing for that slot and never counts as the automatic run.
    @discardableResult
    func generate(market marketID: String, kind: BriefingKind, now: Date, positions: [Position],
                  quotes: [String: QuoteHistory], chinese: Bool, intraday: [String: IntradayQuote] = [:]) -> BriefingEntry? {
        guard access() else { return nil }
        loadIfNeeded()
        guard let market = BriefingMarket.markets(positions: positions, quotes: quotes, includeAsian: true).first(where: { $0.id == marketID })
        else { return nil }
        let sessions = market.sessions(around: now, offsets: -14...14)
        let session = switch kind {
        case .preMarket: sessions.first { now < $0.open }
        case .afterHours: sessions.last { now >= $0.close }
        }
        guard let session else { return nil }
        let slot = BriefingSlot(market: market, session: session, kind: kind)
        let digest = BriefingDigest(slot: slot, now: now, news: loadNews(), quotes: quotes, chinese: chinese,
                                    intraday: intraday, earnings: loadEarnings(), watchlist: positions.map(\.symbol))
        return record(slot, digest: digest, at: now, origin: .manual)
    }

    func setAutomatic(_ on: Bool) {
        guard access() else { return }
        loadIfNeeded()
        guard on != archive.automatic else { return }
        archive.automatic = on
        persist()
    }

    func updateAISettings(_ settings: BriefingAISettings) {
        guard access() else { return }
        loadIfNeeded()
        var next = settings
        let changedDestination = archive.ai.automatic && !next.hasSameDestination(as: archive.ai)
        next.automatic = next.automatic && next.enabled && !changedDestination
        guard next != archive.ai else { return }
        archive.ai = next
        // A pending or in-flight request was built from the old settings.
        cancelRequest()
        persist()
    }

    /// Saves or removes the key for the given endpoint in the briefing's own Vault scope.
    func saveKey(_ key: String?, endpoint raw: String) throws {
        guard access() else { return }
        try writeKey(key, BriefingAISettings.validatedEndpoint(raw))
    }

    func delete(_ id: BriefingEntry.ID) {
        guard access() else { return }
        loadIfNeeded()
        if phaseEntryID == id { cancelRequest() }
        archive.entries.removeAll { $0.id == id }
        persist()
    }

    /// Step one of a manual model call: builds the exact request for review. Nothing is sent.
    /// An error is shown only on this briefing.
    func prepareHighlights(for id: BriefingEntry.ID, chinese: Bool) {
        guard access(), let entry = archive.entries.first(where: { $0.id == id }) else { return }
        cancelRequest()
        do {
            phase = .preview(try BriefingModelRequest.make(entry: entry, settings: archive.ai))
        } catch let error as BriefingModelError {
            phase = .failed(id, error.message(chinese: chinese))
        } catch {
            phase = .failed(id, error.localizedDescription)
        }
    }

    /// Step two, called only from the Send button with the request it displays. A request that is no
    /// longer the current preview is ignored: no Vault read, no send, and the newer preview stays.
    func sendPrepared(_ reviewed: BriefingModelRequest, chinese: Bool) {
        guard access(), case .preview(let request) = phase, request == reviewed else { return }
        send(request, chinese: chinese, automatic: false)
    }

    /// The model state as seen by one briefing. Requests and failures of other briefings read as idle.
    func phase(for id: BriefingEntry.ID) -> ModelPhase {
        phaseEntryID == id ? phase : .idle
    }

    func cancelRequest() {
        epoch += 1
        modelTask?.cancel()
        modelTask = nil
        phase = .idle
    }

    /// Leaving the Personal workspace: cancels any request and drops in-memory briefings and settings.
    func stopSession() {
        cancelRequest()
        archive = BriefingArchive()
        storageError = nil
        newsUnavailable = false
        earningsUnavailable = false
        loaded = false
    }

    /// The briefing the current preview, request or failure belongs to.
    private var phaseEntryID: BriefingEntry.ID? {
        switch phase {
        case .preview(let request), .sending(let request): request.entryID
        case .failed(let id, _): id
        case .idle: nil
        }
    }

    private func loadNews() -> [NewsItem] {
        do {
            let items = try news()
            newsUnavailable = false
            return items
        } catch {
            newsUnavailable = true
            return []
        }
    }

    private func loadEarnings() -> [EarningsEvent] {
        do {
            let events = try earnings()
            earningsUnavailable = false
            return events
        } catch {
            earningsUnavailable = true
            return []
        }
    }

    /// Read the same file and codec as EarningsStore. Its recovery path can move a corrupt file.
    nonisolated static func readEarnings(at url: URL) throws -> [EarningsEvent] {
        do {
            return try EarningsCodec.decode(Data(contentsOf: url)).events
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
    }

    private func record(_ slot: BriefingSlot, digest: BriefingDigest, at now: Date, origin: BriefingOrigin) -> BriefingEntry {
        let previous = archive.entries.first { $0.id == slot.id }
        var entry = BriefingEntry(id: slot.id, timeZone: slot.market.timeZone.identifier, generatedAt: now,
                                  origin: origin, chinese: digest.chinese, digest: digest.text, lines: digest.lines,
                                  revision: (previous?.revision ?? 0) + 1,
                                  contextLines: digest.contextLines.isEmpty ? nil : digest.contextLines)
        // Highlights are verbatim selections, so they stay valid only while the fact lines are unchanged.
        if let previous, previous.manualModelLines == entry.manualModelLines {
            entry.highlights = previous.highlights
            entry.highlightsModel = previous.highlightsModel
            entry.highlightsUnavailable = previous.highlightsUnavailable
        } else if phaseEntryID == slot.id {
            // Changed fact lines invalidate the preview, request or failure shown for the old content.
            cancelRequest()
        }
        archive.entries = Array(([entry] + archive.entries.filter { $0.id != slot.id }).prefix(BriefingArchive.historyLimit))
        if let id = phaseEntryID, !archive.entries.contains(where: { $0.id == id }) { cancelRequest() }
        persist()
        return entry
    }

    private func send(_ request: BriefingModelRequest, chinese: Bool, automatic: Bool) {
        epoch += 1
        let token = epoch
        modelTask?.cancel()
        phase = .sending(request)
        let client = client
        let readKey = readKey
        modelTask = Task { [weak self] in
            do {
                try Task.checkCancellation()
                guard self?.access() == true else { throw CancellationError() }
                guard let key = try readKey(request.endpoint), !key.isEmpty else { throw BriefingModelError.missingKey }
                let output = try await request.send(apiKey: key, client: client)
                self?.finish(request, token: token, highlights: request.validate(output), failure: nil, automatic: automatic)
            } catch is CancellationError {
                self?.finish(request, token: token, highlights: nil, failure: nil, automatic: true, cancelled: true)
            } catch let error as BriefingModelError {
                self?.finish(request, token: token, highlights: nil, failure: error.message(chinese: chinese), automatic: automatic)
            } catch {
                self?.finish(request, token: token, highlights: nil, failure: error.localizedDescription, automatic: automatic)
            }
        }
    }

    private func finish(_ request: BriefingModelRequest, token: Int, highlights: String?, failure: String?,
                        automatic: Bool, cancelled: Bool = false) {
        // A cancelled, superseded or post-session result changes nothing.
        guard token == epoch, access() else { return }
        modelTask = nil
        phase = if let failure, !automatic { .failed(request.entryID, failure) } else { .idle }
        guard !cancelled, let index = archive.entries.firstIndex(where: { $0.id == request.entryID }),
              BriefingModelRequest.factLines(archive.entries[index], automatic: automatic) == request.lines else { return }
        if let highlights {
            archive.entries[index].highlights = highlights
            archive.entries[index].highlightsModel = request.model
            archive.entries[index].highlightsUnavailable = false
        } else if archive.entries[index].highlights == nil {
            // The local digest stays. Rejected or failed model output is never stored.
            archive.entries[index].highlightsUnavailable = true
        }
        persist()
    }

    private func persist() {
        guard !archiveLocked else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try persistence.save(encoder.encode(archive))
            storageError = nil
        } catch {
            storageError = .writeFailed
        }
    }
}
