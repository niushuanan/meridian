import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    static let collab = CollabLoop(id: "demo", name: "独立验收", steps: [
        .init(id: "make", agentID: "antigravity", stageID: "code", action: "调整订单"),
        .init(id: "check", agentID: "codex", stageID: "check", action: "核对订单", freshSession: true,
              onRejectStepID: "make", maxReworks: 1)
    ])

    func setupRunner(_ root: URL) throws -> CollaborationRunner {
        var config = WorkbenchConfig()
        config.workflow = .v8
        config.agents = Array(WorkClient.builtins.prefix(2))
        config.collaboration.loops = [Self.collab]
        config.collaboration.defaultLoopID = Self.collab.id
        config.collaboration.mode = .loop
        config.runtime.providers = [ConfigDetect.agy]
        config.runtime.defaultProvider = "antigravity"
        try ConfigStore(profile: root).save(config)
        return CollaborationRunner(profile: root)
    }

    func testCollaboration() async throws {
        let root = Self.scratch.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["agy", "codex"] { _ = try Self.fixtureProgram(name, "#!/bin/sh\nexit 1", at: root) }
        let runner = try setupRunner(root), ledger = runner.ledger
        func start(_ task: String) throws -> Execution {
            var input = WorkUpdate()
            input.id = task
            input.project = "门店"
            input.title = "处理订单"
            input.workspace = root.path
            return try runner.launch(input, loop: Self.collab, brief: "保留订单", key: "once", access: .confirm)
        }
        let pass = ExecutionResult(verdict: .pass, summary: "有驳回字样，实际通过", deliverables: ["订单清单"])
        let reject = ExecutionResult(verdict: .reject, summary: String(repeating: "核对明细。", count: 1_001) + "报告结尾",
                                     deliverables: [root.appending(path: "检查结果.csv").path], rejectionReason: "金额不对")
        let task = "rework"
        let parent = try start(task)
        equal(try start(task).id, parent.id)
        func take(_ op: DispatchOutbox.Operation) throws -> DispatchOutbox.Job {
            let job = try runner.outbox.claim(.turns, taskID: task)!
            equal(job.operation, op)
            return job
        }
        func finish(_ job: DispatchOutbox.Job, _ result: ExecutionResult?) throws {
            if let result {
                try ledger.orchestrate { db in
                    let run = try db.execution(job.executionID)
                    try db.submit(result, for: run)
                    try db.submit(result, for: run)
                }
            }
            try runner.turnEnded(job)
            try runner.advance(take(.advance))
        }
        let make = try take(.start)
        let first = try runner.bind(make.executionID, session: "make")
        do {
            try ledger.orchestrate { try $0.submit(.init(verdict: .reject, summary: "不通过"), for: first) }
            preconditionFailure("驳回缺原因")
        } catch is Problem {}
        try finish(make, nil)
        let correction = try take(.correction)
        equal(correction.executionID, first.id)
        equal(correction.payload.contains("不要重做"), true)
        try finish(correction, pass)
        for i in 1...2 {
            let check = try take(.start)
            let prior = try ledger.inspect { try $0.execution(check.executionID) }!
            equal(prior.sessionID, "")
            equal(prior.privilegeCap, .verify)
            let checkRun = try runner.bind(prior.id, session: "review-\(i)")
            do {
                _ = try runner.delegate(from: checkRun, to: .codex, instruction: "写文件", key: "no", access: .full)
                preconditionFailure("子任务提权")
            } catch let error as Problem { equal(error.localizedDescription.contains("上限"), true) }
            try finish(check, reject)
            if i == 1 {
                let redo = try take(.start)
                equal(try ledger.inspect { try $0.execution(redo.executionID).sessionID }, "make")
                let receiver = try runner.bind(redo.executionID, session: "make")
                let delivery = runner.handoff(receiver)
                let handoff = try delivery.prepare(for: .antigravity, suppliedResult: receiver.requestKey)
                let text = handoff.text + redo.payload
                try require(["reject", "金额不对", "检查结果.csv", "报告结尾"].allSatisfy(text.contains), "长报告漏掉了裁决、原因、路径或正文尾部")
                try ledger.orchestrate(delivery.confirm)
                try finish(redo, pass)
            }
        }
        let history = try ledger.history(for: task)
        equal(history.last?.state, .needsYou)
        equal(history.last?.stage, .ok)
        equal(history.last?.ask.contains("1 次返工上限"), true)
        equal(history.filter(\.rework).count, 2)
        equal(try runner.outbox.claim(.turns, taskID: task)?.id, nil)
        _ = try runner.acquire(start("tree").scope)
        let job = try runner.outbox.claim(.turns, taskID: "tree")!
        let owner = try runner.bind(job.executionID, session: "owner")
        try await testReturnTree(runner, owner: owner, job: job)
        print("PASS Collaboration · correction, clean review, scoped delegation, deterministic verdict, bounded rework and decision")
    }

    private func testReturnTree(_ runner: CollaborationRunner, owner: Execution, job: DispatchOutbox.Job) async throws {
        let ledger = runner.ledger
        let delivery = ResultDelivery(ledger: ledger)
        func take() throws -> DispatchOutbox.Job { try runner.outbox.claim(.turns, taskID: owner.taskID)! }
        func submit(_ id: String) throws {
            try ledger.orchestrate { db in
                try db.submit(.init(verdict: .pass, summary: "成功"), for: db.execution(id))
            }
        }
        func completion(_ id: String) throws -> Execution.Delivery {
            try ledger.inspect { try $0.execution(id).completionDelivery }!
        }
        let call = HarnessCall("spawn", "collabAgentToolCall",
                               input: #"{"tool":"spawnAgent","receiverThreadIds":["agent"],"agentsStates":{"agent":{"status":"running"}}}"#)
        try runner.project(call, parent: owner)
        try runner.project(call, parent: owner)
        let native = try ledger.inspect { try $0.executions("origin='provider_native'", []) }!
        equal(native.count, 1)
        equal(native.first?.scope, "")
        do {
            _ = try runner.delegate(from: native[0], to: .codex, instruction: "查看", key: "no", access: .verify)
            preconditionFailure("接管了原生子任务")
        } catch is Problem {}
        try runner.project(.init("wait", call.name, input: #"{"agentsStates":{"agent":{"status":"completed"}}}"#), parent: owner)
        func delegate(_ key: String, from parent: Execution, wait: Bool = false) throws -> Execution {
            try runner.delegate(from: parent, to: .codex, instruction: "只看金额", key: key, access: .verify, wait: wait)
        }
        let synchronous = try delegate("native:agent", from: owner, wait: true)
        equal(synchronous.origin, .appOwned)
        let syncJob = try take()
        equal(syncJob.payload.contains("保留订单"), false)
        _ = try runner.bind(synchronous.id, session: "sync")
        try submit(synchronous.id)
        try runner.turnEnded(syncJob)
        try runner.advance(take())
        equal(try await delivery.wait(synchronous.id, caller: owner.id, timeout: .seconds(1)).result?.summary, "成功")
        equal(try completion(synchronous.id), .acknowledged)
        let a = try delegate("one", from: owner, wait: true)
        equal(try delegate("one", from: owner).id, a.id)
        let b = try delegate("two", from: owner)
        let first = try take(), second = try take()
        let running = try runner.bind(a.id, session: "a")
        _ = try runner.bind(b.id, session: "b")
        let sub = try delegate("nested", from: running)
        let nested = try take()
        _ = try runner.bind(sub.id, session: "nested")
        let branch = try runner.delegate(from: owner, to: .codex, instruction: "检查门店", key: "independent", access: .confirm)
        let branchJob = try take()
        let middle = try runner.bind(branch.id, session: "intermediate")
        let leaf = try runner.delegate(from: middle, to: .codex, instruction: "核对明细", key: "leaf", access: .confirm)
        let leafJob = try take()
        let last = try runner.bind(leaf.id, session: "last")
        func request(_ run: Execution, _ job: DispatchOutbox.Job) throws -> ApprovalRequest {
            let request = ApprovalRequest(id: UUID().uuidString, execution: run.id, session: run.sessionID,
                                          turn: job.id, wire: "n1", host: getpid(), process: getpid(), call: .init("op", "run_command"))
            try ledger.publish(request)
            return request
        }
        let parentRequest = try request(middle, branchJob)
        let childRequest = try request(last, leafJob)
        _ = try runner.failDelegate(branchJob, cause: "中间执行失败")
        equal(try runner.execution(leaf.id).status, .running)
        equal(try runner.outbox.job(parentRequest.id)?.state, .failed)
        try require(try ledger.approvals([]).map(\.id) == [childRequest.id], "中间委派失败时误清理了下级审批")
        try ledger.answer(childRequest, allow: true)
        let reply = try runner.outbox.claim(.control, taskID: owner.taskID)!
        equal(try ledger.claimedApproval(reply).0, childRequest)
        try ledger.acknowledge(reply.id, execution: leaf.id, delivered: true)
        equal(try runner.outbox.job(childRequest.id)?.state, .confirmed)
        try runner.turnEnded(job)
        try runner.advance(take())
        try runner.turnEnded(first)
        try runner.advance(take())
        let timed = try await delivery.wait(a.id, caller: owner.id, timeout: .milliseconds(5))
        equal(timed.run.status, .waitingForChildren)
        equal(timed.timedOut, true)
        equal(try ledger.inspect { try $0.execution(a.id).completionWake }, .always)
        try submit(b.id)
        try runner.turnEnded(second)
        try runner.advance(take())
        equal(try runner.outbox.claim(.turns, taskID: owner.taskID)?.id, nil)
        try submit(sub.id)
        try runner.turnEnded(nested)
        try runner.advance(take())
        let reference = try take()
        equal(reference.operation, .wake)
        equal(reference.payload.contains(sub.id), true)
        equal(reference.payload.contains("成功"), false)
        _ = try runner.bind(a.id, session: "a")
        try submit(a.id)
        try runner.turnEnded(reference)
        try runner.advance(take())
        equal(try runner.outbox.claim(.turns, taskID: owner.taskID)?.id, nil)
        try submit(leaf.id)
        try runner.turnEnded(leafJob)
        try runner.advance(take())
        guard let batch = try runner.outbox.claim(.turns, taskID: owner.taskID) else {
            throw Problem("中间执行失败后，下级已结束但父执行仍在等待")
        }
        equal(batch.payload.contains(branch.id + " · failed"), true)
        equal(batch.executionID, owner.id)
        equal(batch.payload.contains(a.id) && batch.payload.contains(b.id), true)
        equal(try completion(a.id), .claimed)
        equal(try completion(b.id), .claimed)
        _ = try runner.bind(owner.id, session: "owner")
        try submit(owner.id)
        try runner.turnEnded(batch)
        equal(try completion(a.id), .delivered)
        equal(try completion(b.id), .delivered)
        equal(try completion(sub.id), .delivered)
        try runner.advance(take())
        equal(try take().operation, .start)
        print("PASS Cohort · native projection, nested children, synchronous acknowledgment, timed wake, references and single batch")
    }
}
