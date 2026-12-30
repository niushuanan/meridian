import Foundation
import Instrument

// The approval card and the relay process use the same destination and mode.
package struct CodexRelay {
    let action, target, message, mode: String
    let images: [String]

    package init(_ fields: [String: Any], images: [String] = []) {
        self.images = images
        action = fields.text("action")
        target = fields.text(action == "new" ? "project" : "thread")
        message = fields.text("message")
        mode = fields["mode"] as? String ?? "plan"
    }

    var approvalText: String {
        let verb = ["steer": "引导", "resume": "续跑", "new": "新建"][action] ?? "发送至"
        return verb + " " + target + (mode == "execute" ? " · 允许执行" : " · 仅规划") + "\n" + message
    }

    package func deliver(profile: URL) throws -> [String: Any] {
        let script = profile.appending(path: ".gemini/config/skills/codex-relay/scripts/codex_relay.py")
        guard script.exists else { throw Problem("本机缺少 Codex 协作脚本。") }
        guard !message.isEmpty, ["plan", "execute"].contains(mode) else { throw Problem("请确认投递内容和执行模式。") }
        let route: [String]
        switch action {
        case "new" where !target.isEmpty && !target.hasPrefix("-"):
            // Auto can create a second conversation via the GUI after a lost app-server reply.
            route = ["new", "--project", target, "--method", "app-server", "--no-wait"]
        case "steer", "resume":
            guard let thread = CodexLink(target) else { throw Problem("请指定完整的 Codex 线程 ID。") }
            if action == "resume" {
                let info = try invoke(script, ["status", "--thread", thread.id])
                switch info.text("status") {
                case "running": throw Problem("THREAD_BUSY 该线程仍在运行，本次没有发送。")
                case "idle": break
                default: throw Problem("未能确认该线程空闲，本次没有发送。")
                }
            }
            // On idle threads steer dispatches through the desktop queue and returns on handoff.
            route = ["steer", "--thread", thread.id]
        default: throw Problem("请指定项目或要引导的线程。")
        }
        let media = images.flatMap { ["--image", $0] }
        let result = try invoke(script, route + media + ["--mode", mode, "--message", "-"], input: message)
        var response: [String: Any] = ["action": action, "mode": mode]
        response[action == "new" ? "project" : "thread"] = target
        for key in ["thread_id", "threadId", "status", "state", "method", "via", "delivered", "turn_id",
                    "turn_status", "code"] where !result.text(key).isEmpty {
            response[key] = Evidence.redact(result.text(key))
        }
        for key in ["queued_in_ui", "verified_in_rollout", "delivered"] {
            if let value = result[key] as? Bool { response[key] = value }
        }
        return response
    }

    func uncertain(_ result: [String: Any]) -> DeliveryPending {
        let thread = [result.text("thread_id"), result.text("threadId")].first { !$0.isEmpty }
        return .unknown(.codex, request: nil, conversation: thread ?? (action == "new" ? "" : target),
                        turn: result.text("turn_id"))
    }

    private func invoke(_ script: URL, _ arguments: [String], input: String? = nil) throws -> [String: Any] {
        let task = Process(), source = Pipe(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        task.arguments = [script.path] + arguments + ["--json"]
        task.standardInput = source
        task.standardOutput = output
        task.standardError = FileHandle.standardError
        try task.run()
        // A preflight rejection may close stdin early. Still read the reply and reap the process.
        if let input { try? source.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
        source.fileHandleForWriting.closeFile()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let result = object(data) ?? [:]
        guard !result.isEmpty, task.terminationStatus == 0, input == nil || result["ok"] as? Bool == true else {
            let refused = ["NON_DESKTOP_THREAD", "THREAD_BUSY", "LEGACY_WORKSPACE_BLOCKED", "TEMP_WORKSPACE_BLOCKED",
                           "MODEL_PREFLIGHT_FAILED", "MODEL_MISMATCH", "STEER_FAILED"]
            if input != nil, !refused.contains(result.text("code")), result.text("delivered") != "failed" {
                throw uncertain(result)
            }
            let detail = ["code", "message", "error"].map { result.text($0) }.filter { !$0.isEmpty }.joined(separator: " ")
            throw Problem(detail.isEmpty ? "Codex 没有确认接收。请先在原对话核对，避免重复发送。" : Evidence.redact(detail))
        }
        return result
    }
}
