import Darwin
import Foundation
import Instrument

struct TranscriptDelta: Sendable {
    var cursor: SummaryCursor
    var messages = [[String: String]]()

    init(cursor: SummaryCursor) {
        self.cursor = cursor
        self.cursor.pending = false
    }

    mutating func append(_ message: [String: String]?) {
        if let message, message != messages.last { messages.append(message) }
    }
}

extension ContextTranscript {
    func delta(_ hit: ContextProbe.Hit, after previous: SummaryCursor) throws -> TranscriptDelta {
        let item = hit.candidate
        if item.client == .antigravity {
            guard let file = antigravityFile(item.conversationId) else { return TranscriptDelta(cursor: previous) }
            return try appended(file, after: previous, antigravity: true)
        }
        // Once a transcript is read by byte offset, stay on that cursor so a late projection cannot replay it.
        if previous.stamp == nil, history.exists, let projection = try projected(item.conversationId, after: previous) {
            return projection
        }
        guard let file = rolloutFile(hit.rollout) else { return TranscriptDelta(cursor: previous) }
        return try appended(file, after: previous, antigravity: false)
    }

    private func projected(_ id: String, after cursor: SummaryCursor) throws -> TranscriptDelta? {
        try Database.readSQLite(.file(history)) { db in
            // The final answer can arrive after the thread metadata has stopped changing.
            if cursor.ordinal >= 0, !cursor.pending {
                var latest: Int64 = -1
                try db.query("SELECT rollout_ordinal FROM thread_items WHERE thread_id=? ORDER BY rollout_ordinal DESC LIMIT 1",
                             binding: id) { latest = $0.number(0) }
                guard latest > cursor.ordinal else { return TranscriptDelta(cursor: cursor) }
            }
            var finalIDs = false, itemID = false, items = false
            try db.query("PRAGMA table_info(thread_turns)") { row in
                if row.text(1) == "final_agent_item_id" { finalIDs = true }
            }
            try db.query("PRAGMA table_info(thread_items)") { row in
                items = true
                if row.text(1) == "item_id" { itemID = true }
            }
            guard items else { return nil }
            let identifier = itemID ? "i.item_id" : "json_extract(i.item_json,'$.id')"
            let final = finalIDs ? """
                \(identifier) IN (SELECT final_agent_item_id FROM thread_turns
                    WHERE thread_id=?1 AND final_agent_item_id IS NOT NULL)
                """ : "json_extract(i.item_json,'$.phase')='final_answer'"
            var delta = TranscriptDelta(cursor: cursor), rows = 0
            try db.query("""
                SELECT rollout_ordinal, item_type, item_json FROM thread_items i
                WHERE thread_id=?1 AND rollout_ordinal > \(cursor.ordinal)
                  AND (item_type='userMessage' OR (item_type='agentMessage' AND \(final)))
                ORDER BY rollout_ordinal LIMIT 33
                """, binding: id) { row in
                guard rows < 32 else { delta.cursor.pending = true; return }
                rows += 1
                delta.cursor.ordinal = row.number(0)
                guard let item = object(Data(row.text(2).utf8)) else { return }
                let user = row.text(1) == "userMessage"
                delta.append(message(user ? text(item) : item.text("text"), user: user, limit: 1600))
            }
            return delta.cursor.ordinal < 0 ? nil : delta
        }
    }

    private func appended(_ file: URL, after previous: SummaryCursor, antigravity: Bool) throws -> TranscriptDelta {
        var delta = TranscriptDelta(cursor: previous)
        guard let stamp = FileStamp(file) else { return delta }
        if let last = previous.stamp, last.device != stamp.device || last.inode != stamp.inode || stamp.size < previous.offset {
            delta.cursor.offset = 0
        }
        delta.cursor.stamp = stamp
        guard stamp.size > delta.cursor.offset else { return delta }
        guard let stream = fopen(file.path, "r") else { throw Problem("无法读取对话记录。") }
        var line: UnsafeMutablePointer<CChar>?, capacity = 0
        defer { free(line); fclose(stream) }
        guard fseeko(stream, delta.cursor.offset, SEEK_SET) == 0 else { throw Problem("无法定位新增问答。") }
        let input = Data("USER_INPUT".utf8), reply = Data("PLANNER_RESPONSE".utf8), marker = Data("message".utf8)
        while delta.cursor.offset < stamp.size {
            let size = getline(&line, &capacity, stream)
            guard size > 0, let line, line[size - 1] == 10 else { break }
            let bytes = Data(bytesNoCopy: line, count: size, deallocator: .none)
            delta.cursor.offset += Int64(size)
            if antigravity {
                let header = bytes.prefix(512)
                guard header.range(of: input) != nil || header.range(of: reply) != nil,
                      let row = object(bytes) else { continue }
                if let index = row.number("step_index") {
                    guard Int64(index) > delta.cursor.ordinal else { continue }
                    delta.cursor.ordinal = Int64(index)
                }
                let user = row.text("type") == "USER_INPUT" && row.text("source") == "USER_EXPLICIT"
                guard user || row.text("type") == "PLANNER_RESPONSE" else { continue }
                delta.append(message(row.text("content"), user: user, limit: 1600))
            } else {
                let header = bytes.prefix(512)
                guard header.range(of: marker) != nil,
                      let row = object(bytes), let payload = row["payload"] as? [String: Any] else { continue }
                switch payload.text("type") {
                case "user_message": delta.append(message(payload.text("message"), user: true, limit: 1600))
                case "agent_message" where payload.text("phase") != "commentary":
                    delta.append(message(payload.text("message"), user: false, limit: 1600))
                case "message" where payload.text("role") == "user":
                    delta.append(message(text(payload), user: true, limit: 1600))
                case "message" where payload.text("role") == "assistant" && payload.text("phase") == "final_answer":
                    delta.append(message(text(payload), user: false, limit: 1600))
                default: continue
                }
            }
            if delta.messages.count == 32 {
                delta.cursor.pending = delta.cursor.offset < stamp.size
                break
            }
        }
        return delta
    }
}
