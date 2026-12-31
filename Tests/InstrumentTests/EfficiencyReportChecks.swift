import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testEfficiencyReport() throws {
        let now = try Date("2026-11-16T09:00:00Z", strategy: .iso8601)
        let day = ActivityClock.day(now)
        var config = WorkbenchConfig()
        config.projects = [.init(id: "app", name: "Studio", aliases: ["Editor"])]
        var update = WorkUpdate()
        update.project = "Editor"
        update.client = .codex
        update.title = "调整列表排序"
        update.stage = .code
        func event(_ history: [WorkEvent], _ minutes: Int) throws -> WorkEvent {
            try update.event(after: history, at: now.addingTimeInterval(Double(minutes) * 60),
                             names: .init(rules: config.projects), workflow: config.workflow)
        }
        let first = try event([], -45)
        update.stage = .review
        update.rework = true
        let second = try event([first], -15)
        update.state = .done
        let last = try event([first, second], 0)
        let tasks = [WorkItem([first, second, last])!, WorkItem([first])!]
        var amount = Amount()
        amount.usage = Usage(70, 30, 500, 0)
        amount.usd = SIMD4(3, 1, 2, 0)
        let book = LedgerAnalytics(at: now, days: 1, clients: ["demo"],
                                   samples: [(0, "demo", "sample", [amount])])
        let ledger = EfficiencyLedger(now: now, config: config, tasks: tasks, book: book)
        func record(_ offset: Int, _ merge: Bool = false) -> CommitDay {
            var value = CommitDay(day: day - offset, merge: merge)
            value.add("feat(app): 列表", hour: 9)
            return value
        }
        var snapshot = RepositorySnapshot()
        snapshot.repositories = [
            .init(id: "web", name: "Web", project: "Studio", status: .init(.none),
                  days: [record(0), record(1), record(2), record(0, true)], runs: []),
            .init(id: "cli", name: "CLI", project: "Command", status: .init(.none), days: [record(0)], runs: [])
        ]
        let total = EfficiencyReport(snapshot: snapshot, ledger: ledger, rules: config.projects, days: 1)
        equal([total.commits, total.active, total.streak, total.completed, total.reworked], [2, 1, 3, 1, 1])
        equal(total.average, 2700)
        equal(total.stages.map(\.seconds), [1800, 900])
        equal(total.tokensPerCommit, 50)
        equal(total.costPerCommit, 3)
        equal(total.ci.firstRate, nil)
        let project = EfficiencyReport(snapshot: snapshot, ledger: ledger, rules: config.projects,
                                       days: nil, project: "Studio", includeMerges: true)
        equal(project.commits, 4)
        equal(project.types.first, 4)
        equal(project.projects.first?.average, 2700)
        equal(project.tokensPerCommit, nil)
        equal(project.costPerCommit, nil)
        equal(project.tokens.isEmpty, true)
        print("PASS Efficiency metrics · natural days, continuous streak, finished tasks, visits and machine-only billing")
    }
}
