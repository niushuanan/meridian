import Foundation
import Instrument

// Controls Antigravity Desktop (ConversationService / agentapi / DesktopBridge) with official `agy` CLI fallback.
package struct AntigravityControl: Sendable {
    package let profile: URL
    package init(profile: URL) { self.profile = profile }

    package func binary() -> URL? { ConfigDetect(profile: profile).executable("agy") }

    private var allowHostEnv: Bool {
        profile.resolvingSymlinksInPath() == home.resolvingSymlinksInPath()
    }

    package func agentapiPath() -> URL? { agentapiSpec()?.url }

    private func agentapiSpec() -> (url: URL, needsSubcommand: Bool)? {
        if allowHostEnv, let exe = ProcessInfo.processInfo.environment["ANTIGRAVITY_AGENTAPI_EXE"],
           !exe.isEmpty, FileManager.default.isExecutableFile(atPath: exe) {
            return (URL(fileURLWithPath: exe), true)
        }
        let local = profile.appending(path: ".gemini/antigravity/bin/agentapi")
        return FileManager.default.isExecutableFile(atPath: local.path) ? (local, false) : nil
    }

    package var desktopAvailable: Bool {
        if allowHostEnv {
            let env = ProcessInfo.processInfo.environment
            if !(env["ANTIGRAVITY_LS_ADDRESS"] ?? "").isEmpty && !(env["ANTIGRAVITY_CSRF_TOKEN"] ?? "").isEmpty { return true }
        }
        if agentapiPath() != nil { return true }
        return DesktopBridge(profile: profile).active
    }

    package func sessions(project: String, limit: Int) -> [[String: Any]] {
        let dbURL = profile.appending(path: ".gemini/antigravity/conversation_summaries.db")
        guard dbURL.exists else { return [] }
        let projects = loadProjects()
        let name = (project as NSString).lastPathComponent
        return (try? Database.readSQLite(.file(dbURL)) { db in
            var rows = [[String: Any]]()
            try db.query("""
                SELECT conversation_id, coalesce(project_id,''), coalesce(workspace_uris,''), coalesce(title,''),
                       round(unixepoch(last_modified_time,'subsec') * 1000)
                FROM conversation_summaries
                WHERE parent_conversation_id = '' AND nesting_depth = 0 AND killed = 0
                ORDER BY last_modified_time DESC LIMIT \(max(limit * 3, 60))
                """) { row in
                guard rows.count < limit else { return }
                let id = row.text(0), pid = row.text(1)
                let uris = (try? JSONSerialization.jsonObject(with: Data(row.text(2).utf8))) as? [String] ?? []
                var cwd = normalizeURI(uris.first ?? "")
                if cwd.isEmpty { cwd = projects[pid] ?? "" }
                let label = (cwd as NSString).lastPathComponent
                guard project.isEmpty || name == label || cwd.localizedCaseInsensitiveContains(project) else { return }
                rows.append([
                    "client": "antigravity", "id": id, "projectId": pid,
                    "title": Evidence.redact(ContextTranscript.title(row.text(3))),
                    "workspace": cwd, "updatedAt": row.number(4) / 1000
                ])
            }
            return rows
        }) ?? []
    }

    package func status(session: String) throws -> [String: Any] {
        guard let link = AntigravityLink(session) else { throw Problem("请提供有效的 Antigravity 会话 ID。") }
        let transcript = ContextTranscript(profile: profile)
        let file = transcript.antigravityFile(link.id)
        let exists = file?.exists == true
        var runState = "idle"
        if let file, exists, let attr = try? FileManager.default.attributesOfItem(atPath: file.path),
           let mod = attr[.modificationDate] as? Date, Date().timeIntervalSince(mod) < 12 {
            runState = "running"
        }
        return [
            "client": "antigravity", "session": link.id, "exists": exists,
            "status": runState, "desktopAvailable": desktopAvailable
        ]
    }

    package func read(session: String, limit: Int, all: Bool) throws -> [String: Any] {
        guard let link = AntigravityLink(session) else { throw Problem("请提供有效的 Antigravity 会话 ID。") }
        let transcript = ContextTranscript(profile: profile)
        let msgs = transcript.antigravity(link.id, lastN: all ? 200 : max(1, limit))
        return ["client": "antigravity", "session": link.id, "messages": msgs, "totalMessages": msgs.count]
    }

    package func new(_ req: ControlRequest) async throws -> sending [String: Any] {
        let prompt = formatPrompt(req)
        guard !prompt.isEmpty else { throw Problem("请提供要发送的消息内容。") }
        let cwd = req.workspace.isEmpty ? FileManager.default.currentDirectoryPath : ConfigDetect.expand(req.workspace, profile: profile)
        let projectID = findProjectID(workspace: cwd)
        let title = req.title.isEmpty ? String(prompt.prefix(24)) : req.title
        let model = req.model.isEmpty ? "pro" : req.model

        // Layer 1: Direct Antigravity Desktop ConversationService RPC.
        let env = ProcessInfo.processInfo.environment
        if allowHostEnv, let addr = env["ANTIGRAVITY_LS_ADDRESS"], let token = env["ANTIGRAVITY_CSRF_TOKEN"],
           !addr.isEmpty, !token.isEmpty, !projectID.isEmpty,
           let created = try? await createViaConversationService(address: addr, token: token, projectID: projectID, title: title, model: model, prompt: prompt) {
            return [
                "ok": true, "client": "antigravity", "session": created.id, "projectId": created.projectID,
                "workspace": cwd, "via": "antigravity_conversation_service", "delivered": "started_immediately"
            ]
        }

        // Layer 2: Antigravity Desktop `agentapi`.
        if let spec = agentapiSpec() {
            var args = ["new-conversation", "--model=\(model)", "--title=\(title)", "--", prompt]
            if spec.needsSubcommand { args.insert("agentapi", at: 0) }
            if let out = try? runProcess(spec.url, args: args, cwd: cwd, env: agentapiEnv(projectID: projectID), timeout: 15),
               let row = object(out) {
                let cid = extractConversationID(row)
                if !cid.isEmpty {
                    return [
                        "ok": true, "client": "antigravity", "session": cid, "projectId": projectID,
                        "workspace": cwd, "via": "antigravity_agentapi", "delivered": "started_immediately"
                    ]
                }
            }
        }

        // Layer 3: Meridian DesktopBridge if running.
        let bridge = DesktopBridge(profile: profile)
        if bridge.active {
            let key = UUID()
            try bridge.enqueue(key, kind: "agent", workspace: cwd, project: projectID, conversation: "",
                               title: title, prompt: prompt, attachments: [])
            let receipt = try await DesktopReceipt.wait(in: bridge.directory, request: key, expected: "", timeout: .seconds(12))
            return [
                "ok": true, "client": "antigravity", "session": receipt.conversation, "projectId": receipt.project,
                "workspace": cwd, "via": "antigravity_desktop_bridge", "delivered": "started_immediately"
            ]
        }

        // Layer 4: Official headless `agy` CLI.
        return try await runAgyCLI(req, cwd: cwd, prompt: prompt, conversation: "")
    }

    package func send(_ req: ControlRequest) async throws -> sending [String: Any] {
        guard let link = AntigravityLink(req.session) else { throw Problem("请提供有效的 Antigravity 会话 ID。") }
        let prompt = formatPrompt(req)
        guard !prompt.isEmpty else { throw Problem("请提供要发送的消息内容。") }
        let cwd = req.workspace.isEmpty ? FileManager.default.currentDirectoryPath : ConfigDetect.expand(req.workspace, profile: profile)
        let projectID = findProjectID(workspace: cwd)

        // Layer 1: Antigravity Desktop `agentapi send-message --as-user`.
        if let spec = agentapiSpec() {
            var args = ["send-message", "--as-user"]
            if !req.model.isEmpty { args.append("--model=\(req.model)") }
            args += ["--", link.id, prompt]
            if spec.needsSubcommand { args.insert("agentapi", at: 0) }
            if (try? runProcess(spec.url, args: args, cwd: cwd, env: agentapiEnv(projectID: projectID), timeout: 15)) != nil {
                return [
                    "ok": true, "client": "antigravity", "session": link.id, "projectId": projectID,
                    "via": "antigravity_agentapi", "delivered": "started_immediately"
                ]
            }
        }

        // Layer 2: Meridian DesktopBridge if running.
        let bridge = DesktopBridge(profile: profile)
        if bridge.active {
            let key = UUID()
            try bridge.enqueue(key, kind: "agent", workspace: cwd, project: projectID, conversation: link.id,
                               title: req.title, prompt: prompt, attachments: [])
            let receipt = try await DesktopReceipt.wait(in: bridge.directory, request: key, expected: link.id, timeout: .seconds(12))
            return [
                "ok": true, "client": "antigravity", "session": receipt.conversation, "projectId": receipt.project,
                "via": "antigravity_desktop_bridge", "delivered": "started_immediately"
            ]
        }

        // Layer 3: Official headless `agy` CLI.
        return try await runAgyCLI(req, cwd: cwd, prompt: prompt, conversation: link.id)
    }

    private func runAgyCLI(_ req: ControlRequest, cwd: String, prompt: String, conversation: String) async throws -> sending [String: Any] {
        guard let bin = binary() else { throw Problem("未找到 Antigravity 桌面桥或 agy 命令行，请先安装 agy 或打开 Antigravity。") }
        var args = ["-p", "--output-format", "json"]
        if !conversation.isEmpty { args += ["--conversation", conversation] }
        args += ["--mode", req.mode == .plan ? "plan" : "accept-edits"]
        if !req.model.isEmpty { args += ["--model", req.model] }
        args.append(prompt)
        let data = try runProcess(bin, args: args, cwd: cwd, env: nil, timeout: 120)
        let parsed = object(data) ?? [:]
        let cid = [parsed.text("conversation_id"), parsed.text("conversationId"), parsed.text("session_id"), conversation].first { !$0.isEmpty } ?? ""
        let text = [parsed.text("result"), parsed.text("response"), parsed.text("text"),
                    String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)].first { !$0.isEmpty } ?? ""
        return [
            "ok": true, "client": "antigravity", "session": cid, "workspace": cwd,
            "via": "agy_cli", "delivered": "completed", "reply": Evidence.redact(String(text.prefix(4000)))
        ]
    }

    private func createViaConversationService(
        address: String, token: String, projectID: String, title: String, model: String, prompt: String
    ) async throws -> (id: String, projectID: String) {
        guard let url = URL(string: "http://\(address)/product.v1.ConversationService/CreateConversation") else {
            throw Problem("Antigravity 本地服务地址无效。")
        }
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        request.setValue(token, forHTTPHeaderField: "x-antigravity-csrf-token")
        let payload: [String: Any] = ["projectId": projectID, "title": title, "model": model, "tags": ["meridian"], "prompt": [["text": prompt]]]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, resp) = try await URLSession.shared.data(for: request)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode), let row = object(data) else {
            throw Problem("Antigravity ConversationService 拒绝创建对话。")
        }
        let cid = extractConversationID(row)
        guard !cid.isEmpty else { throw Problem("Antigravity 未返回新对话 ID。") }
        return (cid, projectID)
    }

    private func extractConversationID(_ row: [String: Any]) -> String {
        let resp = row["response"] as? [String: Any] ?? row
        let created = resp["newConversation"] as? [String: Any] ?? resp["new_conversation"] as? [String: Any] ?? resp
        let conv = created["conversation"] as? [String: Any] ?? created
        return [created.text("conversationId"), created.text("conversation_id"),
                conv.text("conversationId"), conv.text("conversation_id"), conv.text("id")].first { !$0.isEmpty } ?? ""
    }

    private func agentapiEnv(projectID: String) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        if !projectID.isEmpty { env["ANTIGRAVITY_PROJECT_ID"] = projectID }
        return env
    }

    private func findProjectID(workspace: String) -> String {
        let target = URL(fileURLWithPath: workspace).resolvingSymlinksInPath().path
        for (id, path) in loadProjects() where URL(fileURLWithPath: path).resolvingSymlinksInPath().path == target {
            return id
        }
        return ""
    }

    private func loadProjects() -> [String: String] {
        let dir = profile.appending(path: ".gemini/config/projects")
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return [:] }
        var map = [String: String]()
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file), let row = object(data), row["sidecar"] == nil else { continue }
            let id = [row.text("id"), row.text("projectId"), file.deletingPathExtension().lastPathComponent].first { !$0.isEmpty } ?? ""
            let resources = (row["projectResources"] as? [String: Any])?["resources"] as? [[String: Any]] ?? []
            for item in [row] + resources {
                let uri = !item.text("folderUri").isEmpty ? item.text("folderUri") : ((item["gitFolder"] as? [String: Any])?.text("folderUri") ?? "")
                let path = normalizeURI(uri)
                if !path.isEmpty && !id.isEmpty { map[id] = path; break }
            }
        }
        return map
    }

    private func normalizeURI(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        if raw.hasPrefix("file://"), let u = URL(string: raw) { return u.path }
        return raw
    }

    private func formatPrompt(_ req: ControlRequest) -> String {
        let base = req.message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return "" }
        var out = req.mode == .plan ? "[仅规划模式 · 只读不修改代码]\n\n" + base : base
        let missing = req.images.filter { !out.contains($0) }
        if !missing.isEmpty { out += "\n\n附带图片：\n" + missing.map { "- \($0)" }.joined(separator: "\n") }
        return out
    }

    private func runProcess(_ bin: URL, args: [String], cwd: String, env: [String: String]?, timeout: Double) throws -> Data {
        let proc = Process(), out = Pipe(), err = Pipe()
        proc.executableURL = bin
        proc.arguments = args
        if let env { proc.environment = env }
        if FileManager.default.fileExists(atPath: cwd) { proc.currentDirectoryURL = URL(fileURLWithPath: cwd, isDirectory: true) }
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = out
        proc.standardError = err
        try proc.run()
        let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errText = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        proc.waitUntilExit()
        killer.cancel()
        guard proc.terminationStatus == 0 else {
            throw Problem(errText.isEmpty ? "命令退出码 \(proc.terminationStatus)" : Evidence.redact(String(errText.prefix(400))))
        }
        return data
    }
}
