import Foundation
import Instrument

package struct CIRun: Codable, Sendable {
    package let date: Date
    package let change: Int?
    package let branch: String
    package let passed: Bool
    package let failed: [String]
    package var day: Int { ActivityClock.day(date) }

    package init(date: Date, change: Int? = nil, branch: String, passed: Bool, failed: [String] = []) {
        self.date = date
        self.change = change
        self.branch = Evidence.redact(String(branch.prefix(150)))
        self.passed = passed
        self.failed = failed.map { Evidence.redact(String($0.prefix(100))) }
    }
}

package struct CIChange: Sendable {
    package let project, repository, label: String
    package let first: CIRun
    package var attempts: [CIRun]
    package var latest: Date { attempts.last?.date ?? first.date }

    // A PR number is local to a repository. Without one, a quiet hour starts a new batch on the branch.
    static func group(_ runs: [CIRun], project: String, name: String, adapter: CIAdapter) -> [Self] {
        var changes = [Self](), current = [String: Int]()
        for run in runs.sorted(by: { $0.date < $1.date }) {
            let number = run.change.map { (adapter == .github ? "PR #" : "MR !") + String($0) }
            let key = number ?? "branch:" + run.branch
            if let i = current[key], number != nil || run.date.timeIntervalSince(changes[i].latest) < 3600 {
                changes[i].attempts.append(run)
            } else {
                current[key] = changes.count
                changes.append(Self(project: project, repository: name, label: number ?? run.branch, first: run, attempts: [run]))
            }
        }
        return changes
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
