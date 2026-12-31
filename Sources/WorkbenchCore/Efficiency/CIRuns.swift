import Foundation
import Instrument

package struct CIRun: Codable, Sendable {
    package let date: Date
    package let change: Int?
    package let branch: String
    package let passed: Bool
    package private(set) var failed: [String]
    let runID, attempt, workflowID: Int?
    let createdAt: Date?
    var trigger: Date { createdAt ?? date }
    package var day: Int { ActivityClock.day(date) }

    package init(date: Date, change: Int? = nil, branch: String, passed: Bool, failed: [String] = [],
                 runID: Int? = nil, attempt: Int? = nil, workflowID: Int? = nil, createdAt: Date? = nil) {
        self.date = date
        self.change = change
        self.branch = Evidence.redact(String(branch.prefix(150)))
        self.passed = passed
        self.runID = runID
        self.attempt = attempt
        self.workflowID = workflowID
        self.createdAt = createdAt
        self.failed = []
        replaceFailures(failed)
    }

    func sameAttempt(as other: Self, adapter: CIAdapter) -> Bool {
        if let runID, let id = other.runID {
            return runID == id && (adapter == .gitlab ? passed == other.passed : attempt == other.attempt)
        }
        // Codeup may rerun the gates without creating a new patch version.
        if adapter == .codeup {
            return change == other.change && attempt == other.attempt && date == other.date && passed == other.passed
        }
        return change == other.change && branch == other.branch && date == other.date
    }

    mutating func replaceFailures(_ names: [String]) {
        failed = names.map { Evidence.redact(String($0.prefix(100))) }
    }
}

package struct CIChange: Sendable {
    package let project, repository, label: String
    package let first: FirstRound
    package let attempts: [CIRun]
    package var latest: Date { attempts.last!.date }

    package struct FirstRound: Codable, Sendable {
        let date: Date
        package let branch: String
        package let passed: Bool
        package let failed: [String]
        package var day: Int { ActivityClock.day(date) }

        // GitHub creates parallel workflows together, even when a runner starts much later.
        init(_ ordered: [CIRun], adapter: CIAdapter) {
            let first = ordered[0]
            var initial = [first]
            for run in ordered.dropFirst() {
                guard adapter == .github else { break }
                guard run.trigger.timeIntervalSince(first.trigger) < 60 else { break }
                if (run.attempt ?? 1) > 1 { continue }
                if let workflow = run.workflowID, initial.contains(where: { $0.workflowID == workflow }) { break }
                initial.append(run)
            }
            date = initial.map(\.date).min()!
            branch = first.branch
            passed = initial.allSatisfy(\.passed)
            failed = initial.flatMap(\.failed)
        }
    }

    static func group(_ runs: [CIRun], project: String, name: String, adapter: CIAdapter,
                      prior: [Int: FirstRound] = [:]) -> [Self] {
        let ordered = runs.sorted {
            ($0.trigger, $0.attempt ?? 1, $0.date) < ($1.trigger, $1.attempt ?? 1, $1.date)
        }
        var batches = [[CIRun]](), byID = [Int: Int]()
        var current = [String: (index: Int, trigger: Date)]()
        for run in ordered {
            // A late retry belongs to its original run and cannot extend the branch's quiet hour.
            if let id = run.runID, let index = byID[id] {
                batches[index].append(run)
                continue
            }
            let key = run.change.map { "change:\($0)" } ?? "branch:" + run.branch
            let index: Int
            if let last = current[key], run.change != nil || run.trigger.timeIntervalSince(last.trigger) < 3600 {
                index = last.index
            } else {
                index = batches.count
                batches.append([])
            }
            current[key] = (index, run.trigger)
            if let id = run.runID { byID[id] = index }
            batches[index].append(run)
        }
        return batches.map { batch in
            let first = batch[0]
            let number = first.change.map { (adapter == .github ? "PR #" : "MR !") + String($0) }
            var initial = FirstRound(batch, adapter: adapter)
            if let id = first.change, let earlier = prior[id],
               earlier.date < initial.date || (earlier.date == initial.date && !earlier.passed) {
                initial = earlier
            }
            return Self(project: project, repository: name, label: number ?? first.branch,
                        first: initial, attempts: batch.sorted { $0.date < $1.date })
        }
    }
}

package struct CIResults: Sendable {
    package let changes: [CIChange]
    package let firstPassed, firstCount, passed, total: Int
    package let failures: [(name: String, count: Int)]
    package var firstRate: Double? { firstCount == 0 ? nil : Double(firstPassed) / Double(firstCount) }
    package var totalRate: Double? { total == 0 ? nil : Double(passed) / Double(total) }

    init(_ all: [CIChange], range: ClosedRange<Int>) {
        // Group first, then filter. A successful retry today cannot become today's first attempt.
        changes = all.filter { range.contains($0.first.day) || $0.attempts.contains { range.contains($0.day) } }
            .sorted { $0.latest > $1.latest }
        let initial = changes.filter { range.contains($0.first.day) }
        firstCount = initial.count
        firstPassed = initial.count { $0.first.passed }
        let attempts = changes.flatMap(\.attempts).filter { range.contains($0.day) }
        total = attempts.count
        passed = attempts.count(where: \.passed)
        let counts = Dictionary(grouping: attempts.flatMap(\.failed), by: { $0 }).map { (name: $0.key, count: $0.value.count) }
        failures = counts.sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }
    }
}
