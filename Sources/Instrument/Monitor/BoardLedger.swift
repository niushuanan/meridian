import Foundation
import SQLite3
import Darwin

package struct BoardLedger: Sendable {
    package static let changed = Notification.Name("app.bigbrother.mac.board.changed")
    package let directory: URL
    package var file: URL { directory.appending(path: "board.sqlite") }
    package var channel: String {
        let path = directory.path
        return path.hasPrefix("/private/var/") ? String(path.dropFirst("/private".count)) : path
    }

    package init(root: URL) { directory = root.appending(path: "Monitor") }

    @MainActor package func observe(action: @escaping @MainActor @Sendable () -> Void) -> NSObjectProtocol {
        DistributedNotificationCenter.default().addObserver(forName: Self.changed, object: channel, queue: .main) { _ in
            Task { @MainActor in action() }
        }
    }

    private var exists: Bool { (FileStamp(file)?.size ?? 0) > 0 }
    private func notify() {
        DistributedNotificationCenter.default().postNotificationName(Self.changed, object: channel,
                                                                      userInfo: nil, deliverImmediately: true)
    }

    package func pins(day: String? = nil, status: BoardPinStatus? = nil, limit: Int = 200) throws -> [BoardPin] {
        guard exists else { return [] }
        let db = try BoardDB(file, writing: false)
        var clauses = [String](), values = [String]()
        if let day, !day.isEmpty { clauses.append("day = ?"); values.append(day) }
        if let status { clauses.append("status = ?"); values.append(status.rawValue) }
        let filter = clauses.isEmpty ? "" : " WHERE " + clauses.joined(separator: " AND ")
        let sql = "SELECT body FROM pins\(filter) ORDER BY day DESC, updated DESC LIMIT \(max(1, limit))"
        return try db.decodeRows(sql, values, as: BoardPin.self)
    }

    package func pin(id: String) throws -> BoardPin? {
        guard exists else { return nil }
        let db = try BoardDB(file, writing: false)
        return try db.decodeRows("SELECT body FROM pins WHERE id = ? LIMIT 1", [id], as: BoardPin.self).first
    }

    // A busy day must not displace the day selected in the scrubber.
    package func canvasPins(since start: String, day: String, memories: Bool) throws -> [BoardPin] {
        guard exists else { return [] }
        let db = try BoardDB(file, writing: false)
        let filter = memories ? "OR status = 'declined'" : "AND status != 'declined'"
        return try db.decodeRows("SELECT body FROM pins WHERE (day >= ? OR day = ?) \(filter)",
                                 [start, day], as: BoardPin.self)
    }

    package func unreadCount(since start: String) throws -> Int {
        guard exists else { return 0 }
        let db = try BoardDB(file, writing: false)
        return try db.unreadCount(since: start)
    }

    package func runs(limit: Int = 20) throws -> [BoardRun] {
        guard exists else { return [] }
        let db = try BoardDB(file, writing: false)
        return try db.decodeRows("SELECT body FROM runs ORDER BY started DESC LIMIT \(max(1, limit))", [], as: BoardRun.self)
    }

    package func canvasRuns(since start: String, day: String) throws -> [BoardRun] {
        guard exists else { return [] }
        let db = try BoardDB(file, writing: false)
        return try db.decodeRows("SELECT body FROM runs WHERE day >= ? OR day = ? ORDER BY started DESC",
                                 [start, day], as: BoardRun.self)
    }

    package func earliestDay() throws -> String? {
        guard exists else { return nil }
        return try BoardDB(file, writing: false).earliestDay()
    }

    package func meta(_ key: String) throws -> String? {
        guard exists else { return nil }
        let db = try BoardDB(file, writing: false)
        return try db.metaValue(key)
    }

    package func setMeta(_ key: String, value: String) throws {
        try prepare()
        let db = try BoardDB(file, writing: true)
        try db.saveMeta(key, value: value)
        notify()
    }

    @discardableResult
    package func add(_ input: BoardPinInput, now: Date = Date()) throws -> BoardPin {
        let title = input.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw Problem("请填写画板节点的标题。") }
        try prepare()
        let db = try BoardDB(file, writing: true)
        let id = (input.id?.isEmpty == false ? input.id! : Self.shortID())
        let day = (input.day?.isEmpty == false ? input.day! : BoardClock.dayKey(now))
        var archive = MediaArchive(directory: directory)
        var savedMedia = [WorkMedia]()
        if !input.media.isEmpty {
            var fake = WorkUpdate()
            fake.media = input.media
            savedMedia = try archive.save(fake, task: id, history: [])
        }
        let pin = BoardPin(
            id: id, day: day,
            environment: (input.environment?.isEmpty == false ? input.environment! : "线上主站"),
            kind: input.kind, title: title, summary: input.summary, metrics: input.metrics,
            evidence: input.evidence, origin: input.origin, proposal: input.proposal, modules: input.modules,
            rawSample: input.rawSample, media: savedMedia, status: .unread,
            posX: min(1, max(0, input.posX ?? 0)), posY: max(0, input.posY ?? 0),
            createdAt: now, updatedAt: now
        )
        try db.savePin(pin)
        notify()
        return pin
    }

    @discardableResult
    package func update(_ id: String, now: Date = Date(), mutate: (inout BoardPin) -> Void) throws -> BoardPin {
        try prepare()
        let db = try BoardDB(file, writing: true)
        guard var current = try db.decodeRows("SELECT body FROM pins WHERE id = ? LIMIT 1", [id], as: BoardPin.self).first else {
            throw Problem("找不到编号为 \(id) 的画板节点。")
        }
        mutate(&current)
        current.updatedAt = now
        try db.savePin(current)
        notify()
        return current
    }

    package func removeDeclined(_ id: String) throws {
        guard exists else { return }
        let db = try BoardDB(file, writing: true)
        try db.deletePin(id)
        notify()
    }

    @discardableResult
    package func startRun(environments: [String], windows: [String], conversationID: String = "",
                          note: String = "", now: Date = Date()) throws -> BoardRun {
        try prepare()
        let db = try BoardDB(file, writing: true)
        let run = BoardRun(id: Self.shortID(), day: BoardClock.dayKey(now),
                           environments: environments.isEmpty ? ["线上主站", "客户集群"] : environments,
                           windows: windows.isEmpty ? [BoardRun.yesterday] : windows,
                           status: "running", conversationID: conversationID, note: note, startedAt: now)
        try db.saveRun(run)
        notify()
        return run
    }

    @discardableResult
    package func finishRun(id: String, status: String = "done", pinCount: Int? = nil,
                           conversationID: String? = nil, note: String? = nil, now: Date = Date()) throws -> BoardRun {
        try prepare()
        let db = try BoardDB(file, writing: true)
        guard var run = try db.decodeRows("SELECT body FROM runs WHERE id = ? LIMIT 1", [id], as: BoardRun.self).first else {
            throw Problem("找不到编号为 \(id) 的采集记录。")
        }
        run.status = status
        if let pinCount { run.pinCount = pinCount }
        if let conversationID, !conversationID.isEmpty { run.conversationID = conversationID }
        if let note, !note.isEmpty { run.note = note }
        if status != "running" { run.finishedAt = now }
        try db.saveRun(run)
        notify()
        return run
    }

    private func prepare() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    private static func shortID() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(8))
    }
}

private final class BoardDB {
    let handle: OpaquePointer
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()
    private var issue: Problem { Problem("监控画板账本读写失败 · " + String(cString: sqlite3_errmsg(handle))) }

    init(_ file: URL, writing: Bool) throws {
        if writing {
            let fd = open(file.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw Problem("无法创建监控画板账本。") }
            close(fd)
        }
        var ptr: OpaquePointer?
        guard sqlite3_open_v2(file.path, &ptr, writing ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let ptr else {
            sqlite3_close(ptr)
            throw Problem("无法打开监控画板账本。")
        }
        handle = ptr
        sqlite3_busy_timeout(handle, 3000)
        if writing {
            try exec("""
                PRAGMA journal_mode=WAL;
                CREATE TABLE IF NOT EXISTS pins (id TEXT PRIMARY KEY, day TEXT NOT NULL, status TEXT NOT NULL, updated REAL NOT NULL, body BLOB NOT NULL);
                CREATE INDEX IF NOT EXISTS idx_pins_day ON pins(day, updated DESC);
                CREATE TABLE IF NOT EXISTS runs (id TEXT PRIMARY KEY, day TEXT NOT NULL, status TEXT NOT NULL, started REAL NOT NULL, body BLOB NOT NULL);
                CREATE INDEX IF NOT EXISTS idx_runs_started ON runs(started DESC);
                CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
                """)
        }
    }

    deinit { sqlite3_close(handle) }

    func earliestDay() throws -> String? {
        let sql = "SELECT min(day) FROM (SELECT min(day) AS day FROM pins UNION ALL SELECT min(day) AS day FROM runs) WHERE day IS NOT NULL AND day != ''"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw issue }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW, let c = sqlite3_column_text(stmt, 0) else { return nil }
        return String(cString: c)
    }

    func unreadCount(since start: String) throws -> Int {
        let sql = "SELECT count(*) FROM pins WHERE day >= ? AND status = 'unread'"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw issue }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(stmt, 1, start, -1, transient) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_ROW else { throw issue }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw issue }
    }

    func decodeRows<T: Decodable>(_ sql: String, _ values: [String], as type: T.Type) throws -> [T] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw issue }
        defer { sqlite3_finalize(stmt) }
        for (i, v) in values.enumerated() {
            let t = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard sqlite3_bind_text(stmt, Int32(i + 1), v, -1, t) == SQLITE_OK else { throw issue }
        }
        var result = [T]()
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW:
                guard let raw = sqlite3_column_blob(stmt, 0) else { continue }
                let data = Data(bytes: raw, count: Int(sqlite3_column_bytes(stmt, 0)))
                result.append(try decoder.decode(T.self, from: data))
            case SQLITE_DONE: return result
            default: throw issue
            }
        }
    }

    func savePin(_ pin: BoardPin) throws {
        let data = try encoder.encode(pin)
        try writeRow("INSERT OR REPLACE INTO pins (id, day, status, updated, body) VALUES (?, ?, ?, ?, ?)",
                     texts: [pin.id, pin.day, pin.status.rawValue], stamp: pin.updatedAt.timeIntervalSince1970, body: data)
    }

    func deletePin(_ id: String) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, "DELETE FROM pins WHERE id = ?", -1, &stmt, nil) == SQLITE_OK, let stmt else { throw issue }
        defer { sqlite3_finalize(stmt) }
        let t = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(stmt, 1, id, -1, t) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_DONE else { throw issue }
    }

    func saveRun(_ run: BoardRun) throws {
        let data = try encoder.encode(run)
        try writeRow("INSERT OR REPLACE INTO runs (id, day, status, started, body) VALUES (?, ?, ?, ?, ?)",
                     texts: [run.id, run.day, run.status], stamp: run.startedAt.timeIntervalSince1970, body: data)
    }

    private func writeRow(_ sql: String, texts: [String], stamp: Double, body: Data) throws {
        try exec("BEGIN IMMEDIATE")
        do {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw issue }
            defer { sqlite3_finalize(stmt) }
            let t = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            for (i, v) in texts.enumerated() {
                guard sqlite3_bind_text(stmt, Int32(i + 1), v, -1, t) == SQLITE_OK else { throw issue }
            }
            guard sqlite3_bind_double(stmt, Int32(texts.count + 1), stamp) == SQLITE_OK else { throw issue }
            let ok = body.withUnsafeBytes { bytes in
                sqlite3_bind_blob(stmt, Int32(texts.count + 2), bytes.baseAddress, Int32(bytes.count), t) == SQLITE_OK
            }
            guard ok, sqlite3_step(stmt) == SQLITE_DONE else { throw issue }
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    func metaValue(_ key: String) throws -> String? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, "SELECT value FROM meta WHERE key = ? LIMIT 1", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        let t = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(stmt, 1, key, -1, t) == SQLITE_OK else { return nil }
        guard sqlite3_step(stmt) == SQLITE_ROW, let c = sqlite3_column_text(stmt, 0) else { return nil }
        return String(cString: c)
    }

    func saveMeta(_ key: String, value: String) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, "INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { throw issue }
        defer { sqlite3_finalize(stmt) }
        let t = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(stmt, 1, key, -1, t) == SQLITE_OK,
              sqlite3_bind_text(stmt, 2, value, -1, t) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_DONE else { throw issue }
    }
}
