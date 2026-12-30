import Foundation
import Instrument

// Both desktop entry points use the same v2 queue and authoritative receipt.
struct DesktopBridge: Sendable {
    let directory: URL
    init(profile: URL) { directory = profile.appending(path: ".gemini/config/meridian-monitor") }

    var active: Bool {
        guard let stamp = FileStamp(directory.appending(path: "dispatch-bridge.alive")) else { return false }
        return Date().timeIntervalSince1970 - Double(stamp.seconds) < 90
    }

    func queueFile(_ id: UUID) -> URL {
        directory.appending(path: "queue/\(id.uuidString.lowercased()).json")
    }

    func enqueue(_ id: UUID, kind: String, workspace: String, project: String, conversation: String,
                 title: String, prompt: String, attachments: [[String: String]], taskID: String = "",
                 pinID: String = "", runID: String = "") throws {
        guard active else { throw Problem("请在 Antigravity 启用桌面派发桥后重试。") }
        var payload: [String: Any] = [
            "version": 2, "id": id.uuidString.lowercased(), "kind": kind, "action": conversation.isEmpty ? "new" : "send",
            "workspace": workspace, "projectId": project, "conversationId": conversation, "title": title, "model": "pro",
            "prompt": prompt, "attachments": attachments, "taskId": taskID, "createdAt": Date().formatted(.iso8601)
        ]
        if kind == "board" { payload["pinId"] = pinID; payload["runId"] = runID }
        let file = queueFile(id)
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try PrivateFile.replace(file, with: JSONSerialization.data(withJSONObject: payload))
        } catch { throw Problem("无法写入派发队列，请检查目录权限和磁盘空间。") }
    }
}
