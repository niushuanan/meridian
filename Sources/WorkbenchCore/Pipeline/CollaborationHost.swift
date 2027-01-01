import Foundation
import Instrument

// One short-lived worker per workflow. Awaiting the model suspends only that execution.
@MainActor final class CollaborationHost {
    typealias Job = DispatchOutbox.Job
    typealias Listener = @MainActor @Sendable (String, ProviderEvent) -> Void
    let runner: CollaborationRunner
    let cli: URL
    let receive: Listener?
    private var sessions = [String: ManagedSession]()
    private var pending = [String: Task<Void, Never>]()
    private var releasing = [String: Task<Void, Never>]()
    private var stopping = false
    private var failure: Error?
    private var evidence = [String: HandoffEvidence]()

    init(_ runner: CollaborationRunner, cli: URL, receive: Listener? = nil) {
        self.runner = runner
        self.cli = cli
        self.receive = receive
    }

    func run(scope: String) async throws {
        let root = try runner.acquire(scope)
        guard try runner.outbox.recover(taskID: root.taskID, rootID: root.id).isEmpty else {
            try runner.unconfirmed(root, reason: "")
            throw Problem("上次派发没有回执，请核对接收端的实际进度。")
        }
        do { try await pump(root) } catch {
            if failure == nil {
                failure = error
                do { try runner.stop(root, error: error) } catch { failure = error }
            }
        }
        for job in pending.values { job.cancel() }
        for session in sessions.values { await session.shutdown() }
        for job in pending.values { await job.value }
        sessions.removeAll()
        if let failure { throw failure }
    }

    private func pump(_ root: Execution) async throws {
        var stamp: FileStamp?
        repeat {
            try Task.checkCancellation()
            if let failure { throw failure }
            let current = FileStamp(runner.ledger.file)
            if current != stamp || pending.isEmpty {
                stamp = current
                guard try runner.execution(root.id).status.active else { return }
                if try runner.ledger.latest(for: [root.taskID]).first?.state == .done { throw CancellationError() }
                for lane in [DispatchOutbox.Lane.control, .turns] {
                    while let job = try runner.outbox.claim(lane, taskID: root.taskID, rootID: root.id) {
                        pending[job.id] = Task { await perform(job, root: root) }
                    }
                }
                if pending.isEmpty { throw Problem("协作没有可继续的步骤，请核对接收端状态。") }
            }
            try await Task.sleep(for: .milliseconds(75))
        } while true
    }

    private func perform(_ job: Job, root: Execution) async {
        defer { pending[job.id] = nil }
        var sent = false
        do {
            let run = try runner.execution(job.executionID)
            switch job.operation {
            case .advance:
                try runner.advance(job)
                if try !runner.execution(run.id).status.active { await release(run, after: job) }
            case .approval:
                do {
                    guard let session = sessions[run.id] else { throw ApprovalRequest.expired }
                    let (request, allow) = try runner.ledger.claimedApproval(job)
                    try await session.answer(request, allow: allow)
                    // Only the provider's receipt may finish this dispatch.
                } catch {
                    try runner.ledger.acknowledge(job.id, execution: run.id, delivered: false)
                }
            case .interrupt, .stop:
                guard let session = sessions[run.id] else { throw Problem("原执行进程已断开，请先核对会话。") }
                sent = true
                stopping = true
                try await session.interrupt(run.sessionID)
                try runner.ledger.orchestrate { try DispatchOutbox.finish($0, job) }
                try runner.stop(root, error: CancellationError())
            default:
                try await turn(job, run: run, root: root) { sent = true }
            }
        } catch {
            if failure != nil || (stopping && job.operation.lane == .turns) { return }
            do {
                if let failed = error as? CodexSession.TurnFailure,
                   let child = try runner.failDelegate(job, cause: failed.message) {
                    await release(child, after: job)
                    return
                }
                failure = error
                if sent && !(error is CancellationError || error is CodexSession.TurnFailure) {
                    try runner.unconfirmed(root, reason: error.localizedDescription)
                } else {
                    try runner.stop(root, error: error, job: job)
                }
            } catch { failure = error }
        }
    }

    private func release(_ run: Execution, after job: Job) async {
        guard let session = sessions.removeValue(forKey: run.id) else { return }
        evidence[run.id] = nil
        // The writer owns the thread until process exit. Only its successor needs to wait.
        releasing[run.sessionKey] = pending[job.id]
        await session.shutdown()
        releasing[run.sessionKey] = nil
    }

    private func turn(_ job: Job, run: Execution, root: Execution, sending: () -> Void) async throws {
        let config = try ConfigStore(profile: runner.profile).load()
        guard let agent = config.agent(run.client.rawValue), let runtime = CollaborationPolicy.runtime(agent, in: config)
        else { throw Problem("找不到已启用的协作执行器。") }
        var run = run
        let listener: HarnessBridge.Listener = { [weak self, id = run.id] event in
            self?.observe(event, id: id, root: root)
        }
        var opening = false
        let session: ManagedSession
        if let current = sessions[run.id] { session = current }
        else {
            let workspace = URL(fileURLWithPath: run.workspace, isDirectory: true)
            guard workspace.exists else { throw Problem("工作区已移动，请重新选择。") }
            let install = HarnessInstallation(runner.profile, cli: cli, workspace: workspace, scope: run.scope, execution: run.id)
            session = ManagedSession(runtime, install: install)
            sessions[run.id] = session
            if !run.sessionID.isEmpty, try runner.handoff(run).needsNewSession { run.sessionID = "" }
            opening = run.sessionID.isEmpty
            if !opening { await releasing[run.sessionKey]?.value }
            run.sessionID = try await session.open(run, receive: listener)
        }
        run = try runner.bind(run.id, session: run.sessionID)
        // A verified retry can be the first job in a replacement worker.
        if job.operation == .steer {
            guard case .codex(let client) = session else { throw Problem("此会话不支持追加指令。") }
            let input = try JSONDecoder().decode(CodexSession.Direction.self, from: Data(job.payload.utf8))
            sending()
            let route = try await client.steer(run.sessionID, input.text, message: job.id, images: input.images) { [runner] in
                try runner.beginFollowUp(job)
            }
            try runner.ledger.orchestrate { db in
                try DispatchOutbox.finish(db, job, receipt: route.rawValue)
                try db.record(run.update(route == .applied ? "Codex 已收到追加指令。" : "Codex 已在下一轮处理追加指令。"))
            }
            return
        }
        var handoff: HandoffDelivery?
        var text = job.payload
        if job.operation == .start, !run.stepID.isEmpty,
           let plan = try runner.ledger.inspect({ try $0.plan(run.parentID) }) ?? nil {
            let delivery = runner.handoff(run)
            let fresh = plan.loop.steps.first { $0.id == run.stepID }?.freshSession == true
            let history = try delivery.prepare(for: agent.adapter, suppliedResult: run.requestKey, freshSession: fresh)
            if !history.text.isEmpty { text = history.text + "\n\n" + text }
            if opening { text = plan.brief + "\n" + text }
            handoff = delivery
        }
        evidence[run.id] = HandoffEvidence()
        sending()
        let reply = try await session.prompt(run, text, message: job.id, receive: listener)
        let receipt = try evidence[run.id]?.receipt(reply) ?? ""
        try runner.turnEnded(job, handoff: handoff, receipt: receipt)
    }

    private func observe(_ event: ProviderEvent, id: String, root: Execution) {
        guard failure == nil else { return }
        do {
            switch event {
            case .tool(let call):
                if call.name == "collabAgentToolCall" { try runner.project(call, parent: runner.execution(id)) }
                else if call.finished { evidence[id]?.include(call) }
            case .permission(let request):
                guard request.execution == id else { throw ApprovalRequest.expired }
                try runner.ledger.publish(request)
            case .receipt(let key, let delivered):
                try runner.ledger.acknowledge(key, execution: id, delivered: delivered)
            default: break
            }
            receive?(id, event)
        } catch {
            failure = error
            do { try runner.unconfirmed(root, reason: error.localizedDescription) }
            catch { failure = error }
        }
    }
}
