import Foundation
import Instrument

// Authenticated `/agent/*` endpoints bridging RemoteApprovalServer to native AgentControl.
extension RemoteApprovalServer {
    func serveAgent(_ client: RemoteHTTP, route: String, body: [String: Any]) {
        guard let profile else {
            client.reply(503, ["error": "当前模式未挂载本机工作区，无法遥控客户端。"])
            return
        }
        let parts = route.split(separator: " ", maxSplits: 1)
        guard parts.count == 2 else { client.reply(400); return }
        let method = String(parts[0])
        let fullPath = String(parts[1])
        let comps = URLComponents(string: "http://127.0.0.1" + fullPath)
        let path = comps?.path ?? fullPath
        var query = [String: String]()
        for item in comps?.queryItems ?? [] { query[item.name] = item.value ?? "" }

        if method == "POST" { client.scheduleTimeout(seconds: 120) }
        let desktop = codexDesktop
        let payloadData = try? JSONSerialization.data(withJSONObject: body)

        Task.detached(priority: .userInitiated) {
            let result = await Self.handleAgentRequest(
                profile: profile, desktop: desktop, method: method, path: path, query: query, payloadData: payloadData
            )
            await MainActor.run {
                client.sendJSON(result.status, result.data)
            }
        }
    }

    private nonisolated static func handleAgentRequest(
        profile: URL, desktop: (any CodexDesktopBridge)?,
        method: String, path: String, query: [String: String], payloadData: Data?
    ) async -> (status: Int, data: Data) {
        let control = AgentControl(profile: profile, codexDesktop: desktop)
        let body = payloadData.flatMap { object($0) } ?? [:]
        do {
            let out: [String: Any]
            switch (method, path) {
            case ("GET", "/agent/list"):
                var data = control.list()
                let workspaces = ((try? ConfigFile(profile: profile).read()?.workspaces) ?? []).map {
                    ["name": $0.name, "path": ConfigDetect.expand($0.path, profile: profile)]
                }
                data["workspaces"] = workspaces
                out = data
            case ("GET", "/agent/sessions"):
                let cid = query["client"] ?? "codex"
                let limit = min(50, max(1, Int(query["limit"] ?? "16") ?? 16))
                out = try control.sessions(client: cid, project: query["workspace"] ?? "", limit: limit)
            case ("GET", "/agent/status"):
                let cid = query["client"] ?? "codex"
                let sid = query["session"] ?? ""
                guard !sid.isEmpty else { return encode(400, ["error": "缺少 session 参数。"]) }
                out = try control.status(client: cid, session: sid)
            case ("GET", "/agent/read"):
                let cid = query["client"] ?? "codex"
                let sid = query["session"] ?? ""
                let limit = min(80, max(1, Int(query["limit"] ?? "16") ?? 16))
                guard !sid.isEmpty else { return encode(400, ["error": "缺少 session 参数。"]) }
                out = try control.read(client: cid, session: sid, limit: limit, all: query["all"] == "1")
            case ("GET", "/agent/questions"):
                out = try control.questions(client: query["client"] ?? "codex", session: query["session"] ?? "", project: "")
            case ("POST", "/agent/new"):
                let req = makeRequest(body, defaultClient: "codex")
                guard !req.message.isEmpty else { return encode(400, ["error": "请先输入消息内容。"]) }
                out = try await control.new(req)
            case ("POST", "/agent/send"):
                let req = makeRequest(body, defaultClient: "codex")
                guard !req.session.isEmpty, !req.message.isEmpty else { return encode(400, ["error": "请指定会话并输入消息。"]) }
                out = try await control.send(req)
            case ("POST", "/agent/steer"):
                let req = makeRequest(body, defaultClient: "codex")
                guard !req.session.isEmpty else { return encode(400, ["error": "缺少目标会话 ID。"]) }
                out = try await control.steer(req)
            case ("POST", "/agent/answer"):
                let req = makeRequest(body, defaultClient: "codex")
                guard !req.session.isEmpty, !req.message.isEmpty else { return encode(400, ["error": "请输入回答内容。"]) }
                out = try control.answer(req)
            default:
                return encode(404, ["error": "未找到对应接口。"])
            }
            return encode(200, out)
        } catch let problem as Problem {
            return encode(400, ["error": Evidence.redact(problem.localizedDescription)])
        } catch {
            return encode(500, ["error": "执行失败，请稍后重试。"])
        }
    }

    private nonisolated static func makeRequest(_ body: [String: Any], defaultClient: String) -> ControlRequest {
        let client = body.text("client").isEmpty ? defaultClient : body.text("client")
        let mode = ControlMode(rawValue: body.text("mode")) ?? .execute
        let delivery = ControlDelivery(rawValue: body.text("delivery")) ?? .steer
        return ControlRequest(
            client: client, workspace: body.text("workspace"), session: body.text("session"),
            message: body.text("message"), mode: mode, delivery: delivery,
            model: body.text("model"), effort: body.text("effort"), speedTier: body.text("speedTier"),
            title: body.text("title"), images: [], focus: body["focus"] as? Bool ?? false,
            questionID: body.text("questionId"), allQueued: body["all"] as? Bool ?? false,
            dedup: body["dedup"] as? Bool ?? true, wait: false
        )
    }

    private nonisolated static func encode(_ code: Int, _ obj: [String: Any]) -> (Int, Data) {
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes])) ?? Data("{}".utf8)
        return (code, data)
    }
}
