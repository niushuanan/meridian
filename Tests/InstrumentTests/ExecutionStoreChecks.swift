import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testExecutionStore() async throws {
        let root = Self.scratch.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let ledger = FactoryLedger(root: root)
        let queue = DispatchOutbox(ledger: ledger)
        equal(try queue.job("missing")?.id, nil)
        equal(ledger.directory.exists, false)
        var event = WorkUpdate()
        event.project = "门店"
        event.title = "核对周报"
        event.client = .codex
        event.id = "weekly"
        let first = try ledger.append(event)
        equal(try ledger.inspect { _ in true }, nil)
        let run = Execution(taskID: first.taskID, client: .codex, sessionID: "audit", workspace: root.path,
                            status: .running, privilegeCap: .verify, requestKey: "week-1")
        event.note = "复审"
        do {
            try ledger.orchestrate { db in
                try db.record(event)
                try db.insert(run)
                try DispatchOutbox.enqueue(db, run, .start, key: "review")
                throw Problem("模拟提交中断")
            }
        } catch is Problem {}
        equal(try ledger.history(for: first.taskID), [first])
        equal(try ledger.inspect { _ in true }, nil)
        try ledger.orchestrate { db in
            try db.insert(run)
            try db.record(event)
        }
        equal(try ledger.history(for: first.taskID).count, 2)
        equal(try ledger.inspect { try $0.execution(run.id).privilegeCap }, .verify)
        let start: @Sendable () throws -> String = {
            try ledger.orchestrate { try DispatchOutbox.enqueue($0, run, .start, key: "review") }
        }
        async let one = start()
        async let two = start()
        let (a, b) = try await (one, two)
        equal(a, b)
        let task = run.taskID
        let current = try queue.claim(.turns, taskID: task)!
        equal(current.id, a)
        let safe = try ledger.orchestrate { db in
            try DispatchOutbox.enqueue(db, run, .approval, key: "call-1")
            return try DispatchOutbox.enqueue(db, run, .advance, key: "review")
        }
        equal(try queue.claim(.turns, taskID: task)?.id, nil)
        let approval = try queue.claim(.control, taskID: task)!
        equal(approval.operation, .approval)
        equal(try queue.recover(taskID: task).count, 0)
        try ledger.orchestrate { db in
            try DispatchOutbox.finish(db, approval)
            try db.execute("UPDATE dispatches SET owner=2147483647 WHERE id=?", [current.id])
        }
        let lost = try queue.recover(taskID: task)
        equal(lost.map(\.id), [a])
        equal(try queue.claim(.turns, taskID: task)?.id, nil)
        try queue.reconcile(lost[0], delivered: true, evidence: "接收端已确认")
        equal(try queue.claim(.turns, taskID: task)?.id, safe)
        _ = try ledger.orchestrate { db in
            try db.execute("UPDATE dispatches SET owner=2147483647 WHERE id=?", [safe])
        }
        equal(try queue.recover(taskID: task).count, 0)
        equal(try queue.claim(.turns, taskID: task)?.id, safe)

        let now = Date()
        for i in 1...3 {
            _ = try ledger.orchestrate { try DispatchOutbox.enqueue($0, run, .continuation, key: String(i), at: now) }
        }
        _ = try ledger.orchestrate { try DispatchOutbox.enqueue($0, run, .continuation, key: "3", at: now) }
        do {
            _ = try ledger.orchestrate { try DispatchOutbox.enqueue($0, run, .continuation, key: "4", at: now) }
            preconditionFailure("超过续跑上限")
        } catch let issue as Problem { equal(issue.localizedDescription.contains("3 次"), true) }
        _ = try ledger.orchestrate {
            try DispatchOutbox.enqueue($0, run, .continuation, key: "4", at: now.addingTimeInterval(301))
        }
        print("PASS Execution store · read-only old ledger, atomic rollback, duplicate enqueue, control priority, restart and continuation cap")
    }
}
