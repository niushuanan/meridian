import Foundation
import Instrument

package struct DispatchReceipt: Sendable {
    package let client: WorkClient
    package let folderName, conversationID, projectID, mode, taskID: String
    package init(client: WorkClient, folderName: String, conversationID: String,
                 projectID: String, mode: String, taskID: String) {
        self.client = client
        self.folderName = folderName
        self.conversationID = conversationID
        self.projectID = projectID
        self.mode = mode
        self.taskID = taskID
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

    // A missing receipt is different from a refusal. A retry checks the same request.
    package struct Pending: LocalizedError {
        package let request: UUID
        package var errorDescription: String? { "还没收到回执，请再查一次。" }
    }

    package func send(_ target: RouterCandidate, prompt: String, attachments: [RouterAttachment],
                      title: String, mode: String, pending: UUID? = nil) async throws -> DispatchReceipt {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Problem("请先写下要发送的内容。") }
        let subject = String(Evidence.redact(title.isEmpty ? text : title).prefix(22))
        let delivery: (conversation: String, project: String, method: String)
        switch target.client {
        case .antigravity:
            delivery = try await desktop(target, text, attachments, subject, pending)
        case .codex:
            delivery = try codex(target, text, attachments, mode)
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
            update.note = "已派发至 \(target.client.name) 桌面对话。"
            do { task = try FactoryLedger(root: root).append(update).taskID }
            catch { task = "" } // Delivery succeeded. The UI reports the missing card without resending.
        }
        return DispatchReceipt(client: target.client, folderName: target.folderName, conversationID: delivery.conversation,
                               projectID: delivery.project, mode: delivery.method, taskID: task)
    }

    private func desktop(_ target: RouterCandidate, _ text: String, _ attachments: [RouterAttachment],
                         _ title: String, _ pending: UUID?) async throws -> (String, String, String) {
        let base = profile.appending(path: ".gemini/config/meridian-monitor")
        let request = pending ?? UUID()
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
            if receipt.exists, let row = object(try Data(contentsOf: receipt)) {
                let conversation = row.text("conversationId")
                guard row["ok"] as? Bool == true, !conversation.isEmpty else {
                    let reason = Evidence.redact(row.text("error"))
                    throw Problem(reason.isEmpty ? "Antigravity 未确认接收，请核对目标对话。" : reason)
                }
                return (conversation, row.text("projectId"), row.text("mode"))
            }
            try await Task.sleep(for: .milliseconds(100))
        } while ContinuousClock.now < end
        throw Pending(request: request)
    }

    private func codex(_ target: RouterCandidate, _ text: String, _ attachments: [RouterAttachment],
                       _ mode: String) throws -> (String, String, String) {
        let files = attachments.filter { !$0.isImage }.map { $0.url.path }
        let message = files.isEmpty ? text : text + "\n\n附带本地文件\n" + files.joined(separator: "\n")
        let relay = CodexRelay(["action": target.isNew ? "new" : "steer", "project": target.folderPath,
                                "thread": target.conversationId, "mode": mode, "message": message],
                               images: attachments.filter(\.isImage).map { $0.url.path })
        let row = try relay.deliver(profile: profile)
        guard let thread = [row.text("thread_id"), row.text("threadId"), target.conversationId].first(where: { !$0.isEmpty })
        else { throw Problem("没有收到 Codex 线程 ID，请先在桌面端核对。") }
        return (thread, target.projectId, row.text("via").isEmpty ? row.text("method") : row.text("via"))
    }
}
