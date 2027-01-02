import Foundation
import Instrument
import SQLite3
import Darwin

enum SQLValue {
    case text(String), int(Int64), null
    static func opt(_ value: String?) -> SQLValue { value.map(Self.text) ?? .null }
    static func opt(_ value: Int64?) -> SQLValue { value.map(Self.int) ?? .null }
    static func flag(_ value: Bool) -> SQLValue { .int(value ? 1 : 0) }
}

struct SQLRow {
    let stmt: OpaquePointer
    func text(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
    func optText(_ i: Int32) -> String? { sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : text(i) }
    func int(_ i: Int32) -> Int64 { sqlite3_column_int64(stmt, i) }
    func optInt(_ i: Int32) -> Int64? { sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : int(i) }
    func double(_ i: Int32) -> Double { sqlite3_column_double(stmt, i) }
}

final class CoordinatorDB {
    private static let schemaVersion: Int64 = 2
    private let handle: OpaquePointer
    private var issue: Problem { Problem("主控账本读写失败 · " + String(cString: sqlite3_errmsg(handle))) }

    init(_ file: URL, writing: Bool) throws {
        if writing {
            let fd = open(file.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw Problem("无法创建主控账本，请检查 Coordinator 目录权限。") }
            close(fd)
        }
        var ptr: OpaquePointer?
        var opened = sqlite3_open_v2(file.path, &ptr, SQLITE_OPEN_READWRITE, nil)
        if !writing && (opened != SQLITE_OK || ptr == nil) {
            sqlite3_close(ptr); ptr = nil
            let walBytes = FileStamp(URL(fileURLWithPath: file.path + "-wal"))?.size ?? 0
            opened = walBytes > 0
                ? sqlite3_open_v2(file.path, &ptr, SQLITE_OPEN_READONLY, nil)
                : sqlite3_open_v2(file.absoluteString + "?mode=ro&immutable=1", &ptr, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        }
        guard opened == SQLITE_OK, let ptr else {
            sqlite3_close(ptr)
            throw Problem("无法打开本机主控账本。")
        }
        handle = ptr
        sqlite3_busy_timeout(handle, 3000)
        if writing {
            if ((try? scalarInt("PRAGMA user_version")) ?? 0) < Self.schemaVersion {
                try exec("PRAGMA auto_vacuum=INCREMENTAL;PRAGMA journal_mode=WAL;PRAGMA synchronous=NORMAL;PRAGMA cache_size=-4000;PRAGMA foreign_keys=ON;")
                try exec(Self.schemaSQL)
                try exec("PRAGMA user_version=\(Self.schemaVersion);")
            } else {
                try exec("PRAGMA synchronous=NORMAL;PRAGMA cache_size=-4000;PRAGMA foreign_keys=ON;")
            }
        } else {
            try exec("PRAGMA query_only=ON;PRAGMA cache_size=-4000;PRAGMA foreign_keys=ON;")
        }
    }

    deinit { sqlite3_close(handle) }
    var lastInsertRowID: Int64 { sqlite3_last_insert_rowid(handle) }

    func exec(_ sql: String) throws { guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw issue } }

    func query(_ sql: String, _ params: [SQLValue] = [], visit: (SQLRow, inout Bool) throws -> Void) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw issue }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (idx, param) in params.enumerated() {
            let pos = Int32(idx + 1)
            let code: Int32 = switch param {
            case .text(let s): sqlite3_bind_text(stmt, pos, s, -1, transient)
            case .int(let n): sqlite3_bind_int64(stmt, pos, n)
            case .null: sqlite3_bind_null(stmt, pos)
            }
            guard code == SQLITE_OK else { throw issue }
        }
        var stop = false
        while !stop {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: try visit(SQLRow(stmt: stmt), &stop)
            case SQLITE_DONE: return
            default: throw issue
            }
        }
    }

    func each(_ sql: String, _ params: [SQLValue] = [], _ visit: (SQLRow) throws -> Void) throws {
        try query(sql, params) { row, _ in try visit(row) }
    }
    func scalarInt(_ sql: String, _ params: [SQLValue] = []) throws -> Int64? {
        var out: Int64?; try query(sql, params) { out = $0.optInt(0); $1 = true }; return out
    }
    func scalarText(_ sql: String, _ params: [SQLValue] = []) throws -> String? {
        var out: String?; try query(sql, params) { out = $0.optText(0); $1 = true }; return out
    }
    @discardableResult
    func run(_ sql: String, _ params: [SQLValue] = []) throws -> Int {
        try query(sql, params) { _, _ in }; return Int(sqlite3_changes(handle))
    }
    func transaction(_ body: () throws -> Void) throws {
        try exec("BEGIN IMMEDIATE")
        do { try body(); try exec("COMMIT") }
        catch { sqlite3_exec(handle, "ROLLBACK", nil, nil, nil); throw error }
    }
    func checkpointAndRelease() throws { try exec("PRAGMA wal_checkpoint(TRUNCATE);PRAGMA incremental_vacuum;"); sqlite3_db_release_memory(handle) }
    func releaseMemory() { sqlite3_db_release_memory(handle) }
    func meta(_ key: String) throws -> String? { try scalarText("SELECT value FROM coordinator_meta WHERE key=?", [.text(key)]) }
    func setMeta(_ key: String, value: String) throws { try run("INSERT OR REPLACE INTO coordinator_meta(key,value)VALUES(?,?)", [.text(key), .text(value)]) }

    static let segmentSelect = "SELECT id,parent_id,acp_session_id,handoff_header,covered_through_seq,status,est_tokens,turn_count,created_at,updated_at FROM coordinator_segments"
    static let messageSelect = "SELECT seq,id,segment_id,role,text,attachments_json,card_json,trace_json,est_tokens,created_at FROM coordinator_messages"

    static func decodeSegment(_ r: SQLRow) -> CoordinatorSegment {
        CoordinatorSegment(id: r.text(0), parentID: r.optText(1), acpSessionID: r.optText(2), handoffHeader: r.text(3),
                           coveredThroughSeq: r.int(4), status: CoordinatorSegmentStatus(rawValue: r.text(5)) ?? .active,
                           estTokens: Int(r.int(6)), turnCount: Int(r.int(7)), createdAtMs: r.int(8), updatedAtMs: r.int(9))
    }

    func decodeMessage(_ r: SQLRow) -> CoordinatorMessage {
        let rawAttach = r.text(5)
        return CoordinatorMessage(seq: r.int(0), id: r.text(1), segmentID: r.text(2),
                                  role: CoordinatorRole(rawValue: r.text(3)) ?? .assistant, text: r.text(4),
                                  attachments: rawAttach == "[]" ? [] : Self.decodeAttachments(rawAttach),
                                  card: r.optText(6).flatMap(Self.decodeCard), trace: r.optText(7).flatMap(Self.decodeTrace),
                                  estTokens: Int(r.int(8)), createdAtMs: r.int(9))
    }

    func messages(_ sql: String, _ params: [SQLValue] = []) throws -> [CoordinatorMessage] {
        var out = [CoordinatorMessage](); try each(sql, params) { out.append(decodeMessage($0)) }; return out
    }
    func fetchSegment(id: String) throws -> CoordinatorSegment? {
        var found: CoordinatorSegment?; try query("\(Self.segmentSelect) WHERE id=?", [.text(id)]) { found = Self.decodeSegment($0); $1 = true }; return found
    }
    func fetchActiveSegment() throws -> CoordinatorSegment? {
        var found: CoordinatorSegment?; try query("\(Self.segmentSelect) WHERE status='active' ORDER BY updated_at DESC LIMIT 1") { found = Self.decodeSegment($0); $1 = true }; return found
    }
    func insertSegment(parentID: String?, acpSessionID: String?, handoffHeader: String, coveredThroughSeq: Int64, nowMs: Int64) throws -> CoordinatorSegment {
        let id = CoordinatorLedger.shortID("seg")
        try run("INSERT INTO coordinator_segments(id,parent_id,acp_session_id,handoff_header,covered_through_seq,status,est_tokens,turn_count,created_at,updated_at)VALUES(?,?,?,?,?,'active',0,0,?,?)",
                [.text(id), .opt(parentID), .opt(acpSessionID), .text(handoffHeader), .int(coveredThroughSeq), .int(nowMs), .int(nowMs)])
        try setMeta("active_segment_id", value: id)
        return CoordinatorSegment(id: id, parentID: parentID, acpSessionID: acpSessionID, handoffHeader: handoffHeader, coveredThroughSeq: coveredThroughSeq, status: .active, estTokens: 0, turnCount: 0, createdAtMs: nowMs, updatedAtMs: nowMs)
    }
    func ensureActiveSegment(nowMs: Int64) throws -> CoordinatorSegment {
        if let active = try fetchActiveSegment() { return active }
        return try insertSegment(parentID: nil, acpSessionID: nil, handoffHeader: "", coveredThroughSeq: 0, nowMs: nowMs)
    }
    func fetchMessage(id: String) throws -> CoordinatorMessage? {
        var found: CoordinatorMessage?; try query("\(Self.messageSelect) WHERE id=?", [.text(id)]) { found = decodeMessage($0); $1 = true }; return found
    }

    static func jsonString(_ object: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }
    static func encodeAttachments(_ list: [CoordinatorAttachment]) throws -> String {
        guard !list.isEmpty else { return "[]" }
        return try jsonString(list.map { ["path": $0.path, "name": $0.name, "caption": $0.caption, "sizeBytes": $0.sizeBytes, "isImage": $0.isImage] as [String: Any] })
    }
    static func decodeAttachments(_ raw: String) -> [CoordinatorAttachment] {
        guard let arr = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [[String: Any]] else { return [] }
        return arr.compactMap { d in
            guard let p = d["path"] as? String else { return nil }
            return CoordinatorAttachment(path: p, name: d["name"] as? String ?? "", caption: d["caption"] as? String ?? "",
                                         sizeBytes: (d["sizeBytes"] as? NSNumber)?.int64Value ?? 0, isImage: d["isImage"] as? Bool)
        }
    }
    static func encodeCard(_ c: CoordinatorCard) throws -> String {
        let media = c.media.map { ["path": $0.path, "caption": $0.caption] }
        return try jsonString(["kind": c.kind.rawValue, "taskID": c.taskID, "project": c.project, "title": c.title,
                               "summary": c.summary, "state": c.state, "client": c.client, "conversation": c.conversation,
                               "approvalID": c.approvalID, "commandPreview": c.commandPreview, "decisionNote": c.decisionNote, "media": media] as [String: Any])
    }
    static func decodeCard(_ raw: String) -> CoordinatorCard? {
        guard let d = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any],
              let kind = (d["kind"] as? String).flatMap(CoordinatorCardKind.init), let title = d["title"] as? String else { return nil }
        let media = ((d["media"] as? [[String: Any]]) ?? []).compactMap { m in
            (m["path"] as? String).map { WorkMedia(path: $0, caption: m["caption"] as? String ?? "") }
        }
        return CoordinatorCard(kind: kind, taskID: d["taskID"] as? String ?? "", project: d["project"] as? String ?? "", title: title,
                               summary: d["summary"] as? String ?? "", state: d["state"] as? String ?? "", client: d["client"] as? String ?? "",
                               conversation: d["conversation"] as? String ?? "", approvalID: d["approvalID"] as? String ?? "",
                               commandPreview: d["commandPreview"] as? String ?? "", decisionNote: d["decisionNote"] as? String ?? "", media: media)
    }
    static func encodeTrace(_ t: CoordinatorTrace) throws -> String {
        let legs = t.legs.map { ["id": $0.id, "client": $0.client, "target": $0.target, "taskID": $0.taskID, "conversation": $0.conversation, "summary": $0.summary, "status": $0.status] }
        return try jsonString(["summary": t.summary, "toolCount": t.toolCount, "legs": legs, "inProgress": t.inProgress] as [String: Any])
    }
    static func decodeTrace(_ raw: String) -> CoordinatorTrace? {
        guard let d = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any] else { return nil }
        let legs = ((d["legs"] as? [[String: Any]]) ?? []).compactMap { l -> CoordinatorDispatchLeg? in
            guard let client = l["client"] as? String, let target = l["target"] as? String else { return nil }
            return CoordinatorDispatchLeg(id: l["id"] as? String ?? UUID().uuidString, client: client, target: target,
                                          taskID: l["taskID"] as? String ?? "", conversation: l["conversation"] as? String ?? "",
                                          summary: l["summary"] as? String ?? "", status: l["status"] as? String ?? "running")
        }
        return CoordinatorTrace(summary: d["summary"] as? String ?? "", toolCount: (d["toolCount"] as? NSNumber)?.intValue ?? 0,
                                legs: legs, inProgress: d["inProgress"] as? Bool ?? false)
    }

    private static let schemaSQL =
        "CREATE TABLE IF NOT EXISTS coordinator_segments(id TEXT PRIMARY KEY,parent_id TEXT,acp_session_id TEXT,handoff_header TEXT NOT NULL DEFAULT '',covered_through_seq INTEGER NOT NULL DEFAULT 0,status TEXT NOT NULL CHECK(status IN('active','archived')),est_tokens INTEGER NOT NULL DEFAULT 0,turn_count INTEGER NOT NULL DEFAULT 0,created_at INTEGER NOT NULL,updated_at INTEGER NOT NULL);" +
        "CREATE INDEX IF NOT EXISTS idx_seg_status ON coordinator_segments(status,updated_at DESC);" +
        "CREATE TABLE IF NOT EXISTS coordinator_messages(seq INTEGER PRIMARY KEY AUTOINCREMENT,id TEXT UNIQUE NOT NULL,segment_id TEXT NOT NULL,role TEXT NOT NULL CHECK(role IN('user','assistant','event','compaction')),text TEXT NOT NULL,attachments_json TEXT NOT NULL DEFAULT '[]',card_json TEXT,trace_json TEXT,est_tokens INTEGER NOT NULL DEFAULT 0,created_at INTEGER NOT NULL);" +
        "CREATE INDEX IF NOT EXISTS idx_msg_seg_seq ON coordinator_messages(segment_id,seq);" +
        "CREATE INDEX IF NOT EXISTS idx_msg_attach ON coordinator_messages(seq DESC) WHERE attachments_json!='[]';" +
        "CREATE TABLE IF NOT EXISTS working_state_entries(id TEXT PRIMARY KEY,kind TEXT NOT NULL CHECK(kind IN('correction','constraint','open_question')),scope TEXT NOT NULL CHECK(scope='global' OR scope LIKE 'project:_%'),text TEXT NOT NULL,replaces TEXT,expires_at INTEGER,supersedes TEXT,status TEXT NOT NULL CHECK(status IN('active','superseded','done')),close_reason TEXT CHECK(close_reason IS NULL OR close_reason IN('done','answered','withdrawn','expired')),close_note TEXT,source_message_id TEXT,author TEXT NOT NULL CHECK(author IN('front','compactor','user')),inferred INTEGER NOT NULL DEFAULT 0,updated_by TEXT NOT NULL CHECK(updated_by IN('front','compactor','user','system')),handoff_at INTEGER,created_at INTEGER NOT NULL,updated_at INTEGER NOT NULL,closed_at INTEGER);" +
        "CREATE INDEX IF NOT EXISTS idx_ws_status_updated ON working_state_entries(status,updated_at);" +
        "CREATE INDEX IF NOT EXISTS idx_ws_source ON working_state_entries(source_message_id,kind);" +
        "CREATE TABLE IF NOT EXISTS working_state_events(seq INTEGER PRIMARY KEY AUTOINCREMENT,entry_id TEXT NOT NULL,action TEXT NOT NULL CHECK(action IN('add','supersede','close','expire','confirm')),actor TEXT NOT NULL CHECK(actor IN('front','compactor','user','system')),operation_id TEXT,created_at INTEGER NOT NULL);" +
        "CREATE UNIQUE INDEX IF NOT EXISTS idx_ws_events_op ON working_state_events(operation_id) WHERE operation_id IS NOT NULL;" +
        "CREATE TABLE IF NOT EXISTS delivery_baseline(segment_id TEXT NOT NULL,entry_key TEXT NOT NULL,delivered_state TEXT NOT NULL,updated_at INTEGER NOT NULL,PRIMARY KEY(segment_id,entry_key));" +
        "CREATE TABLE IF NOT EXISTS coordinator_inbox(seq INTEGER PRIMARY KEY AUTOINCREMENT,type TEXT NOT NULL,source TEXT NOT NULL,task_id TEXT,payload_json TEXT NOT NULL,dedupe_key TEXT NOT NULL UNIQUE,not_before_ms INTEGER NOT NULL,status TEXT NOT NULL CHECK(status IN('pending','claimed','done','skipped','expired','abandoned')),awaiting_idle INTEGER NOT NULL DEFAULT 0,attempts INTEGER NOT NULL DEFAULT 0,claim_until_ms INTEGER,created_at INTEGER NOT NULL,updated_at INTEGER NOT NULL);" +
        "DROP INDEX IF EXISTS idx_inbox_open;" +
        "CREATE INDEX IF NOT EXISTS idx_inbox_pending ON coordinator_inbox(awaiting_idle,not_before_ms,seq) WHERE status='pending';" +
        "CREATE INDEX IF NOT EXISTS idx_inbox_claimed ON coordinator_inbox(claim_until_ms) WHERE status='claimed';" +
        "CREATE INDEX IF NOT EXISTS idx_inbox_prune ON coordinator_inbox(status,updated_at);" +
        "CREATE TABLE IF NOT EXISTS coordinator_outbox(seq INTEGER PRIMARY KEY AUTOINCREMENT,kind TEXT NOT NULL,segment_id TEXT NOT NULL,message_id TEXT,dedupe_key TEXT NOT NULL UNIQUE,payload_json TEXT NOT NULL,created_at INTEGER NOT NULL);" +
        "CREATE TABLE IF NOT EXISTS coordinator_meta(key TEXT PRIMARY KEY,value TEXT NOT NULL);" +
        "CREATE VIRTUAL TABLE IF NOT EXISTS coordinator_search_fts USING fts5(message_id UNINDEXED,segment_id UNINDEXED,role UNINDEXED,project UNINDEXED,task_id UNINDEXED,created_at UNINDEXED,words,cjk_bigrams,tokenize='unicode61');"
}
