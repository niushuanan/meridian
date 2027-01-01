import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testAgentControl() async throws {
        let profile = Self.scratch.appending(path: "control-" + UUID().uuidString)
        let workspace = profile.appending(path: "Workspace/demo")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: profile) }

        try await checkCodexSchemeA(profile: profile, workspace: workspace)
        try await checkAntigravityControl(profile: profile, workspace: workspace)
        try await checkCLIAgentsControl(profile: profile, workspace: workspace)
        try checkAgentCLIAndBundledSkill(profile: profile, workspace: workspace)
        print("PASS Control · Codex Scheme A (protocol + AX steer/Row-3), Antigravity, Claude Code, DSH, OpenCode & Skill")
    }

    private func checkCodexSchemeA(profile: URL, workspace: URL) async throws {
        let createdID = UUID().uuidString.lowercased()
        let activeID = UUID().uuidString.lowercased()
        let idleID = UUID().uuidString.lowercased()
        _ = try CodexControlFixture.installCodexCLI(in: profile, newThreadID: createdID)
        let activeLog = try CodexControlFixture.seedThread(
            in: profile, id: activeID, cwd: workspace.path, title: "开发主线", running: true, asyncQuestion: "采用哪个方案？"
        )
        _ = try CodexControlFixture.seedThread(
            in: profile, id: idleID, cwd: workspace.path, title: "空闲复审", running: false
        )
        let desktop = StubCodexDesktop()
        let control = AgentControl(profile: profile, codexDesktop: desktop)

        // New thread uses official app-server + queue.
        let created = try await control.new(ControlRequest(
            client: "codex", workspace: workspace.path, message: "初始化模块",
            model: "gpt-6.3-astra", effort: "xhigh", title: "新模块"
        ))
        equal(created.text("session"), createdID)
        equal(created.text("via"), "codex_app_server_then_queue")
        equal(desktop.opened.contains(createdID), true)

        // Idle thread uses official codex queue directly without AX steer.
        let idleReply = try await control.send(ControlRequest(
            client: "codex", session: idleID, message: "继续跑测试", delivery: .steer
        ))
        equal(idleReply.text("delivered"), "started_immediately")
        equal(idleReply.text("via"), "desktop_queue")
        equal(desktop.steerCalls, 0)

        // Running thread with explicit --delivery queue does not click Steer and deduplicates repeats.
        let queued1 = try await control.send(ControlRequest(
            client: "codex", session: activeID, message: "收尾后再补文档", delivery: .queue
        ))
        equal(queued1.text("delivered"), "queued")
        equal(desktop.steerCalls, 0)
        let queued2 = try await control.send(ControlRequest(
            client: "codex", session: activeID, message: "收尾后再补文档", delivery: .queue
        ))
        equal(queued2.text("delivered"), "already_queued")

        // Running thread with default steer triggers AX clickSteer and confirms rollout ingestion.
        desktop.onSteer = { _, _ in try? CodexControlFixture.appendUserMessage(to: activeLog, text: "先修核心报错") }
        let steered = try await control.send(ControlRequest(
            client: "codex", session: activeID, message: "先修核心报错", delivery: .steer
        ))
        equal(steered.text("delivered"), "steered")
        equal(steered["autoClickedSteer"] as? Bool, true)
        equal(steered["verified_in_rollout"] as? Bool, true)
        equal(desktop.steerCalls, 1)

        // Standalone steer promotes queued items.
        let promoted = try await control.steer(ControlRequest(client: "codex", session: activeID, allQueued: true))
        equal(promoted.text("via"), "desktop_ax_steer_queued")
        equal(desktop.steerCalls, 2)

        // Accessibility denied degrades cleanly to queued_fallback with guidance.
        desktop.onSteer = nil
        desktop.steerOutcome = CodexAXOutcome(ok: false, code: "ACCESSIBILITY_DENIED", error: "请在系统设置授权辅助功能")
        let fallback = try await control.send(ControlRequest(
            client: "codex", session: activeID, message: "权限受限测试", delivery: .steer
        ))
        equal(fallback.text("delivered"), "queued_fallback")
        equal(fallback["queued_in_ui"] as? Bool, true)
        equal(fallback.text("code"), "ACCESSIBILITY_DENIED")

        // Question detection + Layer 1 AX Row-3 custom freeform answer.
        let qs = try control.questions(client: "codex", session: activeID, project: "")
        equal(qs.number("totalPendingQuestions"), 1)
        desktop.onAnswer = { _, answers in
            if let first = answers.first { try? CodexControlFixture.appendUserMessage(to: activeLog, text: first) }
        }
        let answered1 = try control.answer(ControlRequest(client: "codex", session: activeID, message: "直接走方案 A"))
        equal(answered1.text("via"), "desktop_ax_question_row3")
        equal(answered1["verified_in_rollout"] as? Bool, true)
        equal(desktop.answerCalls, 1)

        // Layer 2 fallback: when Row-3 is unavailable, format official reply tag + queue + AX Steer.
        desktop.answerOutcome = CodexAXOutcome(ok: false, code: "QUESTION_INPUT_NOT_FOUND", error: "卡片收起")
        desktop.steerOutcome = CodexAXOutcome(ok: true, clickedLabel: "引导", clickedCount: 1, remainingQueued: 0)
        desktop.onSteer = { _, _ in
            let tag = "\(CodexState.replyStart)\n[{\"questionItemId\":\"[\\\"request_user_input_async\\\",\\\"call-q1\\\",0]\",\"answer\":\"走协议兜底\"}]\n\(CodexState.replyEnd)"
            try? CodexControlFixture.appendUserMessage(to: activeLog, text: tag)
        }
        let answered2 = try control.answer(ControlRequest(client: "codex", session: activeID, message: "走协议兜底"))
        equal(answered2.text("via"), "protocol_queue_then_ax_steer")
        equal(answered2["autoClickedSteer"] as? Bool, true)
        equal(answered2["verified_in_rollout"] as? Bool, true)
        equal(try control.questions(client: "codex", session: activeID, project: "").number("totalPendingQuestions"), 0)
    }

    private func checkAntigravityControl(profile: URL, workspace: URL) async throws {
        let control = AgentControl(profile: profile)
        let cid1 = UUID().uuidString.lowercased()
        let cid2 = UUID().uuidString.lowercased()
        let apiDir = profile.appending(path: ".gemini/antigravity/bin")
        try FileManager.default.createDirectory(at: apiDir, withIntermediateDirectories: true)
        let api = apiDir.appending(path: "agentapi")
        let apiScript = """
        #!/usr/bin/python3
        import json, sys
        args = sys.argv[1:]
        if args and args[0] == "new-conversation":
            print(json.dumps({"conversationId": "\(cid1)"}))
        elif args and args[0] == "send-message":
            print(json.dumps({"ok": True}))
        """
        try Data(apiScript.utf8).write(to: api)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: api.path)

        let agNew = try await control.new(ControlRequest(client: "ag", workspace: workspace.path, message: "做调研"))
        equal(agNew.text("via"), "antigravity_agentapi")
        equal(agNew.text("session"), cid1)
        let agSend = try await control.send(ControlRequest(
            client: "antigravity", workspace: workspace.path, session: cid1, message: "补一份对比"
        ))
        equal(agSend.text("via"), "antigravity_agentapi")

        // Remove agentapi -> seamlessly falls back to official headless `agy` CLI.
        try FileManager.default.removeItem(at: api)
        let agy = profile.appending(path: ".local/bin/agy")
        try Data("""
        #!/usr/bin/python3
        import json, sys
        print(json.dumps({"conversation_id": "\(cid2)", "result": "agy ok:" + sys.argv[-1]}))
        """.utf8).write(to: agy)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: agy.path)
        let cliNew = try await control.new(ControlRequest(client: "agy", workspace: workspace.path, message: "离线执行"))
        equal(cliNew.text("via"), "agy_cli")
        equal(cliNew.text("session"), cid2)
        precondition(cliNew.text("reply").contains("agy ok:离线执行"))
    }

    private func checkCLIAgentsControl(profile: URL, workspace: URL) async throws {
        let bin = profile.appending(path: ".local/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try writeStub(bin.appending(path: "claude"), """
        #!/usr/bin/python3
        import json, sys
        args = sys.argv[1:]
        sid = args[args.index("--resume") + 1] if "--resume" in args else "cc-session-1"
        print(json.dumps({"session_id": sid, "result": "claude:" + args[-1]}))
        """)
        try writeStub(bin.appending(path: "dsh"), """
        #!/usr/bin/python3
        import json, sys
        args = sys.argv[1:]
        body = sys.stdin.read().strip()
        sid = args[args.index("--session-id") + 1] if "--session-id" in args else "dsh-session-1"
        print(json.dumps({"type": "result", "sessionId": sid, "finalMessage": "dsh:" + body}))
        """)
        try writeStub(bin.appending(path: "opencode"), """
        #!/usr/bin/python3
        import json, sys
        args = sys.argv[1:]
        sid = args[args.index("--session") + 1] if "--session" in args else "oc-session-1"
        print(json.dumps({"sessionID": sid, "text": "oc:" + args[-1]}))
        """)
        let customExe = bin.appending(path: "custom-agent")
        try writeStub(customExe, """
        #!/usr/bin/python3
        import json, sys
        req = json.loads(sys.stdin.read())
        print(json.dumps({"ok": True, "conversationId": req.get("conversationId") or "custom-1"}))
        """)
        try ConfigStore(profile: profile).update {
            $0.agents.append(AgentProfile(id: "custom", name: "自定义", adapter: .custom, dispatchCommand: [customExe.path]))
        }

        let control = AgentControl(profile: profile)
        let ccNew = try await control.new(ControlRequest(client: "cc", workspace: workspace.path, message: "审代码", mode: .plan))
        equal(ccNew.text("session"), "cc-session-1")
        equal(ccNew.text("via"), "claude_cli")
        let ccSend = try await control.send(ControlRequest(client: "claude", workspace: workspace.path, session: "cc-session-1", message: "继续"))
        equal(ccSend.text("session"), "cc-session-1")

        let dshNew = try await control.new(ControlRequest(client: "dsh", workspace: workspace.path, message: "跑单测"))
        equal(dshNew.text("session"), "dsh-session-1")
        equal(dshNew.text("via"), "dsh_headless")
        let dshSend = try await control.send(ControlRequest(client: "dsh", workspace: workspace.path, session: "dsh-session-1", message: "看结果"))
        equal(dshSend.text("reply"), "dsh:看结果")

        let ocNew = try await control.new(ControlRequest(client: "opencode", workspace: workspace.path, message: "查日志"))
        equal(ocNew.text("session"), "oc-session-1")
        equal(ocNew.text("via"), "opencode_cli")

        let customNew = try await control.new(ControlRequest(client: "custom", workspace: workspace.path, message: "干活"))
        equal(customNew.text("session"), "custom-1")
        equal(customNew.text("via"), "dispatch_command")

        // Claude Code & DSH session discovery + lock-based running detection + transcript read.
        let ccDir = profile.appending(path: ".claude/projects/demo")
        try FileManager.default.createDirectory(at: ccDir, withIntermediateDirectories: true)
        let ccFile = ccDir.appending(path: "cc-session-1.jsonl")
        try Data("""
        {"type":"user","cwd":"\(workspace.path)","message":{"role":"user","content":"重构模块"}}
        {"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"已完成重构"}]}}
        """.utf8).write(to: ccFile)
        equal((try control.sessions(client: "claude-code", project: "demo", limit: 5)["count"] as? Int), 1)
        equal((try control.read(client: "claude-code", session: "cc-session-1", limit: 5, all: false)["totalMessages"] as? Int), 2)

        let dshDir = profile.appending(path: ".dsh/sessions/demo/dsh-session-1")
        try FileManager.default.createDirectory(at: dshDir, withIntermediateDirectories: true)
        let dshLock = dshDir.appending(path: "session.lock")
        try Data("1".utf8).write(to: dshLock)
        try Data("""
        {"role":"user","content":"排查日志"}
        {"role":"assistant","content":"定位完成"}
        """.utf8).write(to: dshDir.appending(path: "session.v4.jsonl"))
        let fd = open(dshLock.path, O_RDWR)
        precondition(fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) == 0)
        defer { flock(fd, LOCK_UN); close(fd) }
        equal(try control.status(client: "dsh", session: "dsh-session-1").text("status"), "running")
        equal((try control.read(client: "dsh", session: "dsh-session-1", limit: 5, all: false)["totalMessages"] as? Int), 2)
    }

    private func checkAgentCLIAndBundledSkill(profile: URL, workspace: URL) throws {
        let envMap = ProcessInfo.processInfo.environment
        guard let binary = envMap["MERIDIAN_RELEASE_BINARY"] ?? envMap["MERIDIAN_TEST_BINARY"], !binary.isEmpty else { return }
        func run(_ args: [String]) throws -> [String: Any] {
            let proc = Process(), out = Pipe()
            proc.executableURL = URL(fileURLWithPath: binary)
            proc.arguments = args
            proc.currentDirectoryURL = profile
            proc.environment = [
                "MERIDIAN_TEST_HOME": profile.path,
                "HOME": profile.path,
                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                "TMPDIR": FileManager.default.temporaryDirectory.path + "/",
                "MERIDIAN_DISABLE_AX": "1"
            ]
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = out
            proc.standardError = out
            try proc.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0, let parsed = object(data) else {
                throw Problem("CLI 失败(\(args.joined(separator: " "))): \(String(decoding: data, as: UTF8.self))")
            }
            return parsed
        }
        let listed = try run(["agent", "list", "--json"])
        let agents = (listed["data"] as? [String: Any])?["agents"] as? [[String: Any]] ?? []
        precondition(agents.contains { $0.text("id") == "codex" && $0["ready"] as? Bool == true })
        precondition(agents.contains { $0.text("id") == "dsh" && $0["ready"] as? Bool == true })

        let dshRes = try run(["agent", "new", "--client", "dsh", "--workspace", workspace.path, "--message", "CLI巡检", "--json"])
        equal((dshRes["data"] as? [String: Any])?.text("reply"), "dsh:CLI巡检")

        // Bundled Skill installation must automatically carry references/client-control.md.
        _ = try run(["skill", "install", "--target", "all", "--json"])
        let checked = try run(["skill", "check", "--target", "all", "--json"])
        let data = checked["data"] as? [String: Any] ?? [:]
        equal(data["duplicate"] as? Bool, false)
        equal(data["codex"] as? Bool, true)
        equal(data["antigravity"] as? Bool, true)
        precondition(profile.appending(path: ".codex/skills/meridian/references/client-control.md").exists)
        precondition(profile.appending(path: ".gemini/config/skills/meridian/references/client-control.md").exists)
    }

    private func writeStub(_ url: URL, _ body: String) throws {
        try Data(body.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }
}
