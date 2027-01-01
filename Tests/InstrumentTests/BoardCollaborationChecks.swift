import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testBoardCollaboration() async throws {
        let sample = ContextFixture(), path = sample.folder.path
        defer { try? FileManager.default.removeItem(at: sample.profile) }
        try sample.prepare()
        let runner = try managedFixture(sample.profile)
        let scope = RouterScope(folders: [.init(.antigravity, path: path), .init(.codex, path: path)])
        try scope.save(profile: sample.profile)
        let store = ConfigStore(profile: sample.profile)
        try store.update { config in
            config.routing.contextSources = ["antigravity", "codex"]
            config.monitor.dispatchAgentID = "antigravity"
        }
        let board = BoardLedger(root: store.root)
        var input = BoardPinInput()
        input.title = "修复金额"
        input.summary = "原始需求"
        input.route = .init(workspace: path, collab: .init(rawValue: Self.collab.id))
        let pin = try board.add(input)
        let routing = BoardRouting(profile: sample.profile)
        let managed = routing.resolve(pin.route, defaultWorkspace: path)
        if let error = managed.error { throw Problem(error) }
        equal(managed.managed, Self.collab)
        var desktop = pin.route
        desktop.conversationID = sample.ag
        equal(routing.resolve(desktop, defaultWorkspace: path).managed, nil)

        let binary = ProcessInfo.processInfo.environment["MERIDIAN_TEST_BINARY"]!
        let env = ["MERIDIAN_TEST_HOME": sample.profile.path, "HOME": sample.profile.path,
                   "TMPDIR": FileManager.default.temporaryDirectory.path, "PATH": "/usr/bin:/bin"]
        let cmd = [binary, "board", "act", "--id", pin.id, "--json"]
        let dry = try await LocalCommand.run(cmd + ["--dry-run"], input: Data(), profile: sample.profile,
                                             directory: sample.folder, environment: env)
        equal((object(dry)?["data"] as? [String: Any])?.text("mode"), "dry-run")
        equal(try runner.ledger.inspect { _ in true }, nil)
        let profile = sample.profile, directory = sample.folder
        @Sendable func act() async -> Data? {
            // A second invocation may see the processed pin and refuse it before sending.
            try? await LocalCommand.run(cmd, input: Data(), profile: profile, directory: directory,
                                       environment: env, timeout: .seconds(10))
        }
        async let first = act()
        async let second = act()
        let replies = await [first, second].compactMap { $0 }.compactMap { object($0)?["data"] as? [String: Any] }
        guard let receipt = replies.first else { throw Problem("看板命令没有回执。") }
        equal(receipt.text("mode"), "collaboration")
        let task = receipt.text("taskId")
        equal(replies.allSatisfy { $0.text("taskId") == task }, true)
        equal(try runner.ledger.inspect { try $0.executions("parent_execution_id IS NULL", []).map(\.taskID) }, [task])
        let saved = try board.pin(id: pin.id)
        equal(saved?.linkedTaskID, task)
        equal(saved?.conversationID, receipt.text("conversationId"))
        equal(saved?.status, .active)
        let deadline = ContinuousClock.now + .seconds(12)
        var history = try runner.ledger.history(for: task)
        while history.last?.state == .working && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
            history = try runner.ledger.history(for: task)
        }
        guard history.last?.state == .done else { throw Problem("看板托管未完成。" + (history.last?.note ?? "")) }
        equal(history.last?.note, "复审通过")
        equal(history.filter(\.rework).count, 1)
        try await checkRestart(runner, board: board, sample: sample, binary: binary, env: env)
        print("PASS Managed board · dry run, two concurrent commands share one task, native worker survives CLI, retained desktop route, linked provider thread, final result")
    }

    private func checkRestart(_ runner: CollaborationRunner, board: BoardLedger, sample: ContextFixture,
                              binary: String, env: [String: String]) async throws {
        let loop = CollabLoop(id: "resume", name: "恢复协作", steps: [Self.collab.steps[0]])
        let ledger = runner.ledger
        for outcome in ["delivered", "missing", "advance"] {
            var input = BoardPinInput()
            input.title = "恢复订单" + outcome
            input.route = .init(workspace: sample.folder.path, collab: .init(rawValue: loop.id), agentID: "antigravity")
            let pin = try board.add(input)
            var work = WorkUpdate()
            work.id = outcome
            work.project = "门店"
            work.title = input.title
            work.workspace = sample.folder.path
            let brief = outcome == "delivered" ? "等待宿主退出" : "核实后新开"
            let root = try runner.launch(work, loop: loop, brief: brief, key: "board:" + pin.id, access: .confirm)
            let start: DispatchOutbox.Job, original: Execution
            if outcome == "delivered" {
                (start, original) = try await interruptWorker(runner, root, board, pin, binary, env)
            } else {
                start = try runner.outbox.claim(.turns, taskID: outcome)!
                original = try runner.bind(start.executionID, session: "prior-" + outcome)
                let pending = runner.handoff(original)
                _ = try pending.prepare(for: .antigravity)
                if outcome == "advance" {
                    try ledger.orchestrate { try $0.submit(.init(verdict: .pass, summary: "原会话已交付"), for: original) }
                    try runner.turnEnded(start, handoff: pending)
                    _ = try runner.outbox.claim(.turns, taskID: outcome)
                }
                try ledger.orchestrate { db in
                    try db.execute("UPDATE dispatches SET owner=2147483647 WHERE execution_id=? AND state='claimed'", [original.id])
                    try db.execute("UPDATE executions SET host_pid=2147483647 WHERE id=?", [root.id])
                }
                try link(board, pin.id, to: original)
            }
            func act(_ arguments: [String]) async throws -> [String: Any] {
                let command = [binary, "board", "act", "--id", pin.id, "--json"] + arguments
                let reply = try await LocalCommand.run(command, input: Data(), profile: sample.profile, directory: sample.folder,
                                                       environment: env, timeout: .seconds(8))
                return object(reply)?["data"] as? [String: Any] ?? [:]
            }
            let preview = try await act(["--dry-run"])
            equal(preview.text("taskId"), outcome)
            var proof = [String]()
            if outcome != "advance" {
                try require(preview.text("text").contains(start.id), "看板未提供核实原派发的入口")
                equal(try runner.outbox.job(start.id)?.state, .claimed)
                do {
                    _ = try await act([])
                    preconditionFailure("回执未核实时启动了协作进程")
                } catch let error as Problem where error.localizedDescription.contains("退出码 1") {}
                equal(try runner.outbox.job(start.id)?.state, .uncertain)
                proof = ["--dispatch", start.id, "--result", outcome, "--note", "已对照原对话"]
            }
            let receipt = try await act(proof)
            equal(receipt.text("taskId"), outcome)
            equal(receipt.text("mode"), "collaboration")
            let deadline = ContinuousClock.now + .seconds(6)
            while try runner.execution(root.id).status.active && .now < deadline { try await Task.sleep(for: .milliseconds(35)) }
            equal(try runner.execution(root.id).status, .completed)
            let current = try runner.execution(original.id)
            equal(receipt.text("conversationId"), current.sessionID)
            equal(try board.pin(id: pin.id)?.conversationID, current.sessionID)
            equal(current.sessionID != original.sessionID, outcome == "missing")
            equal(try ledger.history(for: outcome).last?.note, outcome == "missing" ? "新会话执行一次" : "原会话已交付")
            equal(try runner.outbox.job(start.id)?.state, .confirmed)
        }
        let events = try String(contentsOf: sample.profile.appending(path: "events"), encoding: .utf8)
        equal(events.split(separator: "\n").filter { $0.hasPrefix("restart ") }.count, 1)
        print("PASS Board recovery · live CLI act, dry inspection, verified delivered or missing, one replay, safe local advance")
    }

    private func link(_ board: BoardLedger, _ id: String, to run: Execution) throws {
        try board.update(id) {
            $0.linkedTaskID = run.taskID
            $0.conversationID = run.sessionID
            $0.route.conversationID = run.sessionID
            $0.status = .active
        }
    }

    private func interruptWorker(_ runner: CollaborationRunner, _ root: Execution, _ board: BoardLedger,
                                 _ pin: BoardPin, _ binary: String, _ env: [String: String]) async throws -> (DispatchOutbox.Job, Execution) {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: binary)
        process.environment = env
        process.arguments = ["--collaboration-worker"]
        process.standardInput = pipe
        let status = try process.runTrackingExit()
        defer { if process.isRunning { process.terminate() } }
        try pipe.fileHandleForWriting.write(contentsOf: Data((root.scope + "\n").utf8))
        try pipe.fileHandleForWriting.close()
        let limit = ContinuousClock.now + .seconds(6)
        let log = runner.profile.appending(path: "events")
        while try !String(contentsOf: log, encoding: .utf8).contains("submitted ") && .now < limit {
            try await Task.sleep(for: .milliseconds(30))
        }
        guard let job = try runner.ledger.inspect({ try DispatchOutbox.interrupted($0, rootID: root.id) }) ?? nil,
              try runner.ledger.inspect({ try $0.result(job.executionID) != nil }) == true else {
            throw Problem("测试宿主尚未收到原会话的结论")
        }
        let run = try await runner.startWorker(root)
        try link(board, pin.id, to: run)
        var snapshot = try BoardSnapshot(pins: [board.pin(id: pin.id)!], runs: [])
        try snapshot.loadRecovery(from: runner.ledger)
        equal(snapshot.entries.first?.recovery, nil)
        equal(try runner.ledger.inspect { try $0.liveHost(run.id) } ?? nil, process.processIdentifier)
        process.terminate()
        for await _ in status { break }
        equal(snapshot.workerExited, true)
        print("PASS Worker liveness · isolated CLI worker reused while alive, exit observed with original result pending")
        return (job, run)
    }
}
