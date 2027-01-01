import Foundation
import Instrument

extension CodexSession {
    struct TurnFailure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    func event(_ frame: [String: Any]) async throws {
        let method = frame.text("method")
        let params = frame["params"] as? [String: Any] ?? [:]
        let id = params.text("threadId")
        let info = params["turn"] as? [String: Any]
        let turnID = info?.text("id") ?? params.text("turnId")
        guard let thread = threads[id], let turn = pendingRootTurns[id],
              turn.id.isEmpty || turnID.isEmpty || turn.id == turnID else {
            if let key = frame["id"] { try unsupported(key) }
            return
        }
        if method == "turn/started", !turnID.isEmpty, turn.id.isEmpty { bind(id, turn, turnID: turnID) }
        if let key = frame["id"] {
            guard method.hasSuffix("/requestApproval"), !turnID.isEmpty, turnID == turn.id,
                  let child, !turn.cancelled else { try unsupported(key); return }
            let callID = [params.text("approvalId"), params.text("itemId")].first { !$0.isEmpty } ?? String(describing: key)
            if thread.access != .confirm {
                try reply(key, permissions: params["permissions"] as? [String: Any], allow: thread.access == .full)
                return
            }
            let name = method.split(separator: "/").dropLast().last.map(String.init) ?? "approval"
            // Codex can send the command or patch only in item/started.
            let started = turn.tools[params.text("itemId")] ?? [:]
            let detail = started.merging(params) { old, new in new is NSNull ? old : new }
            let call = Self.call(callID, name, fields: detail)
            let request = turn.approvals.add(call, session: id, wire: key, process: child, install: installation, fields: params)
            await thread.receive(.permission(request))
            return
        }
        switch method {
        case "item/agentMessage/delta":
            turn.messageID = params.text("itemId")
            turn.text += params.text("delta")
            await thread.receive(.text(params.text("delta")))
        case "item/reasoning/summaryTextDelta", "item/reasoning/textDelta":
            await thread.receive(.thought(params.text("delta")))
        case "item/started", "item/completed":
            guard let item = params["item"] as? [String: Any] else { return }
            let type = item.text("type"), key = item.text("id")
            if method == "item/completed" {
                turn.tools[key] = nil
                for receipt in turn.approvals.receipts(item: key) { await thread.receive(receipt) }
            } else if thread.access == .confirm && (type == "commandExecution" || type == "fileChange") {
                turn.tools[key] = item
            }
            if type == "agentMessage" {
                if method == "item/completed", key != turn.messageID, !item.text("text").isEmpty {
                    turn.text += item.text("text")
                    await thread.receive(.text(item.text("text")))
                }
            } else if !["userMessage", "reasoning", "plan"].contains(type) {
                var call = Self.call(key, type, fields: item)
                if method == "item/completed" { call.status = item.text("status") == "failed" ? "failed" : "completed" }
                await thread.receive(.tool(call))
            }
        case "serverRequest/resolved":
            guard let request = params["requestId"] else { return }
            for event in turn.approvals.receipts(wire: ApprovalRequest.key(request)) { await thread.receive(event) }
        case "turn/completed":
            if turn.cancelled || info?.text("status") == "interrupted" {
                finish(id, turn, with: .failure(CancellationError()))
            } else if info?.text("status") == "completed" {
                for event in turn.approvals.receipts() { await thread.receive(event) }
                finish(id, turn, with: .success(turn.text))
            } else if info?.text("status") == "failed" {
                let message = (info?["error"] as? [String: Any])?.text("message") ?? ""
                finish(id, turn, with: .failure(TurnFailure(message: message.isEmpty ? "Codex 本轮失败。" : Evidence.redact(message))))
            } else {
                finish(id, turn, with: .failure(Problem("Codex 未确认本轮状态。")))
            }
        default: break
        }
    }

    private static func call(_ id: String, _ type: String, fields: [String: Any]) -> HarnessCall {
        var name = type, args = fields
        switch type {
        case "commandExecution":
            guard !fields.text("command").isEmpty else {
                name = "未提供命令原文"
                break
            }
            name = "run_command"
            args = ["Cwd": fields.text("cwd"), "CommandLine": fields.text("command")]
        case "permissions":
            name = "申请工具权限"
            args = fields["permissions"] as? [String: Any] ?? fields
        case "fileChange":
            name = "write_file"
            let files = fields["changes"] as? [[String: Any]] ?? []
            args = ["TargetFile": files.isEmpty ? fields.text("grantRoot") : files.map { $0.text("path") }.joined(separator: "\n"),
                    "CodeContent": files.isEmpty ? fields.text("reason") : files.map { $0.text("diff") }.joined(separator: "\n")]
        case "mcpToolCall":
            name = fields.text("tool")
            args = fields["arguments"] as? [String: Any] ?? [:]
        default: break
        }
        let data = try? JSONSerialization.data(withJSONObject: args, options: [.withoutEscapingSlashes])
        return HarnessCall(id, name, input: data.map { String(decoding: $0, as: UTF8.self) } ?? "{}",
                           output: fields.text("aggregatedOutput"))
    }

    func answer(_ request: ApprovalRequest, allow: Bool) throws {
        guard let turn = pendingRootTurns[request.session], !turn.cancelled, threads[request.session]?.access == .confirm
        else { throw ApprovalRequest.expired }
        try turn.approvals.send(request, allow ? .once : .reject, to: child) { entry in
            do { try reply(entry.id, permissions: entry.permissions, allow: allow) }
            catch { disconnect(error); throw error }
        }
    }

    private func reply(_ id: Any, permissions: [String: Any]?, allow: Bool) throws {
        if let permissions {
            try send(["id": id, "result": ["permissions": allow ? permissions : [:], "scope": "turn"] as [String: Any]])
        } else {
            try send(["id": id, "result": ["decision": allow ? "accept" : "decline"]])
        }
    }

    private func unsupported(_ key: Any) throws {
        try send(["id": key, "error": ["code": -32601, "message": "Meridian 未启用这项操作。"] as [String: Any]])
    }
}
