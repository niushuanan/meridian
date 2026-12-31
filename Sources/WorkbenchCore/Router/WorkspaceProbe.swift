import Darwin
import Foundation
import Instrument

// A folder can be shared by several clients. Never walk into another configured root.
package struct WorkspaceProbe: Sendable {
    let path: String
    let displayPath: String
    let labels: [String]
    let clients: [String]
    let excluded: [String]
    var name: String { (path as NSString).lastPathComponent }

    static func enabled(in scope: RouterScope, profile: URL, config: WorkbenchConfig?,
                        fallback: [WorkspaceEntry] = []) -> [Self] {
        let homePath = (profile.path as NSString).standardizingPath
        let rules = config?.projects ?? []
        let active = scope.folders.filter(\.enabled)
        var groups = Dictionary(grouping: active, by: \.path)
        let entries = config?.workspaces ?? fallback
        let configured = entries.map { (ConfigDetect.expand($0.path, profile: profile) as NSString).standardizingPath }
        let boundaries = configured + scope.folders.map(\.path)
        if groups.isEmpty {
            for (entry, path) in zip(fallback, configured) where entry.enabled { groups[path] = [] }
        }
        return groups.keys.sorted().map { path in
            let folders = groups[path] ?? []
            let folderName = (path as NSString).lastPathComponent
            let clients = folders.map(\.client.rawValue).sorted()
            let assigned = zip(entries, configured).compactMap { entry, location -> WorkspaceEntry? in
                guard location == path, entry.enabled, clients.contains(where: entry.applies(to:)) else { return nil }
                return entry
            }
            var names = [String]()
            func add(_ name: String) {
                let label = ContextTranscript.excerpt(name, limit: 60)
                if !label.isEmpty, !label.contains("〔已隐藏〕"), !names.contains(label) { names.append(label) }
            }
            let ids = assigned.map(\.projectID).filter { !$0.isEmpty }
            var projects = rules.filter { ids.contains($0.id) }
            if projects.isEmpty && !rules.isEmpty {
                for label in [folderName] + assigned.map(\.name) + folders.map(\.alias) where !label.isEmpty {
                    let inferred = WorkProject(label, rules: rules)
                    if let rule = rules.first(where: { $0.id == inferred.key }) {
                        projects = [rule]
                        break
                    }
                }
            }
            projects.forEach { add($0.name) }
            assigned.forEach { add($0.name) }
            add(folderName)
            projects.forEach { $0.aliases.forEach(add) }
            folders.sorted { $0.id < $1.id }.forEach { add($0.alias) }
            var subfolders = [String]()
            for child in boundaries where child.range(of: path + "/", options: [.anchored, .caseInsensitive]) != nil {
                let relative = String(child.dropFirst(path.count + 1))
                if !subfolders.contains(relative) { subfolders.append(relative) }
            }
            let relative = path.hasPrefix(homePath + "/") ? "~" + path.dropFirst(homePath.count) : path
            return Self(path: path, displayPath: Evidence.redact(relative), labels: names,
                        clients: clients, excluded: subfolders.sorted())
        }
    }

    private static let ignored = ["node_modules", "dist", "target", "deriveddata", "vendor", "build", "coverage",
                                  "worktrees", "out", "venv", "__pycache__", "pods", "auth.json", "oauth_creds.json"]
    // Match credential basenames and containers. Business modules can use the same words in code.
    private static let credentials = try! NSRegularExpression(pattern:
        #"^(?:(?:id_(?:rsa|ed25519|ecdsa|dsa)|(?:.*[._-])?(?:secrets?|credentials?))(?:\..*)?|(?:.*[._-])?tokens?\.(?:json|txt|yaml|yml|env)|.*\.(?:pem|key|p12|pfx|keystore))$"#)
    private static let types = [
        "swift", "m", "mm", "h", "c", "cpp", "hpp", "go", "rs", "kt", "java", "py", "rb", "cs", "php", "dart",
        "ts", "tsx", "js", "jsx", "mjs", "cjs", "vue", "svelte", "html", "css", "scss", "less", "sql", "sh", "zsh",
        "md", "mdx", "txt", "rst", "toml", "json", "xml", "yml", "yaml", "strings", "xcstrings", "mod", "proto"
    ]

    private static func permitted(_ name: String) -> Bool {
        let lower = name.lowercased()
        return !lower.hasPrefix(".") && !lower.hasSuffix("-wt") && !ignored.contains(lower)
            && credentials.firstMatch(in: lower, range: NSRange(location: 0, length: lower.utf16.count)) == nil
    }

    func readable(in profile: URL) -> Bool {
        let homePath = (profile.path as NSString).standardizingPath
        guard path.hasPrefix("/"), path != "/", path != homePath else { return false }
        let relative = path.hasPrefix(homePath + "/") ? String(path.dropFirst(homePath.count + 1)) : path
        guard relative.split(separator: "/").allSatisfy({ Self.permitted(String($0)) }) else { return false }
        let fd = Self.descriptor(path, directory: true)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }

    private static let maxSize = 256 * 1024

    // Foundation shortens the system temporary paths. Never resolve a link supplied by a workspace.
    private static func descriptor(_ path: String, directory: Bool = false) -> Int32 {
        let local = path.hasPrefix("/var/") || path.hasPrefix("/tmp/") ? "/private" + path : path
        return open(local, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY | (directory ? O_DIRECTORY : 0))
    }

    // Directory streams keep a large repository from allocating an entire tree or overrunning its slot.
    func entries(depth: Int, limit: Int, until end: ContinuousClock.Instant, outline: Bool) -> [String] {
        var queue = [("", 1)], next = 0, paths = [String]()
        while next < queue.count && paths.count < limit && .now < end {
            let (base, level) = queue[next]
            next += 1
            let fd = Self.descriptor(path + "/" + base, directory: true)
            guard fd >= 0 else { continue }
            guard let directory = fdopendir(fd) else { close(fd); continue }
            defer { closedir(directory) }
            while paths.count < limit && .now < end, let row = readdir(directory) {
                let type = Int32(row.pointee.d_type)
                guard type == DT_DIR || type == DT_REG else { continue }
                let name = withUnsafeBytes(of: &row.pointee.d_name) { bytes in
                    String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
                }
                guard Self.permitted(name) else { continue }
                let relative = base + name
                if type == DT_DIR {
                    guard !excluded.contains(where: { $0.caseInsensitiveCompare(relative) == .orderedSame }) else { continue }
                    if level < depth && queue.count < limit { queue.append((relative + "/", level + 1)) }
                    if outline { paths.append(relative + "/") }
                } else if Self.types.contains((name as NSString).pathExtension.lowercased()) {
                    paths.append(relative)
                }
            }
        }
        return paths
    }

    static func read(_ path: String, bytes: Int) -> String? {
        let fd = descriptor(path)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= maxSize,
              let data = try? file.read(upToCount: bytes), !data.contains(0) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    package static func topLevel(_ path: String, in scope: RouterScope, workspaces: [WorkspaceEntry],
                                 profile: URL) -> [(title: String, directory: Bool)] {
        let roots = enabled(in: scope, profile: profile, config: nil, fallback: workspaces)
        guard let root = roots.first(where: { $0.path == path }), root.readable(in: profile) else { return [] }
        let entries = root.entries(depth: 1, limit: 24, until: .now + .milliseconds(20), outline: true)
        return entries.compactMap { entry in
            if entry.hasSuffix("/") { return (String(entry.dropLast()), true) }
            let file = entry as NSString
            guard ["md", "txt"].contains(file.pathExtension.lowercased()),
                  let text = read(root.path + "/" + entry, bytes: 512) else { return nil }
            let line = text.prefix(while: { !$0.isNewline })
            let heading = line.hasPrefix("#") ? line.drop(while: { $0 == "#" || $0.isWhitespace }) : ""
            return (heading.isEmpty ? file.deletingPathExtension : String(heading), false)
        }
    }

    func hits(_ term: String, limit: Int, budget: Duration) -> [[String: String]] {
        let start = ContinuousClock.now, end = start + budget
        let files = entries(depth: 12, limit: limit, until: start + budget / 3, outline: false)
        var paths = [String](), others = [String](), result = [[String: String]]()
        for file in files {
            if file.range(of: term, options: .caseInsensitive) != nil { paths.append(file) }
            else { others.append(file) }
        }
        for (index, file) in (paths + others).enumerated() {
            if .now >= end || result.count == 8 { break }
            guard let line = match(file, term: term, byName: index < paths.count, until: end) else { continue }
            result.append(["folderName": Evidence.redact(name), "projectName": labels.first ?? "",
                           "folderPath": displayPath, "relativePath": Evidence.redact(file), "match": line])
        }
        return result
    }

    // Validate one line at a time. Redact the entire matching line before making a short excerpt.
    private func match(_ file: String, term: String, byName: Bool, until end: ContinuousClock.Instant) -> String? {
        let fd = Self.descriptor(path + "/" + file)
        guard fd >= 0 else { return nil }
        guard let stream = fdopen(fd, "r") else { close(fd); return nil }
        var line: UnsafeMutablePointer<CChar>?, capacity = 0, info = stat()
        defer { free(line); fclose(stream) }
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= Self.maxSize else { return nil }
        var found: String? = byName ? String(Evidence.redact(file).prefix(120)) : nil
        var remaining = Self.maxSize
        while .now < end {
            let length = getline(&line, &capacity, stream)
            guard length > 0, let line else { return found }
            remaining -= length
            guard remaining >= 0, memchr(line, 0, length) == nil else { return nil }
            guard let text = String(validatingCString: line) else { return nil }
            if length > 8192 || found != nil || strcasestr(line, term) == nil { continue }
            let clean = Evidence.redact(text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard let range = clean.range(of: term, options: .caseInsensitive) else { continue }
            let left = clean.index(range.lowerBound, offsetBy: -36, limitedBy: clean.startIndex) ?? clean.startIndex
            found = String(clean[left...].prefix(120))
        }
        return nil
    }
}

extension ContextProbe {
    package func probeWorkspace(query: String, folder: String = "") throws -> [[String: String]] {
        let end = ContinuousClock.now + .milliseconds(260)
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...100).contains(term.count), !term.utf8.contains(0), Evidence.redact(term) == term else {
            throw Problem("请提供简短的界面文字、报错码或模块名。")
        }
        let scope = try RouterCatalog.discover(self).scope
        let target = folder.hasPrefix("/") || folder.hasPrefix("~/")
            ? (ConfigDetect.expand(folder, profile: profile) as NSString).standardizingPath : folder
        let roots = WorkspaceProbe.enabled(in: scope, profile: profile, config: config).filter {
            folder.isEmpty || $0.path == target || $0.displayPath == folder || $0.labels.contains(folder)
        }
        guard !roots.isEmpty else { return [] }
        let budget = ContinuousClock.now.duration(to: end) / roots.count
        var results = [[[String: String]]]()
        for root in roots where .now < end && root.readable(in: profile) {
            results.append(root.hits(term, limit: max(1, 2400 / roots.count), budget: min(budget, ContinuousClock.now.duration(to: end))))
        }
        var rows = [[String: String]]()
        for i in 0..<8 {
            for group in results where i < group.count {
                rows.append(group[i])
                if rows.count == 8 { return rows }
            }
        }
        return rows
    }
}
