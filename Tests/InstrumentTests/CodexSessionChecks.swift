import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    @MainActor func testCodexSession() async throws {
        let root = Self.scratch.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = try Self.fixtureProgram("codex", Self.appServer, at: root)
        let install = HarnessInstallation(root, workspace: root, scope: "isolated-run")
        let client = CodexSession(install, command: executable.path, effort: "high")
        var configuration = "", chunks = [String](), events = [HarnessCall](), thoughts = [String]()
        var expired: ApprovalRequest?, receipts = [String: Bool]()
        let id = try await client.open(access: .confirm) { event in
            switch event {
            case .configuration(let value): configuration = value.effort
            case .text(let value): chunks.append(value)
            case .thought(let value): thoughts.append(value)
            case .tool(let value): events.append(value)
            case .permission(let request):
                if request.call.id == "withdrawn" { expired = request; return }
                events.append(request.call)
                Task { try await client.answer(request, allow: true) }
            case .receipt(let id, let delivered): receipts[id] = delivered
            }
        }
        equal(configuration, "high")
        equal(try await client.prompt(id, "early"), "早到")
        equal(thoughts, ["准备"])
        equal(try await client.prompt(id, "approval"), "批准一次")
        equal(events.map(\.name), ["run_command", "run_command"])
        equal(events.first?.id, "permit-1")
        equal(events.first?.arguments.text("CommandLine"), "echo 1")
        equal(events.last?.output, "1")
        let held = Task { try await client.prompt(id, "withdraw") }
        try await waitForApproval { chunks.last == "工具已结束" }
        guard let expired, receipts[expired.id] == false else { throw Problem("Codex 工具已结束，审批仍未失效") }
        do {
            try await client.answer(expired, allow: true)
            throw Problem("允许了已结束的 Codex 工具")
        } catch let error as Problem { equal(error.localizedDescription, ApprovalRequest.expired.localizedDescription) }
        try await client.interrupt(id)
        do { _ = try await held.value; throw Problem("中断没有生效") } catch is CancellationError {}
        equal(try await client.open(resuming: "two", access: .verify), "two")
        do {
            _ = try await client.open(resuming: "occupied", access: .verify)
            preconditionFailure("写锁冲突不能抢占会话")
        } catch is CodexSession.ThreadInUse {}
        for command in ["steer", "late", "interrupt"] {
            let running = Task { try await client.prompt(id, command) }
            let deadline = ContinuousClock.now + .seconds(3)
            while chunks.last != command && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
            equal(chunks.last, command)
            if command == "interrupt" {
                try await client.interrupt(id)
                do {
                    _ = try await running.value
                    preconditionFailure("中断没有生效")
                } catch is CancellationError {}
            } else {
                equal(try await client.steer(id, "补充", message: command), command == "late" ? .queueAfterActive : .applied)
                equal(try await running.value, command == "late" ? "late" : "steer完成")
            }
        }
        equal(chunks.filter { $0 == "重新排队" }.count, 1)
        do {
            try await client.prompt(id, "noise")
            preconditionFailure("超出连续杂音上限后仍在等待")
        } catch let error as Problem { equal(error.localizedDescription.contains("100"), true) }
        await client.shutdown()
        print("PASS Codex session · early completion, resume effort, lock, approvals, live steer, queued fallback, interrupt, 100/101 lines")
    }

    static func fixtureProgram(_ name: String, _ source: String, at root: URL) throws -> URL {
        let bin = root.appending(path: ".local/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let file = bin.appending(path: name)
        try source.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        return file
    }

    private static let appServer = #"""
    #!/usr/bin/python3 -B
    import json, sys
    assert sys.argv[1:] == ["app-server"]
    def emit(**data):
        print(json.dumps(data), flush=True)
    def respond(**result):
        emit(id=i, result=result)
    def notice(method, **params):
        emit(method=method, params=dict(threadId="one", **params))
    def delta(value):
        notice("item/agentMessage/delta", itemId="answer", delta=value, turnId=turn)
    def finish(status="completed"):
        notice("turn/completed", turn=dict(id=turn, status=status))
    number, initialized = 0, False
    for row in sys.stdin:
        frame = json.loads(row)
        m, p, i = frame.get("method"), frame.get("params",{}), frame.get("id")
        if m == "initialize":
            assert p["capabilities"]["experimentalApi"]
            for n in range(100): print("startup")
            respond(userAgent="isolated")
        elif m == "initialized":
            initialized = True
        elif m in ("thread/start", "thread/resume"):
            assert initialized and p["config"]["model_reasoning_effort"] == "high"
            assert p["config"]["mcp_servers.meridian"]["env"]["MERIDIAN_EXECUTION"] == "isolated-run"
            assert p["sandbox"] == ("read-only" if m == "thread/resume" else "workspace-write")
            if p.get("threadId") == "occupied":
                emit(id=i, error=dict(code=-32600, message="thread already has an active writer"))
            else:
                respond(thread=dict(id=p.get("threadId","one")))
        elif m == "turn/start":
            assert p["effort"] == "high"
            number += 1
            turn = str(number)
            text = p["input"][0]["text"]
            if text == "noise":
                for n in range(101): print("stray",flush=True)
                continue
            if text == "approval":
                emit(id="stale",method="item/commandExecution/requestApproval",
                     params=dict(threadId="one",turnId="1",itemId="cmd",command="old"))
            notice("turn/started", turn=dict(id=turn))
            if text == "early":
                notice("item/reasoning/summaryTextDelta", delta="准备")
                delta("早到")
                notice("item/completed", item=dict(type="agentMessage",id="answer",text="早到"))
                finish()
            elif text == "approval":
                emit(id="permit",method="item/commandExecution/requestApproval",
                     params=dict(threadId="one",turnId=turn,itemId="cmd",approvalId="permit-1",command="echo 1"))
            elif text == "withdraw":
                emit(id="old",method="item/commandExecution/requestApproval",
                     params=dict(threadId="one",turnId=turn,itemId="withdrawn",command="echo stopped"))
                notice("item/completed", turnId=turn, item=dict(type="commandExecution",id="withdrawn",status="failed"))
                delta("工具已结束")
            elif text == "补充":
                assert p["clientUserMessageId"] == "late"
                delta("重新排队")
                finish()
            else:
                delta(text)
            respond(turn=dict(id=turn))
        elif i == "stale":
            assert frame["error"]["code"] == -32601
        elif i == "permit":
            assert frame["result"]["decision"] == "accept"
            notice("item/completed", item=dict(type="commandExecution",id="cmd",command="echo 1",aggregatedOutput="1"))
            delta("批准一次")
            finish()
        elif m == "turn/steer":
            assert p["expectedTurnId"] == turn and p["input"][0]["text"] == "补充"
            if text == "late":
                finish()
                emit(id=i,error=dict(code=-32600,message="no active turn"))
            else:
                delta("完成")
                respond(turnId=turn)
                finish()
        elif m == "turn/interrupt":
            assert p["turnId"] == turn
            finish("interrupted")
            respond()
        else:
            raise Exception("unexpected call")
    """#
}
