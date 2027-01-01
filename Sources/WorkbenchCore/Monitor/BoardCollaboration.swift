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
        let rootRun = try runner.launch(update, loop: loop, brief: brief, key: "board:" + pin.id, access: .confirm)
        let first = try await runner.startWorker(rootRun)
        var plan = target.plan
        plan.conversationTitle = title
        plan.conversationID = first.sessionID
        let receipt = BoardDispatchReceipt(mode: "collaboration", title: title, taskID: rootRun.taskID, runID: rootRun.id,
                                           route: plan, action: target.action, fellBackToNew: false)
        try BoardLedger(root: root).update(pin.id) { receipt.link(&$0, note: note) }
        return receipt
    }
}

extension CollaborationRunner {
    // Both the Dashboard and a short-lived board command can hand off to the installed CLI.
    // Pass the capability through stdin, never through command-line arguments or a provider's environment.
    func startWorker(_ root: Execution) async throws -> Execution {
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
            guard let first = try ledger.inspect({ db in try db.executions("parent_execution_id=?", [root.id]).first }) ?? nil
            else { throw Problem("协作流程没有可执行的步骤。") }
            if !first.sessionID.isEmpty { return first }
            if !process.isRunning {
                let last = try ledger.latest(for: [root.taskID]).first
                let error = Problem(last?.state == .blocked ? last!.note : "协作进程未启动，请检查执行器。")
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
