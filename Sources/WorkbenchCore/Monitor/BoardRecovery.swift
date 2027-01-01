import Foundation
import Instrument

package struct BoardRecovery: Sendable, Equatable, LocalizedError {
    package var errorDescription: String? { "请先在原会话核实派发结果。" }

    package struct Check: Sendable {
        let id, note: String
        let delivered: Bool

        package init(_ id: String, delivered: Bool, note: String = "") {
            self.id = id
            self.delivered = delivered
            self.note = note.isEmpty ? (delivered ? "已在接收端核实送达" : "已在接收端核实未送达") : note
        }
    }

    package let dispatchID: String
    package let source: WorkSource
    package let action: String
    package var label: String { dispatchID.isEmpty ? "协作待恢复" : "派发待核实" }

    init(_ db: FactoryConnection, root: Execution, job: DispatchOutbox.Job?) throws {
        let run = try job.map { try db.execution($0.executionID) } ?? root
        dispatchID = job?.id ?? ""
        source = WorkSource(run.client, run.sessionID)
        action = switch job?.operation {
        case .steer: "追加指令"
        case .wake: "子任务结果"
        case .approval: "审批回复"
        case .stop, .interrupt: "停止指令"
        case .correction: "补交要求"
        default: "上次派发"
        }
    }

    package func hint(_ pin: BoardPin) -> String {
        guard !dispatchID.isEmpty else { return "协作进程已退出，可以从原任务继续。" }
        return "请先核实 \(source.client.name) 会话 \(source.conversation) 是否收到\(action)。" +
            "核实后执行 meridian board act --id \(pin.id) --dispatch \(dispatchID) --result delivered（已送达）或 missing（未送达）。"
    }
}

extension FactoryConnection {
    func boardRun(_ pin: String, task: String) throws -> Execution? {
        try executions("task_id=? AND parent_execution_id IS NULL AND request_key=?", [task, "board:" + pin]).first
    }
}

extension BoardDispatcher {
    // A restart uses the saved plan, never today's default route or a new task.
    func resume(_ pin: BoardPin, check: BoardRecovery.Check?, dryRun: Bool) async throws -> BoardDispatchReceipt? {
        let runner = CollaborationRunner(profile: profile), task = pin.linkedTaskID
        let ledger = runner.ledger
        guard pin.status == .active || pin.status == .unread,
              let run = try ledger.inspect({ try $0.boardRun(pin.id, task: task) }) ?? nil else { return nil }
        guard run.status.active, try ledger.latest(for: [task]).first?.state != .done else {
            throw Problem("这次协作已经结束，请在交付流水线查看结果。")
        }
        let live = try ledger.inspect { try $0.liveHost(run.id) != nil } == true
        if dryRun {
            var receipt = BoardDispatchReceipt(mode: "dry-run", title: pin.title, taskID: task, runID: run.id,
                                               route: pin.route, action: "send", fellBackToNew: false)
            receipt.previewIssue = live ? "原协作仍在运行。" : try ledger.inspect { db in
                try BoardRecovery(db, root: run, job: DispatchOutbox.interrupted(db, rootID: run.id)).hint(pin)
            }
            return receipt
        }
        if !live {
            var jobs = try runner.outbox.recover(taskID: task, rootID: run.id)
            if let check {
                guard let job = jobs.first, job.id == check.id else { throw Problem("待核实的派发已变化，请重新查看原会话。") }
                try runner.outbox.reconcile(job, delivered: check.delivered, evidence: check.note)
                jobs.removeFirst()
            }
            if let job = jobs.first, let issue = try ledger.inspect({ try BoardRecovery($0, root: run, job: job) }) {
                throw issue
            }
        } else if check != nil { throw Problem("原协作仍在运行，无需重新派发。") }
        let current = try await runner.startWorker(run)
        var route = pin.route
        route.agentID = current.client.rawValue
        route.workspace = current.workspace
        route.conversationID = current.sessionID
        let receipt = BoardDispatchReceipt(mode: "collaboration", title: pin.title, taskID: task, runID: run.id,
                                           route: route, action: "send", fellBackToNew: false)
        if pin.status == .unread || route != pin.route {
            try BoardLedger(root: root).update(pin.id) { saved in
                guard saved.linkedTaskID == task, saved.status == .active || saved.status == .unread else { return }
                receipt.link(&saved, note: saved.userNote)
            }
        }
        return receipt
    }
}
