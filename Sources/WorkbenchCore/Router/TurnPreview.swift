import Foundation
import Instrument

package struct ConversationTurnPreview: Equatable, Sendable {
    package enum ReplyKind: Equatable, Sendable {
        case answer
        case progress
        case thinking
        case pending
    }

    package let question: String
    package let reply: String
    package let replyKind: ReplyKind
    package let hasHistory: Bool

    package init(question: String, reply: String = "", replyKind: ReplyKind = .pending, hasHistory: Bool = true) {
        self.question = question
        self.reply = reply
        self.replyKind = replyKind
        self.hasHistory = hasHistory
    }
}

extension ContextProbe {
    package func latestTurn(for candidate: RouterCandidate) -> ConversationTurnPreview? {
        guard !candidate.isNew else { return nil }
        let adapter = agents.first { $0.client == candidate.client }?.adapter
            ?? (candidate.client == .antigravity ? .antigravity : candidate.client == .codex ? .codex : nil)
        return transcript.latestTurn(for: candidate, adapter: adapter)
    }
}

extension ContextTranscript {
    private static let questionLimit = 220
    private static let replyLimit = 340
    private static let maxTailScanBytes: UInt64 = 8 * 1024 * 1024

    func latestTurn(for candidate: RouterCandidate, adapter: AgentProfile.Adapter?) -> ConversationTurnPreview? {
        guard !candidate.isNew else { return nil }
        let fallbackQuestion = Self.cleanQuestion(candidate.lastUserQuestion)
        switch adapter {
        case .antigravity:
            if let turn = antigravityTurn(candidate.conversationId, fallbackQuestion: fallbackQuestion) { return turn }
        case .codex:
            if let turn = codexTurn(candidate.conversationId, fallbackQuestion: fallbackQuestion) { return turn }
        default:
            break
        }
        guard let fallbackQuestion else { return nil }
        return ConversationTurnPreview(question: fallbackQuestion, replyKind: .pending, hasHistory: false)
    }

    static func cleanQuestion(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = value.range(of: "<USER_REQUEST>") {
            value = String(value[start.upperBound...])
            if let end = value.range(of: "</USER_REQUEST>") { value = String(value[..<end.lowerBound]) }
            value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !value.isEmpty, !headers.contains(where: value.hasPrefix) else { return nil }
        let cleaned = excerpt(value, limit: questionLimit)
        return cleaned.isEmpty ? nil : cleaned
    }

    static func cleanReply(_ raw: String) -> String? {
        var value = raw
        if let start = value.range(of: "<oai-mem-citation>") {
            value = String(value[..<start.lowerBound])
        }
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        let cleaned = excerpt(value, limit: replyLimit)
        return cleaned.isEmpty ? nil : cleaned
    }

    private func reasoningText(_ item: [String: Any]) -> String? {
        if let direct = Self.cleanReply(item.text("text")) { return direct }
        for field in ["summary", "content"] {
            if let lines = item[field] as? [String] {
                let joined = lines.joined(separator: " ")
                if let cleaned = Self.cleanReply(joined) { return cleaned }
            }
            if let parts = item[field] as? [[String: Any]] {
                let joined = parts.map { $0.text("text") }.joined(separator: " ")
                if let cleaned = Self.cleanReply(joined) { return cleaned }
            }
        }
        return nil
    }

    private func assemble(question: String, answer: String?, progress: String?, thinking: String?) -> ConversationTurnPreview {
        if let answer { return ConversationTurnPreview(question: question, reply: answer, replyKind: .answer) }
        if let progress { return ConversationTurnPreview(question: question, reply: progress, replyKind: .progress) }
        if let thinking { return ConversationTurnPreview(question: question, reply: thinking, replyKind: .thinking) }
        return ConversationTurnPreview(question: question, replyKind: .pending)
    }

    private func antigravityTurn(_ id: String, fallbackQuestion: String?) -> ConversationTurnPreview? {
        guard let file = antigravityFile(id), file.exists else { return nil }
        var question: String?
        var latestAnswer: String?
        var latestProgress: String?
        var latestThinking: String?
        let userMark = Data("USER_INPUT".utf8)
        let replyMark = Data("PLANNER_RESPONSE".utf8)
        scanTail(file) { line in
            let head = line.prefix(512)
            guard head.range(of: userMark) != nil || head.range(of: replyMark) != nil,
                  let row = object(line) else { return false }
            let kind = row.text("type")
            if kind == "USER_INPUT", row.text("source") == "USER_EXPLICIT" {
                if let cleaned = Self.cleanQuestion(row.text("content")) {
                    question = cleaned
                    return true
                }
                return false
            }
            if kind == "PLANNER_RESPONSE", latestAnswer == nil {
                if let content = Self.cleanReply(row.text("content")) {
                    let tools = row["tool_calls"] as? [[String: Any]] ?? []
                    if tools.isEmpty { latestAnswer = content }
                    else if latestProgress == nil { latestProgress = content }
                } else if latestProgress == nil && latestThinking == nil,
                          let thought = Self.cleanReply(row.text("thinking")) {
                    latestThinking = thought
                }
            }
            return false
        }
        if let question {
            return assemble(question: question, answer: latestAnswer, progress: latestProgress, thinking: latestThinking)
        }
        if let fallbackQuestion, latestAnswer != nil || latestProgress != nil || latestThinking != nil {
            return assemble(question: fallbackQuestion, answer: latestAnswer, progress: latestProgress, thinking: latestThinking)
        }
        return nil
    }

    private func codexTurn(_ id: String, fallbackQuestion: String?) -> ConversationTurnPreview? {
        if history.exists, let fromHistory = codexFromHistory(id) { return fromHistory }
        guard let rollout = codexRolloutPath(id), let file = rolloutFile(rollout), file.exists else { return nil }
        var question: String?
        var latestAnswer: String?
        var latestProgress: String?
        var latestThinking: String?
        let msgMark = Data("message".utf8)
        let reasonMark = Data("reasoning".utf8)
        scanTail(file) { line in
            let head = line.prefix(512)
            guard head.range(of: msgMark) != nil || head.range(of: reasonMark) != nil,
                  let row = object(line), let payload = row["payload"] as? [String: Any] else { return false }
            switch payload.text("type") {
            case "user_message":
                if let cleaned = Self.cleanQuestion(payload.text("message")) {
                    question = cleaned
                    return true
                }
            case "agent_message":
                recordCodexReply(payload.text("message"), phase: payload.text("phase"),
                                 answer: &latestAnswer, progress: &latestProgress)
            case "message":
                let role = payload.text("role")
                if role == "user" {
                    if let cleaned = Self.cleanQuestion(text(payload)) {
                        question = cleaned
                        return true
                    }
                } else if role == "assistant" {
                    recordCodexReply(text(payload), phase: payload.text("phase"),
                                     answer: &latestAnswer, progress: &latestProgress)
                }
            case "agent_reasoning", "reasoning":
                if latestAnswer == nil && latestProgress == nil && latestThinking == nil {
                    latestThinking = reasoningText(payload)
                }
            default:
                break
            }
            return false
        }
        if let question {
            return assemble(question: question, answer: latestAnswer, progress: latestProgress, thinking: latestThinking)
        }
        if let fallbackQuestion, latestAnswer != nil || latestProgress != nil || latestThinking != nil {
            return assemble(question: fallbackQuestion, answer: latestAnswer, progress: latestProgress, thinking: latestThinking)
        }
        return nil
    }

    private func recordCodexReply(_ raw: String, phase: String, answer: inout String?, progress: inout String?) {
        guard answer == nil, let cleaned = Self.cleanReply(raw) else { return }
        if phase == "commentary" {
            if progress == nil { progress = cleaned }
        } else {
            answer = cleaned
        }
    }

    private func codexFromHistory(_ id: String) -> ConversationTurnPreview? {
        try? Database.readSQLite(.file(history)) { db in
            var userOrdinal: Int64?
            var question: String?
            // Matches the partial user-message index on thread_items(thread_id, rollout_ordinal).
            try db.query("""
                SELECT rollout_ordinal, item_json FROM thread_items
                WHERE thread_id = ? AND item_type = 'userMessage'
                ORDER BY rollout_ordinal DESC LIMIT 8
                """, binding: id) { row in
                guard question == nil, let item = object(Data(row.text(1).utf8)),
                      let cleaned = Self.cleanQuestion(text(item)) else { return }
                userOrdinal = row.number(0)
                question = cleaned
            }
            guard let userOrdinal, let question else { return nil }
            var latestAnswer: String?
            var latestProgress: String?
            var latestThinking: String?
            // Query agent messages first so long tool chains with dozens of empty reasoning items cannot hide commentary.
            try db.query("""
                SELECT item_json FROM thread_items
                WHERE thread_id = ? AND rollout_ordinal > \(userOrdinal) AND item_type = 'agentMessage'
                ORDER BY rollout_ordinal DESC LIMIT 12
                """, binding: id) { row in
                guard latestAnswer == nil, let item = object(Data(row.text(0).utf8)) else { return }
                recordCodexReply(item.text("text"), phase: item.text("phase"),
                                 answer: &latestAnswer, progress: &latestProgress)
            }
            if latestAnswer == nil && latestProgress == nil {
                try db.query("""
                    SELECT item_json FROM thread_items
                    WHERE thread_id = ? AND rollout_ordinal > \(userOrdinal) AND item_type = 'reasoning'
                    ORDER BY rollout_ordinal DESC LIMIT 12
                    """, binding: id) { row in
                    guard latestThinking == nil, let item = object(Data(row.text(0).utf8)) else { return }
                    latestThinking = reasoningText(item)
                }
            }
            return assemble(question: question, answer: latestAnswer, progress: latestProgress, thinking: latestThinking)
        }
    }

    private func codexRolloutPath(_ id: String) -> String? {
        let state = profile.appending(path: ".codex/state_5.sqlite")
        guard state.exists else { return nil }
        return try? Database.readSQLite(.file(state)) { db in
            var path: String?
            try db.query("SELECT rollout_path FROM threads WHERE id = ? LIMIT 1", binding: id) { row in
                let value = row.text(0)
                if !value.isEmpty { path = value }
            }
            return path
        }
    }

    // Stream backwards in small chunks and stop as soon as the latest user prompt is reached.
    private func scanTail(_ url: URL, visit: (Data) -> Bool) {
        guard let file = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? file.close() }
        guard var end = try? file.seekToEnd(), end > 0 else { return }
        var window: UInt64 = 65536
        var scanned: UInt64 = 0
        var carry = Data()
        var done = false
        while end > 0 && !done && scanned < Self.maxTailScanBytes {
            let size = Int(min(window, end))
            end -= UInt64(size)
            scanned += UInt64(size)
            guard (try? file.seek(toOffset: end)) != nil, var chunk = try? file.read(upToCount: size) else { break }
            chunk.append(carry)
            var right = chunk.endIndex
            chunk.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                while right > 0 && !done {
                    let begin = (bytes[..<right].lastIndex(of: 10) ?? -1) + 1
                    if begin == 0 && end != 0 { break }
                    let line = chunk[begin..<right]
                    if !line.isEmpty, visit(line) { done = true }
                    right = max(0, begin - 1)
                }
            }
            carry = chunk.prefix(min(right, 1024 * 1024))
            window = 262144
        }
    }
}
