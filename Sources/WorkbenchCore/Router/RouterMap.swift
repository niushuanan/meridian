import Darwin
import Foundation
import Instrument
import SQLite3

struct RouterMap: Sendable {
    let file: URL
    init(profile: URL) { file = RouterScope.directory(profile).appending(path: "map.sqlite") }

    struct Contents: Sendable {
        var version: Int64 = 0
        var records = [String: SummaryRecord]()
        var projects = [String: ProjectRecord]()
    }

    func read(_ scope: RouterScope) throws -> Contents {
        guard file.exists else { return Contents() }
        return try Database.readSQLite(.file(file)) { db in
            var contents = Contents()
            let decoder = JSONDecoder()
            try db.query("SELECT version, client, folder, data, key FROM rooms") { row in
                let client = WorkClient(rawValue: row.text(1))
                let conversation = String(row.text(4).dropFirst(client.rawValue.count + 1))
                guard scope.allows(client, row.text(2), conversation: conversation) else { return }
                let record = try decoder.decode(SummaryRecord.self, from: Data(row.text(3).utf8))
                contents.records[record.key] = record
                contents.version = max(contents.version, row.number(0))
            }
            if try Self.hasProfiles(db) {
                try db.query("SELECT path,data FROM projects") { row in
                    let path = row.text(0)
                    guard scope.folders.contains(where: { $0.enabled && $0.path == path }) else { return }
                    contents.projects[path] = try decoder.decode(ProjectRecord.self, from: Data(row.text(1).utf8))
                }
            }
            return contents
        }
    }

    // A pre-upgrade map stays read-only until the next synchronization.
    static func hasProfiles(_ db: Database) throws -> Bool {
        var present = false
        try db.query("SELECT 1 FROM sqlite_master WHERE name='projects'") { _ in present = true }
        return present
    }

    func save(_ project: ProjectRecord, at path: String) throws {
        let db = try Writer(file)
        let data = String(decoding: try JSONEncoder().encode(project), as: UTF8.self)
        let summary = project.summary
        let names = project.stamp.labels.joined(separator: " ")
        let fields = [names, summary.product, summary.summary, summary.boundary,
                      summary.modules.joined(separator: " "), summary.keywords.joined(separator: " ")]
        let body = fields.joined(separator: " ")
        let words = fields.flatMap(RouterTerms.split).joined(separator: " ")
        try db.transaction {
            for table in ["project_words", "project_parts"] {
                try db.execute("DELETE FROM \(table) WHERE rowid=(SELECT version FROM projects WHERE path=?)", [path])
            }
            try db.execute("INSERT OR REPLACE INTO projects(path,data,rendered) VALUES(?,?,?)",
                           [path, data, summary.rendered])
            let version = String(sqlite3_last_insert_rowid(db.handle))
            try db.execute("INSERT INTO project_words(rowid,body) VALUES(?,?)", [version, words])
            try db.execute("INSERT INTO project_parts(rowid,body) VALUES(?,?)", [version, body])
        }
    }

    func prune(keeping paths: [String]) throws {
        guard file.exists else { return }
        let db = try Writer(file)
        let placeholders = paths.map { _ in "?" }.joined(separator: ",")
        let stale = paths.isEmpty ? "1" : "path NOT IN (\(placeholders))"
        try db.transaction {
            for table in ["project_words", "project_parts"] {
                try db.execute("DELETE FROM \(table) WHERE rowid IN (SELECT version FROM projects WHERE \(stale))", paths)
            }
            try db.execute("DELETE FROM projects WHERE \(stale)", paths)
            try db.execute("DELETE FROM route_memory WHERE \(stale)", paths)
        }
    }

    // The row number doubles as the monotonic version of a visible change. Cursor-only updates keep it.
    func save(_ record: SummaryRecord, replacing old: SummaryRecord?) throws {
        guard record != old else { return }
        let db = try Writer(file)
        let data = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
        if let old, record.summary == old.summary, record.title == old.title,
           record.path == old.path, record.alias == old.alias {
            try db.execute("UPDATE rooms SET data=? WHERE key=?", [data, record.key])
            return
        }

        let folder = (record.path as NSString).lastPathComponent + " " + record.alias
        let summary = record.summary
        let fields = [folder, summary?.keywords.joined(separator: " ") ?? "", summary?.originAnchor ?? "",
                      summary?.currentFocus ?? "", summary?.milestones.joined(separator: " ") ?? "", record.title]
        let words = fields.map { RouterTerms.split($0).joined(separator: " ") }
        try db.transaction {
            if old != nil {
                for table in ["room_words", "room_parts"] {
                    try db.execute("DELETE FROM \(table) WHERE rowid=(SELECT version FROM rooms WHERE key=?)", [record.key])
                }
            }
            try db.execute("""
                INSERT OR REPLACE INTO rooms(key,client,folder,data,rendered_200) VALUES(?,?,?,?,?)
                """, [record.key, record.client.rawValue, record.path, data, summary?.rendered ?? ""])
            let version = String(sqlite3_last_insert_rowid(db.handle))
            try db.execute("INSERT INTO room_words(rowid,folder,terms,origin,focus,progress,title) VALUES(?,?,?,?,?,?,?)",
                           [version] + words)
            try db.execute("INSERT INTO room_parts(rowid,body) VALUES(?,?)", [version, fields.joined(separator: " ")])
        }
    }
}

extension RouterMap {
    final class Writer {
        let handle: OpaquePointer
        private var issue: Problem { Problem("无法更新对话索引 · " + String(cString: sqlite3_errmsg(handle))) }

        init(_ file: URL) throws {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let fd = open(file.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { throw Problem("无法创建对话索引。") }
            close(fd)
            var db: OpaquePointer?
            guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db else {
                sqlite3_close(db)
                throw Problem("无法打开对话索引。")
            }
            handle = db
            sqlite3_busy_timeout(db, 2000)
            let schema = """
                PRAGMA journal_mode=WAL;
                PRAGMA cache_size=-256;
                CREATE TABLE IF NOT EXISTS rooms (
                    version INTEGER PRIMARY KEY AUTOINCREMENT, key TEXT UNIQUE NOT NULL,
                    client TEXT NOT NULL, folder TEXT NOT NULL, data TEXT NOT NULL, rendered_200 TEXT NOT NULL);
                CREATE VIRTUAL TABLE IF NOT EXISTS room_words USING fts5(
                    folder,terms,origin,focus,progress,title,tokenize='unicode61 remove_diacritics 2');
                CREATE VIRTUAL TABLE IF NOT EXISTS room_parts USING fts5(body,tokenize='trigram');
                CREATE TABLE IF NOT EXISTS projects (
                    version INTEGER PRIMARY KEY AUTOINCREMENT, path TEXT UNIQUE NOT NULL,
                    data TEXT NOT NULL, rendered TEXT NOT NULL);
                CREATE VIRTUAL TABLE IF NOT EXISTS project_words USING fts5(body,tokenize='unicode61 remove_diacritics 2');
                CREATE VIRTUAL TABLE IF NOT EXISTS project_parts USING fts5(body,tokenize='trigram');
                CREATE TABLE IF NOT EXISTS route_memory (
                    version INTEGER PRIMARY KEY AUTOINCREMENT, term TEXT NOT NULL, path TEXT NOT NULL,
                    hits INTEGER NOT NULL, UNIQUE(term,path));
                CREATE TABLE IF NOT EXISTS dispatch_stats (
                    evidence TEXT, risk TEXT, tier TEXT, total INTEGER, changed INTEGER,
                    PRIMARY KEY(evidence,risk,tier));
                """
            guard sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK else { throw issue }
        }

        deinit { sqlite3_close(handle) }

        func transaction(_ updates: () throws -> Void) throws {
            try execute("BEGIN IMMEDIATE")
            do {
                try updates()
                try execute("COMMIT")
            } catch {
                sqlite3_exec(handle, "ROLLBACK", nil, nil, nil)
                throw error
            }
        }

        func execute(_ sql: String, _ values: [String] = []) throws {
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw issue }
            defer { sqlite3_finalize(statement) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            for (offset, value) in values.enumerated() {
                guard sqlite3_bind_text(statement, Int32(offset + 1), value, -1, transient) == SQLITE_OK else { throw issue }
            }
            guard sqlite3_step(statement) == SQLITE_DONE else { throw issue }
        }
    }
}
