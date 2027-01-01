import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    @MainActor func testCollaborationRecovery() async throws {
        let profile = Self.scratch.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: profile) }
        let runner = try managedFixture(profile), ledger = runner.ledger
        let cli = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MERIDIAN_TEST_BINARY"]!)
        func launch(_ task: String, step: CollabStep, brief: String) throws -> Execution {
            var input = WorkUpdate()
            input.id = task
            input.project = "收银"
            input.workspace = profile.path
            input.title = "核对订单"
            var steps = [step]
            if task == "late" {
                steps.append(.init(id: "fresh", agentID: "codex", stageID: "check", action: "独立检查补充要求", freshSession: true))
            }
            return try runner.launch(input, loop: .init(id: "once", name: "核对", steps: steps), brief: brief,
                                     key: "once", access: .verify)
        }
        for delivered in [true, false] {
            let task = delivered ? "accepted" : "missing"
            let root = try launch(task, step: Self.collab.steps[0], brief: "核实后新开")
            let start = try runner.outbox.claim(.turns, taskID: task)!
            let first = try runner.bind(start.executionID, session: "old")
            let handoff = runner.handoff(first)
            _ = try handoff.prepare(for: .antigravity)
            try ledger.orchestrate { db in
                if delivered { try db.submit(.init(verdict: .pass, summary: "已在原处完成"), for: first) }
                try db.execute("UPDATE dispatches SET owner=2147483647 WHERE id=?", [start.id])
            }
            do {
                try await CollaborationHost(runner, cli: cli).run(scope: root.scope)
                preconditionFailure("未核实就重发了")
            } catch let error as Problem { equal(error.localizedDescription.contains("核对"), true) }
            equal(try runner.outbox.job(start.id)?.state, .uncertain)
            equal(try ledger.history(for: task).last?.state, .blocked)
            equal(try handoff.needsNewSession, true)
            equal(profile.appending(path: "events").exists, false)
            try runner.outbox.reconcile(start, delivered: delivered, evidence: delivered ? "原会话已结束" : "接收端查无该请求")
            try await CollaborationHost(runner, cli: cli).run(scope: root.scope)
            equal(try runner.execution(root.id).status, .completed)
            equal(try ledger.history(for: task).last?.note, delivered ? "已在原处完成" : "新会话执行一次")
            equal(try handoff.needsNewSession, !delivered)
            equal(try runner.execution(first.id).sessionID == "old", delivered)
        }
        let logs = profile.appending(path: "events")
        let records = try String(contentsOf: logs, encoding: .utf8).split(separator: "\n")
        equal(records.count, 2)
        equal(records[0].hasPrefix("session/new "), true)

        try RouterScope(folders: [.init(.codex, path: profile.path)]).save(profile: profile)
        let dispatcher = RouterDispatcher(profile: profile, root: ledger.directory.deletingLastPathComponent())
        let preview = RouterAttachment(url: profile.appending(path: "proof.png"), name: "proof.png", mimeType: "image/png", bytes: 1)
        try Data([1]).write(to: preview.url)
        for (key, label) in [("now", "当轮"), ("late", "晚到"), ("resubmit", "晚到补交")] {
            let task = try launch(key, step: Self.collab.steps[1], brief: "等待引导" + label)
            let host = CollaborationHost(runner, cli: cli)
            let processing = Task { try await host.run(scope: task.scope) }
            let deadline = ContinuousClock.now + .seconds(4)
            while try !String(contentsOf: logs, encoding: .utf8).contains("steer-等待引导" + label) && .now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            let latest = try ledger.history(for: key).last!
            if key == "late" {
                try ledger.orchestrate { db in
                    let job = try DispatchOutbox.enqueue(db, db.execution(latest.executionID!), .steer, key: "missing",
                                                         payload: #"{"text":"未送达的要求","images":[]}"#)
                    try db.execute("UPDATE dispatches SET state='failed' WHERE id=?", [job])
                }
            }
            let target = RouterCandidate(client: .codex, folderPath: profile.path,
                                         conversationId: latest.source.conversation, meridianTaskId: key)
            let receipt = try await dispatcher.send(target, prompt: "补充" + label, attachments: [preview], title: "", mode: "execute")
            equal(receipt.queued, true)
            equal(receipt.mode, "collaboration")
            try await processing.value
            let end = try ledger.history(for: key).last!
            if key == "late" {
                equal(end.note, "已按补充要求独立核验")
                equal(end.source.conversation != latest.source.conversation, true)
            } else { equal(end.note, label + "消息已处理") }
            equal(try ledger.inspect { try $0.result(latest.executionID!)?.summary } ?? nil, label + "消息已处理")
            equal(try ledger.inspect { db in
                try db.rows("SELECT count(*) FROM dispatches WHERE execution_id=? AND operation='correction'",
                            [latest.executionID!]) { $0.number(0) }
            }, [key == "resubmit" ? 1 : 0])
            equal(try ledger.inspect { db in
                try db.rows("SELECT receipt FROM dispatches WHERE execution_id=? AND operation='steer' AND state='confirmed'",
                            [latest.executionID!]) { $0.text(0) }
            }, [key == "now" ? "applied" : "queue_after_active"])
            let next = HandoffDelivery(ledger: ledger, profile: profile, task: key, target: .init(.antigravity, "other"))
            equal(try next.prepare(for: .antigravity).text.contains("补充" + label), true)
        }
        print("PASS Fresh review · confirmed addenda and result only, separate session, no tools or undelivered messages")
        print("PASS Managed steer · live writer, original image on fallback, new result or correction, duplicate submission, handoff")

        let waiting = try launch("idle", step: Self.collab.steps[1], brief: "等待子任务期间")
        let handling = Task { try await CollaborationHost(runner, cli: cli).run(scope: waiting.scope) }
        let owner = try ledger.inspect { try $0.executions("parent_execution_id=?", [waiting.id]).first }!!
        let limit = ContinuousClock.now + .seconds(5)
        while try (runner.execution(owner.id).status != .waitingForChildren || !profile.appending(path: "C").exists) && .now < limit {
            try await Task.sleep(for: .milliseconds(20))
        }
        let current = try runner.execution(owner.id)
        equal(current.status, .waitingForChildren)
        let candidate = RouterCandidate(client: .codex, folderPath: profile.path, conversationId: current.sessionID)
        let config = ConfigStore(profile: profile)
        let index = try config.load().agents.firstIndex { $0.client == .codex }!
        try config.update { $0.agents[index].dispatchCommand = ["/usr/bin/false"] }
        do {
            _ = try await dispatcher.send(candidate, prompt: "只出计划", attachments: [], title: "", mode: "plan")
            preconditionFailure("托管线程被桌面通道接管")
        } catch let error as Problem {
            try require(error.localizedDescription.contains("托管"), "计划模式绕开了会话归属检查")
        }
        let queued = try await dispatcher.send(candidate, prompt: "等待时追加", attachments: [preview], title: "", mode: "execute")
        equal(queued.taskID, "idle")
        equal(queued.mode, "collaboration")
        equal(queued.queued, true)
        equal(try runner.outbox.claim(.turns, taskID: "idle")?.id, nil)
        try config.update { $0.agents[index].dispatchCommand = [] }
        try Data().write(to: profile.appending(path: "release"))
        try await handling.value
        equal(try ledger.history(for: "idle").last?.note, "已按追加要求合并")
        equal(try runner.execution(owner.id).sessionID, current.sessionID)
        print("PASS Managed wait · no task hint, plan refused, deferred instruction on original writer, no desktop delivery")

        let retry = try launch("extra", step: Self.collab.steps[1], brief: "核实追加")
        let opening = try runner.outbox.claim(.turns, taskID: retry.taskID)!
        let writer = try runner.bind(opening.executionID, session: "original-writer")
        try ledger.orchestrate { db in
            try db.submit(.init(verdict: .pass, summary: "追加前的结果"), for: writer)
            try DispatchOutbox.enqueue(db, writer, .steer, key: "extra", payload: #"{"text":"补发验收要求","images":[]}"#)
        }
        let lost = try runner.outbox.claim(.turns, taskID: retry.taskID)!
        try runner.turnEnded(opening)
        try runner.unconfirmed(retry, reason: "追加后连接断开")
        try runner.outbox.reconcile(lost, delivered: false, evidence: "原会话查无此消息")
        try await CollaborationHost(runner, cli: cli).run(scope: retry.scope)
        equal(try ledger.history(for: retry.taskID).last?.note, "按补发指令验收")
        print("PASS Restored steering · verified missing follow-up resumes its writer before advancing")

        let root = try launch("stop", step: Self.collab.steps[1], brief: "等待中断")
        let host = CollaborationHost(runner, cli: cli)
        let running = Task { try await host.run(scope: root.scope) }
        let deadline = ContinuousClock.now + .seconds(4)
        while try !String(contentsOf: logs, encoding: .utf8).contains("waiting") && .now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let child = try ledger.inspect { try $0.executions("parent_execution_id=?", [root.id]).first }!!
        try runner.enqueue(child.id, .stop, key: "stop-once")
        try await running.value
        equal(try String(contentsOf: logs, encoding: .utf8).contains("stopped"), true)
        equal(try runner.execution(root.id).status, .cancelled)
        let task = WorkItem(try ledger.history(for: "stop"))
        equal(task?.state, .paused)
        equal(task?.steps.contains { $0.outcome == .active }, false)
        var input = WorkUpdate()
        input.id = "resume"
        input.project = "收银"
        input.workspace = profile.path
        input.title = "查看订单"
        let pair = CollabLoop(id: "resume", name: "分步查证", steps: [
            .init(id: "read", agentID: "codex", stageID: "code", action: "读取订单"),
            .init(id: "check", agentID: "codex", stageID: "check", action: "核对接力")
        ])
        let plan = try runner.launch(input, loop: pair, brief: "同端接力", key: "check", access: .verify)
        try await CollaborationHost(runner, cli: cli).run(scope: plan.scope)
        let handover = try String(contentsOf: logs, encoding: .utf8).split(separator: "\n").suffix(2).map { $0.split(separator: " ") }
        equal(handover.map { String($0[0]) }, ["first", "second"])
        equal(handover[0][1], handover[1][1])
        equal(try ledger.history(for: "resume").last?.note, "同一会话继续")
        print("PASS Sequential Codex · wait for previous writer to exit, resume same session with pinned effort")
        print("PASS Host recovery · no speculative resend, confirm receipt, force fresh session, native stop during pending turn")
    }
}
