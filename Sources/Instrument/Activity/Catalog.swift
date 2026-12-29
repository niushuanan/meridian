import Foundation

// Token ingestion tracks the most recent files and active billing sources.
final class Catalog {
    private let state: Database?
    init(local: Bool = true) { state = local ? try? Database(.threads) : nil }
    private(set) var agents = [(id: String, updated: UInt64, running: Bool)]()
    private(set) var recentFiles = [String]()
    private var plain = [(id: String, file: String)]()

    func refresh(includeAgents: Bool = true) throws {
        if let state {
            defer { state.releaseMemory() }
            try state.changed {
                var recent = [String]()
                try state.query("SELECT rollout_path FROM threads WHERE rollout_path LIKE '%.jsonl' ORDER BY updated_at_ms DESC LIMIT 8") {
                    let path = $0.text(0)
                    if Rollout.allowed(URL(fileURLWithPath: path)) { recent.append(path) }
                }
                recentFiles = recent
                plain.removeAll(keepingCapacity: true)
                try state.query("SELECT id,rollout_path FROM threads WHERE rollout_path LIKE '%.jsonl' ORDER BY id") {
                    plain.append(($0.text(0), $0.text(1)))
                }
            }
        }
        guard includeAgents, Input.summaries.url.exists else { return }
        agents = try Database.readSQLite(.summaries) { ag in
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

    func path(_ id: String) -> String {
        let i = plain.lower { $0.id < id }
        return i < plain.count && plain[i].id == id ? plain[i].file : ""
    }
}
