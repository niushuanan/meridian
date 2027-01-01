import Darwin
import Foundation
import Instrument

struct DispatchOutbox: Sendable {
    static let maxContinuationChain = 3

    enum Lane: String, Sendable { case control, turns }
    enum Operation: String, Sendable {
        case start, steer, correction, continuation, wake, advance, interrupt, stop, approval
        var lane: Lane {
            switch self {
            case .interrupt, .stop, .approval: .control
            default: .turns
            }
        }
        // advance only commits the next local step. Every provider write needs a receipt.
        var replaySafe: Bool { self == .advance }
    }
    enum State: String { case awaiting, pending, claimed, confirmed, uncertain, failed }
    struct Job: Sendable {
        let id, executionID: String
        let operation: Operation
        let payload: String
        let state: State
    }

    let ledger: FactoryLedger

    @discardableResult
    static func enqueue(_ db: FactoryConnection, _ run: Execution, _ op: Operation, key: String,
                        payload: String = "", at date: Date = Date()) throws -> String {
        try run.requireControl()
        let values = [run.id, op.rawValue, key]
        if let id = try db.rows("SELECT id FROM dispatches WHERE execution_id=? AND operation=? AND request_key=?",
                                values, { $0.text(0) }).first { return id }
        let now = String(date.timeIntervalSince1970)
        if op == .continuation {
            let count = try db.rows("""
                SELECT count(*) FROM dispatches
                WHERE execution_id=?1 AND operation='continuation' AND created_at > ?2 - 300
                  AND rowid > COALESCE((SELECT max(rowid) FROM dispatches
                    WHERE execution_id=?1 AND operation IN ('start','steer')),0)
                """, [run.id, now]) { $0.number(0) }
            guard count[0] < maxContinuationChain else { throw Problem("5 分钟内已经自动续跑 3 次，请先检查中断原因。") }
        }
        let id = UUID().uuidString
        try db.execute("""
            INSERT INTO dispatches(id,execution_id,operation,request_key,lane,payload,state,created_at,updated_at)
            VALUES(?,?,?,?,?,?,'pending',?,?)
            """, [id] + values + [op.lane.rawValue, payload, now, now])
        return id
    }

    // The two lanes never wait on each other. Only claiming runs under the writer lock.
    func claim(_ lane: Lane, taskID: String, rootID: String = "") throws -> Job? {
        try ledger.orchestrate { db in
            guard let job = try Self.jobs(db, """
                d.lane=? AND d.state='pending' AND e.task_id=? AND e.origin='app_owned'
                AND (?='' OR e.id IN (\(FactoryConnection.tree)))
                AND NOT (d.operation='steer' AND e.status='waiting_for_children')
                AND NOT EXISTS (
                  SELECT 1 FROM dispatches older JOIN executions peer ON peer.id=older.execution_id
                  WHERE older.rowid<d.rowid AND older.lane=d.lane AND older.state IN ('pending','claimed','uncertain')
                    AND NOT (older.operation='approval' AND older.state='claimed')
                    AND (peer.id=e.id OR (e.session_id!='' AND peer.client=e.client AND peer.session_id=e.session_id))
                    AND NOT (d.operation='wake' AND older.execution_id=e.id AND older.operation='steer' AND older.state='pending')
                    AND NOT (d.operation='steer' AND e.status='running' AND older.execution_id=e.id
                      AND older.state='claimed' AND older.operation IN ('start','correction','wake','continuation'))
                ) ORDER BY d.rowid LIMIT 1
                """, [lane.rawValue, taskID, rootID, rootID]).first else { return nil }
            try db.execute("UPDATE dispatches SET state='claimed',owner=?,updated_at=unixepoch() WHERE id=?",
                           [String(getpid()), job.id])
            return Job(id: job.id, executionID: job.executionID, operation: job.operation, payload: job.payload, state: .claimed)
        }
    }

    func job(_ id: String) throws -> Job? {
        try ledger.inspect { try Self.jobs($0, "d.id=?", [id]).first } ?? nil
    }

    private static func jobs(_ db: FactoryConnection, _ predicate: String, _ values: [String]) throws -> [Job] {
        try db.rows("""
            SELECT d.id,d.execution_id,d.operation,d.payload,d.state FROM dispatches d
            JOIN executions e ON e.id=d.execution_id WHERE \(predicate)
            """, values) { row in
            guard let op = Operation(rawValue: row.text(2)), let state = State(rawValue: row.text(4)) else {
                throw Problem("无法识别派发记录。")
            }
            return Job(id: row.text(0), executionID: row.text(1), operation: op, payload: row.text(3), state: state)
        }
    }

    static func finish(_ db: FactoryConnection, _ job: Job, _ state: State = .confirmed, receipt: String = "") throws {
        guard try db.execute("""
            UPDATE dispatches SET state=?,receipt=?,owner=NULL,updated_at=unixepoch()
            WHERE id=? AND state='claimed' AND owner=?
            """, [state.rawValue, receipt, job.id, String(getpid())]) else {
            throw Problem("派发已由其他进程处理，请刷新进度。")
        }
    }

    // A preview never changes leases. A local advance can be replayed without a provider check.
    static func interrupted(_ db: FactoryConnection, rootID: String) throws -> Job? {
        try jobs(db, """
            e.id IN (\(FactoryConnection.tree)) AND d.state IN ('uncertain','claimed')
            AND d.operation NOT IN ('advance','approval') ORDER BY d.rowid LIMIT 1
            """, [rootID]).first
    }

    // Recover only dead writers in this execution tree. A lost reply does not prove non-delivery.
    func recover(taskID: String, rootID: String = "") throws -> [Job] {
        try ledger.orchestrate { db in
            let scope = "e.task_id=? AND (?='' OR e.id IN (\(FactoryConnection.tree)))"
            let keys = [taskID, rootID, rootID]
            if !rootID.isEmpty, try db.liveHost(rootID) == nil { try db.expireApprovals(rootID) }
            let owners = try db.rows("""
                SELECT DISTINCT d.owner FROM dispatches d JOIN executions e ON e.id=d.execution_id
                WHERE \(scope) AND d.state='claimed'
                """, keys) { pid_t($0.number(0)) }
            for owner in owners where kill(owner, 0) != 0 && errno == ESRCH {
                for job in try Self.jobs(db, "\(scope) AND d.owner=? AND d.state='claimed'", keys + [String(owner)]) {
                    try db.execute("UPDATE dispatches SET state=?,owner=NULL,updated_at=unixepoch() WHERE id=?",
                                   [job.operation.replaySafe ? "pending" : "uncertain", job.id])
                }
            }
            return try Self.jobs(db, "\(scope) AND d.state='uncertain' ORDER BY d.rowid", keys)
        }
    }

    func reconcile(_ job: Job, delivered: Bool, evidence: String) throws {
        try ledger.orchestrate { db in
            guard !evidence.isEmpty, try db.execute("""
                UPDATE dispatches SET state=?,receipt=?,updated_at=unixepoch() WHERE id=? AND state='uncertain'
                """, [delivered ? "confirmed" : "pending", evidence, job.id]) else {
                throw Problem("请先核实接收端的实际状态。")
            }
            guard delivered, job.operation.lane == .turns, job.operation != .steer else { return }
            let run = try db.execution(job.executionID)
            try ResultDelivery.confirm(db, job)
            try db.consumeHandoff(task: run.taskID, target: .init(run.client, run.sessionID))
            if !run.parentID.isEmpty { try Self.enqueue(db, run, .advance, key: job.id) }
        }
    }
}
