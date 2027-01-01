import Foundation
import Instrument

extension BoardDispatcher {
    func collaborate(_ loop: CollabLoop, target: BoardResolvedRoute, task: String, pin: BoardPin, title: String,
                     note: String, brief: String) async throws -> BoardDispatchReceipt {
        let runner = CollaborationRunner(profile: profile)
        let config = try ConfigStore(profile: profile).initialize()
        var update = WorkUpdate()
        update.id = task
        update.title = String(pin.title.prefix(22))
        update.workspace = target.plan.workspace
        update.project = target.projectName
        update.stage = config.workflow.entry
        update.media = pin.media
        update.note = note.isEmpty ? "从监控看板发起协作" : note
        // Reserve the task before starting a provider. A second click cannot allocate a second task.
        let board = BoardLedger(root: root)
        try board.update(pin.id) { current in
            guard current.status == .unread, !current.awaitingReceipt,
                  current.linkedTaskID.isEmpty || current.linkedTaskID == task else {
                throw Problem("这条发现已经派发，请刷新看板查看进度。")
            }
            current.linkedTaskID = task
        }
        let rootRun: Execution, first: Execution
        do {
            rootRun = try runner.launch(update, loop: loop, brief: brief, key: "board:" + pin.id, access: .confirm)
            first = try await runner.startWorker(rootRun)
        } catch {
            if try runner.ledger.inspect({ try $0.boardRun(pin.id, task: task)?.status.active == true }) != true {
                try board.update(pin.id) { current in
                    if current.status == .unread && current.linkedTaskID == task { current.linkedTaskID = "" }
                }
            }
            throw error
        }
        var plan = target.plan
        plan.conversationTitle = title
        plan.conversationID = first.sessionID
        let receipt = BoardDispatchReceipt(mode: "collaboration", title: title, taskID: rootRun.taskID, runID: rootRun.id,
                                           route: plan, action: target.action, fellBackToNew: false)
        try board.update(pin.id) { current in
            if current.status == .unread && current.linkedTaskID == task { receipt.link(&current, note: note) }
        }
        return receipt
    }
}

extension CollaborationRunner {
    // Both the Dashboard and a short-lived board command can hand off to the installed CLI.
    // Pass the capability through stdin, never through command-line arguments or a provider's environment.
    func startWorker(_ root: Execution) async throws -> Execution {
        func receipt() throws -> Execution? {
            try ledger.inspect { db -> Execution? in
                let state = try db.execution(root.id).status
                if state.active, try db.liveHost(root.id) == nil { return nil }
                guard state.active || state == .completed || state == .needsHuman else { return nil }
                let step = try db.executions("parent_execution_id=? AND step_id!=''", [root.id]).last
                guard let step, !step.sessionID.isEmpty, step.status != .queued else { return nil }
                return step
            } ?? nil
        }
        let busy = Problem("协作正在启动，请稍后刷新看板。")
        if let current = try receipt() { return current }
        if try ledger.inspect({ try $0.liveHost(root.id) != nil }) == true { throw busy }
        guard try execution(root.id).status.active else { throw Problem("这次协作已经结束。") }
        let process = Process(), input = Pipe()
        process.executableURL = HarnessInstallation(profile).cli
        process.arguments = ["--collaboration-worker"]
        process.currentDirectoryURL = URL(fileURLWithPath: root.workspace, isDirectory: true)
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            try input.fileHandleForWriting.write(contentsOf: Data((root.scope + "\n").utf8))
            try input.fileHandleForWriting.close()
        } catch {
            try stop(root, error: error)
            throw error
        }
        // A child PID alone is not a receipt. Wait for an actual provider session.
        repeat {
            if let current = try receipt() { return current }
            if !process.isRunning {
                if let last = try ledger.latest(for: [root.taskID]).first, last.state == .blocked { throw Problem(last.note) }
                // Another caller may already own the run. Never stop that worker on a duplicate launch.
                if try ledger.inspect({ try $0.liveHost(root.id) != nil }) == true { throw busy }
                let error = Problem("协作进程未启动，请检查执行器。")
                try stop(root, error: error)
                throw error
            }
            try await Task.sleep(for: .milliseconds(50))
        } while true
    }

    @MainActor package func serve(_ scope: String) async throws {
        WorkbenchConfig.present(try ConfigStore(profile: profile).load())
        try await CollaborationHost(self, cli: Bundle.main.executableURL!.resolvingSymlinksInPath()).run(scope: scope)
    }
}
