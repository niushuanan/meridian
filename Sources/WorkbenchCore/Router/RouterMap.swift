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
    }

    func read(_ scope: RouterScope) throws -> Contents {
        guard file.exists else { return Contents() }
        return try Database.readSQLite(.file(file)) { db in
            var contents = Contents()
            let decoder = JSONDecoder()
            try db.query("SELECT version, client, folder, data FROM rooms") { row in
                guard let client = WorkClient(rawValue: row.text(1)), scope.allows(client, row.text(2)) else { return }
                let record = try decoder.decode(SummaryRecord.self, from: Data(row.text(3).utf8))
                contents.records[record.key] = record
                contents.version = max(contents.version, row.number(0))
            }
            return contents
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

    func matches(_ query: String, candidates: [RouterCandidate], limit: Int) throws -> [RouterCandidate] {
        guard file.exists else { return [] }
        let parts = RouterTerms.split(query)
        guard !parts.isEmpty else { return [] }
        var index = [String: RouterCandidate]()
        for candidate in candidates where !candidate.isNew { index[candidate.key] = candidate }
        return try Database.readSQLite(.file(file)) { db in
            var scores = [String: Double]()
            func rank(_ table: String, _ tokens: [String], _ weight: Double) throws {
                guard !tokens.isEmpty else { return }
                let phrase = tokens.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
                    .joined(separator: " OR ")
                let weights = table == "room_words" ? ",4,3.5,2.5,3,1.5,2" : ""
                var place = 0
                try db.query("""
                    SELECT r.key,r.folder FROM \(table) JOIN rooms r ON r.version=\(table).rowid
                    WHERE \(table) MATCH ? ORDER BY bm25(\(table)\(weights)),r.version DESC
                    """, binding: phrase) { row in
                    let key = row.text(0)
                    guard index[key]?.folderPath == row.text(1) else { return }
                    place += 1
                    scores[key, default: 0] += weight / Double(12 + place)
                }
            }
            try rank("room_words", parts, 1)
            try rank("room_parts", RouterTerms.substrings(query, words: parts), 0.8)
            let now = Date()
            let ranked = scores.compactMap { key, score -> (RouterCandidate, Double)? in
                guard let item = index[key] else { return nil }
                func named(_ value: String) -> Bool { !value.isEmpty && query.localizedCaseInsensitiveContains(value) }
                var value = score
                if named(item.client.name) { value += 0.06 }
                if named(item.alias) || named(item.folderName) { value += 0.04 }
                if named(item.meridianTaskId) || named(item.conversationId) { value += 0.2 }
                if !item.meridianTaskId.isEmpty { value += 0.008 }
                value += 0.01 / (1 + max(0, now.timeIntervalSince(item.updatedAt)) / 86400)
                return (item, value)
            }
            return ranked.sorted { $0.1 == $1.1 ? $0.0.key < $1.0.key : $0.1 > $1.1 }.prefix(limit).map(\.0)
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
