import Foundation
import Instrument

extension CollaborationRunner {
    private func caller(_ scope: String) throws -> Execution {
        guard !scope.isEmpty, let owner = try ledger.inspect({ db in
            try db.executions("scope=? AND origin='app_owned' AND status='running'", [scope]).first
        }) ?? nil else { throw Problem("此工具仅供正在执行的协作会话使用。") }
        return owner
    }

    @MainActor package func tool(_ name: String, arguments args: [String: Any], scope: String) async throws -> [String: Any] {
        let owner = try caller(scope)
        let delivery = ResultDelivery(ledger: ledger)
        let status: ResultDelivery.Status
        switch name {
        case "meridian_agents":
            let config = try ConfigStore(profile: profile).load()
            let agents = CollaborationPolicy.available(in: config, profile: profile).map { agent -> [String: Any] in
                let runtime = CollaborationPolicy.runtime(agent, in: config)
                return ["id": agent.id, "name": agent.name, "role": agent.role, "adapter": agent.adapter.rawValue,
                        "canSteer": agent.adapter == .codex || runtime?.isAntigravityACP == true, "canSubmitResult": true]
            }
            return ["agents": agents, "access": owner.privilegeCap.rawValue]
        case "meridian_delegate":
            let access: AgentAccess
            switch args.text("access") {
            case "", "verify": access = .verify
            case "confirm": access = .confirm
            case "full": access = .full
            default: throw Problem("请选择委派权限。")
            }
            let wait = args.text("mode") == "wait"
            let workspace = args.text("workspace")
            let child = try delegate(from: owner, to: .init(rawValue: args.text("agentId")),
                                     instruction: args.text("instruction"), key: args.text("key"), access: access,
                                     workspace: workspace.isEmpty ? nil : workspace, wait: wait)
            let timeout = Duration.milliseconds(min(120_000, max(0, args.number("timeoutMs") ?? 30_000)))
            status = try await wait ? delivery.wait(child.id, caller: owner.id, timeout: timeout)
                                    : delivery.status(child.id, caller: owner.id)
        case "meridian_run_status":
            let item = args.text("itemId")
            if !item.isEmpty {
                let handoff = HandoffDelivery(ledger: ledger, profile: profile, task: owner.taskID,
                                              target: .init(owner.client, owner.sessionID))
                guard let value = try handoff.omitted(item) else { throw Problem("这次交接没有该条记录。") }
                let adapter = try ConfigStore(profile: profile).load().agent(owner.client.rawValue)?.adapter ?? .custom
                return ["itemId": item, "text": HandoffContext.quote(value, for: adapter)]
            }
            let id = args.text("id")
            status = try delivery.status(id.isEmpty ? owner.id : id, caller: owner.id)
        case "meridian_submit_result":
            guard let verdict = ExecutionResult.Verdict(rawValue: args.text("verdict")),
                  let files = args["deliverables"] as? [String] else { throw Problem(CollaborationPolicy.correction) }
            let findings = (args["findings"] as? [String] ?? []).joined(separator: "\n")
            let result = ExecutionResult(verdict: verdict, summary: args.text("summary"), deliverables: files,
                                         rejectionReason: [args.text("rejectionReason"), findings].filter { !$0.isEmpty }.joined(separator: "\n"))
            try ledger.orchestrate { db in try db.submit(result, for: db.execution(owner.id)) }
            return ["id": owner.id, "accepted": true, "verdict": verdict.rawValue]
        default: throw Problem("未知协作工具。")
        }
        let run = status.run
        var response: [String: Any] = ["id": run.id, "agentId": run.client.rawValue, "status": run.status.rawValue,
                                      "origin": run.origin.rawValue, "timedOut": status.timedOut, "workspace": run.workspace]
        if let result = status.result {
            response["result"] = ["summary": Evidence.redact(result.summary), "verdict": result.verdict.rawValue,
                                  "deliverables": result.deliverables.map(Evidence.redact),
                                  "rejectionReason": Evidence.redact(result.rejectionReason)] as [String: Any]
        } else if let note = try ledger.history(for: run.taskID).last(where: { $0.executionID == run.id })?.note {
            response["note"] = Evidence.redact(note)
        }
        if run.id == owner.id {
            response["children"] = try ledger.inspect { db in
                try db.executions("parent_execution_id=?", [owner.id]).map {
                    ["id": $0.id, "origin": $0.origin.rawValue, "status": $0.status.rawValue]
                }
            }
        }
        return response
    }

    // Resolve identity under the ledger writer. The user's Finish button calls FactoryLedger.finish directly.
    package func checkIn(_ update: WorkUpdate, closing: Bool) throws -> WorkEvent {
        try ledger.transaction { db in
            guard try db.hasExecutions else { return try db.record(update, closing: closing) }
            var input = update
            let env = ProcessInfo.processInfo.environment
            if env["MERIDIAN_CONTEXT"] == "collaboration" {
                guard let scope = env["MERIDIAN_EXECUTION"],
                      let owner = try db.executions("scope=? AND status='running'", [scope]).first,
                      input.id == nil || owner.taskID == input.id else { throw Problem("当前协作会话无法更新这项任务。") }
                input.id = owner.taskID
                input.client = owner.client
                input.conversation = owner.sessionID
            }
            return try db.record(input, closing: closing, resolve: { id, input in
                let active = try db.executions("""
                    task_id=? AND parent_execution_id IS NOT NULL AND status IN ('queued','running','waiting_for_children')
                    """, [id])
                if !active.isEmpty, closing || input.state == .done {
                    throw Problem("协作仍在执行。请提交本步结论，手动结束整单可在交付流水线点击“标记收工”。")
                }
                let matches = active.filter {
                    !$0.sessionID.isEmpty && (input.client == nil || input.client == $0.client) &&
                        (input.conversation == nil || input.conversation == $0.sessionID)
                }
                guard matches.count <= 1 else { throw Problem("有多个执行正在进行，请指定客户端和会话。") }
                if let run = matches.first {
                    try run.requireControl()
                    input.client = run.client
                    input.conversation = run.sessionID
                    input.executionID = run.id
                }
            })
        }
    }
}
