import Foundation
import Instrument

package struct ContextProbe: Sendable {
    let profile: URL
    var transcript: ContextTranscript { ContextTranscript(profile: profile) }

    let config: WorkbenchConfig?
    var agents: [AgentProfile] { config?.routeAgents ?? WorkClient.builtins.filter(\.canDispatch) }

    package init(profile: URL = home) {
        self.profile = profile.standardizedFileURL
        config = try? ConfigFile(profile: profile).read()
    }

    enum Request {
        case index, one(String), match(String, Int)

        var limit: Int {
            switch self {
            case .index: Int.max
            case .one: 1
            case .match(_, let count): count
            }
        }

        var catalogOnly: Bool {
            if case .index = self { return true }
            return false
        }

        var keyword: String? {
            if case .match(let term, _) = self { return term }
            return nil
        }
        var id: String? {
            if case .one(let id) = self { return id }
            return nil
        }
    }

    struct Hit: Sendable {
        var candidate: RouterCandidate
        var snippet = ""
        var rollout = ""
        var antigravity = false
    }

    func rows(_ client: WorkClient, _ request: Request, scope: RouterScope? = nil) -> [Hit] {
        guard let agent = agents.first(where: { $0.client == client }) else { return [] }
        let includeHistory = config?.routing.contextSources.contains(agent.id) ?? true
        if includeHistory {
            switch agent.adapter {
            case .antigravity: return antigravity(client, request, scope)
            case .codex: return codex(client, request, scope)
            default: break
            }
        }
        return folders(client, [], request, scope)
    }

    // An initialization prompt can remain the thread title even after the user starts real work.
    // Only consult transcripts for missing labels, after applying both client and directory filters.
    func labeled(_ hits: [Hit]) -> [Hit] {
        func missing(_ hit: Hit) -> Bool { !hit.candidate.isNew && hit.candidate.lastUserQuestion.isEmpty }
        guard hits.contains(where: missing) else { return hits }
        return withHistory { history in
            hits.compactMap { hit in
                guard missing(hit) else { return hit }
                let item = hit.candidate
                let turns = hit.antigravity
                    ? transcript.antigravity(item.conversationId)
                    : transcript.codex(item.conversationId, path: hit.rollout, db: history)
                guard let question = turns.first?["text"] else { return nil }
                var entry = hit
                entry.candidate.lastUserQuestion = question
                return entry
            }
        }
    }

    func scope() throws -> RouterScope {
        if let stored = try RouterScope.read(profile) { return try stored.bound(to: profile) }
        return try RouterCatalog.discover(self).scope
    }

    package func search(query: String, client: String = "", limit: Int = 6) throws -> [[String: String]] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { throw Problem("请提供要查找的对话主题或文件夹。") }
        let request = Request.match(term, min(20, max(1, limit)))
        let clients = agents.map(\.client).filter { client.isEmpty || $0.rawValue == client }
        guard !clients.isEmpty else { throw Problem("请选择已启用的路由目标。") }
        let scope = try scope()
        return clients.flatMap { rows($0, request, scope: scope) }
            .sorted { $0.candidate.updatedAt > $1.candidate.updatedAt }
            .prefix(request.limit)
            .map {
                var row = $0.candidate.record(profile: profile)
                if !$0.snippet.isEmpty { row["snippet"] = $0.snippet }
                return row
            }
    }

    // With raw audio, the agent can hear a nickname before the parallel transcript is available.
    package func searchRooms(query: String, client: String = "", limit: Int = 6) async throws -> [String: [[String: String]]] {
        let snapshot = await ContextSnapshot.capture(profile: profile)
        let candidates = snapshot.candidates.filter { client.isEmpty || $0.client.rawValue == client }
        let projects = snapshot.index.projects.filter { client.isEmpty || $0.source.clients.contains(client) }
        let count = min(20, max(1, limit))
        let clues = try RouterMap(profile: profile).search(query, candidates: candidates, projects: projects, limit: count)
        var result = ["candidates": clues.rooms.map { $0.record(profile: profile) }]
        if !clues.projects.isEmpty {
            result["projects"] = clues.projects.prefix(count).map {
                ["folderPath": $0.source.displayPath, "profile": $0.summary.rendered]
            }
        }
        if !clues.memory.isEmpty { result["历史改选参考"] = clues.memory }
        return result
    }

    package func scopedWork() throws -> (WorkItem) -> WorkItem? {
        let catalog = try RouterCatalog(profile: profile)
        return { task in
            let events = task.events.filter { catalog.contains($0.source) }
            return events.count == task.events.count ? task : WorkItem(events)
        }
    }

    package func messages(client: String, conversationId: String, lastN: Int = 6) throws -> [[String: String]] {
        let client = WorkClient(rawValue: client)
        guard !conversationId.isEmpty,
              let thread = rows(client, .one(conversationId), scope: try scope()).first else { throw Problem("找不到这条桌面对话。") }
        let count = min(max(1, lastN), 12)
        if thread.antigravity { return transcript.antigravity(conversationId, lastN: count) }
        return withHistory { transcript.codex(conversationId, path: thread.rollout, db: $0, lastN: count) }
    }
}

private extension ContextProbe {
    struct Project {
        let id, path, name: String
        var sidecar = false
    }

    static func path(_ raw: String) -> String {
        if raw.hasPrefix("/") { return (raw as NSString).standardizingPath }
        guard let url = URL(string: raw), url.isFileURL else { return "" }
        return url.standardizedFileURL.path
    }

    func projects() -> [Project] {
        let directory = profile.appending(path: ".gemini/config/projects")
        let entries = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return entries.sorted { $0.path < $1.path }.compactMap { file in
            guard file.pathExtension == "json", let bytes = try? Data(contentsOf: file),
                  let row = object(bytes), !row.text("id").isEmpty else { return nil }
            let resources = row["projectResources"] as? [String: Any]
            let first = (resources?["resources"] as? [[String: Any]])?.first ?? [:]
            let folder = first["gitFolder"] as? [String: Any] ?? first
            return Project(id: row.text("id"), path: Self.path(folder.text("folderUri")), name: row.text("name"),
                           sidecar: row["sidecar"] != nil && !(row["sidecar"] is NSNull))
        }
    }

    func folders(_ client: WorkClient, _ projects: [Project], _ request: Request, _ scope: RouterScope?) -> [Hit] {
        if request.id != nil { return [] }
        // Native IDs address the desktop client. A manual name can find that same folder.
        var native = [String: String](), seen = [String: Bool]()
        let workspaces = (config?.workspaces ?? []).compactMap { entry -> Project? in
            guard entry.applies(to: client.rawValue) else { return nil }
            return Project(id: entry.projectID, path: Self.path(ConfigDetect.expand(entry.path, profile: profile)), name: entry.name)
        }
        return (projects + workspaces).enumerated().compactMap { index, item in
            guard !item.sidecar, !item.path.isEmpty, seen[item.path] == nil,
                  scope?.allows(client, item.path) != false else { return nil }
            if index < projects.count { native[item.path] = item.id }
            if let q = request.keyword, !item.path.localizedCaseInsensitiveContains(q),
               !item.name.localizedCaseInsensitiveContains(q) { return nil }
            seen[item.path] = true
            return Hit(candidate: RouterCandidate(client: client, folderPath: item.path, projectId: native[item.path] ?? item.id,
                                                  title: ContextTranscript.excerpt(item.name)))
        }
    }

    func antigravity(_ client: WorkClient, _ request: Request, _ scope: RouterScope?) -> [Hit] {
        let projects = projects()
        let file = profile.appending(path: ".gemini/antigravity/conversation_summaries.db")
        var result = [Hit](), seen = [String: Bool]()
        if file.exists {
            try? Database.readSQLite(.file(file)) { db in
                func fetch(_ match: String?) throws {
                    let projection = match == nil ? "" : ", f.rowid AS rid"
                    let join = match == nil ? "" : "JOIN conversations_fts f ON f.conversation_id=c.conversation_id"
                    var filter = ""
                    if request.id != nil { filter = "AND c.conversation_id = ?" }
                    else if request.keyword != nil {
                        filter = match == nil ? "AND instr(lower(c.title),lower(?))>0" : "AND conversations_fts MATCH ?"
                    }
                    var sql = """
                        SELECT c.conversation_id, c.project_id, c.workspace_uris, c.title,
                               round(unixepoch(c.last_modified_time,'subsec') * 1000) AS updated\(projection)
                        FROM conversation_summaries c \(join)
                        WHERE c.parent_conversation_id = '' AND c.nesting_depth = 0 AND c.killed = 0
                        AND coalesce(c.source,'') != 'CORTEX_TRAJECTORY_SOURCE_CLI' AND c.project_id != 'default-cli-project'
                        \(filter) ORDER BY c.last_modified_time DESC
                        """
                    if match != nil {
                        // Apply the client scope before counting hits. Disabled folders must not consume the result budget.
                        sql = """
                            WITH hits AS MATERIALIZED (\(sql))
                            SELECT h.*, snippet(conversations_fts,-1,'','',' ',20)
                            FROM hits h CROSS JOIN conversations_fts f ON f.rowid=h.rid
                            WHERE conversations_fts MATCH ?1 ORDER BY h.updated DESC
                            """
                    }
                    try db.query(sql, binding: match ?? request.keyword ?? request.id) { row in
                        let id = row.text(0), project = projects.first { $0.id == row.text(1) }
                        guard result.count < request.limit, !id.isEmpty, project?.sidecar != true,
                              seen[id] == nil else { return }
                        let roots = try? JSONSerialization.jsonObject(with: Data(row.text(2).utf8)) as? [String]
                        var path = Self.path(roots?.first ?? "")
                        if path.isEmpty { path = project?.path ?? "" }
                        guard !path.isEmpty, scope?.allows(client, path, conversation: id) != false else { return }
                        seen[id] = true
                        let title = ContextTranscript.title(row.text(3))
                        let question = request.catalogOnly ? title : transcript.antigravity(id).first?["text"] ?? title
                        guard request.catalogOnly || !question.isEmpty else { return }
                        let candidate = RouterCandidate(client: client, folderPath: path, projectId: row.text(1),
                                                        conversationId: id, lastUserQuestion: question,
                                                        updatedAt: Date(timeIntervalSince1970: Double(row.number(4)) / 1000), title: title)
                        let snippet = match == nil ? "" : ContextTranscript.excerpt(row.text(6))
                        result.append(Hit(candidate: candidate, snippet: snippet, antigravity: true))
                    }
                }
                if let q = request.keyword {
                    let literal = q.replacingOccurrences(of: "\"", with: "\"\"")
                    try? fetch("\"" + literal + "\"*")
                }
                if result.count < request.limit { try fetch(nil) }
            }
        }
        return result + folders(client, projects, request, scope)
    }

    func withHistory<T>(_ read: (Database?) -> T) -> T {
        if transcript.history.exists,
           let value = try? Database.readSQLite(.file(transcript.history), read) { return value }
        return read(nil)
    }

    func codex(_ client: WorkClient, _ request: Request, _ scope: RouterScope?) -> [Hit] {
        let state = profile.appending(path: ".codex/state_5.sqlite")
        guard state.exists else { return folders(client, [], request, scope) }
        var projects = [Project](), result = [Hit]()
        try? Database.readSQLite(.file(state)) { db in
            try? db.query("""
                SELECT p.id,r.path,p.name FROM projects p JOIN project_roots r ON p.id=r.project_id
                WHERE r.position=(SELECT min(position) FROM project_roots WHERE project_id=p.id)
                """) { row in
                projects.append(Project(id: row.text(0), path: Self.path(row.text(1)), name: row.text(2)))
            }
            var filter = ""
            if request.id != nil { filter = "AND id = ?" }
            if request.keyword != nil {
                filter = "AND (" + ["title", "name", "cwd", "first_user_message"].map {
                    "instr(lower(\($0)),lower(?1))>0"
                }.joined(separator: " OR ") + ")"
            }
            func fetch(_ history: Database?) {
                // Match the partial index verbatim, then exclude CLI sessions before ranking.
                try? db.query("""
                    SELECT id, updated_at_ms, cwd, coalesce(nullif(name,''),title), rollout_path, first_user_message
                    FROM threads WHERE archived = 0 AND preview <> '' AND attached_thread_parent_id IS NULL
                    AND source IN ('cli','vscode','{"custom":"atlas"}','{"custom":"chatgpt"}')
                    AND source <> 'cli'
                    AND coalesce(thread_source,'') NOT IN ('subagent','guardian_review')
                    \(filter) ORDER BY updated_at_ms DESC, id DESC
                    """, binding: request.keyword ?? request.id) { row in
                    let id = row.text(0), path = Self.path(row.text(2)), file = row.text(4)
                    guard !id.isEmpty, !path.isEmpty, result.count < request.limit,
                          scope?.allows(client, path, conversation: id) != false else { return }
                    let project = projects.first { $0.path == path }
                    let title = ContextTranscript.title(row.text(3))
                    let label = title.isEmpty ? ContextTranscript.title(row.text(5)) : title
                    let question = request.catalogOnly ? label : transcript.codex(id, path: file, db: history).first?["text"] ?? label
                    guard request.catalogOnly || !question.isEmpty else { return }
                    let candidate = RouterCandidate(client: client, folderPath: path, projectId: project?.id ?? "",
                                                    conversationId: id, lastUserQuestion: question,
                                                    updatedAt: Date(timeIntervalSince1970: Double(row.number(1)) / 1000), title: title)
                    result.append(Hit(candidate: candidate, rollout: file))
                }
            }
            if request.catalogOnly { fetch(nil) } else { withHistory(fetch) }
        }
        return result + folders(client, projects, request, scope)
    }
}
