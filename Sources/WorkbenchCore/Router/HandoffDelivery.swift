import Foundation
import Instrument

struct HandoffDelivery: Sendable {
    let ledger: FactoryLedger
    let profile: URL
    let task: String
    let target: WorkSource
    private var keys: [String] { [task, target.client.rawValue, target.conversation] }

    struct Uncertain: LocalizedError {
        var errorDescription: String? { "上次交接没有回执，请新开会话接收，避免重复注入。" }
    }
    private struct Progress: Codable {
        var turn: Int64 = 0
        var transcripts = [String: SummaryCursor]()
        var omitted = [String: String]()
    }
    private struct Watermark {
        var sequence: Int64 = 0
        var progress = Progress()
        var pending = false
    }

    private func watermark() throws -> Watermark {
        try ledger.inspect { db in
            try db.rows("""
                SELECT last_seq,cursors_json,delivery_status FROM handoff_watermarks
                WHERE task_id=? AND client=? AND session_id=?
                """, keys) { row in
                Watermark(sequence: row.number(0), progress: try JSONDecoder().decode(Progress.self, from: Data(row.text(1).utf8)),
                          pending: row.text(2) == "pending")
            }.first ?? Watermark()
        } ?? Watermark()
    }

    var needsNewSession: Bool { get throws { try watermark().pending } }

    func omitted(_ id: String) throws -> String? { try watermark().progress.omitted[id] }

    // Never hold the SQLite writer while opening another provider's transcript or awaiting its reply.
    func prepare(for adapter: AgentProfile.Adapter, tokens: Int = 16_000, suppliedResult: String = "",
                 freshSession: Bool = false) throws -> HandoffContext {
        var mark = try watermark()
        guard !mark.pending, !target.conversation.isEmpty else { throw Uncertain() }
        let events = try ledger.history(for: task)
        let probe = ContextProbe(profile: profile)
        var items = [HandoffContext.Item]()
        var sources = [String: Bool]()
        var scope: RouterScope?
        let result = try previousResult(suppliedResult)
        for record in events where !freshSession {
            let event = record.activity
            let source = event.source
            if source.client == target.client && source.conversation == target.conversation { continue }
            if !result.isEmpty, event.executionID == suppliedResult, event.outcome == .done || event.outcome == .rejected { continue }
            if event.id > mark.sequence {
                let id = "e\(event.id)"
                let kind: HandoffContext.Kind = !event.ask.isEmpty || event.outcome == .rejected ? .comment :
                    event.executionID != nil && event.outcome == .active ? .automated : .activity
                items.append(.init(id, kind, Evidence.redact(event.headline)))
                if !event.deliverable.isEmpty {
                    items.append(.init(id + "d", .assistant, Evidence.redact(event.deliverable)))
                }
                for (index, file) in event.media.enumerated() {
                    items.append(.init(id + "f\(index)", .fileChange, Evidence.redact(file.caption)))
                }
            }
            guard !source.conversation.isEmpty, event.executionID == nil else { continue }
            let key = source.client.rawValue + ":" + source.conversation
            guard sources[key] == nil else { continue }
            sources[key] = true
            if scope == nil { scope = try probe.scope() }
            guard let hit = probe.rows(source.client, .one(source.conversation), scope: scope).first else { continue }
            var cursor = mark.progress.transcripts[key] ?? SummaryCursor()
            repeat {
                let delta = try probe.transcript.delta(hit, after: cursor)
                for (index, message) in delta.messages.enumerated() {
                    let id = "t\(event.id)-\(cursor.ordinal)-\(cursor.offset)-\(index)"
                    items.append(.init(id, message["role"] == "user" ? .human : .assistant, message["text"] ?? ""))
                }
                cursor = delta.cursor
            } while cursor.pending
            mark.progress.transcripts[key] = cursor
        }
        items += try activity(after: &mark.progress.turn, instructionsOnly: freshSession)
        // Appending last also reserves the first omission pointers for the predecessor.
        items += result
        let context = HandoffContext(items, for: adapter, tokens: tokens, freshSession: freshSession)
        if !items.isEmpty { mark.progress.omitted = context.omitted }
        let payload = String(decoding: try JSONEncoder().encode(mark.progress), as: UTF8.self)
        let through = events.last?.id ?? mark.sequence
        try ledger.orchestrate { db in
            guard try db.execute("""
                INSERT INTO handoff_watermarks(task_id,client,session_id,last_seq,pending_seq,cursors_json,delivery_status)
                VALUES(?,?,?,?,?,?,'pending')
                ON CONFLICT(task_id,client,session_id) DO UPDATE SET pending_seq=excluded.pending_seq,
                  cursors_json=excluded.cursors_json,delivery_status='pending'
                WHERE delivery_status!='pending' AND last_seq=excluded.last_seq
                """, keys + [String(mark.sequence), String(through), payload]) else { throw Uncertain() }
        }
        return context
    }

    func confirm(_ db: FactoryConnection) throws {
        guard try db.consumeHandoff(task: task, target: target) else { throw Uncertain() }
    }
}

extension FactoryConnection {
    @discardableResult
    func consumeHandoff(task: String, target: WorkSource) throws -> Bool {
        try execute("""
            UPDATE handoff_watermarks SET delivery_status='inline',last_seq=pending_seq,pending_seq=NULL
            WHERE task_id=? AND client=? AND session_id=? AND delivery_status='pending'
            """, [task, target.client.rawValue, target.conversation])
    }
}
