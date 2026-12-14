import Foundation

/// Compact per-source state for the News sidebar, derived from the session status plus the persisted cache and failure run.
/// Nothing here is stored. The exact error exists only while this session's `.failed` status holds it, so a reopened
/// archive shows the failure count and time from `NewsState.failures` without inventing an error message.
struct NewsSourceHealth: Equatable {
    enum Phase: Equatable {
        case fetching
        /// The latest attempt failed: a current-session error or an unresolved persisted failure run.
        case failed
        /// Refreshed successfully this session.
        case updated
        /// Cache loaded from disk, not refreshed this session.
        case cached
        case notFetched
    }

    let phase: Phase
    /// Fetch time of the last good cache, the actual date shown for healthy and failed rows.
    let cachedAt: Date?
    let failureCount: Int?
    let lastFailure: Date?
    /// Only set while this session still holds the error.
    let error: NewsFeedError?

    init(status: NewsSourceStatus?, cachedAt: Date?, failure: FeedFailureRun?) {
        var cached = cachedAt
        if cached == nil, case .ok(let date)? = status { cached = date }
        self.cachedAt = cached
        failureCount = failure.map { max(1, $0.count) }
        lastFailure = failure?.lastFailure
        switch status {
        case .loading?:
            phase = .fetching
            error = nil
        case .failed(let current)?:
            phase = .failed
            error = current
        case .ok?:
            // A cancelled retry restores `.ok(oldDate)` while the failure run remains; success clears the run.
            phase = failure != nil ? .failed : .updated
            error = nil
        case .idle?, nil:
            phase = failure != nil ? .failed : (cached != nil ? .cached : .notFetched)
            error = nil
        }
    }

    /// First caption line: progress, the failure summary or the healthy cache time.
    func statusLine(chinese: Bool, date: (Date) -> String) -> String {
        switch phase {
        case .fetching: return chinese ? "获取中…" : "Fetching…"
        case .notFetched: return chinese ? "尚未获取" : "Not fetched"
        case .updated: return (chinese ? "更新于 " : "Updated ") + (cachedAt.map(date) ?? "")
        case .cached: return (chinese ? "缓存于 " : "Cached ") + (cachedAt.map(date) ?? "")
        case .failed:
            guard let failureCount, let lastFailure else { return chinese ? "获取失败" : "Fetch failed" }
            return (chinese ? "失败 \(failureCount) 次 · " : "Failed \(failureCount)× · ") + date(lastFailure)
        }
    }

    /// Second caption line, failed rows only: the last good cache or its absence.
    func cacheLine(chinese: Bool, date: (Date) -> String) -> String? {
        guard phase == .failed else { return nil }
        guard let cachedAt else { return chinese ? "无缓存" : "No cache" }
        return (chinese ? "缓存于 " : "Cached ") + date(cachedAt)
    }

    /// Tooltip and VoiceOver detail for failed rows. Without a current-session error it says the detail was not kept.
    func failureDetail(chinese: Bool) -> String? {
        guard phase == .failed else { return nil }
        let reason = error?.message(chinese: chinese)
            ?? (chinese ? "上次错误详情不可用。" : "Last error details unavailable.")
        let cache = cachedAt != nil
            ? (chinese ? "已保留上次成功获取的缓存。" : "The last successful fetch is cached.")
            : (chinese ? "暂无缓存内容。" : "No cached stories yet.")
        return chinese ? reason + cache : reason + " " + cache
    }
}

extension NewsStore {
    func health(of sourceID: String) -> NewsSourceHealth {
        NewsSourceHealth(status: status[sourceID], cachedAt: state.cache[sourceID]?.fetchedAt, failure: state.failures[sourceID])
    }

    /// Rows for the Data health "News sources" section, in source order. `failuresOnly` keeps sources with an unresolved
    /// failure run in `state.failures`: a retry in flight or a cancelled retry stays listed, and only a successful fetch,
    /// which clears the run, removes it. Section totals always use every source, never this list.
    func healthSources(failuresOnly: Bool) -> [NewsSource] {
        failuresOnly ? state.sources.filter { state.failures[$0.id] != nil } : state.sources
    }
}
