import Foundation
import Instrument

// Native Swift Codex delivery used by Commander, Router, Board, and MCP (zero external Python scripts).
package struct CodexRelay {
    let action, target, message, mode: String
    private let preset: RouterPreset?
    let images: [String]

    package init(_ fields: [String: Any], images: [String] = [], preset: RouterPreset? = nil) {
        self.images = images
        action = fields.text("action")
        target = fields.text(action == "new" ? "project" : "thread")
        message = fields.text("message")
        mode = fields["mode"] as? String ?? "plan"
        self.preset = preset
    }

    var approvalText: String {
        let verb = ["steer": "引导", "resume": "续跑", "new": "新建"][action] ?? "发送至"
        return verb + " " + target + (mode == "execute" ? " · 允许执行" : " · 仅规划") + "\n" + message
    }

    package func deliver(profile: URL) throws -> [String: Any] {
        try deliver(profile: profile, desktop: nil)
    }

    func deliver(profile: URL, desktop: (any CodexDesktopBridge)?) throws -> [String: Any] {
        guard !message.isEmpty, let controlMode = ControlMode(rawValue: mode) else {
            throw Problem("请确认投递内容和执行模式。")
        }
        let control = CodexControl(profile: profile, desktop: desktop)
        let result: [String: Any]
        switch action {
        case "new" where !target.isEmpty && !target.hasPrefix("-"):
            var req = ControlRequest(
                client: "codex", workspace: target, message: message, mode: controlMode,
                effort: preset?.codexPersistent == true ? "persistent" : "",
                speedTier: (preset?.codexSpeedTier ?? "") == "default" ? "" : (preset?.codexSpeedTier ?? ""),
                images: images
            )
            req.wait = false
            result = try control.new(req)
        case "steer", "resume":
            guard let thread = CodexLink(target) else { throw Problem("请指定完整的 Codex 线程 ID。") }
            let req = ControlRequest(
                client: "codex", session: thread.id, message: message, mode: controlMode,
                delivery: .steer, images: images
            )
            result = try control.send(req, requireIdle: action == "resume")
        default:
            throw Problem("请指定项目或要引导的线程。")
        }
        var response: [String: Any] = ["action": action, "mode": mode]
        response[action == "new" ? "project" : "thread"] = target
        for key in ["thread_id", "threadId", "status", "state", "method", "via", "delivered", "turn_id",
                    "turn_status", "code"] where !result.text(key).isEmpty {
            response[key] = Evidence.redact(result.text(key))
        }
        for key in ["queued_in_ui", "verified_in_rollout", "delivered", "autoClickedSteer"] {
            if let value = result[key] as? Bool { response[key] = value }
        }
        if let rem = result["remainingQueued"] as? Int { response["remaining_queued_count"] = rem }
        return response
    }

    func uncertain(_ result: [String: Any]) -> DeliveryPending {
        let thread = [result.text("thread_id"), result.text("threadId")].first { !$0.isEmpty }
        return .unknown(.codex, request: nil, conversation: thread ?? (action == "new" ? "" : target),
                        turn: result.text("turn_id"))
    }
}
