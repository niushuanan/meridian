import Foundation
import Instrument
import WorkbenchCore

extension Meridian {
    func agent() async throws -> Record {
        let control = AgentControl(profile: profile)
        let client = args["client"] ?? ""
        let session = args["session"] ?? args["thread"] ?? ""
        let workspace = args["workspace"] ?? args["project"] ?? ""
        let limit = try args.positive("limit", fallback: 16)
        switch args.action {
        case "list":
            var result = control.list()
            let agents = result["agents"] as? [Record] ?? []
            let readyCount = agents.filter { $0["ready"] as? Bool == true }.count
            result["text"] = "检测到 \(readyCount)/\(agents.count) 个可用 Agent 客户端。"
            return result
        case "sessions":
            var result = try control.sessions(client: client, project: workspace, limit: limit)
            let count = result.number("count") ?? 0
            result["text"] = "\(result.text("client")) 共返回 \(count) 条会话。"
            return result
        case "status":
            guard !session.isEmpty else { throw Failure.usage }
            var result = try control.status(client: client, session: session)
            result["text"] = "\(result.text("client")) \(session.prefix(8)) · 状态 \(result.text("status"))"
            return result
        case "read":
            guard !session.isEmpty else { throw Failure.usage }
            var result = try control.read(client: client, session: session, limit: limit, all: args.has("all"))
            result["text"] = "已读取 \(result.text("client")) 会话 \(session.prefix(8))。"
            return result
        case "questions":
            var result = try control.questions(client: client.isEmpty ? "codex" : client, session: session, project: workspace)
            let total = result.number("totalPendingQuestions") ?? 0
            result["text"] = total == 0 ? "当前没有未回答的提问卡片。" : "发现 \(total) 条未回答的提问卡片。"
            return result
        case "new", "send", "steer", "answer":
            let req = try buildAgentRequest(client: client, workspace: workspace, session: session, limit: limit)
            var result: Record
            switch args.action {
            case "new":
                guard !req.message.isEmpty else { throw Failure.usage }
                result = try await control.new(req)
            case "send":
                guard !req.session.isEmpty, !req.message.isEmpty else { throw Failure.usage }
                result = try await control.send(req)
            case "steer":
                guard !req.session.isEmpty else { throw Failure.usage }
                result = try await control.steer(req)
            default:
                guard !req.session.isEmpty, !req.message.isEmpty else { throw Failure.usage }
                result = try control.answer(req)
            }
            let sid = result.text("session").isEmpty ? result.text("thread_id") : result.text("session")
            let delivered = result.text("delivered").isEmpty ? result.text("via") : result.text("delivered")
            result["text"] = "\(result.text("client")) \(sid.prefix(8)) · \(delivered)"
            return result
        default:
            throw Failure.usage
        }
    }

    private func buildAgentRequest(client: String, workspace: String, session: String, limit: Int) throws -> ControlRequest {
        let modeRaw = args["mode"] ?? "execute"
        guard let mode = ControlMode(rawValue: modeRaw) else { throw Failure.usage }
        let deliveryRaw = args["delivery"] ?? "steer"
        guard let delivery = ControlDelivery(rawValue: deliveryRaw) else { throw Failure.usage }
        let message = readAgentMessage()
        return ControlRequest(
            client: client, workspace: workspace, session: session, message: message,
            mode: mode, delivery: delivery, model: args["model"] ?? "",
            effort: args["effort"] ?? "", speedTier: args["speed-tier"] ?? "",
            title: args["title"] ?? "", images: args.images, focus: args.has("focus"),
            questionID: args["question-id"] ?? "", allQueued: args.has("all"),
            dedup: !args.has("no-dedup"), wait: !args.has("no-wait"),
            limit: limit, allMessages: args.has("all")
        )
    }

    private func readAgentMessage() -> String {
        if args.has("stdin") || args["message"] == "-" {
            let data = FileHandle.standardInput.readDataToEndOfFile()
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (args["message"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
