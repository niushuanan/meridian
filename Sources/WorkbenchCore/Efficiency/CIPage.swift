import Foundation
import Instrument

struct CIPage: Sendable {
    static let capacity = 2_000
    private static let summaryLimit = 500
    var runs = [CIRun]()
    var notice = ""
    var prior = [String: CIChange.FirstRound]()
    var login = ""
    var settled = [Int: Date]()
    var interrupted = false

    mutating func warn(_ message: String) {
        notice += (notice.isEmpty ? "" : " ") + message
    }

    mutating func interrupt(_ message: String) {
        interrupted = true
        warn(message)
    }

    mutating func limit(since: Date, adapter: CIAdapter, previous: CIHistory = CIHistory()) {
        if settled.count > Self.capacity {
            let newest = settled.sorted { $0.value > $1.value }.prefix(Self.capacity)
            settled = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
        }
        prior = (previous.prior ?? [:]).filter { $0.value.date >= since }
        // Page boundaries may move while syncing. Match only the attempts for this run or MR.
        var positions = [Int: [Int]]()
        var merged = [CIRun]()
        for batch in [previous.runs, runs] {
            for run in batch where run.date >= since {
                let key = run.runID ?? run.change ?? 0
                if let index = positions[key]?.first(where: { merged[$0].sameAttempt(as: run, adapter: adapter) }) {
                    merged[index] = run
                } else {
                    positions[key, default: []].append(merged.count)
                    merged.append(run)
                }
            }
        }
        runs = merged
        guard runs.count > Self.capacity else { return }
        let changes = CIChange.group(runs, project: "", name: "", adapter: adapter, prior: prior)
            .sorted { $0.latest > $1.latest }
        runs.removeAll(keepingCapacity: true)
        for change in changes {
            let room = Self.capacity - runs.count
            if change.attempts.count <= room {
                runs += change.attempts
                continue
            }
            // A change can leave the entire page, then return. For a branch only its most recent
            // batch can continue. The summary never counts as another run in the overall rate.
            let key = change.attempts[0].groupKey
            if (prior[key]?.lastTrigger ?? .distantPast) <= (change.first.lastTrigger ?? .distantFuture) {
                prior[key] = change.first
            }
            runs += change.attempts.suffix(room)
        }
        if prior.count > Self.summaryLimit {
            var active = [String: Bool]()
            for run in runs { active[run.groupKey] = true }
            let recent = prior.sorted {
                let left = active[$0.key] != nil, right = active[$1.key] != nil
                return left != right ? left : $0.value.date > $1.value.date
            }.prefix(Self.summaryLimit)
            prior = Dictionary(uniqueKeysWithValues: recent.map { ($0.key, $0.value) })
        }
    }
}
