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

    package init(profile: URL, root: URL, receiptTimeout: Duration = .seconds(10)) {
        self.profile = profile
        self.root = root
        self.receiptTimeout = receiptTimeout
    }

    private struct Delivery {
        let conversation, project, method: String
        var queued = false
    }

    package func send(_ target: RouterCandidate, prompt: String, attachments: [RouterAttachment],
                      title: String, mode: String, preset: RouterPreset? = nil,
                      pending: DeliveryPending? = nil, feedback: RouterFeedback? = nil) async throws -> DispatchReceipt {
        let core = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !core.isEmpty else { throw Problem("请先写下要发送的内容。") }
        let preset = preset.flatMap { $0.matches(target) ? $0 : nil }
        let text = RouterPresetStore.compose(prompt: core, preset: preset)
        let subject = String(Evidence.redact(title.isEmpty ? core : title).prefix(22))
        if let pending, !pending.canCheck || target.client != .antigravity { throw pending }
        if pending == nil, let scope = try RouterScope.read(profile), !scope.allows(target.client, target.folderPath) {
            throw Problem("该项目已移出路由范围，请重新选择对话。")
        }
        let delivery: Delivery
        switch target.client {
        case .antigravity:
            delivery = try await desktop(target, text, attachments, subject, pending)
        case .codex:
            delivery = try codex(target, text, attachments, mode, preset: preset)
        default: throw Problem("请重新选择目标对话。")
        }
        var task = target.meridianTaskId
        // The sidecar binds an existing card. Only open a new card after confirmed delivery.
        if task.isEmpty || target.client == .codex {
            var update = WorkUpdate()
            update.id = task.isEmpty ? nil : task
            update.title = task.isEmpty ? subject : nil
            update.project = target.folderName
            update.workspace = target.folderPath
            update.client = target.client
            update.conversation = delivery.conversation
            update.conversationTitle = target.isNew ? subject : target.title
            update.state = .working
            update.stage = .code
            update.note = delivery.queued ? "消息已在 Codex 桌面对话排队。" : "已派发至 \(target.client.name) 桌面对话。"
            do { task = try FactoryLedger(root: root).append(update).taskID }
            catch { task = "" } // Delivery succeeded. The UI reports the missing card without resending.
        }
        feedback?.record(profile: profile, target: target, prompt: core)
        return DispatchReceipt(client: target.client, folderName: target.folderName, conversationID: delivery.conversation,
                               projectID: delivery.project, mode: delivery.method, taskID: task, queued: delivery.queued)
    }

    private func desktop(_ target: RouterCandidate, _ text: String, _ attachments: [RouterAttachment],
                         _ title: String, _ pending: DeliveryPending?) async throws -> Delivery {
        let base = profile.appending(path: ".gemini/config/meridian-monitor")
        let request: UUID
        if case .waiting(let key) = pending { request = key } else { request = UUID() }
        let id = request.uuidString.lowercased()
        let receipt = base.appending(path: "receipts/\(id).json")
        if pending == nil {
            guard let stamp = FileStamp(base.appending(path: "dispatch-bridge.alive")),
                  Date().timeIntervalSince1970 - Double(stamp.seconds) < 90 else {
                throw Problem("请在 Antigravity 启用桌面派发桥后重试。")
            }
            let payload: [String: Any] = [
                "version": 2, "id": id, "kind": "router", "action": target.action,
                "workspace": target.folderPath, "projectId": target.projectId, "conversationId": target.conversationId,
                "title": title, "model": "pro", "prompt": text, "attachments": attachments.map(\.record),
                "taskId": target.meridianTaskId, "createdAt": Date().formatted(.iso8601)
            ]
            let queue = base.appending(path: "queue")
            try FileManager.default.createDirectory(at: queue, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try PrivateFile.replace(queue.appending(path: id + ".json"), with: JSONSerialization.data(withJSONObject: payload))
        }
        let end = ContinuousClock.now + receiptTimeout
        repeat {
            if let data = try? Data(contentsOf: receipt), let row = object(data) {
                let conversation = row.text("conversationId")
                let method = row.text("mode")
                if row["ok"] as? Bool == true, !conversation.isEmpty, target.isNew || conversation == target.conversationId {
                    return Delivery(conversation: conversation, project: row.text("projectId"), method: method)
                }
                // Sidecar sets the mode before the first write. Only preflight failures are safe to retry.
                let reason = row.text("error")
                if row["ok"] as? Bool == false, method.isEmpty, !reason.isEmpty,
                   !reason.contains("结果未知"), !reason.contains("超时") { throw Problem(Evidence.redact(reason)) }
                throw DeliveryPending.unknown(.antigravity, request: request,
                                              conversation: conversation.isEmpty ? target.conversationId : conversation)
            }
            try await Task.sleep(for: .milliseconds(100))
        } while ContinuousClock.now < end
        throw DeliveryPending.waiting(request)
    }

    private func codex(_ target: RouterCandidate, _ text: String, _ attachments: [RouterAttachment],
                       _ mode: String, preset: RouterPreset?) throws -> Delivery {
        let files = attachments.filter { !$0.isImage }.map { $0.url.path }
        let message = files.isEmpty ? text : text + "\n\n附带本地文件\n" + files.joined(separator: "\n")
        let fields: [String: Any] = ["action": target.isNew ? "new" : "steer", "project": target.folderPath,
                                     "thread": target.conversationId, "mode": mode, "message": message]
        let relay = CodexRelay(fields, images: attachments.filter(\.isImage).map { $0.url.path }, preset: preset)
        let row = try relay.deliver(profile: profile)
        let delivered = row.text("delivered")
        let method = row.text("via").isEmpty ? row.text("method") : row.text("via")
        guard let thread = [row.text("thread_id"), row.text("threadId")].first(where: { !$0.isEmpty }),
              target.isNew || thread == target.conversationId, row.text("code") != "QUEUED_MATCH_NOT_FOUND",
              !["unverified_gui_submit", "queued_consumed"].contains(delivered)
        else { throw relay.uncertain(row) }
        let verified = row["verified_in_rollout"] as? Bool
        let started = !row.text("turn_id").isEmpty && ["inProgress", "completed"].contains(row.text("turn_status"))
        let accepted = verified == true || started || row["delivered"] as? Bool == true
        // On idle threads the desktop queue reports success before the new turn can be observed.
        let queued = row["queued_in_ui"] as? Bool == true ||
            (delivered == "started_immediately" && method == "desktop_queue" && verified == nil)
        guard accepted || queued else { throw relay.uncertain(row) }
        return Delivery(conversation: thread, project: target.projectId, method: method, queued: !accepted)
    }
}
