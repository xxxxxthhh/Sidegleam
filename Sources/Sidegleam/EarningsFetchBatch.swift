import Foundation

/// Outcome of one manual Twelve Data batch, in request order. Only `.saved` counts as fetched; its summaries alone
/// feed the new, updated and revised totals. Every failure keeps its own symbol and reason.
struct EarningsFetchReport: Equatable, Sendable {
    enum Result: Equatable, Sendable {
        /// Reconciled and written to the calendar file.
        case saved(EarningsMergeSummary)
        /// The provider listed no earnings. Nothing was written and existing rows were kept.
        case empty
        case failed(EarningsFetchError)
        /// Applied in memory but the calendar file could not be written; kept only until the app closes.
        case unsaved(EarningsMergeSummary)
        /// The store refused the change; nothing was applied.
        case rejected(EarningsCodecError)
        /// The reply arrived after cancellation or after Personal access ended, so it was not written.
        case discarded
    }
    enum Stop: Equatable, Sendable { case provider, storage, cancelled, access }
    struct Item: Equatable, Sendable {
        let symbol: String
        let result: Result
    }

    let targets: [String]
    var items: [Item] = []
    var stop: Stop?
    /// Symbols that were never sent because the batch stopped first.
    var unrequested: [String] = []

    var saved: [String] {
        items.compactMap { item -> String? in
            if case .saved = item.result { return item.symbol }
            return nil
        }
    }
    var empty: [String] { items.compactMap { $0.result == .empty ? $0.symbol : nil } }
    var total: EarningsMergeSummary {
        items.reduce(into: EarningsMergeSummary()) { sum, item in
            guard case .saved(let s) = item.result else { return }
            sum.added += s.added
            sum.updated += s.updated
            sum.revised += s.revised
        }
    }
    var isError: Bool {
        stop != nil || !unrequested.isEmpty || items.contains { item in
            switch item.result { case .saved, .empty: false; default: true }
        }
    }

    /// Symbols a "Retry…" review may offer: failed and never-requested ones, in the original batch order, that are
    /// still on the watchlist. Saved, no-data, discarded, unsaved and refused symbols are never offered. A batch
    /// stopped by access, cancellation or storage offers nothing; a storage failure must be resolved first.
    func retryTargets(watch: [String]) -> [String] {
        switch stop {
        case .access?, .cancelled?, .storage?: return []
        case .provider?, nil: break
        }
        var wanted = Set(unrequested)
        for item in items { if case .failed = item.result { wanted.insert(item.symbol) } }
        let watched = Set(EarningsFetchSelection.watchlist(watch))
        var seen = Set<String>()
        return targets.filter { wanted.contains($0) && watched.contains($0) && seen.insert($0).inserted }
    }

    /// One line per kind: totals, no data, per-symbol failures, the stopping symbol and reason, then unrequested symbols.
    func summary(chinese zh: Bool) -> String {
        let sep = zh ? "、" : ", "
        let sum = total
        var lines = [zh
            ? "Twelve Data：已保存 \(saved.count)/\(targets.count) 个代码（新增 \(sum.added)，更新 \(sum.updated)，预期修订 \(sum.revised)）。"
            : "Twelve Data: saved \(saved.count) of \(targets.count) \(targets.count == 1 ? "symbol" : "symbols") (\(sum.added) new, \(sum.updated) updated, \(sum.revised) estimate \(sum.revised == 1 ? "revision" : "revisions"))."]
        if !empty.isEmpty {
            lines.append(zh ? "无数据（保留原有记录）：\(empty.joined(separator: sep))。" : "No data, existing entries kept: \(empty.joined(separator: sep)).")
        }
        var failed: [String] = []
        var halted: String?
        for item in items {
            switch item.result {
            case .failed(let error) where error.stopsBatch: halted = Self.clause(error.message(chinese: zh))
            case .failed(let error): failed.append(item.symbol + (zh ? "：" : " — ") + Self.clause(error.message(chinese: zh)))
            case .unsaved: halted = zh ? "日历无法保存到本机，\(item.symbol) 的更新仅保留到应用关闭"
                                       : "the calendar could not be saved to this Mac; \(item.symbol)'s update is kept only until the app closes"
            case .rejected(let rejection): halted = Self.clause(rejection.storeMessage(chinese: zh))
            case .discarded: halted = stop == .access
                ? (zh ? "个人空间访问已结束，返回结果未写入" : "Personal access ended, so its reply was not written")
                : (zh ? "已取消，返回结果未写入" : "cancelled, so its reply was not written")
            case .saved, .empty: break
            }
        }
        if !failed.isEmpty {
            lines.append((zh ? "失败：" : "Failed: ") + failed.joined(separator: zh ? "；" : "; ") + (zh ? "。" : "."))
        }
        if let stop {
            let last = items.last.map(\.symbol)
            if let halted, let last {
                lines.append(zh ? "在 \(last) 停止：\(halted)。" : "Stopped at \(last): \(halted).")
            } else {
                lines.append(stop == .access ? (zh ? "已停止：个人空间访问已结束。" : "Stopped: Personal access ended.")
                                             : (zh ? "已停止：已取消。" : "Stopped: cancelled."))
            }
        }
        if !unrequested.isEmpty {
            lines.append(zh ? "未请求：\(unrequested.joined(separator: sep))。" : "Not requested: \(unrequested.joined(separator: sep)).")
        }
        return lines.joined(separator: "\n")
    }

    private static func clause(_ text: String) -> String {
        var t = text
        while let c = t.last, c == "." || c == "。" { t.removeLast() }
        return t
    }
}

/// The manual "Fetch from Twelve Data" batch, kept free of the view so it can be tested with a fake client.
/// It reuses the provider fetch and `EarningsStore.reconcile`; storage and hourly refresh are unchanged.
@MainActor
enum EarningsFetchBatch {
    /// Requests the targets in order. Access and cancellation are checked before every request and again when its
    /// reply returns, so nothing is sent or written after either ends. An empty reply writes nothing. Symbol-specific
    /// provider errors continue; errors that would repeat (`stopsBatch`) and refused or unsaved writes stop the batch
    /// and list the symbols never requested.
    static func run(_ targets: [String], store: EarningsStore, today: String, now: Date = Date(),
                    allowed: () -> Bool, fetch: (String) async throws -> [EarningsEvent]) async -> EarningsFetchReport {
        var report = EarningsFetchReport(targets: targets)
        func boundary() -> EarningsFetchReport.Stop? {
            if Task.isCancelled { return .cancelled }
            return allowed() ? nil : .access
        }
        for (index, symbol) in targets.enumerated() {
            if let stop = boundary() {
                report.stop = stop
                report.unrequested = Array(targets[index...])
                return report
            }
            func finish(_ result: EarningsFetchReport.Result, stop: EarningsFetchReport.Stop) -> EarningsFetchReport {
                report.items.append(.init(symbol: symbol, result: result))
                report.stop = stop
                report.unrequested = Array(targets[(index + 1)...])
                return report
            }
            let rows: [EarningsEvent]
            do {
                rows = try await fetch(symbol)
            } catch {
                if let stop = boundary() { return finish(.discarded, stop: stop) }
                let known = error as? EarningsFetchError ?? .network
                if known.stopsBatch { return finish(.failed(known), stop: .provider) }
                report.items.append(.init(symbol: symbol, result: .failed(known)))
                continue
            }
            if let stop = boundary() { return finish(.discarded, stop: stop) }
            guard !rows.isEmpty else {
                report.items.append(.init(symbol: symbol, result: .empty))
                continue
            }
            guard rows.allSatisfy({ $0.symbol == symbol && $0.source == .twelveData }) else {
                report.items.append(.init(symbol: symbol, result: .failed(.malformed)))
                continue
            }
            let summary = store.reconcile(fetched: rows, symbol: symbol, today: today, now: now)
            if let rejection = store.lastRejection { return finish(.rejected(rejection), stop: .storage) }
            if store.storageFailed { return finish(.unsaved(summary), stop: .storage) }
            report.items.append(.init(symbol: symbol, result: .saved(summary)))
        }
        return report
    }
}
