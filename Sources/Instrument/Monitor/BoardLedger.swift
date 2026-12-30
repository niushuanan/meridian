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

    // Lock before looking up an issue or changing a pin. Concurrent CLI updates must see the last commit.
    private func write<T>(_ change: (BoardDB) throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let db = try BoardDB(file, writing: true)
        try db.exec("BEGIN IMMEDIATE")
        let result: T
        do {
            result = try change(db)
            try db.exec("COMMIT")
        } catch {
            try? db.exec("ROLLBACK")
            throw error
        }
        DistributedNotificationCenter.default().postNotificationName(Self.changed, object: channel,
                                                                      userInfo: nil, deliverImmediately: true)
        return result
    }

    private func reviewed(_ pins: [BoardPin]) throws -> [BoardPin] {
        let ids = pins.compactMap { $0.status == .active && !$0.linkedTaskID.isEmpty ? $0.linkedTaskID : nil }
        guard !ids.isEmpty else { return pins }
        let tasks = try FactoryLedger(root: directory.deletingLastPathComponent()).latest(for: ids)
        var result = pins
        for i in result.indices where result[i].status == .active {
            let pin = result[i]
            result[i].status = pin.reviewStatus(tasks.first { $0.taskID == pin.linkedTaskID }?.state)
        }
        return result
    }

    package func pins(day: String? = nil, status: BoardPinStatus? = nil, limit: Int = 200) throws -> [BoardPin] {
        guard exists else { return [] }
        let db = try BoardDB(file, writing: false)
        var clauses = [String](), values = [String]()
        if let day, !day.isEmpty { clauses.append("day = ?"); values.append(day) }
        let needsReview = status == .active || status == .verifying
        if needsReview { clauses.append("status IN ('active','verifying')") }
        else if let status { clauses.append("status = ?"); values.append(status.rawValue) }
        let filter = clauses.isEmpty ? "" : " WHERE " + clauses.joined(separator: " AND ")
        let sql = "SELECT body FROM pins\(filter) ORDER BY day DESC, updated DESC, id"
        let count = max(1, limit)
        guard needsReview else { return try reviewed(db.decodeRows(sql + " LIMIT \(count)", values, as: BoardPin.self)) }

        // The two views share stored rows. Apply the limit after checking the linked tasks, one page at a time.
        var matches = [BoardPin](), offset = 0
        let size = min(200, max(20, count))
        while matches.count < count {
            let rows = try reviewed(db.decodeRows(sql + " LIMIT \(size) OFFSET \(offset)", values, as: BoardPin.self))
            matches.append(contentsOf: rows.lazy.filter { $0.status == status }.prefix(count - matches.count))
            if rows.count < size { break }
            offset += size
        }
        return matches
    }

    package func pin(id: String) throws -> BoardPin? {
        guard exists else { return nil }
        return try BoardDB(file, writing: false).pin(id)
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
        var count = 0
        try db.query("SELECT count(*) FROM pins WHERE day >= ? AND status = 'unread'", [start]) { count = Int($0.number(0)) }
        return count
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
        let sql = "SELECT min(day) FROM (SELECT min(day) AS day FROM pins UNION ALL SELECT min(day) AS day FROM runs)"
        var day: String?
        try BoardDB(file, writing: false).query(sql + " WHERE day IS NOT NULL AND day != ''", []) { day = $0.text(0) }
        return day?.isEmpty == false ? day : nil
    }

    package func meta(_ key: String) throws -> String? {
        guard exists else { return nil }
        var value: String?
        try BoardDB(file, writing: false).query("SELECT value FROM meta WHERE key = ?", [key]) { value = $0.text(0) }
        return value
    }

    package func setMeta(_ key: String, value: String) throws {
        try write { try $0.query("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)", [key, value]) }
    }

    @discardableResult
    package func add(_ input: BoardPinInput, now: Date = Date()) throws -> BoardPin {
        let title = input.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw Problem("请填写画板节点的标题。") }
        let key = input.issueKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var archive = MediaArchive(directory: directory)
        do {
            return try write { db in
                let previous = try key.isEmpty ? nil : reviewed(db.decodeRows("""
                    SELECT body FROM pins WHERE status NOT IN ('declined','done')
                    AND json_extract(CAST(body AS TEXT), '$.issueKey') = ? ORDER BY updated DESC LIMIT 1
                    """, [key], as: BoardPin.self)).first
                let id = previous?.id ?? input.id.flatMap { $0.isEmpty ? nil : $0 } ?? Self.shortID()
                let day = input.day.flatMap { $0.isEmpty ? nil : $0 } ?? BoardClock.dayKey(now)
                let environment = input.environment.flatMap { $0.isEmpty ? nil : $0 } ?? previous?.environment ?? "线上主站"
                var media = previous?.media ?? []
                if !input.media.isEmpty {
                    var update = WorkUpdate()
                    update.media = input.media
                    media = try archive.save(update, task: id, history: [])
                }
                var pin = BoardPin(
                    id: id, day: day, environment: environment, kind: input.kind, title: title,
                    summary: input.summary, metrics: input.metrics, evidence: input.evidence, origin: input.origin,
                    proposal: input.proposal, modules: input.modules, rawSample: input.rawSample, media: media,
                    status: previous?.status ?? .unread, userNote: previous?.userNote ?? "",
                    linkedTaskID: previous?.linkedTaskID ?? "", conversationID: previous?.conversationID ?? "",
                    posX: min(1, max(0, input.posX ?? previous?.posX ?? 0)), posY: max(0, input.posY ?? previous?.posY ?? 0),
                    createdAt: previous?.createdAt ?? now, updatedAt: now, severity: input.severity, issueKey: key,
                    firstDay: previous?.firstDay ?? input.firstDay, seenCount: previous.map { $0.seenCount + 1 } ?? input.seenCount,
                    steps: input.steps, dossierPath: previous?.dossierPath ?? "", prodAction: input.prodAction,
                    route: input.route, verificationNote: previous?.verificationNote ?? input.verificationNote
                )
                if pin.status == .verifying { pin.reopen(day: day, note: "巡检发现同一问题复发，已重新打开。") }
                if !input.dossierSourcePath.isEmpty {
                    pin.dossierPath = try archiveDossier(input.dossierSourcePath, id: id)
                }
                return try db.save(pin)
            }
        } catch {
            for copy in archive.copies { try? FileManager.default.removeItem(at: copy) }
            throw error
        }
    }

    private func archiveDossier(_ path: String, id: String) throws -> String {
        let files = FileManager.default
        let source = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).resolvingSymlinksInPath()
        guard (try? source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            throw Problem("找不到研究包「\(source.lastPathComponent)」，请核对文件路径。")
        }
        guard !id.contains("/"), !id.contains("\0") else { throw Problem("画板编号不能用作研究包文件名。") }
        let folder = directory.appending(path: "dossiers")
        let target = folder.appending(path: id + ".md")
        let temp = folder.appending(path: "." + UUID().uuidString)
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? files.removeItem(at: temp) }
            try files.copyItem(at: source, to: temp)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
            guard rename(temp.path, target.path) == 0 else { throw Problem("无法替换原文件。") }
            return target.path
        } catch { throw Problem("研究包归档失败，请检查文件权限和可用空间。\(error.localizedDescription)") }
    }

    package func readDossier(for pin: BoardPin) -> String {
        guard !pin.dossierPath.isEmpty else { return "" }
        do { return try String(contentsOfFile: pin.dossierPath, encoding: .utf8) }
        catch { return "无法读取研究包，请检查归档文件和读取权限。" }
    }

    @discardableResult
    package func verify(id: String, cleared: Bool, note: String = "", now: Date = Date()) throws -> BoardPin {
        try update(id, now: now) { pin in
            if cleared {
                pin.status = .done
                pin.verificationNote = note
            } else {
                pin.reopen(day: BoardClock.dayKey(now), note: note)
            }
        }
    }

    @discardableResult
    package func update(_ id: String, now: Date = Date(), mutate: (inout BoardPin) -> Void) throws -> BoardPin {
        try write { db in
            guard var current = try db.pin(id) else { throw Problem("找不到编号为 \(id) 的画板节点。") }
            mutate(&current)
            current.updatedAt = now
            return try db.save(current)
        }
    }

    package func removeDeclined(_ id: String) throws {
        guard exists else { return }
        try write { try $0.query("DELETE FROM pins WHERE id = ? AND status = 'declined'", [id]) }
    }

    @discardableResult
    package func startRun(environments: [String], windows: [String], conversationID: String = "",
                          note: String = "", now: Date = Date()) throws -> BoardRun {
        let run = BoardRun(id: Self.shortID(), day: BoardClock.dayKey(now),
                           environments: environments.isEmpty ? ["线上主站", "客户集群"] : environments,
                           windows: windows.isEmpty ? [BoardRun.yesterday] : windows,
                           status: "running", conversationID: conversationID, note: note, startedAt: now)
        return try write { try $0.save(run) }
    }

    @discardableResult
    package func finishRun(id: String, status: String? = "done", pinCount: Int? = nil,
                           conversationID: String? = nil, note: String? = nil, now: Date = Date()) throws -> BoardRun {
        try write { db in
            guard var run = try db.decodeRows("SELECT body FROM runs WHERE id = ?", [id], as: BoardRun.self).first else {
                throw Problem("找不到编号为 \(id) 的采集记录。")
            }
            if let status {
                run.status = status
                run.finishedAt = status == "running" ? nil : now
            }
            if let pinCount { run.pinCount = pinCount }
            if let conversationID, !conversationID.isEmpty { run.conversationID = conversationID }
            if let note, !note.isEmpty { run.note = note }
            return try db.save(run)
        }
    }

    package static func shortID() -> String { String(UUID().uuidString.prefix(8)).lowercased() }
}

private final class BoardDB {
    private let handle: OpaquePointer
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

    func exec(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw issue }
    }

    func query(_ sql: String, _ values: [String], stamp: Double? = nil, body: Data? = nil,
               row: (Database.Row) throws -> Void = { _ in }) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw issue }
        defer { sqlite3_finalize(stmt) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, value) in values.enumerated() {
            guard sqlite3_bind_text(stmt, Int32(i + 1), value, -1, copy) == SQLITE_OK else { throw issue }
        }
        if let stamp, let body {
            let index = Int32(values.count + 1)
            guard sqlite3_bind_double(stmt, index, stamp) == SQLITE_OK,
                  body.withUnsafeBytes({ sqlite3_bind_blob(stmt, index + 1, $0.baseAddress, Int32($0.count), copy) }) == SQLITE_OK
            else { throw issue }
        }
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: try row(.init(statement: stmt))
            case SQLITE_DONE: return
            default: throw issue
            }
        }
    }

    func decodeRows<T: Decodable>(_ sql: String, _ values: [String], as type: T.Type) throws -> [T] {
        let decoder = JSONDecoder()
        var result = [T]()
        try query(sql, values) { result.append(try decoder.decode(type, from: Data($0.bytes(0)))) }
        return result
    }

    func pin(_ id: String) throws -> BoardPin? {
        try decodeRows("SELECT body FROM pins WHERE id = ?", [id], as: BoardPin.self).first
    }

    func save(_ pin: BoardPin) throws -> BoardPin {
        try query("INSERT OR REPLACE INTO pins (id, day, status, updated, body) VALUES (?, ?, ?, ?, ?)",
                  [pin.id, pin.day, pin.status.rawValue], stamp: pin.updatedAt.timeIntervalSince1970,
                  body: JSONEncoder().encode(pin))
        return pin
    }

    func save(_ run: BoardRun) throws -> BoardRun {
        try query("INSERT OR REPLACE INTO runs (id, day, status, started, body) VALUES (?, ?, ?, ?, ?)",
                  [run.id, run.day, run.status], stamp: run.startedAt.timeIntervalSince1970,
                  body: JSONEncoder().encode(run))
        return run
    }
}
