import Foundation
import Instrument

// Session discovery and transcript reading for Claude Code and DeepSeek Harness (DSH).
extension CLIAgentControl {
    package func sessions(for agent: AgentProfile, project: String, limit: Int) -> [[String: Any]] {
        switch agent.adapter {
        case .claudeCode: return claudeSessions(project: project, limit: limit)
        case .dsh: return dshSessions(project: project, limit: limit)
        default: return []
        }
    }

    package func status(for agent: AgentProfile, session: String) throws -> [String: Any] {
        switch agent.adapter {
        case .claudeCode:
            let file = findClaudeFile(session: session)
            let running = file.flatMap { modSecondsAgo($0) }.map { $0 < 12 } ?? false
            return ["client": agent.id, "session": session, "exists": file != nil, "status": running ? "running" : "idle"]
        case .dsh:
            let dir = findDSHDirectory(session: session)
            let running = dir.map { isLockHeld($0.appending(path: "session.lock")) } ?? false
            return ["client": agent.id, "session": session, "exists": dir != nil, "status": running ? "running" : "idle"]
        default:
            return ["client": agent.id, "session": session, "status": "idle"]
        }
    }

    package func read(for agent: AgentProfile, session: String, limit: Int, all: Bool) throws -> [String: Any] {
        switch agent.adapter {
        case .claudeCode:
            guard let file = findClaudeFile(session: session) else { throw Problem("未找到 Claude Code 会话：\(session)") }
            let msgs = parseClaudeMessages(file: file, limit: all ? 200 : max(1, limit))
            return ["client": agent.id, "session": session, "messages": msgs, "totalMessages": msgs.count]
        case .dsh:
            guard let dir = findDSHDirectory(session: session) else { throw Problem("未找到 DSH 会话：\(session)") }
            let msgs = parseDSHMessages(dir: dir, limit: all ? 200 : max(1, limit))
            return ["client": agent.id, "session": session, "messages": msgs, "totalMessages": msgs.count]
        default:
            throw Problem("\(agent.name) 暂不支持直接读取历史记录。")
        }
    }

    private func claudeSessions(project: String, limit: Int) -> [[String: Any]] {
        let root = profile.appending(path: ".claude/projects")
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        var found = [(Date, URL)]()
        for dir in dirs {
            guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for f in files where f.pathExtension == "jsonl" {
                let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                found.append((date, f))
            }
        }
        found.sort { $0.0 > $1.0 }
        var out = [[String: Any]]()
        for (date, file) in found {
            guard out.count < limit else { break }
            let id = file.deletingPathExtension().lastPathComponent
            let meta = claudeHeadMeta(file)
            if !project.isEmpty && !meta.cwd.localizedCaseInsensitiveContains(project) { continue }
            out.append([
                "client": "claude-code", "id": id, "title": Evidence.redact(meta.title),
                "workspace": meta.cwd, "updatedAt": Int(date.timeIntervalSince1970)
            ])
        }
        return out
    }

    private func claudeHeadMeta(_ file: URL) -> (cwd: String, title: String) {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return ("", "") }
        var cwd = "", title = ""
        for line in text.split(separator: "\n").prefix(20) {
            guard let row = object(Data(line.utf8)) else { continue }
            if cwd.isEmpty { cwd = row.text("cwd") }
            if title.isEmpty, row.text("type") == "user", let msg = row["message"] as? [String: Any] {
                title = extractTextContent(msg["content"])
            }
            if !cwd.isEmpty && !title.isEmpty { break }
        }
        return (cwd, String(title.prefix(100)))
    }

    private func findClaudeFile(session: String) -> URL? {
        let root = profile.appending(path: ".claude/projects")
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return nil }
        for dir in dirs {
            let direct = dir.appending(path: "\(session).jsonl")
            if direct.exists { return direct }
        }
        return nil
    }

    private func parseClaudeMessages(file: URL, limit: Int) -> [[String: String]] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        var out = [[String: String]]()
        for line in data.split(separator: 10) {
            guard let row = object(Data(line)) else { continue }
            let kind = row.text("type")
            guard (kind == "user" || kind == "assistant"), let msg = row["message"] as? [String: Any] else { continue }
            let text = extractTextContent(msg["content"])
            if !text.isEmpty { out.append(["role": kind, "text": Evidence.redact(String(text.prefix(1200)))]) }
        }
        return Array(out.suffix(limit))
    }

    private func extractTextContent(_ raw: Any?) -> String {
        if let s = raw as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let arr = raw as? [[String: Any]] {
            return arr.compactMap { $0.text("type") == "text" ? $0.text("text") : nil }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    private func dshSessions(project: String, limit: Int) -> [[String: Any]] {
        let root = profile.appending(path: ".dsh/sessions")
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        var found = [(Date, String, URL)]()
        for group in dirs {
            guard let items = try? FileManager.default.contentsOfDirectory(at: group, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for dir in items {
                let date = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                found.append((date, group.lastPathComponent, dir))
            }
        }
        found.sort { $0.0 > $1.0 }
        var out = [[String: Any]]()
        for (date, groupName, dir) in found {
            guard out.count < limit else { break }
            if !project.isEmpty && !groupName.localizedCaseInsensitiveContains(project) { continue }
            out.append([
                "client": "dsh", "id": dir.lastPathComponent, "workspaceGroup": groupName,
                "status": isLockHeld(dir.appending(path: "session.lock")) ? "running" : "idle",
                "updatedAt": Int(date.timeIntervalSince1970)
            ])
        }
        return out
    }

    private func findDSHDirectory(session: String) -> URL? {
        let root = profile.appending(path: ".dsh/sessions")
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return nil }
        for group in dirs {
            let candidate = group.appending(path: session)
            if candidate.exists { return candidate }
        }
        return nil
    }

    private func parseDSHMessages(dir: URL, limit: Int) -> [[String: String]] {
        let plain = dir.appending(path: "session.v4.jsonl")
        let compressed = dir.appending(path: "session.v4.jsonl.zstd")
        let data: Data
        if plain.exists, let raw = try? Data(contentsOf: plain) {
            data = raw
        } else if compressed.exists, let zstd = ConfigDetect(profile: profile).executable("zstd"),
                  let raw = try? exec(zstd, args: ["-dc", compressed.path], stdin: nil, cwd: dir.path, timeout: 10) {
            data = raw
        } else {
            return []
        }
        var out = [[String: String]]()
        for line in data.split(separator: 10) {
            guard let row = object(Data(line)) else { continue }
            let role = [row.text("role"), (row["message"] as? [String: Any])?.text("role") ?? ""].first { $0 == "user" || $0 == "assistant" } ?? ""
            guard !role.isEmpty else { continue }
            let text = [row.text("content"), row.text("text"),
                        extractTextContent((row["message"] as? [String: Any])?["content"])].first { !$0.isEmpty } ?? ""
            if !text.isEmpty { out.append(["role": role, "text": Evidence.redact(String(text.prefix(1200)))]) }
        }
        return Array(out.suffix(limit))
    }

    private func isLockHeld(_ file: URL) -> Bool {
        guard file.exists else { return false }
        let fd = open(file.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 { flock(fd, LOCK_UN); return false }
        return errno == EWOULDBLOCK
    }

    private func modSecondsAgo(_ file: URL) -> TimeInterval? {
        guard let attr = try? FileManager.default.attributesOfItem(atPath: file.path),
              let date = attr[.modificationDate] as? Date else { return nil }
        return Date().timeIntervalSince(date)
    }
}
