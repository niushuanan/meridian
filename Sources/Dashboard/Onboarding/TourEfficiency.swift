import Foundation
import Instrument
import WorkbenchCore

// Reuse the production aggregators. There are no repositories, credentials or user files behind these rows.
@MainActor enum TourEfficiency {
    private static let examples: [(name: String, adapter: CIAdapter, commits: Int, minutes: Int)] = [
        ("Core Platform", .codeup, 892, 41), ("Desktop Studio", .github, 318, 29),
        ("Web Portal", .codeup, 174, 36), ("CLI Harness", .gitlab, 102, 24)
    ]

    static func configure(_ config: inout WorkbenchConfig) {
        config.projects = examples.map {
            ProjectRule(id: $0.name.lowercased().replacingOccurrences(of: " ", with: "-"), name: $0.name)
        }
        config.workspaces = zip(config.projects, examples).map { rule, sample in
            var entry = WorkspaceEntry(id: rule.id, path: "~/Projects/" + rule.id, name: rule.name, projectID: rule.id)
            entry.ciAdapter = sample.adapter
            return entry
        }
    }

    static func install(in demo: Workspace) {
        let config = demo.config.value
        let now = Scenes.now
        let ledger = EfficiencyLedger(now: now, config: config, tasks: deliveries(config, now: now), book: demo.token.book)
        var snapshot = RepositorySnapshot()
        snapshot.repositories = config.workspaces.enumerated().map { index, entry in
            let status = RepositoryStatus(entry.ciAdapter, synced: now.addingTimeInterval(-180), ready: true)
            return RepositoryActivity(id: entry.id, name: entry.name, project: entry.name, status: status,
                                      days: commits(index, today: ledger.today), runs: runs(index, now: now))
        }
        demo.efficiency.install(snapshot, ledger: ledger, rules: config.projects)
    }

    private static func commits(_ index: Int, today: Int) -> [CommitDay] {
        let rhythm = [66, 41, 17, 90, 78, 72, 74, 37, 25, 95, 103, 81, 78, 48, 24, 83, 94, 71, 79, 54, 27, 91, 86, 60, 75, 63, 34, 61, 45, 18]
        let subjects = ["feat: 支持工作区分组", "fix: 恢复窗口大小", "test: 核对表单筛选", "docs: 补充命令示例"]
        let hours = [8, 9, 10, 10, 11, 11, 12, 13, 14, 14, 15, 15, 15, 16, 17, 18, 19, 20, 20, 21, 22, 23]
        let weights = rhythm.indices.map { day in
            day == 29 && index > 1 ? 0 : max(0, rhythm[day] + (day * (5 + index) + 2 * index) % 19 - 12)
        }
        let weight = weights.reduce(0, +)
        let total = examples[index].commits
        var sum = 0, rows = [CommitDay]()
        for offset in 0..<90 {
            let previous = sum * total / weight
            sum += weights[offset % 30]
            let count = sum * total / weight - previous
            guard count > 0 else { continue }
            var day = CommitDay(day: today - 89 + offset, merge: false)
            day.subject = subjects[index]
            for n in 0..<count {
                let slot = (n * 7 + offset) % (offset == 89 ? 6 : hours.count)
                day.hours[hours[slot]] += 1
                let pick = (offset * 13 + n * 27) % 100
                let kind = [31, 73, 84, 92, 96, 100].firstIndex { pick < $0 }!
                day.types[kind] += 1
            }
            rows.append(day)
            if count >= 8 {
                var merge = CommitDay(day: day.day, merge: true)
                merge.hours[10] = count / 8
                merge.types[6] = merge.count
                merge.subject = "Merge: 合入功能分支"
                rows.append(merge)
            }
        }
        return rows
    }

    private static func runs(_ index: Int, now: Date) -> [CIRun] {
        let count = [28, 12, 10, 7][index], failures = [5, 1, 1, 2][index]
        let gates = ["typecheck", "test", "build"]
        var runs = [CIRun]()
        for i in 0..<count {
            let date = now.addingTimeInterval(-Double(3_600 + i * 29 * 86_400 / count + index * 900))
            let number = 120 + i
            let branch = "feature/update-\(number)"
            let passed = i % (count / failures) != 0 || i / (count / failures) >= failures
            runs.append(CIRun(date: date, change: number, branch: branch, passed: passed,
                              failed: passed ? [] : [gates[(i + index) % gates.count]]))
            if !passed && i > 0 {
                runs.append(CIRun(date: date.addingTimeInterval(900), change: number, branch: branch, passed: true))
            }
        }
        return runs
    }

    private static func deliveries(_ config: WorkbenchConfig, now: Date) -> [WorkItem] {
        let names = WorkProject.Names(rules: config.projects)
        return (0..<64).map { i in
            let sample = examples[i < 44 ? 0 : (i - 44) % 3 + 1]
            let end = now.addingTimeInterval(-Double(i * 38_000 + 60))
            let duration = Double(sample.minutes * 60)
            var task = WorkUpdate()
            task.id = "sample-\(i)"
            task.client = .codex
            task.project = sample.name
            task.title = "核对交付记录"
            var events = [WorkEvent]()
            for (stage, fraction) in [(WorkStage.code, 1.0), (.check, 0.4), (.verify, 0.2), (.delivered, 0)] {
                task.stage = stage
                task.state = fraction == 0 ? .done : .working
                task.rework = stage == .check && i < 9
                let at = end.addingTimeInterval(-duration * fraction)
                events.append(try! task.event(after: events, at: at, names: names, workflow: config.workflow))
            }
            return WorkItem(events, names: names)!
        }
    }
}
