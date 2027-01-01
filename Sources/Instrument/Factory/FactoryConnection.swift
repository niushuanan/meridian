import Foundation
import SQLite3
import Darwin

package final class FactoryConnection {
    private var archive: MediaArchive
    private(set) var inserted = false
    let handle: OpaquePointer
    package let config: WorkbenchConfig
    private let decoding: WorkEvent.DecodingConfiguration
    private let decoder = JSONDecoder()
    private var issue: Problem { Problem("打卡记录读写失败 · " + String(cString: sqlite3_errmsg(handle))) }

    init(_ file: URL, writing: Bool) throws {
        archive = MediaArchive(directory: file.deletingLastPathComponent())
        let root = file.deletingLastPathComponent().deletingLastPathComponent()
        let stored = try ConfigFile(root: root).read()
        config = stored ?? WorkbenchConfig()
        decoding = .init(terminal: config.workflow.terminal, legacyProgress: stored == nil || config.workflow == .v8)
        if writing {
            let fd = open(file.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw Problem("无法创建打卡账本，请检查 Factory 目录权限。") }
            close(fd)
        }
        var pointer: OpaquePointer?
        let flags = writing ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY
        guard sqlite3_open_v2(file.path, &pointer, flags, nil) == SQLITE_OK, let pointer else {
            sqlite3_close(pointer)
            throw Problem("无法打开本机打卡记录。")
        }
        handle = pointer
        sqlite3_busy_timeout(handle, 3000)
    }

    deinit { sqlite3_close(handle) }

    package func run(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw issue }
    }

    private func query(_ sql: String, _ values: [String], row: (Database.Row, inout Bool) throws -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw issue }
        defer { sqlite3_finalize(statement) }
        for (i, value) in values.enumerated() {
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard sqlite3_bind_text(statement, Int32(i + 1), value, -1, transient) == SQLITE_OK else { throw issue }
        }
        var stop = false
        while !stop {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try row(.init(statement: statement), &stop)
            case SQLITE_DONE: return
            default: throw issue
            }
        }
    }

    func events(_ sql: String, _ values: [String] = [], visit: (WorkEvent, Database.Row) -> Void) throws {
        var context = decoding
        try query(sql, values) { row, _ in
            var event = try decoder.decode(WorkEvent.self, from: Data(row.bytes(1)), configuration: context)
            event.id = row.number(0)
            context.previous = (event.taskID, event.stage)
            visit(event, row)
        }
    }

    package func history(for taskID: String) throws -> [WorkEvent] {
        var rows = [WorkEvent]()
        try events("SELECT seq, body FROM events WHERE task=? ORDER BY seq", [taskID]) { event, _ in rows.append(event) }
        return rows
    }

    func histories(_ sql: String, afterSeq: Int64? = nil) throws -> [[WorkEvent]] {
        var groups = [[WorkEvent]]()
        try events(sql, afterSeq.map { [String($0)] } ?? []) { event, _ in
            if let afterSeq, event.id <= afterSeq { return }
            if groups.last?.last?.taskID != event.taskID { groups.append([]) }
            groups[groups.count - 1].append(event)
        }
        return groups
    }

    func projectNames() throws -> WorkProject.Names {
        var names = WorkProject.Names(rules: config.projects)
        try query("SELECT DISTINCT project FROM events", []) { row, _ in names.include(row.text(0)) }
        return names
    }

    private func openTask(_ update: WorkUpdate, checkout: WorkProject.Checkout) throws -> String? {
        if let id = update.id { return id }
        guard let conversation = update.conversation else { return nil }
        // A title can start a new task. A title-less update can still continue an old cross-client handoff.
        let client = update.client?.rawValue ?? ""
        let requested = checkout.project.map { WorkProject($0, rules: config.projects) }
        var found: String?
        var candidates = [String]()
        try query("""
            SELECT e.task, first.project, json_extract(latest.body, '$.title') FROM events e
            JOIN events first ON first.seq = (SELECT min(seq) FROM events WHERE task=e.task)
            JOIN events latest ON latest.seq = (SELECT max(seq) FROM events WHERE task=e.task)
            WHERE e.conversation=? AND latest.state != 'done'
              AND (?='' OR json_extract(e.body, '$.source.client')=?)
            ORDER BY json_extract(e.body, '$.source.client')=? DESC, e.seq DESC
            """, [conversation, update.title == nil ? "" : client, client, client]) { row, stop in
            if let requested, requested.matches(row.text(1)) {
                found = row.text(0)
                stop = true
            } else if !checkout.explicit, update.title == nil || (requested == nil && update.title == row.text(2)),
                      !candidates.contains(row.text(0)) {
                candidates.append(row.text(0))
            }
        }
        if let found { return found }
        if candidates.count > 1 {
            throw Problem("这个会话有多项未收工任务，请用 --id 或 --project 指定要接着做的那一项。")
        }
        return candidates.first
    }

    package func rows<T>(_ sql: String, _ values: [String] = [], _ decode: (Database.Row) throws -> T) throws -> [T] {
        var result = [T]()
        try query(sql, values) { row, _ in result.append(try decode(row)) }
        return result
    }

    @discardableResult
    package func execute(_ sql: String, _ values: [String] = []) throws -> Bool {
        try query(sql, values) { _, _ in }
        return sqlite3_changes(handle) > 0
    }

    func transaction<T>(_ edit: (FactoryConnection) throws -> T) throws -> T {
        try run("""
            CREATE TABLE IF NOT EXISTS events(
                seq INTEGER PRIMARY KEY, task TEXT NOT NULL, project TEXT NOT NULL,
                conversation TEXT NOT NULL, state TEXT NOT NULL, body TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS history ON events(task, seq);
            CREATE INDEX IF NOT EXISTS conversation_history ON events(conversation, seq);
            """)
        // Serialize lookup and insertion across independent Codex and Antigravity processes.
        try run("PRAGMA foreign_keys=ON; BEGIN IMMEDIATE")
        do {
            let value = try edit(self)
            try run("COMMIT")
            return value
        } catch {
            sqlite3_exec(handle, "ROLLBACK", nil, nil, nil)
            for copy in archive.copies { try? FileManager.default.removeItem(at: copy) }
            throw error
        }
    }

    @discardableResult
    package func record(_ update: WorkUpdate, closing: Bool = false,
                        skipIf: ((WorkEvent) -> Bool)? = nil,
                        resolve: (String, inout WorkUpdate) throws -> Void = { _, _ in }) throws -> WorkEvent {
        let checkout = update.checkout(using: config)
        let history = try openTask(update, checkout: checkout).map { try self.history(for: $0) } ?? []
        if let skipIf, let existing = history.first(where: skipIf) {
            return existing
        }
        if closing && history.isEmpty { throw Problem("没有这项任务，请用 work list 看一下任务 ID。") }
        if var last = history.last, last.state == .done {
            guard update.state == .done else { throw Problem("这项任务已经收工了。开新任务时请省略 --id。") }
            if archive.hasNewContent(update, history: history) {
                throw Problem("这项任务已收工，新增附件或成果未写入。")
            }
            last.project = try projectNames().displayName(for: history[0].project)
            return last
        }
        var entry = update
        let task = history.last?.taskID ?? entry.taskID
        entry.id = task
        try resolve(task, &entry)
        entry.media = try archive.save(update, task: task, history: history)
        if closing && entry.note == nil { entry.note = "已标记收工" }
        var event = try entry.event(after: history, at: Date(), checkout: checkout, names: projectNames(), workflow: config.workflow)
        let body = String(decoding: try JSONEncoder().encode(event), as: UTF8.self)
        try query("INSERT INTO events (task,project,conversation,state,body) VALUES (?,?,?,?,?)",
                  [event.taskID, event.project, event.source.conversation, event.state.rawValue, body]) { _, _ in }
        event.id = sqlite3_last_insert_rowid(handle)
        inserted = true
        return event
    }
}
