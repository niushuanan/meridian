import Foundation

package struct WorkProject: Sendable {
    package let key, displayName: String
    private let preference: Int

    private let rules: [ProjectRule]

    private static func normalized(_ name: String) -> String {
        var result = ""
        for letter in name where letter != "-" && letter != "_" && letter != " " {
            result += letter.isASCII ? letter.lowercased() : String(letter)
        }
        return result
    }

    package init(_ input: String, rules: [ProjectRule] = WorkbenchConfig.current.projects) {
        self.rules = rules
        let label = input.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var name = label.split(separator: "/").last?.trimmingCharacters(in: .whitespaces) ?? ""
        if name.lowercased().hasSuffix(".git") { name.removeLast(4) }
        let original = Self.normalized(name)
        for suffix in [#"(?i)[-_ ](?:wt|worktree)[-_ ].+$"#, #"(?i)(?:[-_ ]mono|-monorepo)$"#] {
            if let range = name.range(of: suffix, options: .regularExpression), range.lowerBound > name.startIndex {
                name.removeSubrange(range)
            }
        }
        if !name.contains(where: { $0.isLetter || $0.isNumber }) { name = "" }
        let identity = Self.normalized(name)
        func rule(for key: String) -> ProjectRule? {
            rules.first { rule in ([rule.id, rule.name] + rule.aliases).contains { Self.normalized($0) == key } }
        }
        let match = rule(for: original) ?? (identity == original ? nil : rule(for: identity))
        key = match?.id ?? identity
        displayName = match?.name ?? name
        let casing = name.contains(where: \.isUppercase) ? (name.contains(where: \.isLowercase) ? 2 : 1) : 0
        preference = (label == name ? 3 : 0) + casing
    }

    package static func assigned(_ folder: String, in config: WorkbenchConfig, profile: URL = home) -> String? {
        var length = -1, id = ""
        for entry in config.workspaces where entry.enabled && !entry.projectID.isEmpty {
            let expanded = entry.path.hasPrefix("~/") ? profile.path + entry.path.dropFirst() : entry.path
            let path = (expanded as NSString).standardizingPath
            if path.count > length, folder == path || folder.hasPrefix(path + "/") {
                length = path.count
                id = entry.projectID
            }
        }
        return config.projects.first { $0.id == id }?.name
    }

    package func matches(_ name: String) -> Bool {
        name == displayName || Self(name, rules: rules).key == key
    }

    package static func filter(_ name: String, rules: [ProjectRule] = WorkbenchConfig.current.projects) -> Self? {
        name.allSatisfy(\.isWhitespace) ? nil : Self(name, rules: rules)
    }

    // Keep the original spellings in memory only. Each distinct spelling is parsed once.
    package struct Names: Sendable {
        private var groups = [(aliases: [String], best: WorkProject)]()
        private let rules: [ProjectRule]
        package init(rules: [ProjectRule] = WorkbenchConfig.current.projects) { self.rules = rules }

        package mutating func include(_ name: String) {
            guard !groups.contains(where: { $0.aliases.contains(name) }) else { return }
            let next = WorkProject(name, rules: rules)
            guard let index = groups.firstIndex(where: { $0.best.key == next.key }) else {
                groups.append(([name], next))
                return
            }
            groups[index].aliases.append(name)
            let best = groups[index].best
            if next.preference > best.preference ||
                (next.preference == best.preference && next.displayName < best.displayName) {
                groups[index].best = next
            }
        }

        package var inferredRules: [ProjectRule] {
            groups.compactMap { group in
                let project = group.best
                return project.key.isEmpty ? nil : ProjectRule(id: project.key, name: project.displayName)
            }
        }

        package func displayName(for spelling: String) -> String {
            if let group = groups.first(where: { $0.aliases.contains(spelling) }) { return group.best.displayName }
            let incoming = WorkProject(spelling, rules: rules)
            if let best = groups.first(where: { $0.best.key == incoming.key })?.best, best.preference >= incoming.preference {
                return best.displayName
            }
            return incoming.displayName
        }

        // A handoff can change the spelling, never the task's original project.
        package func resolved(_ history: [WorkEvent]) -> [WorkEvent] {
            guard let first = history.first else { return [] }
            let name = displayName(for: first.project)
            guard history.contains(where: { $0.project != name }) else { return history }
            return history.map { event in
                var result = event
                result.project = name
                return result
            }
        }
    }
}

extension WorkProject {
    package static func repositoryRoot(common: URL) -> URL {
        common.lastPathComponent == ".git" ? common.deletingLastPathComponent() : common
    }

    // Only a check-in consults Git. Queries operate on the recorded names alone.
    package struct Checkout: Sendable {
        let project: String?
        let branch: String
        let explicit: Bool

        init(_ input: String?, workspace: String?, currentDirectory: URL?, config: WorkbenchConfig) {
            let name = (input ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            explicit = !name.isEmpty
            let path = name.contains("/") || name.hasPrefix("~") ? name : nil
            let start = (workspace ?? path).map {
                URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true,
                    relativeTo: currentDirectory).standardizedFileURL
            } ?? currentDirectory
            let repo = start.flatMap(Self.repository)
            branch = repo?.branch ?? ""
            if !explicit {
                project = start.flatMap { WorkProject.assigned($0.path, in: config) } ?? repo?.root
            } else if let repo {
                let requested = WorkProject(name, rules: config.projects)
                let linked = repo.folder != repo.root && requested.matches(repo.folder)
                project = !requested.key.isEmpty && (path != nil || linked) ? repo.root : name
            } else {
                project = name
            }
        }

        package static func repository(_ start: URL) -> (folder: String, root: String, branch: String, rootURL: URL)? {
            func read(_ url: URL) -> String? {
                try? String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            var folder = start
            while folder.path != "/" {
                var git = folder.appending(path: ".git")
                var directory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: git.path, isDirectory: &directory) else {
                    folder.deleteLastPathComponent()
                    continue
                }
                var root = folder
                if !directory.boolValue {
                    guard let link = read(git), link.hasPrefix("gitdir:") else { return nil }
                    let path = link.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
                    git = URL(fileURLWithPath: path, isDirectory: true, relativeTo: folder).standardizedFileURL
                    if let common = read(git.appending(path: "commondir")) {
                        let commonURL = URL(fileURLWithPath: common, isDirectory: true, relativeTo: git).standardizedFileURL
                        root = WorkProject.repositoryRoot(common: commonURL)
                    }
                }
                let head = read(git.appending(path: "HEAD")) ?? ""
                let prefix = "ref: refs/heads/"
                let branch = head.hasPrefix(prefix) ? String(head.dropFirst(prefix.count)) : ""
                root = root.resolvingSymlinksInPath()
                return (folder.lastPathComponent, root.lastPathComponent, branch, root)
            }
            return nil
        }
    }
}
