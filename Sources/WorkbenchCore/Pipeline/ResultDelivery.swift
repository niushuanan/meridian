import Foundation
import Instrument

struct ResultDelivery: Sendable {
    let ledger: FactoryLedger

    struct Status: Sendable {
        let run: Execution
        let result: ExecutionResult?
        var timedOut = false
    }
    struct Cohort {
        let children: [Execution]
        let message: String

        init?(_ db: FactoryConnection, parent: Execution) throws {
            children = try db.executions("""
                parent_execution_id=? AND origin='app_owned' AND completion_wake='always' AND completion_delivery='pending'
                """, [parent.id])
            guard !children.isEmpty else { return nil }
            let adapter = db.config.agent(parent.client.rawValue)?.adapter ?? .custom
            var lines = ["子任务已结束。请汇总后提交结论。需要详情时可调用 meridian_run_status。"]
            for child in children {
                let result = try db.result(child.id)
                let verdict = result?.verdict.rawValue ?? child.status.rawValue
                // Codex receives references only. Other providers get a short, quoted excerpt.
                let body = adapter == .codex ? "" : String((result?.report ?? "").prefix(1_000))
                lines.append("\(child.id) · \(verdict) " + HandoffContext.quote(Evidence.redact(body), for: adapter))
            }
            message = lines.joined(separator: "\n")
        }
    }

    // Follow the tree, not just the direct child's last turn. Native agents report their own work.
    static func outstanding(_ db: FactoryConnection, _ id: String, activeOnly: Bool = false,
                            receiving: Bool = false) throws -> Bool {
        let delivery = activeOnly ? "" : """
            OR (p.status!='failed' AND e.origin='app_owned' AND (e.completion_delivery='pending'
                OR (e.completion_delivery='claimed' AND \(receiving ? "e.parent_execution_id!=?1" : "1"))))
            """
        return try !db.rows("""
            WITH RECURSIVE tree(id) AS (
                SELECT id FROM executions WHERE parent_execution_id=?1
                UNION ALL SELECT e.id FROM executions e JOIN tree t ON e.parent_execution_id=t.id
            )
            SELECT 1 FROM executions e JOIN tree USING(id) JOIN executions p ON p.id=e.parent_execution_id
            WHERE (e.status IN ('queued','running','waiting_for_children') AND (e.origin='app_owned' OR p.status!='failed'))
            \(delivery) LIMIT 1
            """, [id]) { $0.number(0) }.isEmpty
    }

    static func acknowledge(_ db: FactoryConnection, _ run: Execution) throws {
        guard run.origin == .appOwned, !run.status.active, run.completionDelivery == .pending else { return }
        try db.execute("UPDATE executions SET completion_delivery='claimed' WHERE id=? AND completion_delivery='pending'", [run.id])
        try db.execute("UPDATE executions SET completion_delivery='acknowledged' WHERE id=? AND completion_delivery='claimed'", [run.id])
    }

    func status(_ id: String, caller: String) throws -> Status {
        guard var status = try ledger.inspect({ db in
            var run = try db.execution(id)
            guard run.id == caller || run.parentID == caller else { throw Problem("只能查看本次执行和直接委派的子任务。") }
            if try Self.outstanding(db, id) { run.status = .waitingForChildren }
            return Status(run: run, result: try run.status.active ? nil : db.result(id))
        }) else { throw Problem("找不到这次执行。") }
        if id != caller && !status.run.status.active && status.run.origin == .appOwned && status.run.completionDelivery == .pending {
            status = try ledger.orchestrate { db in
                try Self.acknowledge(db, db.execution(id))
                return Status(run: try db.execution(id), result: status.result)
            }
        }
        return status
    }

    func wait(_ id: String, caller: String, timeout: Duration) async throws -> Status {
        let deadline = ContinuousClock.now + timeout
        do {
            repeat {
                try Task.checkCancellation()
                var value = try status(id, caller: caller)
                if !value.run.status.active { return value }
                if ContinuousClock.now >= deadline {
                    try upgrade(id, caller: caller)
                    value.timedOut = true
                    return value
                }
                try await Task.sleep(for: min(.milliseconds(100), ContinuousClock.now.duration(to: deadline)))
            } while true
        } catch {
            try upgrade(id, caller: caller)
            throw error
        }
    }

    private func upgrade(_ id: String, caller: String) throws {
        try ledger.orchestrate { db in
            if try db.execute("""
                UPDATE executions SET completion_wake='always',updated_at=unixepoch()
                WHERE id=? AND parent_execution_id=? AND origin='app_owned'
                  AND completion_wake='settled_only' AND completion_delivery='pending'
                """, [id, caller]) {
                try Self.wake(db, parent: db.execution(caller))
            }
        }
    }

    // Wait until the parent is idle and the last sibling has settled. One write claims all the results.
    static func wake(_ db: FactoryConnection, parent: Execution) throws {
        // An intermediate failure leaves no receiver for its children's receipts.
        if parent.status == .failed, !parent.parentID.isEmpty {
            return try wake(db, parent: db.execution(parent.parentID))
        }
        guard parent.status == .waitingForChildren, parent.origin == .appOwned,
              try !outstanding(db, parent.id, activeOnly: true), let batch = try Cohort(db, parent: parent) else { return }
        let id = try DispatchOutbox.enqueue(db, parent, .wake, key: batch.children[0].id, payload: batch.message)
        for child in batch.children {
            try db.execute("""
                UPDATE executions SET completion_delivery='claimed',cohort_id=?,updated_at=unixepoch() WHERE id=?
                """, [id, child.id])
        }
    }

    static func confirm(_ db: FactoryConnection, _ job: DispatchOutbox.Job) throws {
        if job.operation == .wake {
            try db.execute("""
                UPDATE executions SET completion_delivery='delivered',updated_at=unixepoch()
                WHERE parent_execution_id=? AND cohort_id=? AND completion_delivery='claimed'
                """, [job.executionID, job.id])
        }
    }
}
