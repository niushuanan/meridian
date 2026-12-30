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

    package static let clients: [WorkClient] = [.antigravity, .codex]
    package var folders: [Folder]

    package init(folders: [Folder] = []) { self.folders = folders }

    package var enabledCount: Int {
        var paths = [String]()
        for folder in folders where folder.enabled && !paths.contains(folder.path) { paths.append(folder.path) }
        return paths.count
    }

    package func allows(_ client: WorkClient, _ path: String) -> Bool {
        folders.contains { $0.client == client && $0.path == path && $0.enabled }
    }

    func alias(_ row: RouterCandidate) -> String {
        folders.first { $0.client == row.client && $0.path == row.folderPath }?.alias ?? ""
    }

    static func directory(_ profile: URL) -> URL {
        profile.appending(path: "Library/Application Support/BigBrother/Router", directoryHint: .isDirectory)
    }

    static func read(_ profile: URL) throws -> Self? {
        let file = directory(profile).appending(path: "scope.json")
        guard file.exists else { return nil }
        do { return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file)) }
        catch { throw Problem("无法读取路由范围，请检查本地配置。") }
    }

    package func save(profile: URL) throws {
        let directory = Self.directory(profile)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try PrivateFile.replace(directory.appending(path: "scope.json"), with: JSONEncoder().encode(self))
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

    init(profile: URL) throws {
        let source = ContextProbe(profile: profile)
        let all = RouterScope.clients.flatMap { source.rows($0, .index) }
        let scope = RouterScope.discover(all.map(\.candidate), profile: profile, saved: try RouterScope.read(profile))
        self.scope = scope
        hits = source.labeled(all.filter { scope.allows($0.candidate.client, $0.candidate.folderPath) })
    }

    func contains(_ source: WorkSource) -> Bool {
        !source.conversation.isEmpty && hits.contains {
            $0.candidate.client == source.client && $0.candidate.conversationId == source.conversation
        }
    }
}
