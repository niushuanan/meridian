import Foundation
import Instrument

// Only the most recent outcome and changed files accompany a managed turn. Never store tool inputs or reasoning.
struct HandoffEvidence: Codable {
    var tool = ""
    var files = ""
    var assistant = ""

    mutating func include(_ call: HarnessCall) {
        if !call.output.isEmpty { tool = Evidence.redact(String(call.output.suffix(2_000))) }
        if ["write_file", "write_to_file", "edit_file", "replace_file_content"].contains(call.name) {
            let path = call.arguments.text("TargetFile")
            if !path.isEmpty { files = Evidence.redact(path) }
        }
    }

    func receipt(_ reply: String) throws -> String {
        var value = self
        value.assistant = Evidence.redact(String(reply.prefix(4_000)))
        return String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }
}

extension CollaborationRunner {
    func handoff(_ run: Execution) -> HandoffDelivery {
        HandoffDelivery(ledger: ledger, profile: profile, task: run.taskID, target: .init(run.client, run.sessionID))
    }
}

extension HandoffDelivery {
    func previousResult(_ id: String) throws -> [HandoffContext.Item] {
        guard !id.isEmpty else { return [] }
        return try ledger.inspect { db -> [HandoffContext.Item] in
            guard let result = try db.result(id) else { return [] }
            let run = try db.execution(id)
            guard run.taskID == task else { return [] }
            let directory = run.workspace + "/"
            let files = result.deliverables.map { path in
                path.hasPrefix(directory) ? String(path.dropFirst(directory.count)) : path
            }
            return [
                .init("verdict", .verdict, result.verdict.rawValue),
                .init("reason", .reason, Evidence.redact(result.rejectionReason)),
                .init("files", .deliverables, Evidence.redact(files.joined(separator: "\n"))),
                .init("result-summary", .assistant, Evidence.redact(result.summary))
            ].filter { !$0.text.isEmpty }
        } ?? []
    }

    func activity(after cursor: inout Int64, instructionsOnly: Bool) throws -> [HandoffContext.Item] {
        let records = try ledger.inspect { db in
            try db.rows("""
                SELECT d.rowid,e.client,e.session_id,d.receipt,
                       CASE WHEN d.operation='steer' THEN json_extract(d.payload,'$.text') END
                FROM dispatches d JOIN executions e ON d.execution_id=e.id
                WHERE e.task_id=? AND d.rowid>? AND d.state='confirmed' AND d.receipt!=''
                  AND (d.operation='steer' OR (?='all' AND e.step_id!=''
                       AND d.operation IN ('start','wake','correction','continuation')))
                ORDER BY d.rowid
                """, [task, String(cursor), instructionsOnly ? "instructions" : "all"]) { ($0.number(0), $0.text(1), $0.text(2), $0.text(3), $0.text(4)) }
        } ?? []
        var values = [HandoffContext.Item]()
        for (seq, client, session, bytes, instruction) in records {
            cursor = seq
            if client == target.client.rawValue && session == target.conversation { continue }
            if !instruction.isEmpty {
                values.append(.init("u\(seq)", .human, Evidence.redact(instruction)))
                continue
            }
            guard let item = try? JSONDecoder().decode(HandoffEvidence.self, from: Data(bytes.utf8)) else { continue }
            if !item.tool.isEmpty { values.append(.init("t\(seq)", .tool, item.tool)) }
            if !item.files.isEmpty { values.append(.init("f\(seq)", .fileChange, item.files)) }
            if !item.assistant.isEmpty { values.append(.init("r\(seq)", .assistant, item.assistant)) }
        }
        return values
    }
}
