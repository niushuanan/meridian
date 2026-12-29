import Foundation

// A watch list is only a hint. A live rollout must use the current path even while a refresh is pending.
final class Catalog {
    private let state: Database?
    private(set) var recentFiles = [String]()

    init(_ state: Database?) { self.state = state }

    func refresh() throws {
        guard let state else { return }
        try state.changed {
            defer { state.releaseMemory() }
            var recent = [String]()
            try state.query("SELECT rollout_path FROM threads WHERE rollout_path LIKE '%.jsonl' ORDER BY updated_at_ms DESC LIMIT 8") {
                let path = $0.text(0)
                if Rollout.allowed(URL(fileURLWithPath: path)) { recent.append(path) }
            }
            recentFiles = recent
        }
    }

    // Bulk reads are cheaper during catch-up. Release the table as soon as the walk ends.
    func threadPaths() throws -> [String: String] {
        guard let state else { return [:] }
        defer { state.releaseMemory() }
        var files = [String: String]()
        try state.query("SELECT id, rollout_path FROM threads WHERE rollout_path LIKE '%.jsonl'") {
            files[$0.text(0)] = $0.text(1)
        }
        return files
    }

    func path(_ id: String, in snapshot: [String: String]? = nil) throws -> String {
        if let snapshot { return snapshot[id] ?? "" }
        var file = ""
        try state?.query("SELECT rollout_path FROM threads WHERE id = ? AND rollout_path LIKE '%.jsonl'", binding: id) {
            file = $0.text(0)
        }
        return file
    }

    static func agents() throws -> [(id: String, updated: UInt64, running: Bool)] {
        guard Input.summaries.url.exists else { return [] }
        return try Database.readSQLite(.summaries) { ag in
            var rows = [(String, UInt64, Bool)]()
            try ag.query("""
                SELECT conversation_id, CAST(strftime('%s',last_modified_time) AS INTEGER)*1000,
                       substr(status,-8)='_RUNNING' FROM conversation_summaries ORDER BY last_modified_time DESC
                """) { row in
                rows.append((row.text(0), UInt64(max(0, row.number(1))), row.number(2) != 0))
            }
            return rows
        }
    }
}
