import Foundation
import Instrument

extension CoordinatorLedger {
    static let reportBeatMs: Int64 = 2_000
    static let claimLeaseMs: Int64 = 300_000
    static let maxAutoWakesPerMinute = 3
    static let wakeWindowMs: Int64 = 60_000
    private static let inboxSelect = "SELECT seq, type, source, task_id, payload_json, dedupe_key, not_before_ms, status, awaiting_idle, attempts, claim_until_ms, created_at, updated_at FROM coordinator_inbox"

    private static func decodeInbox(_ r: SQLRow) -> CoordinatorInboxItem {
        CoordinatorInboxItem(
            seq: r.int(0), notBeforeMs: r.int(6), createdAtMs: r.int(11), updatedAtMs: r.int(12),
            claimUntilMs: r.optInt(10), type: CoordinatorInboxType(rawValue: r.text(1)) ?? .taskEvent,
            status: CoordinatorInboxStatus(rawValue: r.text(7)) ?? .pending,
            source: r.text(2), payloadJSON: r.text(4), dedupeKey: r.text(5), taskID: r.optText(3),
            awaitingIdle: r.int(8) != 0, attempts: Int(r.int(9))
        )
    }

    private static func fetchInbox(_ db: CoordinatorDB, _ sql: String, _ params: [SQLValue] = []) throws -> [CoordinatorInboxItem] {
        var out = [CoordinatorInboxItem]()
        try db.each(sql, params) { out.append(decodeInbox($0)) }
        return out
    }

    private static func decodeOutbox(_ r: SQLRow) -> CoordinatorOutboxItem {
        CoordinatorOutboxItem(seq: r.int(0), createdAtMs: r.int(6), kind: r.text(1), segmentID: r.text(2),
                              dedupeKey: r.text(4), payloadJSON: r.text(5), messageID: r.optText(3))
    }

    @discardableResult
    func enqueueInbox(type: CoordinatorInboxType, source: String, taskID: String? = nil, payloadJSON: String,
                      dedupeKey: String, notBeforeMs: Int64? = nil, awaitingIdle: Bool = false,
                      coalesceBeat: Bool = false, replaceOpenForTask: Bool = false,
                      nowMs: Int64 = Self.nowMs()) throws -> CoordinatorInboxItem? {
        var out: CoordinatorInboxItem?
        try withWrite(notify: false) {
            out = try Self.insertInbox($0, type: type, source: source, taskID: taskID, payloadJSON: payloadJSON,
                                       dedupeKey: dedupeKey, notBeforeMs: notBeforeMs, awaitingIdle: awaitingIdle,
                                       coalesceBeat: coalesceBeat, replaceOpenForTask: replaceOpenForTask, nowMs: nowMs)
        }
        return out
    }

    private static func insertInbox(_ db: CoordinatorDB, type: CoordinatorInboxType, source: String, taskID: String?,
                                    payloadJSON: String, dedupeKey: String, notBeforeMs: Int64?, awaitingIdle: Bool,
                                    coalesceBeat: Bool, replaceOpenForTask: Bool, nowMs: Int64) throws -> CoordinatorInboxItem? {
        if try db.scalarInt("SELECT 1 FROM coordinator_inbox WHERE dedupe_key = ? LIMIT 1", [.text(dedupeKey)]) != nil { return nil }
        if replaceOpenForTask, let taskID, !taskID.isEmpty,
           let openSeq = try db.scalarInt("SELECT seq FROM coordinator_inbox WHERE status = 'pending' AND type = ? AND task_id = ? ORDER BY seq DESC LIMIT 1",
                                          [.text(type.rawValue), .text(taskID)]) {
            try db.run("UPDATE coordinator_inbox SET payload_json = ?, dedupe_key = ?, awaiting_idle = MAX(awaiting_idle, ?), updated_at = ? WHERE seq = ?",
                       [.text(payloadJSON), .text(dedupeKey), .flag(awaitingIdle), .int(nowMs), .int(openSeq)])
            return try fetchInbox(db, "\(inboxSelect) WHERE seq = ?", [.int(openSeq)]).first
        }
        let scheduledMs: Int64
        if let notBeforeMs { scheduledMs = notBeforeMs }
        else if coalesceBeat {
            let shared = try db.scalarInt("SELECT MIN(not_before_ms) FROM coordinator_inbox WHERE status = 'pending' AND type IN ('task_event','approval_event') AND not_before_ms > ?", [.int(nowMs)])
            scheduledMs = shared ?? (nowMs + reportBeatMs)
        } else { scheduledMs = nowMs }
        let inserted = try db.run("""
            INSERT OR IGNORE INTO coordinator_inbox
            (type, source, task_id, payload_json, dedupe_key, not_before_ms, status, awaiting_idle, attempts, claim_until_ms, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, 'pending', ?, 0, NULL, ?, ?)
            """, [.text(type.rawValue), .text(source), .opt(taskID), .text(payloadJSON), .text(dedupeKey),
                  .int(scheduledMs), .flag(awaitingIdle), .int(nowMs), .int(nowMs)])
        guard inserted > 0 else { return nil }
        return try fetchInbox(db, "\(inboxSelect) WHERE seq = ?", [.int(db.lastInsertRowID)]).first
    }

    @discardableResult
    func recoverStaleClaims(nowMs: Int64 = Self.nowMs()) throws -> Int {
        guard hasLedger else { return 0 }
        var n = 0
        try withWrite(notify: false) {
            n = try $0.run("UPDATE coordinator_inbox SET status = 'pending', claim_until_ms = NULL, updated_at = ? WHERE status = 'claimed' AND (claim_until_ms IS NULL OR claim_until_ms <= ?)",
                           [.int(nowMs), .int(nowMs)])
        }
        return n
    }

    @discardableResult
    func releaseAwaitingIdle(nowMs: Int64 = Self.nowMs()) throws -> Int {
        guard hasLedger else { return 0 }
        var n = 0
        try withWrite(notify: false) {
            n = try $0.run("UPDATE coordinator_inbox SET awaiting_idle = 0, updated_at = ? WHERE status = 'pending' AND awaiting_idle = 1", [.int(nowMs)])
        }
        return n
    }

    func nextInboxDueMs(isTurnActive: Bool = false) throws -> Int64? {
        var out: Int64?
        try withRead {
            let filter = isTurnActive ? "AND type = 'user_message'" : ""
            out = try $0.scalarInt("SELECT MIN(not_before_ms) FROM coordinator_inbox WHERE status = 'pending' AND awaiting_idle = 0 \(filter)")
        }
        return out
    }

    func claimDueInbox(isTurnActive: Bool, nowMs: Int64 = Self.nowMs(), limit: Int = 20) throws -> [CoordinatorInboxItem] {
        guard !isTurnActive, hasLedger else { return [] }
        var out = [CoordinatorInboxItem]()
        try withWrite(notify: false) { db in
            try db.run("UPDATE coordinator_inbox SET status = 'pending', claim_until_ms = NULL, updated_at = ? WHERE status = 'claimed' AND (claim_until_ms IS NULL OR claim_until_ms <= ?)",
                       [.int(nowMs), .int(nowMs)])
            let due = try Self.fetchInbox(db, "\(Self.inboxSelect) WHERE status = 'pending' AND awaiting_idle = 0 AND not_before_ms <= ? ORDER BY seq ASC LIMIT ?",
                                          [.int(nowMs), .int(Int64(max(1, limit)))])
            guard !due.isEmpty else { return }
            let leaseUntil = nowMs + Self.claimLeaseMs
            for item in due {
                try db.run("UPDATE coordinator_inbox SET status = 'claimed', attempts = attempts + 1, claim_until_ms = ?, updated_at = ? WHERE seq = ?",
                           [.int(leaseUntil), .int(nowMs), .int(item.seq)])
            }
            let seqs = due.map { String($0.seq) }.joined(separator: ",")
            out = try Self.fetchInbox(db, "\(Self.inboxSelect) WHERE seq IN (\(seqs)) ORDER BY seq ASC")
        }
        return out
    }

    func finishInbox(seqs: [Int64], status: CoordinatorInboxStatus = .done, nowMs: Int64 = Self.nowMs()) throws {
        guard !seqs.isEmpty else { return }
        try withWrite(notify: false) { db in
            for seq in seqs {
                try db.run("UPDATE coordinator_inbox SET status = ?, claim_until_ms = NULL, updated_at = ? WHERE seq = ?",
                           [.text(status.rawValue), .int(nowMs), .int(seq)])
            }
        }
    }

    func deferInbox(seqs: [Int64], notBeforeMs: Int64, awaitingIdle: Bool = false, nowMs: Int64 = Self.nowMs()) throws {
        guard !seqs.isEmpty else { return }
        try withWrite(notify: false) { db in
            for seq in seqs {
                try db.run("UPDATE coordinator_inbox SET status = 'pending', not_before_ms = ?, awaiting_idle = ?, claim_until_ms = NULL, updated_at = ? WHERE seq = ?",
                           [.int(notBeforeMs), .flag(awaitingIdle), .int(nowMs), .int(seq)])
            }
        }
    }

    func tryConsumeAutoWakeSlot(nowMs: Int64 = Self.nowMs()) throws -> (allowed: Bool, retryAtMs: Int64?) {
        var result: (Bool, Int64?) = (true, nil)
        try withWrite(notify: false) { db in
            let raw = try db.meta("rolling_wake_timestamps_json") ?? "[]"
            let stamps = raw.trimmingCharacters(in: CharacterSet(charactersIn: "[] \n")).split(separator: ",").compactMap { Int64($0.trimmingCharacters(in: .whitespaces)) }
            var recent = stamps.filter { $0 >= nowMs - Self.wakeWindowMs }.sorted()
            guard recent.count < Self.maxAutoWakesPerMinute else { result = (false, (recent.first ?? nowMs) + Self.wakeWindowMs); return }
            recent.append(nowMs)
            try db.setMeta("rolling_wake_timestamps_json", value: "[\(recent.map(String.init).joined(separator: ","))]")
        }
        return result
    }

    @discardableResult
    func appendOutbox(kind: String, segmentID: String, messageID: String? = nil, dedupeKey: String,
                      payloadJSON: String = "{}", nowMs: Int64 = Self.nowMs()) throws -> CoordinatorOutboxItem? {
        var out: CoordinatorOutboxItem?
        try withWrite(notify: false) { db in
            let n = try db.run("INSERT OR IGNORE INTO coordinator_outbox (kind, segment_id, message_id, dedupe_key, payload_json, created_at) VALUES (?, ?, ?, ?, ?, ?)",
                               [.text(kind), .text(segmentID), .opt(messageID), .text(dedupeKey), .text(payloadJSON), .int(nowMs)])
            guard n > 0 else { return }
            try db.query("SELECT seq, kind, segment_id, message_id, dedupe_key, payload_json, created_at FROM coordinator_outbox WHERE seq = ?",
                         [.int(db.lastInsertRowID)]) { out = Self.decodeOutbox($0); $1 = true }
        }
        return out
    }

    func recentOutbox(limit: Int = 20) throws -> [CoordinatorOutboxItem] {
        var out = [CoordinatorOutboxItem]()
        try withRead { db in
            try db.each("SELECT seq, kind, segment_id, message_id, dedupe_key, payload_json, created_at FROM coordinator_outbox ORDER BY seq DESC LIMIT ?",
                        [.int(Int64(max(1, limit)))]) { out.append(Self.decodeOutbox($0)) }
        }
        return out
    }

    static func truncateReport(_ text: String, taskID: String, maxTokens: Int = 4_000, edgeTokens: Int = 800) -> String {
        guard estimateTokens(text) > maxTokens else { return text }
        let scalars = Array(text.unicodeScalars)
        func take(_ slice: [Unicode.Scalar]) -> String {
            var cjk = 0, other = 0, n = 0
            for s in slice {
                if isCJK(s) { cjk += 1 } else { other += 1 }
                if (cjk * 2 + 2) / 3 + (other + 3) / 4 > edgeTokens { break }
                n += 1
            }
            return String(String.UnicodeScalarView(slice.prefix(n)))
        }
        let head = take(scalars), tail = String(take(Array(scalars.reversed())).reversed())
        return "\(head)\n\n[... 汇报超过 \(maxTokens) tokens 已折叠；完整内容请用 meridian_work_inspect(id: \"\(taskID)\") 查看 ...]\n\n\(tail)"
    }

    func ingestFactoryEvents(from factory: FactoryLedger, isTurnActive: Bool = false,
                             publishCards: Bool = true, nowMs: Int64 = Self.nowMs()) throws -> FactoryIngestResult {
        let initialLast = Int64((try meta("last_ingested_factory_seq")) ?? "0") ?? 0
        var incoming = [WorkEvent]()
        for history in try factory.histories(afterSeq: initialLast) {
            for ev in history where ev.id > initialLast { incoming.append(ev) }
        }
        guard !incoming.isEmpty else { return FactoryIngestResult(lastSeq: initialLast, wakeItems: [], silentEvents: [], publishedCards: []) }
        var result = FactoryIngestResult(lastSeq: initialLast, wakeItems: [], silentEvents: [], publishedCards: [])
        try withWrite(notify: false) { db in
            let currentLast = Int64((try db.meta("last_ingested_factory_seq")) ?? "0") ?? 0
            var maxSeq = currentLast, latestByTask = [String: WorkEvent](), taskOrder = [String]()
            for ev in incoming where ev.id > currentLast {
                if ev.id > maxSeq { maxSeq = ev.id }
                if latestByTask[ev.taskID] == nil { taskOrder.append(ev.taskID) }
                if let cur = latestByTask[ev.taskID], cur.id >= ev.id { continue }
                latestByTask[ev.taskID] = ev
            }
            guard maxSeq > currentLast else { result = FactoryIngestResult(lastSeq: currentLast, wakeItems: [], silentEvents: [], publishedCards: []); return }
            var wakes = [CoordinatorInboxItem](), silent = [WorkEvent](), cards = [CoordinatorMessage]()
            let seg = try db.ensureActiveSegment(nowMs: nowMs)
            for taskID in taskOrder {
                guard let ev = latestByTask[taskID] else { continue }
                if ev.state == .working || ev.state == .paused { silent.append(ev); continue }
                let rawSummary = ev.state == .done ? (ev.deliverable.isEmpty ? ev.note : ev.deliverable) : ev.headline
                let summary = Self.truncateReport(rawSummary, taskID: ev.taskID)
                let payloadDict: [String: Any] = ["seq": ev.id, "task_id": ev.taskID, "project": ev.project, "title": ev.title,
                                                  "state": ev.state.rawValue, "stage": ev.stage.rawValue, "client": ev.client.rawValue, "summary": summary]
                let payloadJSON = String(decoding: try JSONSerialization.data(withJSONObject: payloadDict), as: UTF8.self)
                if let item = try Self.insertInbox(db, type: .taskEvent, source: "factory", taskID: ev.taskID,
                                                   payloadJSON: payloadJSON, dedupeKey: "factory:\(ev.id)", notBeforeMs: nil,
                                                   awaitingIdle: isTurnActive, coalesceBeat: true, replaceOpenForTask: true, nowMs: nowMs) {
                    wakes.append(item)
                    if publishCards, try db.fetchMessage(id: "evt-factory-\(ev.id)") == nil {
                        let card = CoordinatorCard(kind: ev.state == .done ? .milestone : .decision, taskID: ev.taskID,
                                                   project: ev.project, title: ev.title, summary: summary, state: ev.state.rawValue,
                                                   client: ev.client.rawValue, conversation: ev.source.conversation, media: ev.media)
                        let input = CoordinatorMessageInput(id: "evt-factory-\(ev.id)", segmentID: seg.id, role: .event,
                                                            text: "\(ev.title) · \(summary)", card: card, project: ev.project, taskID: ev.taskID)
                        cards.append(try Self.insertMessage(db, input, nowMs: nowMs))
                    }
                }
            }
            let committed = max(currentLast, maxSeq)
            try db.setMeta("last_ingested_factory_seq", value: String(committed))
            result = FactoryIngestResult(lastSeq: committed, wakeItems: wakes, silentEvents: silent, publishedCards: cards)
        }
        if !result.publishedCards.isEmpty { notifyChanged() }
        return result
    }
}
