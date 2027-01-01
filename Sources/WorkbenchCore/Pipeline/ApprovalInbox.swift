import Foundation
import Instrument

extension FactoryConnection {
    // Check the *claimed prompt*, not the newest job: a steer and a prompt can coexist.
    func owns(_ request: ApprovalRequest) throws -> Bool {
        guard request.process > 0, kill(request.process, 0) == 0,
              try liveHost(request.execution) == request.host else { return false }
        return try !rows("""
            SELECT 1 FROM executions e JOIN dispatches t ON t.execution_id=e.id
            WHERE e.id=? AND e.session_id=? AND e.status='running' AND e.origin='app_owned' AND e.privilege_cap IN (?,?)
            AND t.id=? AND t.lane='turns' AND t.state='claimed' AND t.owner=? AND t.operation!='advance'
            AND (SELECT state FROM events WHERE task=e.task_id ORDER BY seq DESC LIMIT 1)!='done'
            """, [request.execution, request.session, AgentAccess.confirm.rawValue, AgentAccess.full.rawValue, request.turn,
                  String(request.host)]) { $0.number(0) }.isEmpty
    }

    func expireApprovals(_ id: String, recursive: Bool = true) throws {
        try execute("""
            UPDATE dispatches SET state='failed',payload='',owner=NULL,updated_at=unixepoch()
            WHERE operation='approval' AND state IN ('awaiting','pending','claimed','uncertain')
            AND execution_id IN (\(recursive ? Self.tree : "?"))
            """, [id])
    }
}

extension FactoryLedger {
    static let approvalsChanged = Notification.Name("app.bigbrother.mac.factory.approvals")

    private func editApproval(_ edit: (FactoryConnection) throws -> Void) throws {
        try orchestrate(edit)
        DistributedNotificationCenter.default().postNotificationName(Self.approvalsChanged, object: channel,
                                                                      userInfo: nil, deliverImmediately: true)
    }

    // No WorkEvent is created. An unanswered request is never eligible for the control lane.
    func publish(_ request: ApprovalRequest) throws {
        let payload = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        try editApproval { db in
            guard request.host == getpid(), try db.owns(request) else { throw ApprovalRequest.expired }
            try db.execute("""
                INSERT INTO dispatches(id,execution_id,lane,operation,request_key,payload,state,owner,created_at,updated_at)
                VALUES(?,?,'control','approval',?,?,'awaiting',?,unixepoch(),unixepoch())
                """, [request.id, request.execution, request.turn + ":" + request.id, payload, String(request.host)])
        }
        DistributedNotificationCenter.default().postNotificationName(Self.approvalRequested, object: channel,
                                                                      userInfo: nil, deliverImmediately: true)
    }

    func answer(_ request: ApprovalRequest, allow: Bool) throws {
        try editApproval { db in
            guard try db.owns(request),
                  let stored = try db.rows("""
                    SELECT payload FROM dispatches WHERE id=? AND execution_id=? AND owner=? AND operation='approval'
                    """, [request.id, request.execution, String(request.host)], { $0.text(0) }).first,
                  try JSONDecoder().decode(ApprovalRequest.self, from: Data(stored.utf8)) == request
            else { throw ApprovalRequest.expired }
            // A double click, including one from a second Dashboard, cannot replace the first decision.
            try db.execute("""
                UPDATE dispatches SET state='pending',receipt=?,updated_at=unixepoch() WHERE id=? AND state='awaiting'
                """, [allow ? "allow" : "deny", request.id])
        }
    }

    func claimedApproval(_ job: DispatchOutbox.Job) throws -> (ApprovalRequest, Bool) {
        let request = try JSONDecoder().decode(ApprovalRequest.self, from: Data(job.payload.utf8))
        guard request.host == getpid(), request.execution == job.executionID, request.id == job.id,
              let decision = try inspect({ db -> String? in
                  guard try db.owns(request) else { return nil }
                  return try db.rows("""
                      SELECT receipt FROM dispatches WHERE id=? AND operation='approval' AND state='claimed' AND owner=?
                      """, [job.id, String(getpid())]) { $0.text(0) }.first
              }) ?? nil, decision == "allow" || decision == "deny" else { throw ApprovalRequest.expired }
        return (request, decision == "allow")
    }

    func acknowledge(_ id: String, execution: String, delivered: Bool) throws {
        try editApproval { db in
            try db.execute("""
                UPDATE dispatches SET state=?,payload='',owner=NULL,updated_at=unixepoch()
                WHERE id=? AND execution_id=? AND operation='approval' AND owner=?
                AND (state='claimed' OR (?='failed' AND state IN ('awaiting','pending')))
                """, [delivered ? "confirmed" : "failed", id, execution, String(getpid()), delivered ? "confirmed" : "failed"])
        }
    }
}

extension FactoryLedger {
    func approvals(_ known: [ApprovalItem]) throws -> [ApprovalItem] {
        try inspect { db in
            let ids = known.map(\.id)
            let marks = ids.map { _ in "?" }.joined(separator: ",")
            let rows = try db.rows("""
                SELECT d.id,d.execution_id,d.payload,d.state,d.receipt,d.owner,e.client,e.workspace_path,
                       (SELECT project FROM events WHERE task=e.task_id ORDER BY seq LIMIT 1)
                FROM dispatches d JOIN executions e ON e.id=d.execution_id
                WHERE d.operation='approval' AND (d.state IN ('awaiting','pending','claimed') OR d.id IN (\(marks)))
                ORDER BY d.rowid
                """, ids) { row -> ApprovalItem? in
                let id = row.text(0), state = row.text(3)
                var prior = known.first { $0.id == id }
                if state == "confirmed" {
                    prior?.status = row.text(4) == "allow" ? .approved : .rejected
                    return prior
                }
                guard !row.text(2).isEmpty,
                      let request = try? JSONDecoder().decode(ApprovalRequest.self, from: Data(row.text(2).utf8)),
                      request.id == id, request.execution == row.text(1), request.host == pid_t(row.number(5)),
                      prior == nil || prior?.request == request, try db.owns(request) else {
                    prior?.status = .failed("原会话已断开或请求已失效，未收到确认")
                    return prior
                }
                let status: ApprovalItem.Status = state == "awaiting" ? .pending : .sending
                if var prior { prior.status = status; return prior }
                let client = WorkClient(rawValue: row.text(6))
                let name = client == .codex ? "Codex 长连接" : client.name
                return ApprovalItem(request, source: name, project: row.text(8),
                                    workspace: URL(fileURLWithPath: row.text(7), isDirectory: true), status: status)
            }
            return rows.compactMap { $0 }
        } ?? []
    }
}
