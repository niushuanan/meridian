import Foundation
import SQLite3
import Darwin

final class BoardDB {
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
