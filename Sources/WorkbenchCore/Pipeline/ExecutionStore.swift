import Foundation
import Instrument

// All orchestration writes use the event writer. Reading an older ledger never installs tables.
extension FactoryLedger {
    func inspect<T>(_ readRuns: (FactoryConnection) throws -> T) throws -> T? {
        try read { db -> T? in
            guard try db.hasExecutions else { return nil }
            return try readRuns(db)
        } ?? nil
    }

    func orchestrate<T>(_ edit: (FactoryConnection) throws -> T) throws -> T {
        try transaction { db in
            if try !db.hasExecutions { try db.run(Self.schema) }
            return try edit(db)
        }
    }

    private static let schema = """
        CREATE TABLE executions(
          id TEXT PRIMARY KEY, task_id TEXT NOT NULL, parent_execution_id TEXT REFERENCES executions(id),
          client TEXT NOT NULL, session_id TEXT NOT NULL, workspace_path TEXT NOT NULL,
          origin TEXT NOT NULL, status TEXT NOT NULL, completion_wake TEXT NOT NULL,
          completion_delivery TEXT NOT NULL, privilege_cap TEXT NOT NULL,
          created_at REAL NOT NULL, updated_at REAL NOT NULL,
          step_id TEXT NOT NULL, request_key TEXT NOT NULL, loop_json TEXT, cohort_id TEXT,
          host_pid INTEGER, scope TEXT UNIQUE, UNIQUE(task_id,parent_execution_id,origin,request_key)
        );
        CREATE UNIQUE INDEX root_request ON executions(task_id,request_key) WHERE parent_execution_id IS NULL;
        CREATE INDEX children ON executions(parent_execution_id);
        CREATE TABLE dispatches(
          id TEXT PRIMARY KEY, execution_id TEXT NOT NULL REFERENCES executions(id), lane TEXT NOT NULL,
          operation TEXT NOT NULL, request_key TEXT NOT NULL, payload TEXT NOT NULL, state TEXT NOT NULL,
          owner INTEGER, receipt TEXT, created_at REAL NOT NULL, updated_at REAL NOT NULL,
          UNIQUE(execution_id,operation,request_key)
        );
        CREATE INDEX ready_dispatches ON dispatches(lane,state);
        CREATE TABLE execution_results(
          execution_id TEXT PRIMARY KEY REFERENCES executions(id), verdict TEXT NOT NULL,
          summary TEXT NOT NULL, deliverables_json TEXT NOT NULL, rejection_reason TEXT NOT NULL, submitted_at REAL NOT NULL
        );
        CREATE TABLE handoff_watermarks(
          task_id TEXT NOT NULL, client TEXT NOT NULL, session_id TEXT NOT NULL,
          last_seq INTEGER NOT NULL, pending_seq INTEGER, cursors_json TEXT NOT NULL, delivery_status TEXT NOT NULL,
          PRIMARY KEY(task_id,client,session_id)
        );
        """
}

struct Execution: Sendable {
    enum Origin: String { case providerNative = "provider_native", appOwned = "app_owned" }
    enum Status: String {
        case queued, running, waitingForChildren = "waiting_for_children", completed, failed, cancelled
        case needsHuman = "needs_human"
        var active: Bool { self == .running || self == .queued || self == .waitingForChildren }
    }
    enum Wake: String { case settledOnly = "settled_only", always }
    enum Delivery: String { case pending, claimed, acknowledged, delivered }

    var id = UUID().uuidString
    let taskID: String
    var parentID = ""
    let client: WorkClient
    var sessionID = ""
    let workspace: String
    var origin = Origin.appOwned
    var status = Status.queued
    var completionWake = Wake.always
    var completionDelivery = Delivery.pending
    let privilegeCap: AgentAccess
    var stepID = ""
    var requestKey: String
    var scope = UUID().uuidString
    var sessionKey: String { client.rawValue + ":" + sessionID }

    func requireControl() throws {
        guard origin == .appOwned else { throw Problem("此执行由客户端管理，只能查看进度。") }
    }
}

extension FactoryConnection {
    static let tree = """
        WITH RECURSIVE branch(id) AS (
          SELECT id FROM executions WHERE id=?
          UNION ALL SELECT e.id FROM executions e JOIN branch b ON e.parent_execution_id=b.id
        ) SELECT id FROM branch
        """

    var hasExecutions: Bool {
        get throws { try !rows("SELECT 1 FROM sqlite_master WHERE type='table' AND name='executions'") { $0.number(0) }.isEmpty }
    }

    func insert(_ run: Execution, policy: CollaborationPolicy? = nil) throws {
        if !run.parentID.isEmpty {
            let parent = try execution(run.parentID)
            guard parent.taskID == run.taskID else { throw Problem("执行与上级不属于同一任务。") }
            if run.origin == .appOwned {
                try parent.requireControl()
                guard parent.status.active, let level = AgentAccess.interactive.firstIndex(of: run.privilegeCap),
                      let limit = AgentAccess.interactive.firstIndex(of: parent.privilegeCap), level <= limit else {
                    throw Problem("上级已结束，或子任务申请的权限超出上限。")
                }
            }
        }
        let plan = try policy.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) } ?? ""
        try execute("""
            INSERT INTO executions(id,task_id,parent_execution_id,client,session_id,workspace_path,origin,status,
              completion_wake,completion_delivery,privilege_cap,created_at,updated_at,step_id,request_key,loop_json,scope)
            VALUES(?,?,NULLIF(?,''),?,?,?,?,?,?,?,?,unixepoch(),unixepoch(),?,?,NULLIF(?,''),NULLIF(?,''))
            """, [run.id, run.taskID, run.parentID, run.client.rawValue, run.sessionID, run.workspace,
                   run.origin.rawValue, run.status.rawValue, run.completionWake.rawValue, run.completionDelivery.rawValue,
                   run.privilegeCap.rawValue, run.stepID, run.requestKey, plan, run.origin == .appOwned ? run.scope : ""])
    }

    func executions(_ condition: String, _ values: [String]) throws -> [Execution] {
        try rows("""
            SELECT id,task_id,parent_execution_id,client,session_id,workspace_path,origin,status,completion_wake,
                   completion_delivery,privilege_cap,step_id,request_key,scope FROM executions WHERE \(condition) ORDER BY rowid
            """, values) { row in
                guard let origin = Execution.Origin(rawValue: row.text(6)), let status = Execution.Status(rawValue: row.text(7)),
                      let wake = Execution.Wake(rawValue: row.text(8)), let delivery = Execution.Delivery(rawValue: row.text(9)),
                      let access = AgentAccess(rawValue: row.text(10)) else { throw Problem("无法识别执行记录。") }
                return Execution(id: row.text(0), taskID: row.text(1), parentID: row.text(2),
                                 client: .init(rawValue: row.text(3)), sessionID: row.text(4), workspace: row.text(5),
                                 origin: origin, status: status, completionWake: wake, completionDelivery: delivery,
                                 privilegeCap: access, stepID: row.text(11), requestKey: row.text(12), scope: row.text(13))
            }
    }

    func execution(_ id: String) throws -> Execution {
        guard let run = try executions("id=?", [id]).first else { throw Problem("找不到这次执行。") }
        return run
    }

    func transition(_ run: Execution, to state: Execution.Status) throws {
        try run.requireControl()
        try execute("UPDATE executions SET status=?,updated_at=unixepoch() WHERE id=? AND origin='app_owned'",
                    [state.rawValue, run.id])
    }
}
