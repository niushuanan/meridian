import Foundation
import SQLite3

package enum Input: Sendable {
    case receipts, threads, summaries, file(URL), conversation(String)
    var url: URL {
        switch self {
        case .receipts: home.appending(path: ".codex/tokscale-token-report/codex-side-receipts.sqlite3")
        case .threads: home.appending(path: ".codex/state_5.sqlite")
        case .file(let file): file
        case .summaries: home.appending(path: ".gemini/antigravity/conversation_summaries.db")
        case .conversation(let id): home.appending(path: ".gemini/antigravity/conversations/\(id).db")
        }
    }
}

package final class Database {
    private var db: OpaquePointer
    private let source: Input
    private var version: Int64?
    package struct Row {
        let statement: OpaquePointer
        package func text(_ n: Int32) -> String { sqlite3_column_text(statement,n).map { String(cString:$0) } ?? "" }
        package func number(_ n: Int32) -> Int64 { sqlite3_column_int64(statement,n) }
        func bytes(_ n: Int32) -> UnsafeRawBufferPointer {
            .init(start: sqlite3_column_blob(statement,n), count: Int(sqlite3_column_bytes(statement,n)))
        }
    }
    init(_ source: Input, immutable: Bool = false) throws {
        self.source = source
        db = try Self.connect(source,immutable:immutable)
    }
    private struct Failure: LocalizedError {
        let code: Int32
        let errorDescription: String?
        var canReopen: Bool { [SQLITE_CANTOPEN, SQLITE_READONLY, SQLITE_BUSY, SQLITE_LOCKED].contains(code) }

        init(_ handle: OpaquePointer?, source: Input) {
            code = sqlite3_errcode(handle)
            let detail = sqlite3_extended_errcode(handle)
            errorDescription = "\(source.url.lastPathComponent) · SQLite \(detail) · \(String(cString: sqlite3_errmsg(handle)))"
        }
    }

    // An empty WAL has no committed frames. Avoid SQLite trying to initialize a shared-memory
    // index on a read-only volume. Discard the provisional result if either file changed.
    package static func readSQLite<T>(_ source: Input, _ read: (Database) throws -> T) throws -> T {
        let url = source.url, wal = URL(fileURLWithPath: url.path + "-wal")
        func snapshot() throws -> T {
            let sidecar = FileStamp(wal)
            if sidecar?.size == 0 || (sidecar == nil && errno == ENOENT), let main = FileStamp(url) {
                let provisional = Result { try read(Database(source, immutable: true)) }
                if main == FileStamp(url), sidecar == FileStamp(wal) { return try provisional.get() }
            }
            return try read(Database(source))
        }
        do { return try snapshot() }
        catch let error as Failure where error.canReopen {
            // A checkpoint may replace the WAL between stat and open. Retry on the ingest queue.
            sqlite3_sleep(25)
            return try snapshot()
        }
    }
    private static func connect(_ source: Input, immutable: Bool = false) throws -> OpaquePointer {
        if case .conversation(let id) = source, UUID(uuidString:id) == nil { throw Problem("Invalid conversation ID") }
        var p: OpaquePointer?
        let path = immutable ? source.url.absoluteString+"?mode=ro&immutable=1" : source.url.path
        guard sqlite3_open_v2(path, &p, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK, let p else {
            let issue = Failure(p, source: source)
            sqlite3_close(p)
            throw issue
        }
        sqlite3_busy_timeout(p, 400)
        if sqlite3_exec(p,"PRAGMA query_only=ON; PRAGMA cache_size=-256",nil,nil,nil) != SQLITE_OK {
            let issue = Failure(p, source: source)
            sqlite3_close(p)
            throw issue
        }
        return p
    }
    deinit { sqlite3_close(db) }
    package func query(_ sql: String, binding: String? = nil, _ visit: (Row) throws -> Void) throws {
        var p: OpaquePointer?
        guard sqlite3_prepare_v2(db,sql,-1,&p,nil) == SQLITE_OK, let p else { throw failure }
        defer { sqlite3_finalize(p) }
        guard sqlite3_stmt_readonly(p) != 0 else { throw Problem("Read-only query required") }
        if let binding {
            guard sqlite3_bind_text(p, 1, binding, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
                else { throw failure }
        }
        while true {
            switch sqlite3_step(p) {
            case SQLITE_ROW: try visit(.init(statement:p))
            case SQLITE_DONE: return
            default: throw failure
            }
        }
    }
    func releaseMemory() { sqlite3_db_release_memory(db) }
    private var failure: Failure { Failure(db, source: source) }
    func changed(_ work: () throws -> Void) throws {
        do { try runChanged(work) }
        catch let error as Failure where error.canReopen {
            let fresh = try Self.connect(source)
            sqlite3_close(db); db = fresh; version = nil
            try runChanged(work)
        }
    }
    private func runChanged(_ work: () throws -> Void) throws {
        var now: Int64 = 0
        try query("PRAGMA data_version") { now = $0.number(0) }
        guard version != now else { return }
        try work()
        version = now
    }
}
