import Foundation
import SQLite3
import Darwin

package struct FactoryLedger: Sendable {
    package static let changed = Notification.Name("app.bigbrother.mac.factory.changed")
    package static let skillsChanged = Notification.Name("app.bigbrother.mac.skills.changed")
    package let directory: URL
    package var file: URL { directory.appending(path: "events.sqlite") }
    // The command line and AppKit can spell the same temporary home /var or /private/var.
    package var channel: String {
        let path = directory.path
        return path.hasPrefix("/private/var/") ? String(path.dropFirst("/private".count)) : path
    }

    package init(root: URL) { directory = root.appending(path: "Factory") }

    @MainActor package func observe(_ name: Notification.Name = Self.changed,
                                    action: @escaping @MainActor @Sendable () -> Void) -> NSObjectProtocol {
        DistributedNotificationCenter.default().addObserver(forName: name, object: channel, queue: .main) { _ in
            Task { @MainActor in action() }
        }
    }

    // Older failed first writes can leave a zero-byte file without a schema.
    private var hasLedger: Bool { (FileStamp(file)?.size ?? 0) > 0 }

    // Use the seq primary key directly. Grouping by task otherwise scans the full history index.
    // Only a legacy row without a stage needs its earlier task context for inference.
    package func histories(afterSeq: Int64? = nil) throws -> [[WorkEvent]] {
        guard hasLedger else { return [] }
        let db = try Connection(file, writing: false)
        guard let afterSeq else { return try db.histories("SELECT seq, body FROM events ORDER BY task, seq") }
        return try db.histories("""
            WITH changed AS (
                SELECT task, min(seq) AS start FROM events NOT INDEXED WHERE seq > ? GROUP BY task
            )
            SELECT e.seq, e.body FROM changed
            JOIN events first ON first.seq = changed.start
            JOIN events e ON e.task = changed.task
              AND e.seq >= CASE WHEN json_extract(first.body, '$.stage') IS NULL THEN 0 ELSE changed.start END
            ORDER BY e.task, e.seq
            """, afterSeq: afterSeq)
    }

    package func latest(for taskIDs: [String]) throws -> [WorkEvent] {
        guard !taskIDs.isEmpty, hasLedger else { return [] }
        let db = try Connection(file, writing: false)
        let keys = Array(repeating: "?", count: taskIDs.count).joined(separator: ",")
        let last = "SELECT max(seq) FROM events WHERE task IN (\(keys)) GROUP BY task"
        var rows = [WorkEvent]()
        try db.events("SELECT seq, body FROM events WHERE seq IN (\(last))", taskIDs) { row, _ in rows.append(row) }
        return rows
    }

    package func activeHistories() throws -> [[WorkEvent]] {
        guard hasLedger else { return [] }
        let db = try Connection(file, writing: false)
        let names = try db.projectNames()
        return try db.histories("""
            WITH ends AS (SELECT max(seq) AS last FROM events GROUP BY task)
            SELECT e.seq, e.body FROM ends JOIN events latest ON latest.seq = ends.last
            JOIN events e ON e.task = latest.task WHERE latest.state != 'done'
            ORDER BY e.task, e.seq
            """).map(names.resolved)
    }

    // Read one row per active task unless its latest check-in predates stages.
    // In that case replay just that task's history through the same decoder.
    package func active() throws -> [WorkEvent] {
        guard hasLedger else { return [] }
        let db = try Connection(file, writing: false)
        let names = try db.projectNames()
        var rows = [WorkEvent]()
        try db.events("""
            WITH bounds AS (SELECT min(seq) AS firstSeq, max(seq) AS lastSeq FROM events GROUP BY task)
            SELECT e.seq, e.body, first.project FROM bounds
            JOIN events first ON first.seq = bounds.firstSeq
            JOIN events latest ON latest.seq = bounds.lastSeq
            JOIN events e ON e.task = latest.task
              AND e.seq >= CASE WHEN json_extract(latest.body, '$.stage') IS NULL THEN 0 ELSE latest.seq END
            WHERE latest.state != 'done'
            ORDER BY latest.task, e.seq
            """) { event, row in
            var event = event
            event.project = names.displayName(for: row.text(2))
            if rows.last?.taskID == event.taskID { rows.removeLast() }
            rows.append(event)
        }
        return rows.sorted(by: WorkEvent.attention)
    }

    // SQLite may wait for a writer. Keep both windows responsive during the transaction.
    package func finish(_ id: String) async throws {
        var update = WorkUpdate()
        update.id = id
        update.state = .done
        try append(update, closing: true)
    }

    @discardableResult
    package func append(_ update: WorkUpdate, closing: Bool = false, beforeCommit: (String) throws -> Void = { _ in }) throws -> WorkEvent {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let db = try Connection(file, writing: true)
        let saved = try db.record(update, closing: closing, directory: directory, beforeCommit: beforeCommit)
        DistributedNotificationCenter.default().postNotificationName(Self.changed, object: channel,
                                                                      userInfo: nil, deliverImmediately: true)
        return saved
    }
}

private final class Connection {
    let handle: OpaquePointer
    private let decoder = JSONDecoder()
    private var issue: Problem { Problem("打卡记录读写失败 · " + String(cString: sqlite3_errmsg(handle))) }

    init(_ file: URL, writing: Bool) throws {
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

    private func run(_ sql: String) throws {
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
        var previous: WorkEvent.DecodingConfiguration = nil
        try query(sql, values) { row, _ in
            var event = try decoder.decode(WorkEvent.self, from: Data(row.bytes(1)), configuration: previous)
            event.id = row.number(0)
            previous = (event.taskID, event.stage)
            visit(event, row)
        }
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
        var names = WorkProject.Names()
        try query("SELECT DISTINCT project FROM events", []) { row, _ in names.include(row.text(0)) }
        return names
    }

    private func openTask(_ update: WorkUpdate, checkout: WorkProject.Checkout) throws -> String? {
        if let id = update.id { return id }
        guard let conversation = update.conversation else { return nil }
        let requested = checkout.project.map(WorkProject.init)
        var found: String?
        var candidates = [String]()
        try query("""
            SELECT e.task, first.project, json_extract(latest.body, '$.title') FROM events e
            JOIN events first ON first.seq = (SELECT min(seq) FROM events WHERE task=e.task)
            JOIN events latest ON latest.seq = (SELECT max(seq) FROM events WHERE task=e.task)
            WHERE e.conversation=? AND latest.state != 'done'
            ORDER BY e.seq DESC
            """, [conversation]) { row, stop in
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

    func record(_ update: WorkUpdate, closing: Bool, directory: URL, beforeCommit: (String) throws -> Void) throws -> WorkEvent {
        let checkout = update.checkout
        try run("""
            CREATE TABLE IF NOT EXISTS events(
                seq INTEGER PRIMARY KEY, task TEXT NOT NULL, project TEXT NOT NULL,
                conversation TEXT NOT NULL, state TEXT NOT NULL, body TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS history ON events(task, seq);
            CREATE INDEX IF NOT EXISTS conversation_history ON events(conversation, seq);
            """)
        // Serialize lookup and insertion across independent Codex and Antigravity processes.
        try run("BEGIN IMMEDIATE")
        var committed = false
        var archive = MediaArchive(directory: directory)
        defer {
            if !committed {
                for copy in archive.copies { try? FileManager.default.removeItem(at: copy) }
                sqlite3_exec(handle, "ROLLBACK", nil, nil, nil)
            }
        }
        var history = [WorkEvent]()
        if let id = try openTask(update, checkout: checkout) {
            try events("SELECT seq, body FROM events WHERE task=? ORDER BY seq", [id]) { event, _ in history.append(event) }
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
        entry.media = try archive.save(update, task: task, history: history)
        if closing && entry.note == nil { entry.note = "已标记收工" }
        var event = try entry.event(after: history, at: Date(), checkout: checkout, names: projectNames())
        let body = String(decoding: try JSONEncoder().encode(event), as: UTF8.self)
        try query("INSERT INTO events (task,project,conversation,state,body) VALUES (?,?,?,?,?)",
                  [event.taskID, event.project, event.source.conversation, event.state.rawValue, body]) { _, _ in }
        event.id = sqlite3_last_insert_rowid(handle)
        try beforeCommit(event.taskID)
        try run("COMMIT")
        committed = true
        return event
    }
}
