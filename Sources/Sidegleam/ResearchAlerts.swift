import Foundation

struct StanceChange: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let symbol: String
    let day: String
    let previous: ResearchStance
    let current: ResearchStance
    let time: Date
    var unread = true

    struct Destination {
        let verdict: ResearchVerdict
        var visibility: ResearchVisibility {
            verdict.archived ? .archived : verdict.stale == true ? .stale : .active
        }
        let updated: Bool
    }

    /// Rebuild the archived identity from the candidate. Verdict IDs may contain separators.
    func destination(in verdicts: [ResearchVerdict], today: String) -> Destination? {
        let rows = verdicts.filter { row in
            !row.sample && row.symbol == symbol && row.stanceDay >= day && row.stanceDay <= today &&
            ResearchAlerts.changeID(row, day: day, stance: current) == id
        }
        guard rows.count == 1, let row = rows.first else { return nil }
        return Destination(verdict: row, updated: row.stanceDay != day || row.stance != current)
    }
}

struct ResearchAlerts: Codable, Hashable, Sendable {
    var enabled = false
    var baseline: [String: ResearchStance] = [:]
    var seen: [String] = []
    var log: [StanceChange] = []

    static func baselineKey(_ verdict: ResearchVerdict) -> String {
        String(verdict.id.utf8.count) + ":" + verdict.id + verdict.symbol
    }

    static func changeID(_ verdict: ResearchVerdict, day: String, stance: ResearchStance) -> String {
        baselineKey(verdict) + "|" + day + "|" + stance.rawValue
    }

    mutating func evaluate(_ verdicts: [ResearchVerdict], watched: Set<String>, now: Date) {
        guard enabled else { return }
        let today = ResearchDay.string(now)
        var next: [String: ResearchStance] = [:]
        var keys = Set(seen)
        for v in verdicts where watched.contains(v.symbol) && !v.sample && v.active && v.stanceDay <= today {
            let key = Self.baselineKey(v)
            next[key] = v.stance
            guard let old = baseline[key], old != v.stance else { continue }
            let id = Self.changeID(v, day: v.stanceDay, stance: v.stance)
            guard keys.insert(id).inserted else { continue }
            seen.append(id)
            log.insert(StanceChange(id: id, symbol: v.symbol, day: v.stanceDay, previous: old,
                                    current: v.stance, time: now), at: 0)
        }
        baseline = next
        seen = Array(seen.suffix(AlertState.firedLimit))
        log = Array(log.prefix(AlertState.logLimit))
    }
}
