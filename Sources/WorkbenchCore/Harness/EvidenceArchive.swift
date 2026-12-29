import Foundation
import Instrument

// Used only when the user explicitly asks the command palette to inspect a Codex thread.
package struct EvidenceArchive: Sendable {
    let profile: URL
    var codex: URL { profile.appending(path: ".codex") }
    package init(profile: URL) { self.profile = profile }

    package func threads(project: String, limit: Int) throws -> [[String: Any]] {
        try Database.readSQLite(.file(codex.appending(path: "state_5.sqlite"))) { db in
            var rows = [[String: Any]]()
            let name = (project as NSString).lastPathComponent
            let cap = project.isEmpty ? " LIMIT \(limit)" : ""
            try db.query("""
                SELECT id, updated_at, cwd, name, title FROM threads WHERE archived = 0
                AND coalesce(source,'') NOT LIKE '%subagent%'
                AND coalesce(thread_source,'') NOT IN ('subagent','guardian_review')
                ORDER BY updated_at DESC\(cap)
                """) { row in
                guard rows.count < limit else { return }
                let path = row.text(2), label = (path as NSString).lastPathComponent
                guard project.isEmpty || name == label || path.localizedCaseInsensitiveContains(project) else { return }
                let title = row.text(3).isEmpty ? row.text(4) : row.text(3)
                rows.append(["thread": row.text(0), "updatedAt": row.number(1), "project": label,
                             "title": Evidence.redact(title), "url": "codex://threads/" + row.text(0)])
            }
            return rows
        }
    }

    private func rollout(_ id: String) -> URL? {
        let path = try? Database.readSQLite(.file(codex.appending(path: "state_5.sqlite"))) { db in
            var path = ""
            try db.query("SELECT rollout_path FROM threads WHERE id = ?", binding: id) { path = $0.text(0) }
            return path
        }
        if let path, !path.isEmpty {
            let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            if file.path.hasPrefix(codex.resolvingSymlinksInPath().path + "/"), file.pathExtension == "jsonl",
               file.lastPathComponent.hasPrefix("rollout-"), file.exists { return file }
        }
        return nil
    }

    // Read one complete JSON record at a time. An in-progress final line belongs to the next request.
    private func readMessages(_ file: URL, visit: (Data) -> Void) throws {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw Problem("无法打开这条 Codex 会话。") }
        guard let stream = fdopen(fd, "r") else {
            close(fd)
            throw Problem("无法读取这条 Codex 会话。")
        }
        var buffer: UnsafeMutablePointer<CChar>?
        var capacity = 0
        defer { free(buffer); fclose(stream) }
        while true {
            let count = getline(&buffer, &capacity, stream)
            guard count > 0, let buffer else { break }
            if count > 1 && buffer[count - 1] == 10 { visit(Data(bytes: buffer, count: count - 1)) }
        }
        if ferror(stream) != 0 { throw Problem("读取 Codex 会话时中断。") }
    }

    package func conversation(_ id: String, allMessages: Bool = true) throws -> [String: Any] {
        guard let link = CodexLink(id), let file = rollout(link.id) else { throw Problem("找不到这条 Codex 会话的原始记录。") }
        var turns = [[String: String]](), files = [String]()
        func record(_ role: String, _ value: String, _ time: String) {
            guard !value.isEmpty, !value.hasPrefix("# AGENTS.md instructions"), !value.hasPrefix("<environment_context>"),
                  !value.hasPrefix("<permissions instructions>"), !value.hasPrefix("<turn_aborted>") else { return }
            // Codex emits the same answer as a response item and as a completion
            // event. Only the former may carry internal memory citations.
            var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if role == "assistant", text.hasSuffix("</oai-mem-citation>"),
               let tag = text.range(of: "<oai-mem-citation>", options: .backwards) {
                text = text[..<tag.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let safe = Evidence.redact(text)
            if turns.last?["text"] == safe && turns.last?["role"] == role { return }
            turns.append(["role": role, "text": safe, "time": time])
        }
        try readMessages(file) { data in
            let head = String(decoding: data.prefix(240), as: UTF8.self)
            guard head.contains("message") || head.contains("patch_apply_end") || head.contains("task_complete"),
                  let row = object(data), let body = row["payload"] as? [String: Any] else { return }
            let time = row.text("timestamp")
            switch body.text("type") {
            case "message":
                let role = body.text("role")
                guard role == "assistant" || role == "user" else { return }
                let parts = (body["content"] as? [[String: Any]] ?? []).map { $0.text("text") }
                record(role, parts.isEmpty ? body.text("content") : parts.joined(separator: "\n"), time)
            case "agent_message": record("assistant", body.text("message"), time)
            case "user_message": record("user", body.text("message"), time)
            case "task_complete": record("assistant", body.text("last_agent_message"), time)
            case "patch_apply_end" where body["success"] as? Bool == true:
                for file in (body["changes"] as? [String: Any] ?? [:]).keys {
                    let relative = file.replacingOccurrences(of: profile.path + "/", with: "~/")
                    if !files.contains(relative) { files.append(relative) }
                }
            default: break
            }
        }
        let shown = allMessages ? turns : Array(turns.suffix(16))
        return ["thread": id, "url": link.url.absoluteString, "messages": shown, "totalMessages": turns.count, "files": files]
    }
}
