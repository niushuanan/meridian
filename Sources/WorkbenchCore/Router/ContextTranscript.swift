import Foundation
import Instrument

// Only explicit messages may become routing evidence. Tool output and thoughts never enter the prompt.
struct ContextTranscript {
    let profile: URL
    var history: URL { profile.appending(path: ".codex/thread_history_1.sqlite") }

    static func excerpt(_ raw: String, limit: Int = 120) -> String {
        // A routing preview needs the first few words, even when the turn contains a large pasted log.
        let safe = Evidence.redact(String(raw.prefix(limit * 3)))
        return String(safe.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(limit))
    }

    private static let headers = ["会话初始化确认", "会话初始化并加载本轮附图", "<send_user_message_question_reply>",
                                  "# AGENTS.md instructions", "<environment_context>", "<turn_aborted>", "<permissions instructions>"]

    static func title(_ raw: String) -> String {
        let clean = excerpt(raw)
        return headers.contains(where: clean.hasPrefix) ? "" : clean
    }

    func message(_ raw: String, user: Bool, limit: Int) -> [String: String]? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if user {
            if let start = value.range(of: "<USER_REQUEST>") {
                value = String(value[start.upperBound...])
                if let end = value.range(of: "</USER_REQUEST>") { value = String(value[..<end.lowerBound]) }
                value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if Self.headers.contains(where: value.hasPrefix) { return nil }
        } else if let start = value.range(of: "<oai-mem-citation>") {
            value = String(value[..<start.lowerBound])
        }
        guard !value.isEmpty else { return nil }
        return ["role": user ? "user" : "assistant", "text": Self.excerpt(value, limit: limit)]
    }

    // The newest reply represents a turn. Earlier progress updates must not crowd out the question.
    private func add(_ row: [String: String], to result: inout [[String: String]], remaining: inout Int) {
        if row == result.last { return }
        if row["role"] == "user" { remaining -= 1 }
        else if result.last?["role"] == "assistant" { return }
        result.append(row)
    }

    func antigravityFile(_ id: String) -> URL? {
        guard !id.isEmpty, !id.contains("/"), id != ".", id != ".." else { return nil }
        let root = profile.appending(path: ".gemini/antigravity/brain").resolvingSymlinksInPath()
        let file = root.appending(path: "\(id)/.system_generated/logs/transcript.jsonl").resolvingSymlinksInPath()
        return file.path.hasPrefix(root.path + "/") ? file : nil
    }

    func antigravity(_ id: String, lastN: Int? = nil) -> [[String: String]] {
        guard let file = antigravityFile(id) else { return [] }
        return tail(file, lastN: lastN, marker: "USER_INPUT") { row in
            if row.text("type") == "USER_INPUT", row.text("source") == "USER_EXPLICIT" {
                return message(row.text("content"), user: true, limit: lastN == nil ? 120 : 420)
            }
            if lastN != nil, row.text("type") == "PLANNER_RESPONSE" {
                return message(row.text("content"), user: false, limit: 420)
            }
            return nil
        }
    }

    func text(_ row: [String: Any]) -> String {
        let parts = row["content"] as? [[String: Any]] ?? []
        return parts.map { $0.text("text") }.joined(separator: " ")
    }

    func rolloutFile(_ path: String) -> URL? {
        guard !path.isEmpty else { return nil }
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard file.pathExtension == "jsonl", file.lastPathComponent.hasPrefix("rollout-"),
              file.path.hasPrefix(profile.appending(path: ".codex").resolvingSymlinksInPath().path + "/") else { return nil }
        return file
    }

    func codex(_ id: String, path: String, db: Database?, lastN: Int? = nil) -> [[String: String]] {
        var messages = [[String: String]](), remaining = lastN ?? 1
        // Keep the literal predicate for the partial user-message index.
        let clause = lastN == nil ? "item_type = 'userMessage'" : "item_type IN ('userMessage','agentMessage')"
        try? db?.query("""
            SELECT item_type, item_json FROM thread_items WHERE thread_id = ? AND \(clause)
            ORDER BY rollout_ordinal DESC LIMIT \(lastN.map { $0 * 10 + 4 } ?? 5)
            """, binding: id) { row in
            guard remaining > 0, let item = object(Data(row.text(1).utf8)) else { return }
            let user = row.text(0) == "userMessage"
            if let value = message(user ? text(item) : item.text("text"), user: user, limit: lastN == nil ? 120 : 420) {
                add(value, to: &messages, remaining: &remaining)
            }
        }
        if !messages.isEmpty { return messages.reversed() }
        guard let file = rolloutFile(path) else { return [] }
        return tail(file, lastN: lastN, marker: "user") { row in
            guard let payload = row["payload"] as? [String: Any] else { return nil }
            switch payload.text("type") {
            case "user_message": return message(payload.text("message"), user: true, limit: lastN == nil ? 120 : 420)
            case "agent_message" where lastN != nil: return message(payload.text("message"), user: false, limit: 420)
            case "message":
                let role = payload.text("role")
                guard role == "user" || (role == "assistant" && lastN != nil) else { return nil }
                return message(text(payload), user: role == "user", limit: lastN == nil ? 120 : 420)
            default: return nil
            }
        }
    }

    // A long tool run can separate the last question and EOF by many windows.
    private func tail(_ url: URL, lastN: Int?, marker: String,
                      parse: ([String: Any]) -> [String: String]?) -> [[String: String]] {
        guard let file = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? file.close() }
        guard var end = try? file.seekToEnd() else { return [] }
        var window: UInt64 = 65536, carry = Data(), result = [[String: String]]()
        let token = Data(marker.utf8)
        var remaining = lastN ?? 1
        while end > 0 && remaining > 0 {
            let size = Int(min(window, end))
            end -= UInt64(size)
            guard (try? file.seek(toOffset: end)) != nil, var chunk = try? file.read(upToCount: size) else { break }
            chunk.append(carry)
            var right = chunk.endIndex
            chunk.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                while right > 0 && remaining > 0 {
                    let begin = (bytes[..<right].lastIndex(of: 10) ?? -1) + 1
                    if begin == 0 && end != 0 { break }
                    let line = chunk[begin..<right]
                    if !line.isEmpty, lastN != nil || line.prefix(512).range(of: token) != nil,
                       let row = object(line), let item = parse(row) {
                        add(item, to: &result, remaining: &remaining)
                    }
                    right = max(0, begin - 1)
                }
            }
            carry = chunk.prefix(min(right, 1024 * 1024))
            window = 262144
        }
        return result.reversed()
    }
}
