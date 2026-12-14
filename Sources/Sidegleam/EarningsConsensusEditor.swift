import SwiftUI

// Editor pieces for consensus detail: EPS trend, analyst coverage, revision counts and the
// pre-report snapshot list. The values live in EarningsDraft; this file only adds the form.

/// One editable pre-report snapshot. Untouched values keep their recorded currency and any analyst
/// count or trend that came with them; changed or new values take the entry's metric currency.
struct EarningsSnapshotDraft: Identifiable, Equatable {
    let id = UUID()
    var takenAt: Date
    var eps: String
    /// Typed in millions of the revenue currency.
    var revenue: String
    private var original: EarningsConsensusSnapshot?
    private var originalEps = ""
    private var originalRevenue = ""

    init(takenAt: Date, eps: String = "", revenue: String = "") {
        self.takenAt = takenAt
        self.eps = eps
        self.revenue = revenue
    }

    init(snapshot: EarningsConsensusSnapshot) {
        takenAt = snapshot.takenAt
        eps = EarningsDraft.text(snapshot.epsEstimate, scale: 1)
        revenue = EarningsDraft.text(snapshot.revenueEstimate, scale: 1e6)
        original = snapshot
        originalEps = eps
        originalRevenue = revenue
    }

    /// nil when both values are empty (the row is dropped).
    func build(epsCurrency: String, revenueCurrency: String) -> Result<EarningsConsensusSnapshot?, EarningsDraftIssue> {
        guard let epsValue = EarningsDraft.number(eps), let revenueValue = EarningsDraft.number(revenue) else { return .failure(.number) }
        guard epsValue != nil || revenueValue != nil else { return .success(nil) }
        var s = original ?? EarningsConsensusSnapshot(takenAt: takenAt)
        s.takenAt = Date(timeIntervalSince1970: floor(takenAt.timeIntervalSince1970))
        if original == nil || eps != originalEps {
            s.epsEstimate = epsValue
            s.epsCurrency = epsValue == nil ? nil : epsCurrency
            if epsValue != original?.epsEstimate { s.epsTrend = nil }
        }
        if original == nil || revenue != originalRevenue {
            s.revenueEstimate = revenueValue.map { $0 * 1e6 }
            s.revenueCurrency = revenueValue == nil ? nil : revenueCurrency
        }
        return .success(s)
    }
}
