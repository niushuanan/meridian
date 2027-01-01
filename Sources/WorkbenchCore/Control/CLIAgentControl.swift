import Foundation
import Instrument

// Native CLI controller for Claude Code, DeepSeek Harness (DSH), OpenCode, and custom dispatchCommand agents.
package struct CLIAgentControl: Sendable {
    package let profile: URL
    package init(profile: URL) { self.profile = profile }

    package func executable(for agent: AgentProfile) -> URL? {
        if let custom = agent.dispatchCommand.first { return ConfigDetect(profile: profile).executable(custom) }
        let name: String
        switch agent.adapter {
        case .claudeCode: name = "claude"
        case .dsh: name = "dsh"
        case .openCode: name = "opencode"
        default: name = agent.id
        }
        return ConfigDetect(profile: profile).executable(name)
    }

    package func dispatch(for agent: AgentProfile, req: ControlRequest, isNew: Bool) async throws -> sending [String: Any] {
        let prompt = formatPrompt(req)
        guard !prompt.isEmpty else { throw Problem("请提供要发送的消息内容。") }
        let cwd = req.workspace.isEmpty ? FileManager.default.currentDirectoryPath : ConfigDetect.expand(req.workspace, profile: profile)
        if !agent.dispatchCommand.isEmpty {
            return try await runCustomDispatch(agent, req: req, prompt: prompt, cwd: cwd, isNew: isNew)
        }
        guard let bin = executable(for: agent) else {
            throw Problem("未找到 \(agent.name) 可执行文件，请先安装或配置派发命令。")
        }
        switch agent.adapter {
        case .claudeCode: return try runClaude(bin, agent: agent, req: req, prompt: prompt, cwd: cwd, isNew: isNew)
        case .dsh: return try runDSH(bin, agent: agent, req: req, prompt: prompt, cwd: cwd, isNew: isNew)
        case .openCode: return try runOpenCode(bin, agent: agent, req: req, prompt: prompt, cwd: cwd, isNew: isNew)
        default: throw Problem("\(agent.name) 未配置派发命令，请先在设置中配置 dispatchCommand。")
        }
    }

    private func runClaude(
        _ bin: URL, agent: AgentProfile, req: ControlRequest, prompt: String, cwd: String, isNew: Bool
    ) throws -> sending [String: Any] {
        var args = ["-p", "--output-format", "json", "--permission-mode", req.mode == .plan ? "plan" : "acceptEdits"]
        if !isNew {
            guard !req.session.isEmpty else { throw Problem("请提供 Claude Code 会话 ID。") }
            args += ["--resume", req.session]
        }
        if !req.model.isEmpty { args += ["--model", req.model] }
        if !req.effort.isEmpty { args += ["--effort", req.effort] }
        args.append(prompt)
        let data = try exec(bin, args: args, stdin: nil, cwd: cwd, timeout: 180)
        let row = lastJSONObject(in: data) ?? [:]
        let sid = [row.text("session_id"), row.text("sessionId"), req.session].first { !$0.isEmpty } ?? ""
        let reply = [row.text("result"), row.text("text"),
                     String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)].first { !$0.isEmpty } ?? ""
        return [
            "ok": true, "client": agent.id, "session": sid, "workspace": cwd,
            "via": "claude_cli", "delivered": "completed", "reply": Evidence.redact(String(reply.prefix(4000)))
        ]
    }

    private func runDSH(
        _ bin: URL, agent: AgentProfile, req: ControlRequest, prompt: String, cwd: String, isNew: Bool
    ) throws -> sending [String: Any] {
        var args = ["--profile", "headless", "--json"]
        if !isNew {
            guard !req.session.isEmpty else { throw Problem("请提供 DSH 会话 ID。") }
            args += ["--session-id", req.session]
        }
        args.append("-")
        let data = try exec(bin, args: args, stdin: Data(prompt.utf8), cwd: cwd, timeout: 180)
        var sid = req.session, reply = ""
        for line in data.split(separator: 10) {
            guard let row = object(Data(line)) else { continue }
            for key in ["sessionId", "session_id"] where !row.text(key).isEmpty { sid = row.text(key) }
            for key in ["finalMessage", "message", "text", "content", "result"] where !row.text(key).isEmpty {
                reply = row.text(key)
            }
        }
        if reply.isEmpty { reply = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
        return [
            "ok": true, "client": agent.id, "session": sid, "workspace": cwd,
            "via": "dsh_headless", "delivered": "completed", "reply": Evidence.redact(String(reply.prefix(4000)))
        ]
    }

    private func runOpenCode(
        _ bin: URL, agent: AgentProfile, req: ControlRequest, prompt: String, cwd: String, isNew: Bool
    ) throws -> sending [String: Any] {
        var args = ["run", "--format", "json"]
        if !isNew {
            guard !req.session.isEmpty else { throw Problem("请提供 OpenCode 会话 ID。") }
            args += ["--session", req.session]
        }
        if !req.model.isEmpty { args += ["--model", req.model] }
        args.append(prompt)
        let data = try exec(bin, args: args, stdin: nil, cwd: cwd, timeout: 180)
        let row = lastJSONObject(in: data) ?? [:]
        let sid = [row.text("sessionID"), row.text("sessionId"), row.text("session_id"), req.session].first { !$0.isEmpty } ?? ""
        let reply = [row.text("text"), row.text("result"),
                     String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)].first { !$0.isEmpty } ?? ""
        return [
            "ok": true, "client": agent.id, "session": sid, "workspace": cwd,
            "via": "opencode_cli", "delivered": "completed", "reply": Evidence.redact(String(reply.prefix(4000)))
        ]
    }

    private func runCustomDispatch(
        _ agent: AgentProfile, req: ControlRequest, prompt: String, cwd: String, isNew: Bool
    ) async throws -> sending [String: Any] {
        let payload: [String: Any] = [
            "action": isNew ? "new" : "send", "workspace": cwd,
            "conversationId": isNew ? "" : req.session, "title": req.title,
            "mode": req.mode.rawValue, "prompt": prompt, "attachments": req.images.map { ["path": $0] }
        ]
        let bytes = try JSONSerialization.data(withJSONObject: payload)
        let out = try await LocalCommand.run(agent.dispatchCommand, input: bytes, profile: profile,
                                             directory: URL(fileURLWithPath: cwd, isDirectory: true))
        guard let row = object(out), row["ok"] as? Bool == true else {
            throw Problem("\(agent.name) 派发命令未确认投递结果。")
        }
        return [
            "ok": true, "client": agent.id, "session": row.text("conversationId"),
            "workspace": cwd, "via": "dispatch_command", "delivered": "started_immediately"
        ]
    }

    private func lastJSONObject(in data: Data) -> [String: Any]? {
        if let direct = object(data) { return direct }
        for line in data.split(separator: 10).reversed() {
            if let row = object(Data(line)) { return row }
        }
        return nil
    }

    private func formatPrompt(_ req: ControlRequest) -> String {
        let base = req.message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return "" }
        var out = req.mode == .plan ? "[仅规划模式 · 只读不修改代码]\n\n" + base : base
        let missing = req.images.filter { !out.contains($0) }
        if !missing.isEmpty { out += "\n\n附带图片：\n" + missing.map { "- \($0)" }.joined(separator: "\n") }
        return out
    }

    func exec(_ bin: URL, args: [String], stdin: Data?, cwd: String, timeout: Double) throws -> Data {
        let proc = Process(), out = Pipe(), err = Pipe()
        proc.executableURL = bin
        proc.arguments = args
        if FileManager.default.fileExists(atPath: cwd) { proc.currentDirectoryURL = URL(fileURLWithPath: cwd, isDirectory: true) }
        if let stdin {
            let input = Pipe()
            proc.standardInput = input
            proc.standardOutput = out
            proc.standardError = err
            try proc.run()
            let writer = input.fileHandleForWriting
            _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
            try? writer.write(contentsOf: stdin)
            try? writer.close()
        } else {
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = out
            proc.standardError = err
            try proc.run()
        }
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
