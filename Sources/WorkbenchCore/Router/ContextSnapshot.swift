import Foundation
import Instrument

package struct ContextSnapshot: Sendable {
    package let candidates: [RouterCandidate]
    let profile: URL
    let index: RoutingIndex
    package let contextualStrings: [String]
    package let scope: RouterScope
    var agents: [AgentProfile] { index.agents }
    var defaultAgentID: String { index.defaultAgentID }

    package init(candidates: [RouterCandidate], profile: URL = home,
                 tasks: [[String: String]] = [], board: [[String: String]] = [],
                 scope: RouterScope = .init(), mapVersion: Int64 = 0, corrections: [String] = [],
                 projects: [String: ProjectRecord] = [:]) {
        self.scope = scope
        self.candidates = candidates
        self.profile = profile.standardizedFileURL
        index = RoutingIndex(candidates, profile: profile, scope: scope, version: mapVersion, tasks: tasks,
                             board: board, records: projects)
        var terms = [String]()
        func add(_ term: String) {
            guard terms.count < 256, (1...60).contains(term.count), !term.contains("〔已隐藏〕"), Evidence.redact(term) == term,
                  !terms.contains(term) else { return }
            terms.append(term)
        }
        for folder in index.folders { add(folder.name); add(folder.alias) }
        for word in corrections { add(word) }
        for project in index.projects {
            project.source.labels.forEach(add)
            project.summary.keywords.forEach(add)
        }
        for row in candidates where row.active && terms.count < 256 {
            for term in row.summary?.keywords.reversed() ?? [] { add(term) }
        }
        contextualStrings = terms
    }

    package static func capture(profile: URL = home) async -> Self {
        guard let catalog = try? RouterCatalog(profile: profile) else { return Self(candidates: [], profile: profile) }
        let map = (try? RouterMap(profile: profile).read(catalog.scope)) ?? .init()
        var rows = catalog.hits.map(\.candidate)
        var available = [String: Bool]()
        for item in rows where !item.isNew { available[item.key] = true }
        let tasks = activeTasks(profile).filter {
            available[($0["client"] ?? "") + ":" + ($0["conversationId"] ?? "")] == true
        }
        let probe = ContextProbe(profile: profile)
        let sources = probe.config?.routing.contextSources
        let board = (sources?.contains("coord") == false ? [] : coordination(profile)).filter { item in
            ["thread_id", "owner", "holder"].contains { field in
                guard let id = item[field] else { return false }
                return probe.agents.contains { available[$0.id + ":" + id] == true }
            }
        }
        for i in rows.indices {
            rows[i].alias = catalog.scope.alias(rows[i])
            guard !rows[i].isNew else { continue }
            let id = rows[i].conversationId, client = rows[i].client.rawValue
            rows[i].meridianTaskId = tasks.first { $0["conversationId"] == id && $0["client"] == client }?["id"] ?? ""
            if let record = map.records[rows[i].key], record.path == rows[i].folderPath {
                rows[i].summary = record.summary
            }
        }
        rows.sort { $0.updatedAt > $1.updatedAt }
        let corrections = (try? RouterVocabulary(profile: profile).read()) ?? []
        return Self(candidates: rows, profile: profile, tasks: tasks, board: board, scope: catalog.scope,
                    mapVersion: map.version, corrections: corrections, projects: map.projects)
    }

    func clues(for text: String) -> RouteClues {
        (try? RouterMap(profile: profile).search(text, candidates: candidates, projects: index.projects)) ?? RouteClues()
    }

    package func resolve(client: WorkClient, conversationId: String, projectId: String = "",
                         folderPath: String = "") async -> RouterCandidate? {
        if conversationId.isEmpty {
            let absolute = folderPath.hasPrefix("~/") ? profile.path + folderPath.dropFirst() : folderPath
            let path = absolute.hasPrefix("/") ? (absolute as NSString).standardizingPath : absolute
            return candidates.first {
                $0.client == client && $0.isNew && (!projectId.isEmpty || !path.isEmpty) &&
                    (projectId.isEmpty || $0.projectId == projectId) && (path.isEmpty || $0.folderPath == path)
            }
        }
        if let known = candidates.first(where: { $0.client == client && $0.conversationId == conversationId }) { return known }
        let probe = ContextProbe(profile: profile)
        guard let allowed = try? probe.scope(),
              var item = probe.rows(client, .one(conversationId), scope: allowed).first?.candidate else { return nil }
        item.meridianTaskId = index.tasks.first { $0["conversationId"] == conversationId && $0["client"] == client.rawValue }?["id"] ?? ""
        return item
    }

    package func fallback(for text: String, hints: [RouterCandidate] = [], projectPaths: [String] = []) -> [RouterCandidate] {
        func mentions(_ value: String) -> Bool { !value.isEmpty && text.localizedCaseInsensitiveContains(value) }
        let explicit = agents.first { mentions($0.name) || mentions($0.id) }
        let preferred = explicit?.client ?? WorkClient(rawValue: defaultAgentID)
        let named = index.projects.filter { $0.source.labels.contains(where: mentions) }.map(\.source.path)
        let matches = candidates.filter {
            named.contains($0.folderPath) || mentions($0.folderName) || mentions($0.alias) || mentions($0.title)
        }
        let siblings = candidates.filter { row in
            row.client == preferred && matches.contains { $0.folderPath == row.folderPath }
        }
        let pool = matches.isEmpty ? candidates : matches + siblings
        var result = [RouterCandidate]()
        func add(_ item: RouterCandidate?) {
            if let item, !result.contains(item), result.count < 3 { result.append(item) }
        }
        add(candidates.first { mentions($0.conversationId) })
        add(pool.first { $0.client == preferred && mentions($0.meridianTaskId) })
        for hit in hints where (explicit == nil || hit.client == preferred) && (named.isEmpty || named.contains(hit.folderPath)) {
            add(hit)
        }
        if matches.isEmpty, let path = projectPaths.first {
            add(candidates.first { $0.isNew && $0.folderPath == path && $0.client == preferred })
        }
        let recent = pool.first { $0.client == preferred } ?? pool.first
        add(recent)
        if let recent {
            add(candidates.first { $0.isNew && $0.client == recent.client && $0.folderPath == recent.folderPath })
        }
        for row in pool + candidates where result.count < 3 { add(row) }
        return result
    }
}

private extension ContextSnapshot {
    static func activeTasks(_ profile: URL) -> [[String: String]] {
        let file = FactoryLedger(root: profile.appending(path: "Library/Application Support/BigBrother")).file
        guard file.exists else { return [] }
        // Keep each participant's latest note without copying another client's conversation into the scope.
        return (try? Database.readSQLite(.file(file)) { db in
            var tasks = [[String: String]]()
            try db.query("""
                WITH ends AS (SELECT max(seq) AS last FROM events GROUP BY task)
                SELECT e.task, h.project, h.conversation, e.state, h.body,
                       json_extract(h.body, '$.source.client') AS client, max(h.seq)
                FROM ends JOIN events e ON e.seq = ends.last JOIN events h ON h.task = e.task
                WHERE e.state != 'done' GROUP BY e.task, h.conversation, 6 ORDER BY e.seq DESC
                """) { row in
                let body = object(Data(row.text(4).utf8)) ?? [:]
                tasks.append(["id": row.text(0), "project": Evidence.redact(row.text(1)), "conversationId": row.text(2), "client": row.text(5),
                              "state": row.text(3), "title": Evidence.redact(body.text("title")), "stage": body.text("stage"),
                              "note": String(Evidence.redact(body.text("note")).prefix(96))])
            }
            return tasks
        }) ?? []
    }

    static func coordination(_ profile: URL) -> [[String: String]] {
        let folder = profile.appending(path: ".gemini/config")
        let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var context = [[String: String]]()
        for entry in entries where entry.lastPathComponent.hasSuffix("-coord") {
            guard let data = try? Data(contentsOf: entry.appending(path: "board.json")), let body = object(data) else { continue }
            for kind in ["tasks", "locks", "test_verifiers"] {
                guard let rows = body[kind] as? [String: [String: Any]] else { continue }
                for row in rows.values {
                    if kind == "locks" && row.text("holder").isEmpty { continue }
                    var item = ["kind": kind]
                    for key in ["owner", "project", "topic", "holder", "thread_id", "resource"] where !row.text(key).isEmpty {
                        item[key] = String(Evidence.redact(row.text(key)).prefix(100))
                    }
                    if let areas = row["areas"] as? [String] { item["areas"] = Evidence.redact(areas.joined(separator: ", ")) }
                    context.append(item)
                }
            }
        }
        return context
    }
}
