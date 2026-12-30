import Foundation
import Instrument

struct RouteClues: Sendable {
    var rooms = [RouterCandidate]()
    var projects = [ProjectProfile]()
    var memory = [[String: String]]()
}

extension RouterMap {
    func search(_ query: String, candidates: [RouterCandidate], projects: [ProjectProfile] = [], limit: Int = 4) throws -> RouteClues {
        guard !query.isEmpty else { return RouteClues() }
        let parts = RouterTerms.split(query)
        guard !parts.isEmpty else { return RouteClues() }
        let substrings = RouterTerms.substrings(query, words: parts)
        let persisted = projects.filter(\.persisted)
        var index = [String: RouterCandidate]()
        for candidate in candidates where !candidate.isNew { index[candidate.key] = candidate }

        func lookup(_ db: Database) throws -> RouteClues {
            func rank(_ family: String) throws -> [String: Double] {
                var scores = [String: Double]()
                let rooms = family == "room"
                let columns = rooms ? "r.key,r.folder" : "r.path"
                let sources = rooms ? "rooms" : "projects"
                func include(_ kind: String, _ tokens: [String], _ weight: Double) throws {
                    guard !tokens.isEmpty else { return }
                    let table = family + "_" + kind
                    let phrase = tokens.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
                        .joined(separator: " OR ")
                    let weights = table == "room_words" ? ",4,3.5,2.5,3,1.5,2" : ""
                    var place = 0
                    try db.query("""
                        SELECT \(columns) FROM \(table) JOIN \(sources) r ON r.version=\(table).rowid
                        WHERE \(table) MATCH ? ORDER BY bm25(\(table)\(weights)),r.version DESC
                        """, binding: phrase) { row in
                        let key = row.text(0)
                        if rooms {
                            guard index[key]?.folderPath == row.text(1) else { return }
                        } else if !persisted.contains(where: { $0.source.path == key }) { return }
                        place += 1
                        scores[key, default: 0] += weight / Double(12 + place)
                    }
                }
                try include("words", rooms ? parts : parts.filter { $0.count >= 2 }, 1)
                try include("parts", substrings, 0.8)
                return scores
            }
            let scores = index.isEmpty ? [:] : try rank("room")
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
            var clues = RouteClues()
            clues.rooms = ranked.sorted { $0.1 == $1.1 ? $0.0.key < $1.0.key : $0.1 > $1.1 }.prefix(limit).map(\.0)
            guard !projects.isEmpty, try Self.hasProfiles(db) else { return clues }
            let scoresByPath = persisted.isEmpty ? [:] : try rank("project")
            clues.projects = persisted.filter { scoresByPath[$0.source.path] != nil }.sorted {
                scoresByPath[$0.source.path, default: 0] > scoresByPath[$1.source.path, default: 0]
            }
            clues.memory = try RouteMemory.matches(query, words: parts, db: db, projects: projects)
            return clues
        }
        var clues = file.exists ? try Database.readSQLite(.file(file), lookup) : RouteClues()
        // Until a rename is indexed, only the current labels and local profile are valid.
        for project in projects.reversed() {
            let names = project.source.labels + project.summary.keywords + project.summary.modules
            let named = names.contains { $0.count >= 2 && query.localizedCaseInsensitiveContains($0) }
            if !named {
                guard !project.persisted else { continue }
                let local = (names + [project.summary.summary]).joined(separator: "\n")
                guard parts.contains(where: { $0.count >= 2 && local.localizedCaseInsensitiveContains($0) }) else { continue }
            }
            clues.projects.removeAll { $0.source.path == project.source.path }
            clues.projects.insert(project, at: 0)
        }
        return clues
    }
}
