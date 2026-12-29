import Foundation
import Instrument

package struct ContextSnapshot: Sendable {
    package let candidates: [RouterCandidate]
    private let profile: URL
    private let tasks: [[String: String]]
    private let board: [[String: String]]

    package init(candidates: [RouterCandidate], profile: URL = home,
                 tasks: [[String: String]] = [], board: [[String: String]] = []) {
        self.candidates = candidates
        self.profile = profile.standardizedFileURL
        self.tasks = tasks
        self.board = board
    }

    package static func capture(profile: URL = home) async -> Self {
        let source = ContextProbe(profile: profile)
        async let ag = source.rows(.antigravity, .recent)
        async let codex = source.rows(.codex, .recent)
        async let work = activeTasks(profile)
        async let board = coordination(profile)
        let tasks = await work
        var rows = await (ag + codex).map(\.candidate)
        for i in rows.indices where !rows[i].isNew {
            rows[i].meridianTaskId = tasks.first { $0["conversationId"] == rows[i].conversationId }?["id"] ?? ""
        }
        rows.sort { $0.updatedAt > $1.updatedAt }
        return await Self(candidates: rows, profile: profile, tasks: tasks, board: board)
    }

    package var modelInput: String {
        let data: [String: Any] = ["candidates": candidates.map { $0.record(profile: profile) },
                                   "activeTasks": tasks, "coordination": board]
        guard let bytes = try? JSONSerialization.data(withJSONObject: data, options: [.withoutEscapingSlashes]) else { return "{}" }
        return String(decoding: bytes, as: UTF8.self)
    }

    package var contextualStrings: [String] {
        var terms = [String]()
        func add(_ text: String) {
            guard (2...48).contains(text.count), terms.count < 40, !terms.contains(text), !text.contains("〔已隐藏〕") else { return }
            terms.append(text)
        }
        for row in candidates { add(row.folderName) }
        for item in tasks { add(item["project"] ?? "") }
        for text in tasks.compactMap({ $0["title"] }) + candidates.map(\.lastUserQuestion) where terms.count < 40 {
            text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { word, _, _, stop in
                if let word { add(word) }
                if terms.count == 40 { stop = true }
            }
        }
        return terms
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
        guard var item = ContextProbe(profile: profile).rows(client, .one(conversationId)).first?.candidate else { return nil }
        item.meridianTaskId = tasks.first { $0["conversationId"] == conversationId }?["id"] ?? ""
        return item
    }

    package func fallback(for text: String) -> [RouterCandidate] {
        let codex = text.localizedCaseInsensitiveContains(WorkClient.codex.name)
        let preferred: WorkClient = codex ? .codex : .antigravity
        func mentions(_ value: String) -> Bool { !value.isEmpty && text.localizedCaseInsensitiveContains(value) }
        let matches = candidates.filter { mentions($0.folderName) || mentions($0.title) }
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
        // Keep every participant in a live handoff, using only the current state of the card.
        return (try? Database.readSQLite(.file(file)) { db in
            var tasks = [[String: String]]()
            try db.query("""
                WITH ends AS (SELECT max(seq) AS last FROM events GROUP BY task)
                SELECT e.task, e.project, h.conversation, e.state, e.body
                FROM ends JOIN events e ON e.seq = ends.last JOIN events h ON h.task = e.task
                WHERE e.state != 'done' GROUP BY e.task, h.conversation ORDER BY e.seq DESC
                """) { row in
                let body = object(Data(row.text(4).utf8)) ?? [:]
                tasks.append(["id": row.text(0), "project": Evidence.redact(row.text(1)), "conversationId": row.text(2),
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
