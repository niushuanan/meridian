import Foundation

package struct WorkProject: Sendable {
    package let key, displayName: String
    private let preference: Int

    package init(_ input: String) {
        let label = input.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var name = label.split(separator: "/").last?.trimmingCharacters(in: .whitespaces) ?? ""
        if name.lowercased().hasSuffix(".git") { name.removeLast(4) }
        for suffix in [#"(?i)[-_ ](?:wt|worktree)[-_ ].+$"#, #"(?i)(?:[-_ ]mono|-monorepo)$"#] {
            if let range = name.range(of: suffix, options: .regularExpression), range.lowerBound > name.startIndex {
                name.removeSubrange(range)
            }
        }
        if !name.contains(where: { $0.isLetter || $0.isNumber }) { name = "" }
        var identity = ""
        for letter in name where letter != "-" && letter != "_" && letter != " " {
            identity += letter.isASCII ? letter.lowercased() : String(letter)
        }
        switch identity {
        case "limix": key = identity; displayName = "Limix"
        case "meridian", "xiaozhuang'sbigbrother", "bigbrother": key = "meridian"; displayName = "Meridian"
        default: key = identity; displayName = name
        }
        let casing = name.contains(where: \.isUppercase) ? (name.contains(where: \.isLowercase) ? 2 : 1) : 0
        preference = (label == name ? 3 : 0) + casing
    }

    package func matches(_ name: String) -> Bool {
        name == displayName || Self(name).key == key
    }

    package static func filter(_ name: String) -> Self? {
        name.allSatisfy(\.isWhitespace) ? nil : Self(name)
    }

    // Keep the original spellings in memory only. Each distinct spelling is parsed once.
    package struct Names {
        private var groups = [(aliases: [String], best: WorkProject)]()
        package init() {}

        package mutating func include(_ name: String) {
            guard !groups.contains(where: { $0.aliases.contains(name) }) else { return }
            let next = WorkProject(name)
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

        package func displayName(for spelling: String) -> String {
            if let group = groups.first(where: { $0.aliases.contains(spelling) }) { return group.best.displayName }
            let incoming = WorkProject(spelling)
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
    // Only a check-in consults Git. Queries operate on the recorded names alone.
    package struct Checkout: Sendable {
        let project: String?
        let branch: String
        let explicit: Bool

        init(_ input: String?, workspace: String?, currentDirectory: URL?) {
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
                project = repo?.root
            } else if let repo {
                let requested = WorkProject(name)
                let linked = repo.folder != repo.root && requested.matches(repo.folder)
                project = !requested.key.isEmpty && (path != nil || linked) ? repo.root : name
            } else {
                project = name
            }
        }

        private static func repository(_ start: URL) -> (folder: String, root: String, branch: String)? {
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
                        root = commonURL.lastPathComponent == ".git" ? commonURL.deletingLastPathComponent() : commonURL
                    }
                }
                let head = read(git.appending(path: "HEAD")) ?? ""
                let prefix = "ref: refs/heads/"
                let branch = head.hasPrefix(prefix) ? String(head.dropFirst(prefix.count)) : ""
                return (folder.lastPathComponent, root.lastPathComponent, branch)
            }
            return nil
        }
    }
}
