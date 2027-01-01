import Foundation
import Instrument

package struct CodexState: Sendable {
    package static let replyStart = "<send_user_message_question_reply>"
    package static let replyEnd = "</send_user_message_question_reply>"
    package let profile: URL
    package var codexHome: URL { profile.appending(path: ".codex") }
    package var stateDB: URL { codexHome.appending(path: "state_5.sqlite") }
    package var queueDB: URL { codexHome.appending(path: "queue_1.sqlite") }

    package init(profile: URL) { self.profile = profile }

    package func binary() -> URL? { ConfigDetect(profile: profile).executable("codex") }

    package func listThreads(project: String = "", limit: Int = 20) throws -> [CodexThreadMeta] {
        guard stateDB.exists else { return [] }
        return try Database.readSQLite(.file(stateDB)) { db in
            let q = threadSelect(db)
            var rows = [CodexThreadMeta]()
            let name = (project as NSString).lastPathComponent
            let cap = project.isEmpty ? " LIMIT \(max(1, limit))" : " LIMIT \(max(limit * 4, 80))"
            try db.query("""
                SELECT \(q.columns) FROM threads WHERE archived = 0
                AND coalesce(source,'') NOT LIKE '%subagent%'\(q.filter)
                ORDER BY \(q.order) DESC\(cap)
                """) { row in
                guard rows.count < limit else { return }
                let item = meta(from: row)
                let label = (item.cwd as NSString).lastPathComponent
                guard project.isEmpty || name == label || item.cwd.localizedCaseInsensitiveContains(project) else { return }
                rows.append(item)
            }
            return rows
        }
    }

    package func resolveThread(_ query: String) throws -> CodexThreadMeta {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = CodexLink(trimmed)?.id ?? trimmed
        guard !target.isEmpty else { throw Problem("请指定 Codex 会话 ID。") }
        guard stateDB.exists else { throw Problem("未找到本机 Codex 会话库。") }
        let matches: [CodexThreadMeta] = try Database.readSQLite(.file(stateDB)) { db in
            let q = threadSelect(db)
            var exact = [CodexThreadMeta]()
            try db.query("SELECT \(q.columns) FROM threads WHERE id = ? LIMIT 1", binding: target) { row in
                exact.append(meta(from: row))
            }
            if !exact.isEmpty { return exact }
            var found = [CodexThreadMeta]()
            try db.query("SELECT \(q.columns) FROM threads WHERE archived = 0 ORDER BY \(q.order) DESC LIMIT 200") { row in
                let item = meta(from: row)
                if item.id.lowercased().hasPrefix(target.lowercased()) || item.title == target {
                    found.append(item)
                }
            }
            return found
        }
        guard let first = matches.first else { throw Problem("未找到对应的 Codex 对话：\(target)") }
        guard matches.count == 1 else { throw Problem("匹配到多条 Codex 对话，请提供完整 ID。") }
        return first
    }

    private func threadSelect(_ db: Database) -> (columns: String, order: String, filter: String) {
        var cols = [String]()
        try? db.query("PRAGMA table_info(threads)") { cols.append($0.text(1)) }
        let ts = cols.contains("updated_at_ms") ? "coalesce(updated_at_ms,0)"
            : (cols.contains("updated_at") ? "coalesce(updated_at,0)" : "0")
        let name = cols.contains("name") ? "coalesce(name,'')" : "''"
        let model = cols.contains("model") ? "coalesce(model,'')" : "''"
        let effort = cols.contains("reasoning_effort") ? "coalesce(reasoning_effort,'')" : "''"
        let filter = cols.contains("thread_source") ? " AND coalesce(thread_source,'') NOT IN ('subagent','guardian_review')" : ""
        let columns = "id, \(ts), coalesce(cwd,''), \(name), coalesce(title,''), coalesce(source,''), \(model), \(effort), coalesce(rollout_path,'')"
        return (columns, ts, filter)
    }

    private func meta(from row: Database.Row) -> CodexThreadMeta {
        let rawTS = row.number(1)
        let ts = rawTS > 10_000_000_000 ? rawTS / 1000 : rawTS
        return CodexThreadMeta(
            id: row.text(0), cwd: row.text(2), title: cleanTitle(row.text(3), row.text(4)),
            source: row.text(5), model: row.text(6), effort: row.text(7),
            logPath: row.text(8), updatedAt: Int(ts)
        )
    }

    package func cleanTitle(_ name: String, _ title: String) -> String {
        let raw = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? title : name
        let collapsed = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(collapsed.prefix(120))
    }

    package func queuedItems(thread id: String) -> [CodexQueuedRow] {
        guard !id.isEmpty, queueDB.exists else { return [] }
        return (try? Database.readSQLite(.file(queueDB)) { db in
            var list = [CodexQueuedRow]()
            try db.query("""
                SELECT id, coalesce(payload_json,'') FROM queued_items
                WHERE thread_id = ? ORDER BY queue_order ASC, created_at_ms ASC
                """, binding: id) { row in
                let raw = row.text(1)
                var text = raw, textOnly = false
                if let obj = object(Data(raw.utf8)),
                   let ui = obj["UserInput"] as? [String: Any],
                   let content = ui["content"] as? [[String: Any]] {
                    let parts = content.compactMap { $0["text"] as? String }
                    text = parts.joined(separator: "\n")
                    textOnly = parts.count == content.count
                }
                let preview = String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(160))
                list.append(CodexQueuedRow(
                    id: row.text(0), index: list.count, text: textOnly ? text : "",
                    preview: preview, textOnly: textOnly
                ))
            }
            return list
        }) ?? []
    }

    package func matchSnippet(for text: String) -> String {
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return String(trimmed.prefix(36)) }
        }
        return String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(36))
    }

    package func findQueued(_ items: [CodexQueuedRow], matching text: String, exact: Bool = false) -> CodexQueuedRow? {
        guard !items.isEmpty, !text.isEmpty else { return nil }
        if exact { return items.reversed().first { $0.text == text } }
        let snippet = matchSnippet(for: text)
        let normTarget = normalizeCompact(snippet)
        for item in items.reversed() where !item.preview.isEmpty {
            if item.preview.contains(snippet) { return item }
            let normPrev = normalizeCompact(item.preview)
            let head = String(normTarget.prefix(22))
            if !head.isEmpty && (normPrev.contains(head) || normTarget.contains(String(normPrev.prefix(22)))) {
                return item
            }
        }
        return nil
    }

    package func normalizeCompact(_ text: String) -> String {
        String(text.split(whereSeparator: \.isWhitespace).joined().prefix(36))
    }

    package func logURL(for path: String) -> URL? {
        guard !path.isEmpty else { return nil }
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        let base = codexHome.resolvingSymlinksInPath().path + "/"
        guard file.path.hasPrefix(base), file.pathExtension == "jsonl", file.exists else { return nil }
        return file
    }

    package func fileSize(_ path: String) -> UInt64 {
        guard let url = logURL(for: path),
              let attr = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attr[.size] as? NSNumber else { return 0 }
        return size.uint64Value
    }

    package func tailContains(path: String, afterByte offset: UInt64, snippet: String) -> Bool {
        guard !snippet.isEmpty, let url = logURL(for: path),
              let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let start = offset > 4096 ? offset - 4096 : 0
        guard (try? handle.seek(toOffset: start)) != nil,
              let data = try? handle.readToEnd(), !data.isEmpty else { return false }
        let chunk = String(decoding: data, as: UTF8.self)
        if chunk.contains(snippet) { return true }
        let escaped = snippet.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return chunk.contains(escaped)
    }

    package func waitTail(path: String, afterByte offset: UInt64, snippet: String, seconds: Double) -> Bool {
        guard !snippet.isEmpty else { return false }
        let deadline = Date().addingTimeInterval(max(0, seconds))
        while true {
            if tailContains(path: path, afterByte: offset, snippet: snippet) { return true }
            if Date() >= deadline { return false }
            Thread.sleep(forTimeInterval: 0.15)
        }
    }

    package func liveState(for path: String) -> (status: String, turnID: String, questions: [CodexPendingQuestion]) {
        guard let url = logURL(for: path) else { return ("idle", "", []) }
        var status = "idle", turnID = ""
        var questions = [CodexPendingQuestion](), answered = [String]()
        readLines(url) { line in
            guard let row = object(line), let payload = row["payload"] as? [String: Any] else { return }
            let kind = row.text("type"), pType = payload.text("type")
            if kind == "event_msg" {
                switch pType {
                case "task_started":
                    status = "running"
                    let tid = payload.text("turn_id")
                    if !tid.isEmpty { turnID = tid }
                case "task_complete", "turn_aborted":
                    status = "idle"
                    let tid = payload.text("turn_id")
                    if !tid.isEmpty { turnID = tid }
                case "user_message":
                    answered.append(contentsOf: extractAnsweredIDs(payload.text("message")))
                default: break
                }
            } else if kind == "response_item" {
                if pType == "function_call" || pType == "custom_tool_call" {
                    let name = payload.text("name")
                    if name == "request_user_input_async" || name == "request_user_input" {
                        let callID = payload.text("call_id")
                        let rawArgs = payload["arguments"] as? String ?? payload.text("input")
                        questions.append(contentsOf: parseQuestions(rawArgs, callID: callID, async: name == "request_user_input_async"))
                    }
                } else if pType == "function_call_output" || pType == "custom_tool_call_output" {
                    let callID = payload.text("call_id")
                    if !callID.isEmpty { questions.removeAll { $0.callID == callID && $0.kind == "sync" } }
                } else if pType == "message", payload.text("role") == "user" {
                    let parts = (payload["content"] as? [[String: Any]] ?? []).map { $0.text("text") }
                    answered.append(contentsOf: extractAnsweredIDs(parts.joined(separator: "\n")))
                }
            }
        }
        let open = questions.filter { !answered.contains($0.itemID) }
        return (status, turnID, open)
    }

    package func formatQuestionReply(_ pairs: [(question: CodexPendingQuestion, answer: String)]) -> String {
        let rows: [[String: String]] = pairs.map {
            ["questionItemId": $0.question.itemID, "question": $0.question.title, "answer": $0.answer]
        }
        let body = (try? JSONSerialization.data(withJSONObject: rows, options: [.withoutEscapingSlashes]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        return "\(Self.replyStart)\n\(body)\n\(Self.replyEnd)"
    }

    private func parseQuestions(_ raw: String, callID: String, async: Bool) -> [CodexPendingQuestion] {
        guard let obj = object(Data(raw.utf8)) else { return [] }
        let list = obj["questions"] as? [[String: Any]] ?? [obj]
        var out = [CodexPendingQuestion]()
        for (idx, q) in list.enumerated() {
            let title = [q.text("question"), q.text("prompt"), q.text("header"), q.text("title")].first { !$0.isEmpty } ?? ""
            let rawOpts = q["options"] as? [Any] ?? []
            let opts: [String] = rawOpts.compactMap { item in
                if let s = item as? String { return s }
                if let d = item as? [String: Any] {
                    return [d.text("label"), d.text("value"), d.text("title")].first { !$0.isEmpty }
                }
                return nil
            }
            if title.isEmpty || title.lowercased() == "placeholder" { continue }
            let itemID = async ? "[\"request_user_input_async\",\"\(callID)\",\(idx)]" : "\(callID):\(idx)"
            out.append(CodexPendingQuestion(
                itemID: itemID, callID: callID, kind: async ? "async" : "sync",
                title: title, options: opts, customRowNumber: opts.count + 1
            ))
        }
        return out
    }

    private func extractAnsweredIDs(_ text: String) -> [String] {
        guard let start = text.range(of: Self.replyStart, options: .backwards),
              let end = text.range(of: Self.replyEnd, range: start.upperBound..<text.endIndex) else { return [] }
        var body = String(text[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("\\") { body = body.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\_", with: "_") }
        guard let raw = try? JSONSerialization.jsonObject(with: Data(body.utf8)) else { return [] }
        let rows = raw as? [[String: Any]] ?? ((raw as? [String: Any]).map { [$0] } ?? [])
        return rows.compactMap { row in
            let qid = row.text("questionItemId").replacingOccurrences(of: "\\\"", with: "\"")
            return qid.isEmpty ? nil : qid
        }
    }

    private func readLines(_ url: URL, visit: (Data) -> Void) {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0, let stream = fdopen(fd, "r") else { if fd >= 0 { close(fd) }; return }
        var buf: UnsafeMutablePointer<CChar>?
        var cap = 0
        defer { free(buf); fclose(stream) }
        while true {
            let n = getline(&buf, &cap, stream)
            guard n > 0, let buf else { break }
            let len = (n > 1 && buf[n - 1] == 10) ? n - 1 : n
            visit(Data(bytes: buf, count: len))
        }
    }
}
