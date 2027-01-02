import Foundation
import Instrument

package struct CoordinatorLedger: Sendable {
    static let changed = Notification.Name("app.bigbrother.mac.coordinator.changed")
    package static let hotWindowLimit = 60
    package static let pageLimit = 40
    let root: URL
    var directory: URL { root.appending(path: "Coordinator") }
    var file: URL { directory.appending(path: "coordinator.sqlite") }
    var channel: String {
        let path = directory.path
        return path.hasPrefix("/private/var/") ? String(path.dropFirst("/private".count)) : path
    }

    package init(root: URL) { self.root = root }

    @MainActor package func observe(action: @escaping @MainActor @Sendable () -> Void) -> NSObjectProtocol {
        DistributedNotificationCenter.default().addObserver(forName: Self.changed, object: channel, queue: .main) { _ in
            Task { @MainActor in action() }
        }
    }

    var hasLedger: Bool { (FileStamp(file)?.size ?? 0) > 0 }

    func notifyChanged() {
        DistributedNotificationCenter.default().postNotificationName(Self.changed, object: channel, userInfo: nil, deliverImmediately: true)
    }

    func withRead(_ body: (CoordinatorDB) throws -> Void) throws {
        guard hasLedger else { return }
        let db = try CoordinatorDB(file, writing: false)
        defer { db.releaseMemory() }
        try body(db)
    }

    func withWrite(notify: Bool = true, _ body: (CoordinatorDB) throws -> Void) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let db = try CoordinatorDB(file, writing: true)
        defer { db.releaseMemory() }
        try db.transaction { try body(db) }
        if notify { notifyChanged() }
    }

    package static func nowMs(_ date: Date = Date()) -> Int64 { Int64(date.timeIntervalSince1970 * 1000) }
    static func shortID(_ prefix: String = "") -> String {
        let token = String(UUID().uuidString.prefix(8)).lowercased()
        return prefix.isEmpty ? token : "\(prefix)-\(token)"
    }

    static func stripStateEnvelope(_ text: String) -> String {
        guard text.range(of: "<meridian-state", options: .caseInsensitive) != nil else {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var result = text, cursor = result.startIndex
        while let start = result.range(of: "<meridian-state", options: .caseInsensitive, range: cursor..<result.endIndex) {
            let after = start.upperBound
            guard after == result.endIndex || result[after] == ">" || result[after].isWhitespace else { cursor = after; continue }
            if let openEnd = result.range(of: ">", range: after..<result.endIndex),
               let closeEnd = result.range(of: "</meridian-state>", options: .caseInsensitive, range: openEnd.upperBound..<result.endIndex) {
                result.removeSubrange(start.lowerBound..<closeEnd.upperBound); cursor = start.lowerBound
            } else { result.removeSubrange(start.lowerBound..<result.endIndex); break }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3000...0x303F, 0x3400...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x20000...0x2A6DF: true
        default: false
        }
    }

    // Paper §4.1: ~750 CJK chars or ~2,000 ASCII chars ~= 500 tokens.
    static func estimateTokens(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var cjk = 0, other = 0
        for scalar in text.unicodeScalars { if isCJK(scalar) { cjk += 1 } else { other += 1 } }
        return max(1, (cjk * 2 + 2) / 3 + (other + 3) / 4)
    }

    func activeSegment() throws -> CoordinatorSegment? { var out: CoordinatorSegment?; try withRead { out = try $0.fetchActiveSegment() }; return out }
    func segment(id: String) throws -> CoordinatorSegment? { var out: CoordinatorSegment?; try withRead { out = try $0.fetchSegment(id: id) }; return out }
    @discardableResult
    func ensureActiveSegment(nowMs: Int64 = Self.nowMs()) throws -> CoordinatorSegment {
        if let existing = try activeSegment() { return existing }
        var out: CoordinatorSegment?; try withWrite { out = try $0.ensureActiveSegment(nowMs: nowMs) }; return out!
    }
    func updateSegmentSession(id: String, acpSessionID: String?, nowMs: Int64 = Self.nowMs()) throws {
        try withWrite(notify: false) { _ = try $0.run("UPDATE coordinator_segments SET acp_session_id = ?, updated_at = ? WHERE id = ?", [.opt(acpSessionID), .int(nowMs), .text(id)]) }
    }

    @discardableResult
    func startFreshSegment(handoffHeader: String = "", acpSessionID: String? = nil, nowMs: Int64 = Self.nowMs()) throws -> CoordinatorSegment {
        var fresh: CoordinatorSegment?
        try withWrite { db in
            let previous = try db.fetchActiveSegment()
            if let previous {
                try db.run("UPDATE coordinator_segments SET status = 'archived', updated_at = ? WHERE id = ?", [.int(nowMs), .text(previous.id)])
                try db.run("DELETE FROM delivery_baseline WHERE segment_id = ?", [.text(previous.id)])
            }
            let maxSeq = try db.scalarInt("SELECT COALESCE(MAX(seq), 0) FROM coordinator_messages") ?? 0
            fresh = try db.insertSegment(parentID: previous?.id, acpSessionID: acpSessionID, handoffHeader: handoffHeader, coveredThroughSeq: maxSeq, nowMs: nowMs)
        }
        return fresh!
    }

    @discardableResult
    func rolloverSegment(from currentSegmentID: String, coveredThroughSeq: Int64, expectedCoveredCount: Int? = nil,
                         handoffHeader: String, carriedWorkingStateIDs: [String] = [], acpSessionID: String? = nil,
                         markerText: String = "更早对话已归档摘要 · 生效偏好已保留", nowMs: Int64 = Self.nowMs()) throws -> CoordinatorSegment {
        var fresh: CoordinatorSegment?
        try withWrite { db in
            guard let current = try db.fetchSegment(id: currentSegmentID), current.status == .active else {
                throw Problem("目标分段已归档，无法提交摘要切换。")
            }
            if let expectedCoveredCount {
                let actual = Int(try db.scalarInt("SELECT COUNT(*) FROM coordinator_messages WHERE segment_id = ? AND seq <= ?",
                                                  [.text(currentSegmentID), .int(coveredThroughSeq)]) ?? 0)
                guard actual == expectedCoveredCount else { throw Problem("分段消息快照已变化，跳过本次归档切换。") }
            }
            try db.run("UPDATE coordinator_segments SET status = 'archived', updated_at = ? WHERE id = ?", [.int(nowMs), .text(currentSegmentID)])
            try db.run("DELETE FROM delivery_baseline WHERE segment_id = ?", [.text(currentSegmentID)])
            for wsID in carriedWorkingStateIDs {
                try db.run("UPDATE working_state_entries SET handoff_at = ? WHERE id = ?", [.int(nowMs), .text(wsID)])
            }
            let seg = try db.insertSegment(parentID: currentSegmentID, acpSessionID: acpSessionID, handoffHeader: handoffHeader,
                                           coveredThroughSeq: coveredThroughSeq, nowMs: nowMs)
            if !markerText.isEmpty {
                _ = try Self.insertMessage(db, CoordinatorMessageInput(segmentID: seg.id, role: .compaction, text: markerText, indexInSearch: false), nowMs: nowMs)
            }
            fresh = seg
        }
        return fresh!
    }

    @discardableResult
    func appendMessage(_ input: CoordinatorMessageInput, nowMs: Int64 = Self.nowMs()) throws -> CoordinatorMessage {
        var out: CoordinatorMessage?
        try withWrite { out = try Self.insertMessage($0, input, nowMs: nowMs) }
        return out!
    }

    static func insertMessage(_ db: CoordinatorDB, _ input: CoordinatorMessageInput, nowMs: Int64) throws -> CoordinatorMessage {
        let segID = (input.segmentID?.isEmpty == false) ? input.segmentID! : try db.ensureActiveSegment(nowMs: nowMs).id
        let msgID = input.id.flatMap { $0.isEmpty ? nil : $0 } ?? shortID("msg")
        let cleanText = stripStateEnvelope(input.text), tokens = estimateTokens(cleanText)
        let attachJSON = try CoordinatorDB.encodeAttachments(input.attachments)
        let cardJSON = try input.card.map(CoordinatorDB.encodeCard)
        let traceJSON = try input.trace.map(CoordinatorDB.encodeTrace)
        try db.run("""
            INSERT INTO coordinator_messages (id, segment_id, role, text, attachments_json, card_json, trace_json, est_tokens, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [.text(msgID), .text(segID), .text(input.role.rawValue), .text(cleanText),
                  .text(attachJSON), .opt(cardJSON), .opt(traceJSON), .int(Int64(tokens)), .int(nowMs)])
        let seq = db.lastInsertRowID
        try db.run("UPDATE coordinator_segments SET est_tokens = est_tokens + ?, turn_count = turn_count + ?, updated_at = ? WHERE id = ?",
                   [.int(Int64(tokens)), .int(input.role == .user ? 1 : 0), .int(nowMs), .text(segID)])
        let msg = CoordinatorMessage(seq: seq, id: msgID, segmentID: segID, role: input.role, text: cleanText,
                                     attachments: input.attachments, card: input.card, trace: input.trace, estTokens: tokens, createdAtMs: nowMs)
        if input.indexInSearch && input.role != .compaction {
            try insertSearchRow(db, message: msg, project: input.project.isEmpty ? (input.card?.project ?? "") : input.project,
                                taskID: input.taskID.isEmpty ? (input.card?.taskID ?? "") : input.taskID)
        }
        return msg
    }

    @discardableResult
    func updateMessage(id: String, text: String? = nil, card: CoordinatorCard? = nil, trace: CoordinatorTrace? = nil,
                       project: String = "", taskID: String = "", nowMs: Int64 = Self.nowMs()) throws -> CoordinatorMessage? {
        var out: CoordinatorMessage?
        try withWrite { db in
            guard var cur = try db.fetchMessage(id: id) else { return }
            let oldTokens = cur.estTokens
            if let text { cur.text = Self.stripStateEnvelope(text) }
            if let card { cur.card = card }
            if let trace { cur.trace = trace }
            cur.estTokens = Self.estimateTokens(cur.text)
            let cardJSON = try cur.card.map(CoordinatorDB.encodeCard)
            let traceJSON = try cur.trace.map(CoordinatorDB.encodeTrace)
            try db.run("UPDATE coordinator_messages SET text = ?, card_json = ?, trace_json = ?, est_tokens = ? WHERE id = ?",
                       [.text(cur.text), .opt(cardJSON), .opt(traceJSON), .int(Int64(cur.estTokens)), .text(id)])
            if cur.estTokens != oldTokens {
                try db.run("UPDATE coordinator_segments SET est_tokens = MAX(0, est_tokens + ?), updated_at = ? WHERE id = ?",
                           [.int(Int64(cur.estTokens - oldTokens)), .int(nowMs), .text(cur.segmentID)])
            }
            if cur.role != .compaction {
                try Self.upsertSearchRow(db, message: cur, project: project.isEmpty ? (cur.card?.project ?? "") : project,
                                         taskID: taskID.isEmpty ? (cur.card?.taskID ?? "") : taskID)
            }
            out = cur
        }
        return out
    }

    func message(id: String) throws -> CoordinatorMessage? { var out: CoordinatorMessage?; try withRead { out = try $0.fetchMessage(id: id) }; return out }
    func recentMessages(limit: Int = hotWindowLimit) throws -> [CoordinatorMessage] {
        var out = [CoordinatorMessage](); try withRead { out = try $0.messages("\(CoordinatorDB.messageSelect) ORDER BY seq DESC LIMIT ?", [.int(Int64(min(max(1, limit), 200)))]).reversed() }; return out
    }
    func olderMessages(beforeSeq: Int64, limit: Int = pageLimit) throws -> [CoordinatorMessage] { try olderMessagesPage(beforeSeq: beforeSeq, limit: limit).messages }
    package func olderMessagesPage(beforeSeq: Int64, limit: Int = pageLimit) throws -> CoordinatorMessagePage {
        let cap = min(max(1, limit), 200); var out = CoordinatorMessagePage(messages: [], hasMore: false)
        try withRead { db in let rows = try db.messages("\(CoordinatorDB.messageSelect) WHERE seq < ? ORDER BY seq DESC LIMIT ?", [.int(beforeSeq), .int(Int64(cap + 1))]); out = CoordinatorMessagePage(messages: Array(rows.prefix(cap)).reversed(), hasMore: rows.count > cap) }
        return out
    }
    package func hotSnapshot(limit: Int = hotWindowLimit, nowMs: Int64 = Self.nowMs()) throws -> CoordinatorHotSnapshot {
        let cap = min(max(1, limit), 200); var out = CoordinatorHotSnapshot(messages: [], hasOlder: false, workingState: [])
        try withRead { db in let rows = try db.messages("\(CoordinatorDB.messageSelect) ORDER BY seq DESC LIMIT ?", [.int(Int64(cap + 1))]); out = CoordinatorHotSnapshot(messages: Array(rows.prefix(cap)).reversed(), hasOlder: rows.count > cap, workingState: try Self.activeWorkingState(db, nowMs: nowMs)) }
        return out
    }

    func messages(inSegment segmentID: String, afterSeq: Int64 = 0, throughSeq: Int64? = nil, limit: Int = 500) throws -> [CoordinatorMessage] {
        var out = [CoordinatorMessage]()
        try withRead { db in
            var sql = "\(CoordinatorDB.messageSelect) WHERE segment_id = ? AND seq > ?", params: [SQLValue] = [.text(segmentID), .int(afterSeq)]
            if let throughSeq { sql += " AND seq <= ?"; params.append(.int(throughSeq)) }
            out = try db.messages(sql + " ORDER BY seq ASC LIMIT ?", params + [.int(Int64(min(max(1, limit), 2000)))])
        }
        return out
    }

    func messageCount(inSegment segmentID: String, throughSeq: Int64) throws -> Int {
        var n = 0
        try withRead { n = Int(try $0.scalarInt("SELECT COUNT(*) FROM coordinator_messages WHERE segment_id = ? AND seq <= ?", [.text(segmentID), .int(throughSeq)]) ?? 0) }
        return n
    }

    package func meta(_ key: String) throws -> String? { var out: String?; try withRead { out = try $0.meta(key) }; return out }
    func setMeta(_ key: String, value: String) throws { try withWrite(notify: false) { try $0.setMeta(key, value: value) } }

    @discardableResult
    package func maintain(nowMs: Int64 = Self.nowMs(), inboxRetentionDays: Int = 14, maxWorkingStateEvents: Int = 5000) throws -> CoordinatorMaintenanceReport {
        guard hasLedger else { return .init(prunedInbox: 0, prunedWorkingStateEvents: 0, checkpointed: false) }
        let db = try CoordinatorDB(file, writing: true)
        defer { db.releaseMemory() }
        let cutoff = nowMs - Int64(max(1, inboxRetentionDays)) * 86_400_000, offset = Int64(max(0, maxWorkingStateEvents - 1))
        var inbox = 0, evs = 0
        try db.transaction {
            inbox = try db.run("DELETE FROM coordinator_inbox WHERE status IN ('done','skipped','expired','abandoned') AND updated_at < ?", [.int(cutoff)])
            evs = try db.run("DELETE FROM working_state_events WHERE seq < COALESCE((SELECT seq FROM working_state_events ORDER BY seq DESC LIMIT 1 OFFSET ?), 0)", [.int(offset)])
        }
        try db.checkpointAndRelease()
        return .init(prunedInbox: inbox, prunedWorkingStateEvents: evs, checkpointed: true)
    }
}
