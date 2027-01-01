import Foundation
import Instrument

package struct CollaborationRunner: Sendable {
    let ledger: FactoryLedger
    let profile: URL
    var outbox: DispatchOutbox { DispatchOutbox(ledger: ledger) }

    package init(profile: URL) {
        self.profile = profile
        ledger = FactoryLedger(root: profile.appending(path: "Library/Application Support/BigBrother"))
    }

    func launch(_ update: WorkUpdate, loop: CollabLoop, brief: String, key: String, access: AgentAccess) throws -> Execution {
        guard let id = update.id, let workspace = update.workspace, !workspace.isEmpty, let first = loop.steps.first,
              AgentAccess.interactive.contains(access) else { throw Problem("请选择任务、工作区和协作流程。") }
        return try ledger.orchestrate { db in
            if let existing = try db.executions("task_id=? AND parent_execution_id IS NULL AND request_key=?", [id, key]).first {
                return existing
            }
            var opening = update
            opening.client = .init(rawValue: first.agentID)
            opening.state = .working
            opening.step = loop.name
            opening.outcome = .done
            try db.record(opening)
            let root = Execution(taskID: id, client: .init(rawValue: first.agentID), workspace: workspace,
                                 status: .waitingForChildren, privilegeCap: access, requestKey: key)
            let policy = CollaborationPolicy(loop: loop, brief: brief)
            try db.insert(root, policy: policy)
            try schedule(db, parent: root, policy: policy, step: first, key: root.id)
            return root
        }
    }

    private func schedule(_ db: FactoryConnection, parent: Execution, policy: CollaborationPolicy,
                          step: CollabStep, key: String, previous: ExecutionResult? = nil) throws {
        guard let agent = db.config.agent(step.agentID), agent.enabled else { throw Problem("协作步骤的接收方未启用。") }
        let access: AgentAccess = step.onRejectStepID == nil ? parent.privilegeCap : .verify
        var child = Execution(taskID: parent.taskID, parentID: parent.id, client: agent.client, workspace: parent.workspace,
                              privilegeCap: access, stepID: step.id, requestKey: key)
        if !step.freshSession {
            let prior = try db.executions("""
                parent_execution_id=? AND client=? AND session_id!='' AND privilege_cap=? AND status='completed'
                """, [parent.id, step.agentID, access.rawValue])
            child.sessionID = prior.last { run in
                policy.loop.steps.contains { $0.id == run.stepID && !$0.freshSession }
            }?.sessionID ?? ""
        }
        let evidence = previous.map {
            "上一步结论与成果，仅供参考\n" + HandoffContext.quote(Evidence.redact(String($0.report.prefix(4_000))), for: agent.adapter) + "\n"
        } ?? ""
        let prompt = evidence + "本步只做以下工作\n" + step.action + "\n" + CollaborationPolicy.contract
        try db.insert(child)
        try DispatchOutbox.enqueue(db, child, .start, key: key, payload: prompt)
    }

    func delegate(from parent: Execution, to client: WorkClient, instruction: String, key: String, access: AgentAccess,
                  workspace: String? = nil, wait: Bool = false) throws -> Execution {
        try parent.requireControl()
        guard !key.allSatisfy(\.isWhitespace), !instruction.allSatisfy(\.isWhitespace) else { throw Problem("请填写委派编号和具体任务。") }
        let path = try WorkspaceBinding.destination(parent: parent.workspace, proposed: workspace, access: access, profile: profile)
        return try ledger.orchestrate { db in
            if let prior = try db.executions("parent_execution_id=? AND origin='app_owned' AND request_key=?",
                                             [parent.id, key]).first { return prior }
            let current = try db.execution(parent.id)
            guard current.status == .running, try db.result(parent.id) == nil,
                  CollaborationPolicy.available(in: db.config, profile: profile).contains(where: { $0.client == client })
            else { throw Problem("本轮已经结束，或接收方不可用。") }
            if path != current.workspace {
                let history = try db.history(for: current.taskID)
                guard history.last?.state != .done, history.contains(where: { $0.workspace == path }) else {
                    throw Problem("这个工作区还没有绑定到本任务。")
                }
            }
            let child = Execution(taskID: current.taskID, parentID: current.id, client: client, workspace: path,
                                  completionWake: wait ? .settledOnly : .always, privilegeCap: access, requestKey: key)
            try db.insert(child)
            try DispatchOutbox.enqueue(db, child, .start, key: key, payload: instruction + "\n" + CollaborationPolicy.contract)
            return child
        }
    }

    func bind(_ id: String, session: String) throws -> Execution {
        try ledger.orchestrate { db in
            let run = try db.execution(id)
            try run.requireControl()
            guard run.status.active else { throw Problem("本轮已结束。") }
            try db.execute("UPDATE executions SET session_id=?,status='running',updated_at=unixepoch() WHERE id=?", [session, id])
            let current = try db.execution(id)
            if run.status == .queued {
                let step = try db.plan(run.parentID)?.loop.steps.first { $0.id == run.stepID }
                var update = current.update(step?.action ?? "正在处理委派任务")
                update.stage = step.map { .init(rawValue: $0.stageID) }
                update.step = step?.action ?? "协作子任务"
                try db.record(update)
            }
            return current
        }
    }

    // Only a new turn supersedes the previous submission. The claimed steer holds back advance.
    func beginFollowUp(_ job: DispatchOutbox.Job) throws {
        try ledger.orchestrate { db in
            guard try db.execution(job.executionID).status == .running else { throw Problem("原执行已经结束。") }
            try db.execute("DELETE FROM execution_results WHERE execution_id=?", [job.executionID])
        }
    }

    func turnEnded(_ job: DispatchOutbox.Job, handoff: HandoffDelivery? = nil, receipt: String = "") throws {
        try ledger.orchestrate { db in
            try handoff?.confirm(db)
            try ResultDelivery.confirm(db, job)
            try DispatchOutbox.finish(db, job, receipt: receipt)
            let run = try db.execution(job.executionID)
            if run.status.active { try DispatchOutbox.enqueue(db, run, .advance, key: job.id) }
        }
    }

    // A successful tool reply alone cannot advance the workflow. Wait for the provider and descendants.
    func advance(_ job: DispatchOutbox.Job) throws {
        try ledger.orchestrate { db in
            try DispatchOutbox.finish(db, job)
            let run = try db.execution(job.executionID)
            guard run.status.active else { return }
            if try ResultDelivery.outstanding(db, run.id) {
                let native = try db.executions("parent_execution_id=? AND origin='provider_native'", [run.id])
                if native.contains(where: { $0.status.active }) {
                    try DispatchOutbox.enqueue(db, run, .continuation, key: job.id,
                        payload: "请在本会话核对原生子任务的最新状态，等待其结束后汇总结论，不要重新派发。")
                    return
                }
                try db.transition(run, to: .waitingForChildren)
                try db.execute("""
                    UPDATE executions SET completion_wake='always'
                    WHERE parent_execution_id=? AND completion_delivery='pending' AND origin='app_owned'
                    """, [run.id])
                try ResultDelivery.wake(db, parent: db.execution(run.id))
                return
            }
            guard let result = try db.result(run.id) else {
                let round = try db.rows("""
                    SELECT id FROM dispatches WHERE execution_id=? AND operation='steer' AND receipt='queue_after_active'
                    ORDER BY rowid DESC LIMIT 1
                    """, [run.id]) { $0.text(0) }.first ?? run.id
                let corrected = try db.rows("SELECT 1 FROM dispatches WHERE execution_id=? AND operation='correction' AND request_key=?",
                                            [run.id, round]) { $0.number(0) }
                if corrected.isEmpty {
                    try DispatchOutbox.enqueue(db, run, .correction, key: round, payload: CollaborationPolicy.correction)
                } else {
                    try settle(db, run, .init(verdict: .needsHuman, summary: "补交后仍未收到有效结论，请核对本次工作。"))
                }
                return
            }
            try settle(db, run, result)
        }
    }

    private func settle(_ db: FactoryConnection, _ run: Execution, _ result: ExecutionResult) throws {
        let parent = try db.execution(run.parentID)
        try db.transition(run, to: result.verdict == .needsHuman ? .needsHuman : .completed)
        var update = run.update(result.summary)
        update.outcome = result.verdict == .reject ? .rejected : .done
        update.deliverable = result.deliverables.joined(separator: "\n")
        try db.record(update)
        guard let plan = try db.plan(parent.id) else {
            try ResultDelivery.wake(db, parent: parent)
            return
        }
        try ResultDelivery.acknowledge(db, db.execution(run.id))
        let rejected = try db.rows("""
            SELECT count(*) FROM executions e JOIN execution_results r ON r.execution_id=e.id
            WHERE e.parent_execution_id=? AND e.step_id=? AND r.verdict='reject'
            """, [parent.id, run.stepID]) { Int($0.number(0)) }
        switch try plan.next(after: run.stepID, result: result, rejections: rejected[0]) {
        case .step(let step):
            try schedule(db, parent: parent, policy: plan, step: step, key: run.id, previous: result)
        case .complete:
            try db.transition(parent, to: .completed)
            var closing = run.update(result.summary)
            closing.executionID = nil
            closing.state = .done
            try db.record(closing, closing: true)
        case .ask(let question):
            try db.transition(parent, to: .needsHuman)
            var ask = run.update(question)
            ask.executionID = nil
            ask.state = .needsYou
            ask.ask = question
            ask.stage = db.config.workflow.approval
            try db.record(ask)
        }
    }
}

extension Execution {
    func update(_ note: String) -> WorkUpdate {
        var update = WorkUpdate()
        update.id = taskID
        update.executionID = id
        update.client = client
        update.workspace = workspace
        update.conversation = sessionID
        update.state = .working
        update.note = note
        return update
    }
}
