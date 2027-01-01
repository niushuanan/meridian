import Foundation
import Instrument

package struct DispatchReceipt: Sendable {
    package let client: WorkClient
    package let folderName, conversationID, projectID, mode, taskID: String
    package let queued: Bool
    package init(client: WorkClient, folderName: String, conversationID: String,
                 projectID: String, mode: String, taskID: String, queued: Bool = false) {
        self.client = client
        self.folderName = folderName
        self.conversationID = conversationID
        self.projectID = projectID
        self.mode = mode
        self.taskID = taskID
        self.queued = queued
    }
    package var destination: String { client.name + " / " + folderName }
}

package struct RouterDispatcher: Sendable {
    let profile, root: URL
    let receiptTimeout: Duration
    let codexDesktop: (any CodexDesktopBridge)?

    package init(profile: URL, root: URL, receiptTimeout: Duration = .seconds(10)) {
        self.init(profile: profile, root: root, receiptTimeout: receiptTimeout, codexDesktop: nil)
    }

    init(profile: URL, root: URL, receiptTimeout: Duration = .seconds(10), codexDesktop: (any CodexDesktopBridge)?) {
        self.profile = profile
        self.root = root
        self.receiptTimeout = receiptTimeout
        self.codexDesktop = codexDesktop
    }

    struct Delivery: Sendable {
        let conversation, project, method: String
        var queued = false
        var managedTask: String?
    }

    package func send(_ target: RouterCandidate, prompt: String, attachments: [RouterAttachment],
                      title: String, mode: String, preset: RouterPreset? = nil,
                      pending: DeliveryPending? = nil, feedback: RouterFeedback? = nil) async throws -> DispatchReceipt {
        let core = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !core.isEmpty else { throw Problem("请先写下要发送的内容。") }
        let preset = preset.flatMap { $0.matches(target) ? $0 : nil }
        let text = RouterPresetStore.compose(prompt: core, preset: preset)
        let subject = String(Evidence.redact(title.isEmpty ? core : title).prefix(22))
        let config = try ConfigFile(profile: profile).read()
        let agent = (config?.agents ?? WorkClient.builtins).first { $0.client == target.client }
        let usesBridge = agent?.usesDesktopBridge == true
        if let pending, !pending.canCheck { throw pending }
        if pending == nil, let scope = try RouterScope.read(profile),
           try !scope.bound(to: profile).allows(target.client, target.folderPath,
                                                conversation: target.conversationId, task: target.meridianTaskId) {
            throw Problem("该项目已移出路由范围，请重新选择对话。")
        }
        let delivery: Delivery
        if pending != nil {
            delivery = try await desktop(target, text, attachments, subject, pending)
        } else if let agent, agent.enabled, agent.canDispatch {
            if usesBridge {
                delivery = try await desktop(target, text, attachments, subject, nil)
            } else {
                delivery = try await deliver(agent, target, text, attachments, title: subject, mode: mode, preset: preset)
            }
        } else { throw Problem("该 Agent 已停用或未配置派发命令，请重新选择。") }
        var task = delivery.managedTask ?? target.meridianTaskId
        // The sidecar binds an existing card. Only open a new card after confirmed delivery.
        if delivery.managedTask == nil, task.isEmpty || !usesBridge {
            var update = WorkUpdate()
            update.id = task.isEmpty ? nil : task
            update.title = task.isEmpty ? subject : nil
            update.project = config.flatMap { WorkProject.assigned(target.folderPath, in: $0, profile: profile) } ?? target.folderName
            update.workspace = target.folderPath
            update.client = target.client
            update.conversation = delivery.conversation
            update.conversationTitle = target.isNew ? subject : target.title
            update.state = .working
            update.stage = config?.workflow.entry
            update.note = delivery.queued ? "消息已在目标对话排队。" : "已派发至 \(target.client.name) 对话。"
            do { task = try FactoryLedger(root: root).append(update).taskID }
            catch { task = "" } // Delivery succeeded. The UI reports the missing card without resending.
        }
        feedback?.record(profile: profile, target: target, prompt: core)
        return DispatchReceipt(client: target.client, folderName: target.folderName, conversationID: delivery.conversation,
                               projectID: delivery.project, mode: delivery.method, taskID: task, queued: delivery.queued)
    }

    private func desktop(_ target: RouterCandidate, _ text: String, _ attachments: [RouterAttachment],
                         _ title: String, _ pending: DeliveryPending?) async throws -> Delivery {
        let bridge = DesktopBridge(profile: profile)
        let request: UUID
        if case .waiting(let key) = pending { request = key } else {
            request = UUID()
            try bridge.enqueue(request, kind: "router", workspace: target.folderPath, project: target.projectId,
                               conversation: target.conversationId, title: title, prompt: text,
                               attachments: attachments.map(\.record), taskID: target.meridianTaskId)
        }
        let receipt = try await DesktopReceipt.wait(in: bridge.directory, request: request, expected: target.conversationId,
                                                    timeout: receiptTimeout)
        return Delivery(conversation: receipt.conversation, project: receipt.project, method: receipt.method)
    }

    func deliver(_ agent: AgentProfile, _ target: RouterCandidate, _ text: String, _ attachments: [RouterAttachment],
                 title: String, mode: String, preset: RouterPreset? = nil) async throws -> Delivery {
        if agent.adapter == .codex, !target.isNew,
           let managed = try steerManaged(target, text, attachments, mode: mode) { return managed }
        if agent.dispatchCommand.isEmpty {
            if agent.adapter == .codex { return try codex(target, text, attachments, mode, preset: preset) }
            if [.claudeCode, .dsh, .openCode].contains(agent.adapter) {
                let req = ControlRequest(
                    client: agent.id, workspace: target.folderPath, session: target.conversationId,
                    message: text, mode: ControlMode(rawValue: mode) ?? .execute,
                    title: title, images: attachments.filter(\.isImage).map { $0.url.path }
                )
                let control = AgentControl(profile: profile, codexDesktop: codexDesktop)
                let row = target.isNew ? try await control.new(req) : try await control.send(req)
                let sid = row.text("session").isEmpty ? target.conversationId : row.text("session")
                return Delivery(conversation: sid, project: target.projectId, method: row.text("via"))
            }
            throw Problem("请先设置派发命令。")
        }
        let payload: [String: Any] = [
            "action": target.action, "workspace": target.folderPath, "projectId": target.projectId,
            "conversationId": target.conversationId, "taskId": target.meridianTaskId, "title": title,
            "mode": mode, "prompt": text, "attachments": attachments.map(\.record)
        ]
        let data = try await LocalCommand.run(agent.dispatchCommand, input: JSONSerialization.data(withJSONObject: payload),
                                              profile: profile, directory: URL(fileURLWithPath: target.folderPath))
        guard let row = object(data), row["ok"] as? Bool == true, !row.text("conversationId").isEmpty,
              target.isNew || target.conversationId == row.text("conversationId")
        else { throw Problem("派发命令未确认目标对话，请先检查接收端。") }
        let project = row.text("projectId")
        return Delivery(conversation: row.text("conversationId"), project: project.isEmpty ? target.projectId : project,
                        method: "cli")
    }

    // A session remains owned between turns and while the parent waits for its children.
    private func steerManaged(_ target: RouterCandidate, _ text: String, _ attachments: [RouterAttachment],
                              mode: String) throws -> Delivery? {
        let ledger = FactoryLedger(root: root)
        guard let owner = try ledger.inspect({ db in
            try db.executions("""
                client=? AND session_id=? AND origin='app_owned' AND status IN ('queued','running','waiting_for_children')
                """, [target.client.rawValue, target.conversationId]).first
        }) ?? nil else { return nil }
        guard mode == "execute" else { throw Problem("托管会话暂不支持切换到计划模式，请选择执行模式追加指令。") }
        let ownerPath = URL(fileURLWithPath: owner.workspace).resolvingSymlinksInPath().path
        let targetPath = URL(fileURLWithPath: target.folderPath).resolvingSymlinksInPath().path
        guard ownerPath == targetPath, target.meridianTaskId.isEmpty || target.meridianTaskId == owner.taskID
        else { throw Problem("托管会话与当前任务或工作区不一致，请刷新后再试。") }
        let bytes = try JSONEncoder().encode(codexInput(text, attachments))
        try ledger.orchestrate { db in
            let run = try db.execution(owner.id)
            guard run.sessionID == owner.sessionID, try db.liveHost(run.id) != nil else {
                throw Problem("托管会话已断开，请先在看板恢复协作。")
            }
            let active = try db.rows("""
                SELECT 1 FROM dispatches WHERE execution_id=? AND state='claimed'
                  AND operation IN ('start','correction','wake','continuation') LIMIT 1
                """, [run.id]) { $0.number(0) }
            guard run.status == .waitingForChildren || (run.status == .running && !active.isEmpty)
            else { throw Problem("托管会话正在切换轮次，请刷新后再追加。") }
            try DispatchOutbox.enqueue(db, run, .steer, key: UUID().uuidString, payload: String(decoding: bytes, as: UTF8.self))
            try db.record(run.update("追加指令已排队。"))
        }
        return Delivery(conversation: owner.sessionID, project: target.projectId, method: "collaboration",
                        queued: true, managedTask: owner.taskID)
    }

    private func codexInput(_ text: String, _ attachments: [RouterAttachment]) -> CodexSession.Direction {
        let files = attachments.filter { !$0.isImage }.map { $0.url.path }
        let message = files.isEmpty ? text : text + "\n\n附带本地文件\n" + files.joined(separator: "\n")
        return .init(text: message, images: attachments.filter(\.isImage).map { $0.url.path })
    }

    private func codex(_ target: RouterCandidate, _ text: String, _ attachments: [RouterAttachment],
                       _ mode: String, preset: RouterPreset?) throws -> Delivery {
        let input = codexInput(text, attachments)
        let fields: [String: Any] = ["action": target.isNew ? "new" : "steer", "project": target.folderPath,
                                     "thread": target.conversationId, "mode": mode, "message": input.text]
        let relay = CodexRelay(fields, images: input.images, preset: preset)
        let row = try relay.deliver(profile: profile, desktop: codexDesktop)
        let delivered = row.text("delivered")
        let method = row.text("via").isEmpty ? row.text("method") : row.text("via")
        let pending = row["queued_in_ui"] as? Bool == true
        let thread = [row.text("thread_id"), row.text("threadId")].first { !$0.isEmpty } ?? (pending ? target.conversationId : "")
        guard !thread.isEmpty, target.isNew || thread == target.conversationId, row.text("code") != "QUEUED_MATCH_NOT_FOUND"
        else { throw relay.uncertain(row) }
        if pending { return Delivery(conversation: thread, project: target.projectId, method: method, queued: true) }
        guard !["unverified_gui_submit", "queued_consumed"].contains(delivered) else { throw relay.uncertain(row) }
        let verified = row["verified_in_rollout"] as? Bool
        let started = !row.text("turn_id").isEmpty && ["inProgress", "completed"].contains(row.text("turn_status"))
        let accepted = verified == true || started || row["delivered"] as? Bool == true
        // On idle threads the desktop queue reports success before the new turn can be observed.
        let queued = delivered == "started_immediately" && method == "desktop_queue" && verified == nil
        guard accepted || queued else { throw relay.uncertain(row) }
        return Delivery(conversation: thread, project: target.projectId, method: method, queued: !accepted)
    }
}
