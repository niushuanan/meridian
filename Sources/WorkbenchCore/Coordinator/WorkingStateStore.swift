import Foundation
import Instrument

extension CoordinatorLedger {
    private static let sevenDaysMs: Int64 = 7 * 86_400_000
    private static let wsSelect = "SELECT id, kind, scope, text, replaces, expires_at, supersedes, status, close_reason, close_note, source_message_id, author, inferred, updated_by, handoff_at, created_at, updated_at, closed_at FROM working_state_entries"

    private static func decodeWS(_ r: SQLRow) -> WorkingStateEntry {
        WorkingStateEntry(
            id: r.text(0), kind: WorkingStateKind(rawValue: r.text(1)) ?? .constraint, scope: r.text(2),
            text: r.text(3), replaces: r.optText(4), expiresAtMs: r.optInt(5), supersedes: r.optText(6),
            status: WorkingStateStatus(rawValue: r.text(7)) ?? .active,
            closeReason: r.optText(8).flatMap(WorkingStateCloseReason.init), closeNote: r.optText(9),
            sourceMessageID: r.optText(10), author: WorkingStateActor(rawValue: r.text(11)) ?? .user,
            inferred: r.int(12) != 0, updatedBy: WorkingStateActor(rawValue: r.text(13)) ?? .user,
            handoffAtMs: r.optInt(14), createdAtMs: r.int(15), updatedAtMs: r.int(16), closedAtMs: r.optInt(17)
        )
    }

    private static func fetchWS(_ db: CoordinatorDB, _ sql: String, _ params: [SQLValue] = []) throws -> [WorkingStateEntry] {
        var out = [WorkingStateEntry](); try db.each(sql, params) { out.append(decodeWS($0)) }; return out
    }
    static func activeWorkingState(_ db: CoordinatorDB, nowMs: Int64) throws -> [WorkingStateEntry] {
        try fetchWS(db, "\(wsSelect) WHERE status = 'active' ORDER BY updated_at DESC, created_at DESC, id ASC").map { projectVirtualExpiry($0, nowMs: nowMs) }.filter { $0.status == .active }
    }
    static func projectVirtualExpiry(_ entry: WorkingStateEntry, nowMs: Int64) -> WorkingStateEntry {
        guard entry.status == .active, let exp = entry.expiresAtMs, exp <= nowMs else { return entry }
        var copy = entry; copy.status = .done; copy.closeReason = .expired; copy.closedAtMs = exp
        copy.updatedAtMs = max(entry.updatedAtMs, exp); copy.updatedBy = .system; return copy
    }
    private static func sweepExpired(_ db: CoordinatorDB, nowMs: Int64) throws {
        var due = [(String, Int64)]()
        try db.each("SELECT id, expires_at FROM working_state_entries WHERE status = 'active' AND expires_at IS NOT NULL AND expires_at <= ?", [.int(nowMs)]) { due.append(($0.text(0), $0.int(1))) }
        for (id, exp) in due {
            try db.run("UPDATE working_state_entries SET status = 'done', close_reason = 'expired', updated_by = 'system', updated_at = MAX(updated_at, ?), closed_at = ? WHERE id = ? AND status = 'active'", [.int(exp), .int(exp), .text(id)])
            try db.run("INSERT INTO working_state_events (entry_id, action, actor, operation_id, created_at) VALUES (?, 'expire', 'system', NULL, ?)", [.text(id), .int(nowMs)])
        }
    }
    private static func existingByOperation(_ db: CoordinatorDB, opID: String?) throws -> WorkingStateEntry? {
        guard let opID, !opID.isEmpty, let eid = try db.scalarText("SELECT entry_id FROM working_state_events WHERE operation_id = ?", [.text(opID)]) else { return nil }
        return try fetchWS(db, "\(wsSelect) WHERE id = ?", [.text(eid)]).first
    }
    package func workingStateRevision() throws -> Int64 {
        var rev: Int64 = 0; try withRead { rev = try $0.scalarInt("SELECT COALESCE(MAX(seq), 0) FROM working_state_events") ?? 0 }; return rev
    }
    func workingStateEntries(includeClosed: Bool = true, nowMs: Int64 = Self.nowMs()) throws -> [WorkingStateEntry] {
        var out = [WorkingStateEntry]()
        try withRead { db in out = includeClosed ? try Self.fetchWS(db, "\(Self.wsSelect) ORDER BY updated_at DESC, created_at DESC, id ASC").map { Self.projectVirtualExpiry($0, nowMs: nowMs) } : try Self.activeWorkingState(db, nowMs: nowMs) }
        return out
    }
    @discardableResult
    package func addWorkingState(_ input: WorkingStateInput, nowMs: Int64 = Self.nowMs()) throws -> WorkingStateEntry {
        var out: WorkingStateEntry?; try withWrite { out = try Self.insertWorkingState($0, input, nowMs: nowMs) }; return out!
    }

    private static func insertWorkingState(_ db: CoordinatorDB, _ input: WorkingStateInput, nowMs: Int64) throws -> WorkingStateEntry {
        try sweepExpired(db, nowMs: nowMs)
        if let existing = try existingByOperation(db, opID: input.operationID) { return existing }
        let scope = input.scope.trimmingCharacters(in: .whitespacesAndNewlines)
        guard scope == "global" || (scope.hasPrefix("project:") && scope.count > 8) else { throw Problem("工作状态作用域必须是 global 或 project:<名称>。") }
        let text = String(input.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
        guard !text.isEmpty else { throw Problem("工作状态内容不能为空。") }
        let author: WorkingStateActor = input.author == .system ? .front : input.author
        let replaces = input.kind == .correction ? input.replaces?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        if let oldID = input.supersedes, !oldID.isEmpty {
            guard let old = try fetchWS(db, "\(wsSelect) WHERE id = ?", [.text(oldID)]).first, old.status == .active else { throw Problem("被替换的工作状态不存在或已失效。") }
            try db.run("UPDATE working_state_entries SET status = 'superseded', updated_by = ?, updated_at = ?, closed_at = ? WHERE id = ?", [.text(author.rawValue), .int(nowMs), .int(nowMs), .text(oldID)])
        }
        let id = input.id.flatMap { $0.isEmpty ? nil : $0 } ?? shortID("ws")
        try db.run("""
            INSERT INTO working_state_entries (id, kind, scope, text, replaces, expires_at, supersedes, status, close_reason, close_note,
            source_message_id, author, inferred, updated_by, handoff_at, created_at, updated_at, closed_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, 'active', NULL, NULL, ?, ?, ?, ?, NULL, ?, ?, NULL)
            """, [.text(id), .text(input.kind.rawValue), .text(scope), .text(text), .opt(replaces), .opt(input.expiresAtMs),
                  .opt(input.supersedes), .opt(input.sourceMessageID), .text(author.rawValue), .flag(input.inferred),
                  .text(author.rawValue), .int(nowMs), .int(nowMs)])
        let action = (input.supersedes?.isEmpty == false) ? "supersede" : "add"
        try db.run("INSERT INTO working_state_events (entry_id, action, actor, operation_id, created_at) VALUES (?, ?, ?, ?, ?)",
                   [.text(id), .text(action), .text(author.rawValue), .opt(input.operationID), .int(nowMs)])
        return try fetchWS(db, "\(wsSelect) WHERE id = ?", [.text(id)])[0]
    }

    @discardableResult
    package func closeWorkingState(id: String, reason: WorkingStateCloseReason, note: String? = nil, actor: WorkingStateActor = .user, operationID: String? = nil, nowMs: Int64 = Self.nowMs()) throws -> WorkingStateEntry {
        var out: WorkingStateEntry?; try withWrite { out = try Self.closeWorkingState($0, id: id, reason: reason, note: note, actor: actor, opID: operationID, nowMs: nowMs) }; return out!
    }

    private static func closeWorkingState(_ db: CoordinatorDB, id: String, reason: WorkingStateCloseReason, note: String?,
                                          actor: WorkingStateActor, opID: String?, nowMs: Int64) throws -> WorkingStateEntry {
        try sweepExpired(db, nowMs: nowMs)
        if let existing = try existingByOperation(db, opID: opID) { return existing }
        let cleanNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        if (reason == .answered || reason == .withdrawn) && (cleanNote?.isEmpty != false) {
            throw Problem("以 \(reason.rawValue) 关闭工作状态时必须填写 close_note 说明。")
        }
        guard let cur = try fetchWS(db, "\(wsSelect) WHERE id = ?", [.text(id)]).first, cur.status == .active else {
            throw Problem("目标工作状态不存在或已非生效状态。")
        }
        try db.run("UPDATE working_state_entries SET status = 'done', close_reason = ?, close_note = ?, updated_by = ?, updated_at = ?, closed_at = ? WHERE id = ?",
                   [.text(reason.rawValue), .opt(cleanNote), .text(actor.rawValue), .int(nowMs), .int(nowMs), .text(id)])
        try db.run("INSERT INTO working_state_events (entry_id, action, actor, operation_id, created_at) VALUES (?, 'close', ?, ?, ?)",
                   [.text(id), .text(actor.rawValue), .opt(opID), .int(nowMs)])
        return try fetchWS(db, "\(wsSelect) WHERE id = ?", [.text(id)])[0]
    }

    func applyCompactorDelta(compactionID: String, ops: [WorkingStateDeltaOp], allowedSourceMessageIDs: [String],
                             nowMs: Int64 = Self.nowMs()) throws -> [WorkingStateEntry] {
        var allowed = [String: Bool]()
        for id in allowedSourceMessageIDs { allowed[id] = true }
        var applied = [WorkingStateEntry]()
        try withWrite { db in
            try Self.sweepExpired(db, nowMs: nowMs)
            for (idx, op) in ops.enumerated() {
                let opID = "\(compactionID):\(idx)"
                if try Self.existingByOperation(db, opID: opID) != nil { continue }
                switch op.op {
                case "add", "supersede":
                    guard let kind = op.kind, let text = op.text, let src = op.sourceMessageID, allowed[src] == true else { continue }
                    guard try db.scalarInt("SELECT 1 FROM working_state_entries WHERE source_message_id = ? AND kind = ? LIMIT 1",
                                           [.text(src), .text(kind.rawValue)]) == nil else { continue }
                    let input = WorkingStateInput(kind: kind, scope: op.scope ?? "global", text: text, replaces: op.replaces,
                                                  expiresAtMs: op.expiresAtMs, supersedes: op.op == "supersede" ? op.targetID : nil,
                                                  sourceMessageID: src, author: .compactor, inferred: op.inferred ?? true, operationID: opID)
                    if let saved = try? Self.insertWorkingState(db, input, nowMs: nowMs) { applied.append(saved) }
                case "close":
                    guard let id = op.targetID, let reason = op.closeReason else { continue }
                    if let saved = try? Self.closeWorkingState(db, id: id, reason: reason, note: op.closeNote, actor: .compactor, opID: opID, nowMs: nowMs) { applied.append(saved) }
                case "confirm":
                    guard let id = op.targetID, let cur = try Self.fetchWS(db, "\(Self.wsSelect) WHERE id = ?", [.text(id)]).first, cur.status == .active else { continue }
                    try db.run("UPDATE working_state_entries SET updated_by = 'compactor', updated_at = ? WHERE id = ?", [.int(nowMs), .text(id)])
                    try db.run("INSERT INTO working_state_events (entry_id, action, actor, operation_id, created_at) VALUES (?, 'confirm', 'compactor', ?, ?)", [.text(id), .text(opID), .int(nowMs)])
                    if let updated = try Self.fetchWS(db, "\(Self.wsSelect) WHERE id = ?", [.text(id)]).first { applied.append(updated) }
                default: continue
                }
            }
        }
        return applied
    }

    static func renderDownwardConstraints(entries: [WorkingStateEntry], project: String? = nil, tokenCap: Int = 500, nowMs: Int64 = Self.nowMs()) -> WorkingStateRendered {
        let target = project.flatMap { $0.isEmpty ? nil : ($0.hasPrefix("project:") ? $0 : "project:\($0)") }
        let list = entries.map { projectVirtualExpiry($0, nowMs: nowMs) }.filter {
            $0.status == .active && $0.kind != .openQuestion && ($0.scope == "global" || $0.scope == target)
        }.sorted { a, b in
            let am = a.scope == target, bm = b.scope == target
            if am != bm { return am }
            return a.updatedAtMs != b.updatedAtMs ? a.updatedAtMs > b.updatedAtMs : a.id < b.id
        }
        return packLines(list, tokenCap: tokenCap, staleCount: 0)
    }

    static func renderCoordinatorBlock(entries: [WorkingStateEntry], tokenCap: Int = 2000, nowMs: Int64 = Self.nowMs()) -> WorkingStateRendered {
        let cutoff = nowMs - sevenDaysMs
        var rules = [WorkingStateEntry](), questions = [WorkingStateEntry](), closed = [WorkingStateEntry](), stale = 0
        for e in entries.map({ projectVirtualExpiry($0, nowMs: nowMs) }) {
            if e.status == .active {
                if e.kind == .openQuestion { if e.updatedAtMs < cutoff { stale += 1 } else { questions.append(e) } } else { rules.append(e) }
            } else if e.status == .done, (e.closedAtMs ?? e.updatedAtMs) >= cutoff { closed.append(e) }
        }
        let newest: (WorkingStateEntry, WorkingStateEntry) -> Bool = { $0.updatedAtMs != $1.updatedAtMs ? $0.updatedAtMs > $1.updatedAtMs : $0.id < $1.id }
        rules.sort(by: newest); questions.sort(by: newest); closed.sort(by: newest)
        let staleLine = stale > 0 ? "+\(stale) stale open questions" : ""
        let budget = max(0, tokenCap - (staleLine.isEmpty ? 0 : estimateTokens(staleLine) + 1))
        let rShare = Int(Double(budget) * 0.7), qShare = budget - rShare
        let qFirst = packLines(questions, tokenCap: qShare, staleCount: 0)
        let rPack = packLines(rules, tokenCap: rShare + max(0, qShare - qFirst.estTokens), staleCount: 0)
        let qPack = packLines(questions, tokenCap: qShare + max(0, rShare - rPack.estTokens), staleCount: 0)
        let cPack = packLines(closed, tokenCap: max(0, budget - rPack.estTokens - qPack.estTokens), staleCount: 0)
        let body = [rPack.markdown, qPack.markdown, cPack.markdown, staleLine].filter { !$0.isEmpty }.joined(separator: "\n")
        return WorkingStateRendered(markdown: body, includedIDs: rPack.includedIDs + qPack.includedIDs + cPack.includedIDs,
                                    staleOpenQuestionCount: stale, estTokens: estimateTokens(body))
    }

    private static func packLines(_ entries: [WorkingStateEntry], tokenCap: Int, staleCount: Int) -> WorkingStateRendered {
        var lines = [String](), ids = [String](), used = 0
        for e in entries {
            let tag = e.kind == .correction ? "[纠正]" : (e.kind == .constraint ? "[约束]" : "[待确认]")
            var line = "- \(tag)(\(e.scope)) \(e.text)"
            if let rep = e.replaces, !rep.isEmpty { line += "（替代：\(rep)）" }
            if e.status == .done { line += " [已关闭:\(e.closeReason?.rawValue ?? "done")\(e.closeNote.flatMap { $0.isEmpty ? nil : "：\($0)" } ?? "")]" }
            let cost = estimateTokens(line)
            if used + cost > tokenCap { continue }
            lines.append(line); ids.append(e.id); used += cost
        }
        return WorkingStateRendered(markdown: lines.joined(separator: "\n"), includedIDs: ids, staleOpenQuestionCount: staleCount, estTokens: used)
    }

    static func canonicalWorkingStateJSON(_ e: WorkingStateEntry) -> String {
        let items: [Any] = [e.status.rawValue, e.closeReason?.rawValue ?? NSNull(), e.closeNote ?? NSNull(),
                            e.kind.rawValue, e.scope, e.text, e.replaces ?? NSNull(), e.expiresAtMs ?? NSNull()]
        return String(decoding: (try? JSONSerialization.data(withJSONObject: items)) ?? Data("[]".utf8), as: UTF8.self)
    }
    static func canonicalTaskStateJSON(_ t: TaskBaselineItem) -> String {
        let items: [Any] = [t.taskID, t.project, t.title, t.state.rawValue, t.stage, t.progress, t.headline, t.deliverable]
        return String(decoding: (try? JSONSerialization.data(withJSONObject: items)) ?? Data("[]".utf8), as: UTF8.self)
    }
    func seedBaselineFromHandoff(segmentID: String, entries: [WorkingStateEntry], tasks: [TaskBaselineItem] = [], nowMs: Int64 = Self.nowMs()) throws {
        try withWrite(notify: false) { db in
            for e in entries { try Self.putBaseline(db, segmentID: segmentID, key: "ws:\(e.id)", state: Self.canonicalWorkingStateJSON(Self.projectVirtualExpiry(e, nowMs: nowMs)), nowMs: nowMs) }
            for t in tasks { try Self.putBaseline(db, segmentID: segmentID, key: "task:\(t.taskID)", state: Self.canonicalTaskStateJSON(t), nowMs: nowMs) }
        }
    }

    private static func loadBaseline(_ db: CoordinatorDB, segmentID: String) throws -> [String: String] {
        var out = [String: String]()
        try db.each("SELECT entry_key, delivered_state FROM delivery_baseline WHERE segment_id = ?", [.text(segmentID)]) { out[$0.text(0)] = $0.text(1) }
        return out
    }

    func syncWorkingStateBaseline(segmentID: String, nowMs: Int64 = Self.nowMs()) throws -> WorkingStateDelta {
        let cutoff = nowMs - Self.sevenDaysMs
        var dirty = [(String, String)](), changed = [WorkingStateEntry](), silent = [String]()
        try withRead { db in
            let baseline = try Self.loadBaseline(db, segmentID: segmentID)
            let entries = try Self.fetchWS(db, "\(Self.wsSelect) WHERE status = 'active' OR COALESCE(closed_at, updated_at) >= ? ORDER BY updated_at DESC, id ASC", [.int(cutoff)])
                .map { Self.projectVirtualExpiry($0, nowMs: nowMs) }
            for e in entries {
                let key = "ws:\(e.id)", prev = baseline[key]
                if prev == nil && (e.status == .superseded || (e.status == .done && (e.closedAtMs ?? e.updatedAtMs) < cutoff)) { continue }
                let state = Self.canonicalWorkingStateJSON(e)
                guard prev != state else { continue }
                dirty.append((key, state))
                let inHandoff = prev == nil && e.handoffAtMs != nil && e.handoffAtMs! >= e.updatedAtMs && e.closeReason != .expired
                if e.updatedBy == .front || inHandoff { silent.append(e.id) } else { changed.append(e) }
            }
        }
        if !dirty.isEmpty { try withWrite(notify: false) { db in for (k, s) in dirty { try Self.putBaseline(db, segmentID: segmentID, key: k, state: s, nowMs: nowMs) } } }
        return WorkingStateDelta(changed: changed, silentlyAdvancedIDs: silent)
    }

    func syncTaskBaseline(segmentID: String, items: [TaskBaselineItem], maxDelivered: Int = 10, nowMs: Int64 = Self.nowMs()) throws -> TaskBaselineDelta {
        var baseline = [String: String]()
        try withRead { baseline = try Self.loadBaseline($0, segmentID: segmentID) }
        var dirty = items.filter { baseline["task:\($0.taskID)"] != Self.canonicalTaskStateJSON($0) }
        let rank: (WorkState) -> Int = { switch $0 { case .needsYou: 0; case .blocked: 1; case .done: 2; case .paused: 3; case .working: 4 } }
        dirty.sort { let (pa, pb) = (rank($0.state), rank($1.state)); return pa != pb ? pa < pb : ($0.seq != $1.seq ? $0.seq > $1.seq : $0.taskID < $1.taskID) }
        let delivered = Array(dirty.prefix(max(1, maxDelivered)))
        if !delivered.isEmpty {
            try withWrite(notify: false) { db in
                for item in delivered { try Self.putBaseline(db, segmentID: segmentID, key: "task:\(item.taskID)", state: Self.canonicalTaskStateJSON(item), nowMs: nowMs) }
            }
        }
        return TaskBaselineDelta(changed: delivered, undeliveredCount: max(0, dirty.count - delivered.count))
    }

    private static func putBaseline(_ db: CoordinatorDB, segmentID: String, key: String, state: String, nowMs: Int64) throws {
        try db.run("INSERT OR REPLACE INTO delivery_baseline (segment_id, entry_key, delivered_state, updated_at) VALUES (?, ?, ?, ?)",
                   [.text(segmentID), .text(key), .text(state), .int(nowMs)])
    }
}
