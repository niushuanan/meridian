import Foundation
import SQLite3
@testable import Instrument
@testable import WorkbenchCore

struct RelayFixture: Sendable {
    let root: URL, store: AccountStore
    let original: Data
    let key = UUID().uuidString, legacy = UUID().uuidString
    let alice: Data, bob: Data, bobID: String
    let thread = UUID().uuidString
    var history: URL { store.codexHome.appending(path: "thread_history_1.sqlite") }

    init() throws {
        let work = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        root = work.appending(path: "isolated-" + UUID().uuidString)
        let vault = root.appending(path: "Library/Application Support/BigBrother/Accounts")
        store = AccountStore(codexHome: root.appending(path: ".codex"), vault: vault)
        try PrivateFile.directory(root)
        try PrivateFile.directory(store.codexHome)
        try PrivateFile.directory(root.appending(path: ".cc-switch"))
        try FileManager.default.createDirectory(at: vault.deletingLastPathComponent(), withIntermediateDirectories: true)
        var lines = [
            "# 私有配置原样保留", "model  = 'native'  # 默认", "openai_base_url = \"https://original.invalid/v1\"",
            "model_reasoning_effort = \"high\"", "model_provider = 'default' # 本地", "notify = [",
            "  \"tool\", \"#[]\",", "]", "", "[mcp_servers.local]", "args = [\"one\", \"two\"]",
            "[plugins.\"demo@tools\"]", "enabled = true", "[model_providers.custom]", "name = 'custom'",
            "base_url = 'http://127.0.0.1:15721'", "[[skills.config]]", "enabled = true", "[desktop.theme]",
            "title = '''test", "[model_providers.meridian_relay]", "end'''"
        ]
        for i in 0..<174 { lines += ["# project \(i)", "[projects.\"/tmp/test/\(i)\"]", "trust_level = 'trusted'"] }
        precondition(lines.count == 544)
        original = Data((lines.joined(separator: "\n") + "\n").utf8)
        try PrivateFile.replace(store.config, with: original)
        alice = try fakeLogin("alice")
        bob = try fakeLogin("bob")
        try PrivateFile.replace(store.auth, with: alice)
        let source = root.appending(path: "incoming")
        try PrivateFile.replace(source, with: bob)
        bobID = try store.importLogin(from: source)
        try store.cache(Quota([.init(18000, remaining: 86), .init(604800, remaining: 68)]), for: bobID)
        try providers()
        try sql(history, """
            CREATE TABLE thread_turns (thread_id TEXT, turn_id TEXT, rollout_ordinal INTEGER, status TEXT, error_json TEXT);
            INSERT INTO thread_turns VALUES ('\(thread)', 'first', 1, 'failed', '{"codexErrorInfo":"usageLimitExceeded"}');
            """)
    }

    func sql(_ url: URL, _ statement: String) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open(url.path, &db) == SQLITE_OK, sqlite3_exec(db, statement, nil, nil, nil) == SQLITE_OK
            else { throw Problem("隔离样本建库失败。") }
    }

    private func providers() throws {
        let db = store.catalog.database
        try sql(db, """
            CREATE TABLE providers (id TEXT, app_type TEXT, name TEXT, category TEXT,
            settings_config TEXT, notes TEXT, sort_index INTEGER, is_current INTEGER DEFAULT 0,
            PRIMARY KEY (id, app_type));
            """)
        for (i, id) in ["other", "limix", "chat", "bad", "codex-official", "official", "dsh"].enumerated() {
            let model = id == "limix" ? "native" : "alternate"
            let config = """
            model_provider = "custom"
            model = "\(model)"
            [model_providers.custom]
            wire_api = "\(id == "chat" ? "chat" : "responses")"
            base_url = "\(id == "bad" ? "http" : "https")://\(id).invalid/v1"
            \(id == "limix" ? "experimental_bearer_token = \"\(key)\"" : "")
            """
            let data: [String: Any] = ["config": config, "auth": ["OPENAI_API_KEY": legacy],
                                       "modelCatalog": ["models": [["model": model]]]]
            let text = String(decoding: try JSONSerialization.data(withJSONObject: data), as: UTF8.self)
            try sql(db, """
                INSERT INTO providers VALUES ('\(id)', '\(id == "dsh" ? "dsh" : "codex")',
                    '\(id == "limix" ? "Limix" : id)', \(id == "official" ? "'official'" : "NULL"),
                    '\(text)', '测试渠道', \(i), 0)
                """)
        }
    }

    func removalSamples() throws {
        try sql(store.catalog.database, """
            UPDATE providers SET is_current = 1 WHERE id = 'other';
            INSERT INTO providers (id, app_type, name) VALUES ('limix', 'claude', '保留');
            CREATE TABLE provider_endpoints (provider_id TEXT, app_type TEXT,
                FOREIGN KEY (provider_id, app_type) REFERENCES providers(id, app_type) ON DELETE CASCADE);
            CREATE TABLE provider_health (provider_id TEXT, app_type TEXT,
                FOREIGN KEY (provider_id, app_type) REFERENCES providers(id, app_type) ON DELETE CASCADE);
            INSERT INTO provider_endpoints VALUES ('limix', 'codex'), ('limix', 'claude');
            INSERT INTO provider_health SELECT * FROM provider_endpoints;
            CREATE TABLE request_logs (provider_id TEXT, app_type TEXT);
            INSERT INTO request_logs SELECT * FROM provider_endpoints;
            """)
    }

    func desktopLimit() throws -> URL {
        let file = store.codexHome.appending(path: "rollout-" + thread + ".jsonl")
        try sql(store.codexHome.appending(path: "state_5.sqlite"), """
            CREATE TABLE threads (id TEXT, rollout_path TEXT);
            INSERT INTO threads VALUES ('desktop', '\(file.path)');
            """)
        try sql(history, "INSERT INTO thread_turns VALUES ('desktop', 'latest', 1, 'completed', NULL)")
        let event = #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"latest","error":{"message":"You’ve hit your usage limit. Try again later.","codex_error_info":"usage_limit_exceeded"}}}"#
        try Data(event.utf8).write(to: file)
        return file
    }

    func ledger() throws {
        let directory = store.codexHome.appending(path: "tokscale-token-report")
        try PrivateFile.directory(directory)
        let day = Int(Date().timeIntervalSince1970 + 28800) / 86400
        let line: [String: Any] = ["client": "codex", "modelId": "native", "providerId": "openai", "messages": 3,
            "tokens": ["input": 100, "output": 10, "cacheRead": 0, "cacheWrite": 0, "reasoning": 0], "cost": 2]
        let days: [[String: Any]] = (1...7).map {
            ["date": LocalDay.string(day - $0), "clients": [line], "totals": ["processedTokens": 110]]
        }
        let data = try JSONSerialization.data(withJSONObject: ["lockedThrough": LocalDay.string(day - 1), "contributions": days])
        try data.write(to: directory.appending(path: "locked-history.json"))
    }
}
