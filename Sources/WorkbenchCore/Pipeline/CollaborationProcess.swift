import Darwin
import Foundation
import Instrument

extension FactoryConnection {
    func liveHost(_ id: String) throws -> pid_t? {
        let pid = try rows("""
            WITH RECURSIVE owners(id) AS (
                SELECT ? UNION ALL SELECT e.parent_execution_id FROM executions e JOIN owners USING(id)
                WHERE e.parent_execution_id IS NOT NULL
            )
            SELECT host_pid FROM executions JOIN owners USING(id) WHERE parent_execution_id IS NULL
            """, [id]) { pid_t($0.number(0)) }.first ?? 0
        return pid > 0 && (kill(pid, 0) == 0 || errno != ESRCH) ? pid : nil
    }

    func queueDetachedRuns(_ rootID: String) throws {
        try execute("""
            UPDATE executions SET status='queued' WHERE id IN (\(Self.tree))
            AND origin='app_owned' AND status='running'
            """, [rootID])
    }
}

extension CollaborationRunner {
    func execution(_ id: String) throws -> Execution {
        guard let run = try ledger.inspect({ try $0.execution(id) }) else { throw Problem("找不到这次执行。") }
        return run
    }

    // Only the process owning the session may consume its interrupts and approval responses.
    func acquire(_ scope: String) throws -> Execution {
        try ledger.orchestrate { db in
            guard let root = try db.executions("scope=? AND parent_execution_id IS NULL", [scope]).first,
                  root.status.active, try db.plan(root.id) != nil else { throw Problem("没有等待执行的协作流程。") }
            guard try db.liveHost(root.id) == nil else { throw Problem("该协作流程正在执行。") }
            guard try db.rows("SELECT state FROM events WHERE task=? ORDER BY seq DESC LIMIT 1",
                              [root.taskID], { $0.text(0) }).first != "done" else { throw Problem("这项任务已经收工。") }
            try db.execute("UPDATE executions SET host_pid=? WHERE id=?", [String(getpid()), root.id])
            try db.queueDetachedRuns(root.id)
            return root
        }
    }

    func enqueue(_ id: String, _ operation: DispatchOutbox.Operation, key: String, payload: String = "") throws {
        try ledger.orchestrate { db in
            let run = try db.execution(id)
            guard run.status.active else { throw Problem("本轮已经结束。") }
            try DispatchOutbox.enqueue(db, run, operation, key: key, payload: payload)
        }
    }

    struct Answer: Codable { let call: String; let allow: Bool }

    func answer(_ id: String, call: String, allow: Bool) throws {
        let bytes = try JSONEncoder().encode(Answer(call: call, allow: allow))
        try ledger.orchestrate { db in
            // A provider can reuse a tool ID on the next turn. Retries only belong to this prompt.
            guard let turn = try db.rows("""
                SELECT id FROM dispatches WHERE execution_id=? AND lane='turns' AND state='claimed'
                  AND operation!='advance' ORDER BY rowid LIMIT 1
                """, [id], { $0.text(0) }).first else { throw Problem("审批所在的轮次已经结束。") }
            try DispatchOutbox.enqueue(db, db.execution(id), .approval, key: turn + ":" + call,
                                       payload: String(decoding: bytes, as: UTF8.self))
        }
    }

    func failDelegate(_ job: DispatchOutbox.Job, cause: String) throws -> Execution? {
        try ledger.orchestrate { db in
            let run = try db.execution(job.executionID)
            guard run.stepID.isEmpty, !run.parentID.isEmpty else { return nil }
            try DispatchOutbox.finish(db, job, .failed, receipt: cause)
            try db.transition(run, to: .failed)
            try db.execute("DELETE FROM execution_results WHERE execution_id=?", [run.id])
            try db.execute("UPDATE dispatches SET state='failed' WHERE execution_id=? AND state='pending'", [run.id])
            var update = run.update(cause)
            update.outcome = .done
            try db.record(update)
            try ResultDelivery.wake(db, parent: db.execution(run.parentID))
            return run
        }
    }

    func unconfirmed(_ root: Execution, reason: String) throws {
        try ledger.orchestrate { db in
            try db.execute("""
                UPDATE dispatches SET state=CASE WHEN operation='advance' THEN 'pending' ELSE 'uncertain' END,owner=NULL
                WHERE execution_id IN (\(FactoryConnection.tree)) AND state='claimed' AND owner=?
                """, [root.id, String(getpid())])
            try db.execute("UPDATE executions SET host_pid=NULL WHERE id=?", [root.id])
            try db.queueDetachedRuns(root.id)
            let last = try db.history(for: root.taskID).last
            guard last?.state != .done && last?.state != .blocked else { return }
            var update = WorkUpdate()
            update.id = root.taskID
            update.state = .blocked
            update.note = "未收到派发回执，请先核对接收端进度。" + Evidence.redact(reason)
            try db.record(update)
        }
    }

    func stop(_ root: Execution, error: Error, job: DispatchOutbox.Job? = nil) throws {
        try ledger.orchestrate { db in
            guard try db.execution(root.id).status.active else { return }
            let cancelled = error is CancellationError
            let cause = cancelled ? "已停止本次协作。" : Evidence.redact(error.localizedDescription)
            if let job {
                try DispatchOutbox.finish(db, job, .failed, receipt: cause)
            }
            let state: Execution.Status = cancelled ? .cancelled : .failed
            try db.execute("""
                UPDATE executions SET status=?,updated_at=unixepoch() WHERE id IN (\(FactoryConnection.tree)) AND origin='app_owned'
                  AND status IN ('queued','running','waiting_for_children')
                """, [state.rawValue, root.id])
            try db.execute("""
                UPDATE dispatches SET state=CASE WHEN state='claimed' THEN 'uncertain' ELSE 'failed' END,owner=NULL
                WHERE execution_id IN (\(FactoryConnection.tree)) AND state IN ('pending','claimed')
                """, [root.id])
            guard let last = try db.history(for: root.taskID).last, last.state != .done else { return }
            var update = WorkUpdate()
            update.id = root.taskID
            update.state = cancelled ? .paused : .blocked
            update.note = cause
            update.outcome = .waiting
            try db.record(update)
        }
    }
}
