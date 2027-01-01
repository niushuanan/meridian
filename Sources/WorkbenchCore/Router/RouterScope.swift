import Foundation
import Instrument

// A project path may be enabled in one client and deliberately absent from the other.
package struct RouterScope: Codable, Equatable, Sendable {
    package struct Folder: Codable, Equatable, Sendable, Identifiable {
        package let client: WorkClient
        package let path: String
        package var alias: String
        package var enabled: Bool
        package var id: String { client.rawValue + ":" + path }
        package var name: String { (path as NSString).lastPathComponent }

        package init(_ client: WorkClient, path: String, alias: String = "", enabled: Bool = true) {
            self.client = client
            self.path = path.hasPrefix("/") ? (path as NSString).standardizingPath : path
            self.alias = alias
            self.enabled = enabled
        }
    }

    package static var clients: [WorkClient] { WorkbenchConfig.current.routeAgents.map(\.client) }
    package var folders: [Folder]
    var bindings = [WorkspaceBinding]()
    private enum CodingKeys: String, CodingKey { case folders }

    package init(folders: [Folder] = []) { self.folders = folders }

    package var enabledCount: Int {
        var paths = [String]()
        for folder in folders where folder.enabled && !paths.contains(folder.path) { paths.append(folder.path) }
        return paths.count
    }

    package func allows(_ client: WorkClient, _ path: String, conversation: String = "", task: String = "") -> Bool {
        if folders.contains(where: { $0.client == client && $0.path == path && $0.enabled }) { return true }
        return bindings.contains {
            $0.client == client && $0.path == path && $0.session == conversation && (task.isEmpty || task == $0.task)
        }
    }

    func alias(_ row: RouterCandidate) -> String {
        folders.first { $0.client == row.client && $0.path == row.folderPath }?.alias ?? ""
    }

    static func directory(_ profile: URL) -> URL {
        profile.appending(path: "Library/Application Support/BigBrother/Router", directoryHint: .isDirectory)
    }

    static func read(_ profile: URL) throws -> Self? {
        if let config = try ConfigFile(profile: profile).read() {
            return Self(folders: config.workspaces.flatMap { entry in
                let path = ConfigDetect.expand(entry.path, profile: profile)
                return config.routeAgents.compactMap { agent -> Folder? in
                    guard entry.applies(to: agent.id) else { return nil }
                    return Folder(agent.client, path: path, alias: entry.agentAliases[agent.id] ?? "", enabled: entry.enabled)
                }
            })
        }
        let file = directory(profile).appending(path: "scope.json")
        return file.exists ? try file.decode(Self.self) : nil
    }

    // Store independent enablement for clients sharing the same path.
    func entries(previous: [WorkspaceEntry], projects: [ProjectRule]) -> [WorkspaceEntry] {
        var entries = [WorkspaceEntry]()
        for folder in folders {
            guard !entries.contains(where: { $0.path == folder.path && $0.enabled == folder.enabled }) else { continue }
            var aliases = [String: String]()
            for member in folders where member.path == folder.path && member.enabled == folder.enabled {
                aliases[member.client.rawValue] = member.alias
            }
            // When two client rows collapse, keep the settings that were actually in use.
            let matches = previous.filter { item in
                item.path == folder.path && aliases.keys.contains(where: item.applies(to:))
            }
            let prior = matches.first(where: \.enabled) ?? matches.first
            let project = WorkProject(folder.name, rules: projects)
            let projectID = projects.first { $0.id == project.key }?.id ?? ""
            var number = entries.count + 1
            while (previous + entries).contains(where: { $0.id == "workspace-\(number)" }) { number += 1 }
            let reuse = prior.flatMap { item in entries.contains { $0.id == item.id } ? nil : item.id }
            var entry = prior ?? WorkspaceEntry(id: "", path: folder.path, name: folder.name, projectID: projectID)
            entry.id = reuse ?? "workspace-\(number)"
            entry.enabled = folder.enabled
            entry.agentAliases = aliases
            entries.append(entry)
        }
        return entries
    }

    package func save(profile: URL) throws {
        try ConfigStore(profile: profile).update { config in
            let agents = config.routeAgents.map(\.id)
            var scope = self
            // The scope editor only displays enabled dispatchers. Retain other agents' folder assignments.
            var previous = config.workspaces
            for i in previous.indices {
                let path = (ConfigDetect.expand(previous[i].path, profile: profile) as NSString).standardizingPath
                previous[i].path = path
                for (id, alias) in previous[i].agentAliases where !agents.contains(id) {
                    scope.folders.append(Folder(WorkClient(rawValue: id), path: path, alias: alias, enabled: previous[i].enabled))
                }
            }
            config.workspaces = scope.entries(previous: previous, projects: config.projects)
        }
    }

    static func discover(_ rows: [RouterCandidate], profile: URL, saved: Self?) -> Self {
        var scope = saved ?? Self()
        var checked = [String: Bool]()
        for row in rows {
            let path = row.folderPath
            let key = row.client.rawValue + ":" + path
            guard checked[key] == nil else { continue }
            checked[key] = true
            guard !scope.folders.contains(where: { $0.id == key }),
                  let enabled = initialState(path, profile: profile) else { continue }
            scope.folders.append(Folder(row.client, path: path, enabled: saved == nil && enabled))
        }
        return scope
    }

    private static func initialState(_ path: String, profile: URL) -> Bool? {
        let homePath = (profile.path as NSString).standardizingPath
        guard path.hasPrefix("/"), path != "/", path != homePath,
              !path.hasPrefix(homePath + "/Library/Application Support/BigBrother/"),
              (!path.hasPrefix("/private/var/folders/") && !path.hasPrefix("/var/folders/")) || path.hasPrefix(homePath + "/")
        else { return nil }
        let relative = path.hasPrefix(homePath + "/") ? String(path.dropFirst(homePath.count)) : path
        let parts = relative.lowercased().split(separator: "/")
        let hidden = ["outside-of-project", "sidecar", ".worktrees", "worktrees", ".codex", ".gemini"]
        guard !parts.contains(where: { hidden.contains(String($0)) || $0.hasSuffix("-wt") }),
              let name = parts.last else { return nil }
        let root = URL(fileURLWithPath: path, isDirectory: true)
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &directory), directory.boolValue else { return nil }
        let link = root.appending(path: ".git")
        if FileManager.default.fileExists(atPath: link.path, isDirectory: &directory), !directory.boolValue,
           let pointer = try? String(contentsOf: link, encoding: .utf8), pointer.contains("/worktrees/") { return nil }
        let retired = #"(?i)(^|[-_ ])(archive[d]?|retired|legacy|old|已停用|已归档|旧仓)([-_ ]|$)|^\d{4}\s+(新|旧)\s+"#
        return name.range(of: retired, options: .regularExpression) == nil
    }
}

struct RouterCatalog: Sendable {
    let scope: RouterScope
    let hits: [ContextProbe.Hit]

    // Workspace reads need every nested boundary, but never need to open transcripts for missing titles.
    static func discover(_ source: ContextProbe) throws -> (scope: RouterScope, rows: [ContextProbe.Hit]) {
        let all = source.agents.flatMap { source.rows($0.client, .index) }
        let saved = try RouterScope.read(source.profile)
        let base = RouterScope.discover(all.map(\.candidate), profile: source.profile, saved: saved)
        return (try base.bound(to: source.profile), all)
    }

    init(profile: URL) throws {
        let source = ContextProbe(profile: profile)
        let discovery = try Self.discover(source)
        scope = discovery.scope
        hits = source.labeled(discovery.rows.filter {
            let row = $0.candidate
            return discovery.scope.allows(row.client, row.folderPath, conversation: row.conversationId)
        })
    }

    func contains(_ source: WorkSource) -> Bool {
        !source.conversation.isEmpty && hits.contains {
            $0.candidate.client == source.client && $0.candidate.conversationId == source.conversation
        }
    }
}
