import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    @MainActor func waitForApproval(_ condition: () -> Bool) async throws {
        let until = ContinuousClock.now + .seconds(6)
        while !condition() {
            try require(ContinuousClock.now < until, "没有收到预期的审批状态")
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @MainActor func testApprovals() async throws {
        let suffix = " --force-with-lease --delete | cat /tmp/target"
        let value = "git push " + String(repeating: "part/", count: 30) + "\u{200b}" + String(repeating: "more/", count: 30) + suffix
        let text = ApprovalText(value)
        equal(text.preview.hasPrefix("git push "), true)
        equal(text.preview.hasSuffix(suffix), true)
        equal(text.preview.contains(" … "), true)
        equal(text.full, value.replacingOccurrences(of: "\u{200b}", with: "⟦U+200B⟧"))
        equal(text.warning, "U+200B 隐藏字符")
        let path = ApprovalText("cp -p " + String(repeating: "source ", count: 11) +
                                String(repeating: "path/", count: 60) + "output --force")
        equal(path.preview.count < 115 && path.preview.hasSuffix("output --force"), true)
        let hidden = ApprovalText("x\u{200c}\u{200d}\u{2060}\u{202e}\u{2066}\u{2069}\u{7f}")
        equal(hidden.full, "x⟦U+200C⟧⟦U+200D⟧⟦U+2060⟧⟦U+202E⟧⟦U+2066⟧⟦U+2069⟧⟦U+007F⟧")
        let profile = Self.scratch.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: profile) }
        _ = try AgentFixture.install(at: profile)
        let center = ApprovalCenter(profile: profile, root: nil)
        let client = center.client!
        let session = try await client.open()
        try await checkPendingDecisions(center, client, session.id)
        func ask(_ text: String) -> Task<Void, Error> {
            Task { try await center.prompt(session.id, text, source: "Antigravity", access: .confirm) { _ in } }
        }
        let flow = ask("连续审批")
        try await waitForApproval { center.items.count == 2 }
        let ids = center.items.map(\.id)
        equal(center.items[0].directory?.full, "/Projects/Meridian")
        equal(center.decide(ids[0], .reject), true)
        equal(center.decide(ids[0], .once), false)
        try await Task.sleep(for: .milliseconds(100))
        equal(center.items.map(\.status), [.sending, .pending])
        try Data().write(to: client.workspace.appending(path: "continue"))
        try await waitForApproval { center.items[0].status == .rejected }
        equal(center.items.map(\.id), ids)
        equal(center.decide(ids[1], .once), true)
        try await flow.value
        equal(center.items.map(\.status), [.rejected, .approved])
        center.clear(center.items)
        equal(center.items.isEmpty, true)
        let dying = ask("投递失败")
        try await waitForApproval { !center.items.isEmpty }
        equal(center.decide(center.items[0].id, .once), true)
        do { try await dying.value; throw Problem("进程已退出却仍有成功回执") }
        catch { guard case .failed = center.items[0].status else { throw error } }
        await client.shutdown()
        print("PASS Approval center · visible controls, tail, receipt before completion, stable order, failure on disconnect")
        try await checkApprovalWorker(profile)
    }

    @MainActor private func checkPendingDecisions(_ center: ApprovalCenter, _ client: HarnessBridge, _ id: String) async throws {
        var text = "", pendingDuringProgress = false
        func prompt(_ question: String) -> Task<Void, Error> {
            text = ""
            pendingDuringProgress = false
            return Task {
                try await center.prompt(id, question, source: "Antigravity", access: .confirm) { event in
                    if case .text(let value) = event { text = value }
                    if case .tool(let call) = event, call.status == "in_progress" {
                        pendingDuringProgress = center.items.first?.status == .pending
                    }
                }
            }
        }
        func stop(_ run: Task<Void, Error>) async throws {
            await client.cancel(id)
            do { try await run.value; throw Problem("取消的会话仍有成功回执") }
            catch is CancellationError {}
            center.clear(center.items)
        }

        let held = prompt("暂缓回执")
        try await waitForApproval { center.items.first?.status == .pending }
        equal(center.decide(center.items[0].id, .session), true)
        try await waitForApproval { text == "等待确认" }
        equal(center.items[0].status, .sending)
        try await stop(held)
        for question in ["回执前失败", "再次申请同类工具"] {
            let again = prompt(question)
            try await waitForApproval { !center.items.isEmpty || !text.isEmpty }
            try require(center.items.first?.status == .pending, "取消或失败后，下一轮仍自动放行")
            equal(center.decide(center.items[0].id, .session), true)
            try await again.value
            center.clear(center.items)
        }
        let granted = prompt("确认后复用")
        try await waitForApproval { !center.items.isEmpty || !text.isEmpty }
        try require(center.items.isEmpty && text == "ok", "已确认的会话授权没有生效")
        try await granted.value

        let expired = prompt("工具已取消")
        try await waitForApproval { text == "已取消工具" }
        try require(pendingDuringProgress, "工具进度通知误清理了待审批请求")
        guard case .failed = center.items.first?.status else { throw Problem("ACP 工具已取消，仍可审批") }
        equal(center.decide(center.items[0].id, .once), false)
        try await stop(expired)
        print("PASS ACP approval · session grant only after confirmation, cancelled tool expires before turn end")
    }

    func approvalWorker(_ runner: CollaborationRunner, task: String, agent: String) throws -> (Execution, Task<Data, Error>) {
        let profile = runner.profile
        let binary = ProcessInfo.processInfo.environment["MERIDIAN_TEST_BINARY"]!
        var input = WorkUpdate()
        input.id = task
        input.project = "样例"
        input.title = "核对审批"
        input.workspace = profile.path
        let step = CollabStep(id: "make", agentID: agent, stageID: "code", action: "检查")
        let run = try runner.launch(input, loop: .init(id: "flow", name: "权限", steps: [step]),
                                    brief: agent == "antigravity" ? "测试审批" : "权限回传", key: "approval", access: .confirm)
        let env = ["MERIDIAN_TEST_HOME": profile.path, "HOME": profile.path,
                   "TMPDIR": FileManager.default.temporaryDirectory.path, "PATH": "/usr/bin:/bin"]
        let worker = Task {
            try await LocalCommand.run([binary, "--collaboration-worker"], input: Data((run.scope + "\n").utf8),
                                       profile: profile, directory: profile, environment: env, timeout: .seconds(12))
        }
        return (run, worker)
    }

    @MainActor private func checkApprovalWorker(_ profile: URL) async throws {
        let runner = try managedFixture(profile)
        let center = ApprovalCenter(profile: profile, root: runner.ledger.directory.deletingLastPathComponent())
        center.start()
        defer { center.stop() }
        for task in ["antigravity", "codex", "stopped"] {
            let agent = task == "stopped" ? "codex" : task
            let acp = agent == "antigravity"
            let (run, worker) = try approvalWorker(runner, task: task, agent: agent)
            defer { worker.cancel() }
            if task == "stopped" {
                try await waitForApproval { center.items.first?.status == .pending }
                let id = center.items[0].id
                worker.cancel()
                do {
                    _ = try await worker.value
                    throw Problem("中止的宿主仍返回成功")
                } catch is CancellationError {}
                try await waitForApproval { center.items.first?.status.active == false }
                guard case .failed = center.items[0].status else { throw Problem("宿主退出后未标明失败") }
                equal(center.decide(id, .once), false)
                equal(try runner.ledger.approvals([]).isEmpty, true)
                let jobs = try runner.outbox.recover(taskID: task, rootID: run.id)
                equal(jobs.contains { $0.operation == .approval }, false)
                equal(try runner.outbox.job(id)?.payload, "")
                continue
            }
            for index in 0..<(acp ? 2 : 1) {
                try await waitForApproval { center.items.count > index }
                let request = center.items[index].request
                equal(request.host != getpid(), true)
                equal(request.call.copyText, acp ? "echo 1" : "echo codex")
                equal(try runner.ledger.history(for: agent).last?.state, .working)
                if index == 0 {
                    try checkOwnership(request, ledger: runner.ledger)
                } else {
                    equal(request.turn == center.items[0].request.turn, false)
                    equal(request.wire, center.items[0].request.wire)
                    equal(center.decide(center.items[0].id, .reject), false)
                }
                if !acp {
                    try runner.ledger.orchestrate { db in
                        try db.run("""
                            CREATE TRIGGER refuse_write BEFORE UPDATE OF state ON dispatches
                            WHEN OLD.operation='approval' AND NEW.state='pending'
                            BEGIN SELECT RAISE(ABORT,'审批写入回滚'); END
                            """)
                    }
                    equal(center.decide(request.id, .once), true)
                    try await waitForApproval { center.items[index].status != .sending }
                    try runner.ledger.orchestrate { try $0.run("DROP TRIGGER refuse_write") }
                    try require(center.items[index].status == .pending, "审批写入回滚后仍无法重试")
                    equal(center.items[index].statusText, "写入失败，请重试")
                    equal(center.items[index].writeIssue?.contains("审批写入回滚"), true)
                    equal(center.items[index].decision, nil)
                    equal(try runner.outbox.job(request.id)?.state, .awaiting)
                }
                equal(center.decide(request.id, acp ? .once : .reject), true)
                equal(center.decide(request.id, .once), false)
                try await waitForApproval { !center.items[index].status.active }
                equal(center.items[index].status, acp ? .approved : .rejected)
                equal(center.items[index].writeIssue, nil)
            }
            _ = try await worker.value
            equal(try runner.execution(run.id).status, .completed)
            equal(try runner.ledger.history(for: agent).last?.note, acp ? "完成审批" : "已停止写入")
            equal(try runner.ledger.approvals([]).isEmpty, true)
            center.clear(center.items)
        }
        print("PASS Live approval worker · isolated CLI, ACP and Codex return path, ownership, reused request number, rollback and manual retry, dead worker, no replay")
    }

    private func checkOwnership(_ original: ApprovalRequest, ledger: FactoryLedger) throws {
        let data = try JSONEncoder().encode(original)
        for field in ["session", "execution", "turn", "wire", "process", "host"] {
            var values = object(data)!
            if field == "host" || field == "process" { values[field] = Int32.max }
            else { values[field] = "unrelated" }
            let other = try JSONDecoder().decode(ApprovalRequest.self, from: JSONSerialization.data(withJSONObject: values))
            do {
                try ledger.answer(other, allow: true)
                preconditionFailure("审批归属错误仍放行 \(field)")
            } catch is Problem {}
        }
        equal(try ledger.approvals([]).first?.status, .pending)
    }
}
