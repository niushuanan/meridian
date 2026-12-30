import Foundation
import Instrument

extension RouterCandidate {
    var active: Bool { !meridianTaskId.isEmpty || updatedAt > Date.now.addingTimeInterval(-7 * 86_400) }
}

// One stable prefix per session. Only changed rows and live evidence are sent with subsequent turns.
struct RoutingIndex: Sendable {
    let version: Int64
    let targetHint: String
    let folders: [RouterScope.Folder]
    let projects: [ProjectProfile]
    let agents: [AgentProfile]
    let defaultAgentID: String
    let rows: [String: String]
    let tasks: [[String: String]]
    let board: [[String: String]]

    init(_ candidates: [RouterCandidate], profile: URL, scope: RouterScope, version: Int64,
         tasks: [[String: String]], board: [[String: String]], records: [String: ProjectRecord] = [:]) {
        self.version = version
        let config = try? ConfigFile(profile: profile).read()
        agents = config?.routeAgents ?? WorkClient.builtins.filter(\.canDispatch)
        let labels = agents.map { [$0.id, $0.name, $0.role] }
        defaultAgentID = config?.routing.defaultAgentID ?? agents.first?.id ?? ""
        targetHint = "可选目标 " + Self.json(labels) + "，默认接收端 " + defaultAgentID
        self.tasks = tasks
        self.board = board
        folders = scope.folders.filter(\.enabled).sorted { $0.id < $1.id }
        projects = WorkspaceProbe.enabled(in: scope, profile: profile, config: config).map {
            ProjectProfile($0, saved: records[$0.path], profile: profile)
        }
        var entries = [String: String]()
        for row in candidates {
            if row.isNew || row.active {
                entries[row.key] = Self.json(row.record(profile: profile))
            } else {
                let origin = String((row.summary?.originAnchor ?? row.summaryText).prefix(30))
                let words = row.summary?.keywords.prefix(6).joined(separator: " ") ?? ""
                entries[row.key] = [row.client.rawValue, row.conversationId, row.folderName, origin, words].joined(separator: "|")
            }
        }
        rows = entries
    }

    static func json(_ value: Any) -> String {
        guard let bytes = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return "{}" }
        return String(decoding: bytes, as: UTF8.self)
    }

    private var profiles: [[String: String]] {
        projects.map { item in
            ["folderPath": item.source.displayPath, "clients": item.source.clients.joined(separator: ","),
             "names": item.source.labels.joined(separator: "、"), "profile": item.summary.rendered]
        }
    }

    var prefix: String {
        let context = Self.json(["mapVersion": version, "folders": profiles, "activeTasks": tasks, "coordination": board])
        return ([context] + rows.keys.sorted().compactMap { rows[$0] }).joined(separator: "\n")
    }

    // Reopen on removal or scope change so an old prefix cannot expose a disabled conversation.
    func changes(from old: Self) -> String? {
        guard targetHint == old.targetHint, folders == old.folders, old.rows.keys.allSatisfy({ rows[$0] != nil }) else { return nil }
        let changed = rows.filter { old.rows[$0.key] != $0.value }
        guard changed.count <= 10 else { return nil }
        var diff = [String: Any]()
        if version != old.version { diff["mapVersion"] = version }
        func update(_ key: String, _ before: [[String: String]], _ after: [[String: String]]) {
            guard before != after else { return }
            let added = after.filter { !before.contains($0) }
            let removed = before.filter { !after.contains($0) }
            if !added.isEmpty || !removed.isEmpty { diff[key] = ["remove": removed, "add": added] }
        }
        update("activeTasks", old.tasks, tasks)
        update("coordination", old.board, board)
        update("folders", old.profiles, profiles)
        let header = diff.isEmpty ? [] : [Self.json(diff)]
        return (header + changed.keys.sorted().compactMap { changed[$0] }).joined(separator: "\n")
    }
}
