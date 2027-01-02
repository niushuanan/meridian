import Foundation
import Synchronization
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testCoordinatorBrain() async throws {
        try checkPromptAndCompactionUnits()
        try await checkEnginePrefixAndRollover()
        try await checkParallelDispatchAndUnblockedDone()
        try checkCoordinatorMCP()
        print("PASS CoordinatorBrain · prefix freeze, envelope strip, async compaction/rollover/L_hard, parallel dispatch, unblocked work done & 14-tool MCP")
    }

    private func checkPromptAndCompactionUnits() throws {
        try require(CoordinatorPrompt.systemPrompt.utf8.count < 2048, "Frozen system prompt exceeds 2 KB")
        equal(CoordinatorPrompt.stripStateEnvelope("<meridian-state a=\"1\">\nfoo\n</meridian-state>\n真实回复"), "真实回复")
        let tasks = (1...12).map { i in
            CoordinatorPrompt.TaskDelta(taskID: "t-\(i)", project: "Meridian", title: "任务\(i)",
                                        state: i == 12 ? .needsYou : (i == 11 ? .blocked : .working),
                                        stageLabel: "开发", progress: 50, summary: "进展", ask: i == 12 ? "拍板？" : "")
        }
        let env = CoordinatorPrompt.deltaEnvelope(
            wakeReasons: ["user", "task_report"], changedTasks: tasks, ledgerDelta: "- [约束] 零描边",
            precheckPointers: [.init(messageID: "m-old", createdLabel: "2027-01-01", role: "history", excerpt: "极光网关参数")]
        )
        equal(env.contains("undelivered=\"2\""), true)
        equal(env.contains("<working-state-delta>"), true)
        equal(env.contains("meridian_chat_read"), true)
        let firstIdx = env.range(of: "[t-12]")!.lowerBound, secondIdx = env.range(of: "[t-11]")!.lowerBound
        try require(firstIdx < secondIdx, "Tasks not ordered needs_you before blocked")

        let longReport = String(repeating: "详细验收输出行ABCD。", count: 900)
        let folded = CoordinatorPrompt.truncateReport(longReport, taskID: "wk-9")
        equal(folded.contains("meridian_work_inspect(id: \"wk-9\")"), true)
        try require(CoordinatorPrompt.estimateTokens(folded) < 2_200, "Folded report too long")

        let bigSummary = "## Goal/Context\n" + String(repeating: "长背景说明内容。", count: 180) + "\n\n## Retrieval Hints\n极光网关, gw-1, v8.0, Access.swift"
        let kept = CoordinatorCompactor.truncateSummaryPreservingHints(bigSummary, maxTokens: 180)
        equal(kept.contains("## Retrieval Hints") && kept.contains("极光网关"), true)

        let rawComp = "## Goal/Context\n完成重构\n\n## Retrieval Hints\nMeridian\n<ledger_delta>\n{\"op\":\"add\",\"kind\":\"constraint\",\"scope\":\"global\",\"text\":\"保持轻量\",\"source_message_id\":\"m-1\"}\n</ledger_delta>"
        let parsed = CoordinatorCompactor.parseCompactionOutput(rawComp)
        equal(parsed.summary.contains("<ledger_delta>"), false)
        equal(parsed.ops.count, 1)
        equal(parsed.ops[0].text, "保持轻量")
    }

    private func checkEnginePrefixAndRollover() async throws {
        let envProfile = Self.scratch.appending(path: "coord-engine-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: envProfile) }
        let root = envProfile.appending(path: "Library/Application Support/BigBrother")
        try FileManager.default.createDirectory(at: envProfile.appending(path: ".local/bin"), withIntermediateDirectories: true)
        let agy = envProfile.appending(path: ".local/bin/agy")
        try Self.mockCoordinatorACP.write(to: agy, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: agy.path)
        let store = ConfigStore(profile: envProfile, root: root)
        try store.update {
            $0.runtime.providers = [ConfigDetect.agy]
            $0.runtime.defaultProvider = ConfigDetect.agy.id
        }
        let budget = CoordinatorCompactor.Budget(contextWindow: 16_000, maxOutput: 2_000, softTokens: 20_000, hardTokens: 80_000, softTurns: 2, hardTurns: 5)
        let bridge = HarnessBridge(home: envProfile, cli: Self.testCLIURL, idleDelay: .seconds(180))
        let engine = CoordinatorEngine(profile: envProfile, root: root, bridge: bridge, compactorBudget: budget)
        let events = Mutex<[String]>([])
        await engine.setListener { ev in
            events.withLock { list in
                switch ev {
                case .textDelta(_, let chunk): list.append("delta:" + chunk)
                case .compacted(let seg): list.append("compacted:" + seg)
                case .turnFinished(let msg): list.append("done:" + msg.id)
                default: break
                }
            }
        }
        let ledger = CoordinatorLedger(root: root), factory = FactoryLedger(root: root)
        await engine.start()
        let r1 = try await engine.sendUserMessage("第一轮：请确认工作台状态")
        equal(r1.text.contains("收到第1轮"), true)
        equal(r1.text.contains("<meridian-state>"), false)
        let seg1 = try ledger.activeSegment()!
        let r2 = try await engine.sendUserMessage("第二轮：继续核对约束与偏好")
        equal(r2.text.contains("收到第2轮"), true)
        equal(try ledger.activeSegment()?.id, seg1.id)

        let deadline = ContinuousClock.now + .seconds(8)
        while await engine.compactor.readySegmentID != seg1.id && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(30))
        }
        equal(await engine.compactor.readySegmentID, seg1.id)
        let r3 = try await engine.sendUserMessage("第三轮：触发归档切换")
        equal(r3.text.contains("收到第3轮"), true)
        let seg2 = try ledger.activeSegment()!
        try require(seg2.id != seg1.id && seg2.parentID == seg1.id, "Async compaction did not roll over segment")
        equal(try ledger.workingStateEntries().contains { $0.text == "摘要沉淀规则" && $0.author == .compactor }, true)

        let logFile = bridge.workspace.appending(path: "acp-events.jsonl")
        let logLines = try String(contentsOf: logFile, encoding: .utf8).split(separator: "\n").compactMap { object(Data($0.utf8)) }
        let coordNews = logLines.filter { $0.text("kind") == "new" && $0.text("role") == "coordinator" }
        let sumNews = logLines.filter { $0.text("kind") == "new" && $0.text("role") == "summarize" }
        equal(coordNews.count, 2)
        equal(coordNews[0].text("prefix"), CoordinatorPrompt.systemPrompt)
        equal(coordNews[1].text("prefix"), CoordinatorPrompt.systemPrompt)
        equal(sumNews.count, 1)
        let prompts = logLines.filter { $0.text("kind") == "prompt" && $0.text("role") == "coordinator" }
        equal(prompts.count, 3)
        equal(prompts[0].text("sid"), prompts[1].text("sid"))
        try require(prompts[2].text("sid") != prompts[0].text("sid") && prompts[2].text("text").contains("<meridian-handoff>"),
                    "Rollover did not open a fresh ACP session with handoff seed")
        let recorded = events.withLock { $0 }
        try require(recorded.contains { $0.hasPrefix("delta:") } && recorded.contains("compacted:\(seg2.id)"), "Missing direct stream or compacted event")

        for i in 1...5 {
            _ = try ledger.appendMessage(.init(segmentID: seg2.id, role: .user, text: "硬上限测试轮 \(i)"))
        }
        let overloaded = try ledger.segment(id: seg2.id)!
        equal(await engine.compactor.exceedsHard(overloaded), true)
        let hardRolled = try await engine.compactor.commitReadyIfAvailable(for: overloaded, ledger: ledger,
                                                                           factory: factory, bridge: bridge, waitOnHard: false)
        try require(hardRolled != nil && hardRolled?.parentID == seg2.id, "L_hard deterministic fallback failed")
        await engine.stop()
    }

    private func checkParallelDispatchAndUnblockedDone() async throws {
        let envProfile = Self.scratch.appending(path: "coord-dispatch-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: envProfile) }
        let root = envProfile.appending(path: "Library/Application Support/BigBrother")
        let projA = envProfile.appending(path: "Alpha"), projB = envProfile.appending(path: "Beta")
        let binDir = envProfile.appending(path: "bin"), capDir = envProfile.appending(path: "captured")
        for dir in [projA, projB, binDir, capDir] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        func makeStub(_ name: String, cid: String) throws -> URL {
            let script = binDir.appending(path: name)
            let body = "#!/bin/sh\ncat > \"\(capDir.appending(path: name + ".txt").path)\"\nprintf '{\"ok\":true,\"conversationId\":\"\(cid)\"}'\n"
            try body.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            return script
        }
        let stubA = try makeStub("agent-a", cid: "conv-a"), stubB = try makeStub("agent-b", cid: "conv-b")
        let store = ConfigStore(profile: envProfile, root: root)
        try store.update {
            $0.projects = [.init(id: "alpha", name: "Alpha"), .init(id: "beta", name: "Beta")]
            $0.workspaces = [.init(id: "wa", path: projA.path, projectID: "alpha"), .init(id: "wb", path: projB.path, projectID: "beta")]
            $0.agents = [
                .init(id: "writer-a", name: "写手A", adapter: .cli, dispatchCommand: [stubA.path]),
                .init(id: "writer-b", name: "写手B", adapter: .cli, dispatchCommand: [stubB.path])
            ]
        }
        let ledger = CoordinatorLedger(root: root)
        _ = try ledger.addWorkingState(.init(kind: .constraint, scope: "project:Alpha", text: "Alpha 必须保留零描边样式", author: .user))
        _ = try ledger.addWorkingState(.init(kind: .constraint, scope: "global", text: "全局约束：输出中文验收结论", author: .user))
        _ = try ledger.addWorkingState(.init(kind: .constraint, scope: "project:Beta", text: "Beta 专用规则", author: .user))
        _ = try ledger.addWorkingState(.init(kind: .openQuestion, scope: "project:Alpha", text: "未拍板问题不应下发", author: .user))

        let factory = FactoryLedger(root: root)
        var waiting = WorkUpdate()
        waiting.id = "need-1"; waiting.project = "Alpha"; waiting.title = "等拍板任务"; waiting.client = WorkClient(rawValue: "writer-a")
        waiting.state = .needsYou; waiting.ask = "继续吗？"
        try factory.append(waiting)
        let narrow = CoordinatorDispatcher(profile: envProfile, root: root, maxConcurrent: 1)
        let admitted = try await narrow.dispatch([
            .init(client: "writer-a", folderPath: projA.path, title: "Alpha改动", instruction: "修卡片", userWords: "别加灰框")
        ], ledger: ledger)
        equal(admitted.count, 1); equal(admitted[0].ok, true)

        let dispatcher = CoordinatorDispatcher(profile: envProfile, root: root, maxConcurrent: 6)
        let outcomes = try await dispatcher.dispatch([
            .init(client: "writer-a", folderPath: projA.path, title: "并行A", instruction: "处理A", userWords: "原话A"),
            .init(client: "writer-b", folderPath: projB.path, title: "并行B", instruction: "处理B", userWords: "原话B")
        ], ledger: ledger)
        equal(outcomes.map(\.ok), [true, true])
        let capA = try String(contentsOf: capDir.appending(path: "agent-a.txt"), encoding: .utf8)
        let capB = try String(contentsOf: capDir.appending(path: "agent-b.txt"), encoding: .utf8)
        equal(capA.contains("Alpha 必须保留零描边样式") && capA.contains("原话A") && !capA.contains("Beta 专用规则") && !capA.contains("未拍板问题不应下发"), true)
        equal(capB.contains("Beta 专用规则") && capB.contains("全局约束") && !capB.contains("Alpha 必须保留零描边样式"), true)

        let doneProc = Process(), pipe = Pipe()
        doneProc.executableURL = Self.testCLIURL
        doneProc.arguments = ["work", "done", "--id", outcomes[0].taskId, "--note", "直接交付", "--json"]
        doneProc.currentDirectoryURL = envProfile
        doneProc.environment = ["HOME": envProfile.path, "MERIDIAN_TEST_HOME": envProfile.path,
                                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "TMPDIR": FileManager.default.temporaryDirectory.path + "/"]
        doneProc.standardOutput = pipe; doneProc.standardError = pipe
        try doneProc.run()
        let out = pipe.fileHandleForReading.readDataToEndOfFile()
        doneProc.waitUntilExit()
        try require(doneProc.terminationStatus == 0,
                    "work done failed (\(doneProc.terminationStatus)) id=\(outcomes[0].taskId) out=\(String(decoding: out, as: UTF8.self))")
        equal(object(out)?["ok"] as? Bool, true)
    }

    private func checkCoordinatorMCP() throws {
        typealias Row = [String: Any]
        let mcpHome = Self.scratch.appending(path: "coord-mcp-" + UUID().uuidString)
        let root = mcpHome.appending(path: "Library/Application Support/BigBrother")
        defer { try? FileManager.default.removeItem(at: mcpHome) }
        try FileManager.default.createDirectory(at: mcpHome, withIntermediateDirectories: true)
        let coord = CoordinatorLedger(root: root)
        let seg = try coord.ensureActiveSegment()
        let m1 = try coord.appendMessage(.init(id: "hist-1", segmentID: seg.id, role: .user, text: "极光网关端口约定为 8443", project: "Gateway"))
        let m2 = try coord.appendMessage(.init(id: "hist-2", segmentID: seg.id, role: .assistant, text: "已确认 8443 端口", project: "Gateway"))
        let cur = try coord.appendMessage(.init(id: "cur-turn", segmentID: seg.id, role: .user, text: "极光网关端口是多少？", project: "Gateway"))
        try coord.setMeta("current_turn_message_id", value: cur.id)

        let proc = Process(), input = Pipe(), output = Pipe()
        proc.executableURL = Self.testCLIURL
        proc.arguments = ["mcp", "--coordinator"]
        proc.currentDirectoryURL = mcpHome
        proc.environment = ["HOME": mcpHome.path, "MERIDIAN_TEST_HOME": mcpHome.path, "MERIDIAN_CONTEXT": "coordinator",
                            "PATH": "/usr/bin:/bin", "TMPDIR": FileManager.default.temporaryDirectory.path + "/"]
        proc.standardInput = input; proc.standardOutput = output
        try proc.run()
        defer { if proc.isRunning { proc.terminate() } }
        var seq = 0
        @discardableResult
        func rpc(_ method: String, _ params: Row = [:], notify: Bool = false) throws -> Row {
            var req: Row = ["jsonrpc": "2.0", "method": method, "params": params]
            if !notify { seq += 1; req["id"] = seq }
            try input.fileHandleForWriting.write(contentsOf: JSONSerialization.data(withJSONObject: req) + Data([10]))
            if notify { return [:] }
            var buf = Data()
            repeat {
                let chunk = output.fileHandleForReading.availableData
                guard !chunk.isEmpty else { throw Problem("Coordinator MCP 提前退出。") }
                buf.append(chunk)
            } while buf.last != 10
            guard let res = object(buf), res.number("id") == seq else { throw Problem("Coordinator MCP 响应格式错误。") }
            return res
        }
        func call(_ name: String, _ args: Row = [:]) throws -> Row {
            let res = (try rpc("tools/call", ["name": "meridian_" + name, "arguments": args])["result"] as? Row) ?? [:]
            guard let data = res["structuredContent"] as? Row, res["isError"] == nil else { throw Problem("Coordinator MCP \(name) 失败: \(res)") }
            return data
        }
        _ = try rpc("initialize", ["protocolVersion": "2025-06-18", "capabilities": Row()])
        try rpc("notifications/initialized", notify: true)
        let tools = ((try rpc("tools/list")["result"] as? Row)?["tools"] as? [Row]) ?? []
        equal(tools.count, 14)
        equal(tools.count { ($0["annotations"] as? Row)?["readOnlyHint"] as? Bool == true }, 12)
        equal(tools.count { ($0["annotations"] as? Row)?["readOnlyHint"] as? Bool == false }, 2)
        let added = try call("state_upsert", ["action": "add", "kind": "constraint", "scope": "global", "text": "MCP写入规则"])
        let entryID = (added["entry"] as? Row)?.text("id") ?? ""
        equal((added["entry"] as? Row)?.text("updated_by"), "front")
        _ = try call("state_upsert", ["action": "close", "target_id": entryID, "close_reason": "withdrawn", "close_note": "已撤销"])
        let hits = (try call("chat_search", ["query": "极光网关"])["hits"] as? [Row]) ?? []
        equal(hits.map { $0.text("message_id") }.contains(m1.id), true)
        equal(hits.map { $0.text("message_id") }.contains(cur.id), false)
        let read = try call("chat_read", ["message_id": m1.id, "around": 1])
        equal(((read["after"] as? [Row])?.first?.text("id")), m2.id)
        equal((read["message"] as? Row)?["text"] == nil, true)
        equal((try call("deliverables")["items"] as? [Row]) != nil, true)
        equal((try call("agent_read", ["action": "list"])["agents"] as? [Row]) != nil, true)
        equal((try call("work_list")["tasks"] as? [Row]) != nil, true)
        try input.fileHandleForWriting.close()
        proc.waitUntilExit()
        equal(proc.terminationStatus, 0)
    }

    private static var testCLIURL: URL {
        let env = ProcessInfo.processInfo.environment
        return URL(fileURLWithPath: env["MERIDIAN_RELEASE_BINARY"] ?? env["MERIDIAN_TEST_BINARY"] ?? "/usr/bin/true")
    }

    private static let mockCoordinatorACP = #"""
    #!/usr/bin/python3 -B
    import json, re, sys
    sessions, seq, turns = {}, 0, 0
    def emit(**f): print(json.dumps(dict(jsonrpc="2.0", **f)), flush=True)
    def ans(i, **r): emit(id=i, result=r)
    def log(row):
        with open("acp-events.jsonl", "a") as out: print(json.dumps(row, ensure_ascii=False), file=out)
    def opts(s):
        v = sessions[s]["v"]
        def c(k, xs): return dict(id=k, currentValue=v[k], options=[dict(value=x, name=x) for x in xs])
        m = c("model", ["gemini-4-neon", "gemini-helium"]); m["options"] = [dict(group="G", options=m["options"])]
        return [m, c("thought_level", ["low", "medium", "high", "xhigh"]), c("mode", ["default", "plan"])]
    for line in sys.stdin:
        req = json.loads(line); m, p, i = req.get("method"), req.get("params", {}), req.get("id")
        if m == "initialize": ans(i, protocolVersion=2, agentInfo=dict(name="agy", version="1.5.30"), agentCapabilities={})
        elif m == "session/new":
            seq += 1; sid = "s" + str(seq)
            srvs = p.get("mcpServers", [])
            role = "summarize" if not srvs else ("coordinator" if srvs[0].get("args") == ["mcp", "--coordinator"] else "other")
            prefix = p.get("_meta", {}).get("antigravity", {}).get("systemPrompt", {}).get("append", "")
            sessions[sid] = dict(role=role, v=dict(model="gemini-4-neon", thought_level="high", mode="plan"))
            log(dict(kind="new", sid=sid, role=role, prefix=prefix))
            ans(i, sessionId=sid, configOptions=opts(sid))
        elif m == "session/set_config_option":
            sessions[p["sessionId"]]["v"][p["configId"]] = p["value"]
            ans(i, configOptions=opts(p["sessionId"]))
        elif m == "session/prompt":
            sid = p["sessionId"]; role = sessions[sid]["role"]; text = p["prompt"][0]["text"]
            log(dict(kind="prompt", sid=sid, role=role, text=text))
            if role == "summarize":
                m_id = (re.findall(r"\[(msg-[^\s\]]+)\s+user\]", text) or ["m-1"])[0]
                body = "## Goal/Context\n主对话验证\n## Decisions\n保持边界\n## Progress/Tasks\n无\n## Open Issues\n无\n## Retrieval Hints\nMeridian\n<ledger_delta>\n" + json.dumps(dict(op="add", kind="constraint", scope="global", text="摘要沉淀规则", source_message_id=m_id), ensure_ascii=False) + "\n</ledger_delta>"
                emit(method="session/update", params=dict(sessionId=sid, update=dict(sessionUpdate="agent_message_chunk", content=dict(type="text", text=body))))
            else:
                turns += 1
                reply = f"<meridian-state>ignore</meridian-state>收到第{turns}轮。"
                emit(method="session/update", params=dict(sessionId=sid, update=dict(sessionUpdate="agent_message_chunk", content=dict(type="text", text=reply))))
            ans(i, stopReason="end_turn")
        elif m == "session/close": sessions.pop(p.get("sessionId"), None); ans(i)
        elif m == "session/cancel": ans(i)
    """#
}
