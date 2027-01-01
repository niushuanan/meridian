import Foundation
import Instrument

// Codex owns these threads. Record the observations without granting a control scope or creating dispatches.
extension CollaborationRunner {
    func project(_ call: HarnessCall, parent: Execution) throws {
        guard call.name == "collabAgentToolCall" else { return }
        let fields = call.arguments
        let states = fields["agentsStates"] as? [String: [String: Any]] ?? [:]
        var receivers = fields["receiverThreadIds"] as? [String] ?? []
        receivers += states.keys.filter { !receivers.contains($0) }.sorted()
        try ledger.orchestrate { db in
            for session in receivers where !session.isEmpty && session != parent.sessionID {
                let observed = states[session]?.text("status") ?? ""
                let state: Execution.Status
                switch observed {
                case "completed": state = .completed
                case "errored", "notFound": state = .failed
                case "shutdown", "interrupted": state = .cancelled
                case "pendingInit": state = .queued
                case "running": state = .running
                default:
                    guard fields.text("tool") == "spawnAgent" else { continue }
                    state = .running
                }
                let key = "native:" + session
                if let existing = try db.executions("parent_execution_id=? AND origin='provider_native' AND request_key=?",
                                                    [parent.id, key]).first {
                    if !observed.isEmpty {
                        try db.execute("UPDATE executions SET status=?,updated_at=unixepoch() WHERE id=?", [state.rawValue, existing.id])
                    }
                } else {
                    let native = Execution(taskID: parent.taskID, parentID: parent.id, client: parent.client, sessionID: session,
                                           workspace: parent.workspace, origin: .providerNative, status: state,
                                           completionWake: .settledOnly, privilegeCap: parent.privilegeCap, requestKey: key)
                    try db.insert(native)
                }
            }
        }
    }
}
