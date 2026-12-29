import Foundation
import Instrument
import SQLite3

// Only this projection crosses into views and command output. No URL path or credential.
package struct RelayCard: Identifiable, Sendable {
    package let id, name, host, model, notes: String
    package let models: [String]
    package let needsProxy: Bool
    package init(id: String, name: String, host: String, model: String, models: [String],
                 notes: String = "", needsProxy: Bool = false) {
        self.id = id; self.name = name; self.host = host; self.model = model
        self.models = models; self.notes = notes; self.needsProxy = needsProxy
    }
}

struct RelayRoute: Sendable {
    let card: RelayCard
    let base, token: String
}

struct RelayCatalog {
    let database: URL

    static func host(_ base: String) -> String? {
        guard let url = URLComponents(string: base), url.url != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              let host = url.host?.lowercased(), !host.isEmpty,
              url.scheme?.lowercased() == "https" ||
                (url.scheme == "http" && ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host)) else { return nil }
        return host
    }

    static func parse(id: String, name: String, notes: String, config: [String: Any]) -> RelayRoute? {
        guard let doc = try? TomlDocument(config.text("config")), !doc.provider.isEmpty,
              let host = host(doc.baseURL), !id.isEmpty, !name.isEmpty else { return nil }
        let auth = config["auth"] as? [String: Any]
        let keys = [doc.value("experimental_bearer_token", in: doc.route), auth?.text("OPENAI_API_KEY") ?? ""]
        guard let token = keys.first(where: { !$0.isEmpty && !$0.hasPrefix("$") }),
              !token.contains(where: { $0.isWhitespace || $0 == "\"" || $0 == "'" || $0.isNewline }),
              !token.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        let catalog = config["modelCatalog"] as? [String: Any]
        let entries = catalog?["models"] as? [[String: Any]] ?? []
        func label(_ raw: String) -> String {
            guard !keys.contains(where: { !$0.isEmpty && raw.contains($0) }) else { return "" }
            return Evidence.redact(raw).components(separatedBy: .newlines).first ?? ""
        }
        guard !keys.contains(where: { !$0.isEmpty && (id.contains($0) || host.contains($0)) }) else { return nil }
        let models = entries.map { label($0.text("model")) }.filter { !$0.isEmpty }
        let card = RelayCard(id: id, name: label(name), host: host, model: label(doc.value("model")),
                             models: models, notes: label(notes), needsProxy: doc.value("wire_api", in: doc.route) != "responses")
        guard !card.name.isEmpty else { return nil }
        return RelayRoute(card: card, base: doc.baseURL, token: token)
    }

    func read() throws -> [RelayRoute] {
        guard database.exists else { return [] }
        return try Database.readSQLite(.file(database)) { db in
            var routes = [RelayRoute]()
            try db.query("""
                SELECT id, name, settings_config, notes FROM providers
                WHERE app_type = 'codex' AND id <> 'codex-official' AND COALESCE(category, '') <> 'official'
                ORDER BY sort_index, id
                """) { row in
                if let config = object(Data(row.text(2).utf8)),
                   let route = Self.parse(id: row.text(0), name: row.text(1), notes: row.text(3), config: config) {
                    routes.append(route)
                }
            }
            return routes
        }
    }

    func direct(_ id: String) throws -> RelayRoute {
        guard let relay = try read().first(where: { $0.card.id == id }), !relay.card.needsProxy else {
            throw Problem("该中转站无法直连，请检查 cc-switch 路由。")
        }
        return relay
    }

    func remove(_ id: String) throws {
        let path = database.path
        var file = stat()
        guard lstat(path, &file) == 0, file.st_mode & S_IFMT == S_IFREG, file.st_uid == getuid() else {
            throw Problem("找不到当前用户的 cc-switch 数据库，或数据库文件不符合要求。")
        }
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        let failure = Problem("未能从 cc-switch 移除中转站，请稍后重试。")
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db = handle,
              sqlite3_busy_timeout(db, 3000) == SQLITE_OK,
              sqlite3_exec(db, "PRAGMA foreign_keys = ON;", nil, nil, nil) == SQLITE_OK,
              sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil) == SQLITE_OK else { throw failure }
        defer {
            if sqlite3_get_autocommit(db) == 0 { sqlite3_exec(db, "ROLLBACK;", nil, nil, nil) }
        }
        func withStatement(_ sql: String, _ run: (OpaquePointer) throws -> Void) throws {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement,
                  sqlite3_bind_text(statement, 1, id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
                else { throw failure }
            try run(statement)
        }
        try withStatement("""
            SELECT COALESCE(is_current, 0), COALESCE(category, '') FROM providers
            WHERE id = ?1 AND app_type = 'codex'
            """) { row in
            let result = sqlite3_step(row)
            if result == SQLITE_DONE { throw Problem("在 cc-switch 中找不到该中转站，请刷新后重试。") }
            guard result == SQLITE_ROW else { throw failure }
            guard id != "codex-official", String(cString: sqlite3_column_text(row, 1)) != "official" else {
                throw Problem("不能移除官方渠道。")
            }
            guard sqlite3_column_int64(row, 0) == 0 else {
                throw Problem("该中转站在 cc-switch 中仍为当前启用渠道，请先在 cc-switch 切回官方或其他渠道后再移除")
            }
        }
        try withStatement("""
            DELETE FROM providers WHERE id = ?1 AND app_type = 'codex' AND id <> 'codex-official'
            AND COALESCE(category, '') <> 'official' AND COALESCE(is_current, 0) = 0
            """) { statement in
            guard sqlite3_step(statement) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw failure }
        }
        guard sqlite3_exec(db, "COMMIT;", nil, nil, nil) == SQLITE_OK else { throw failure }
    }
}
