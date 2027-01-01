import AppKit
import Instrument

package struct MemorySample: Sendable {
    package let system: PhysicalMemory
    package let apps: [ApplicationUsage]
    private var index = AgentAttribution.Index()
    package private(set) var taskIssue = ""

    package init(system: PhysicalMemory, apps: [ApplicationUsage]) {
        self.system = system
        self.apps = apps
    }

    package static func read(ledger: FactoryLedger? = nil, previous: Self? = nil) async throws -> Self {
        var index = AgentAttribution.Index()
        var issue = ""
        if let ledger, let stamp = FileStamp(ledger.file) {
            if let previous, previous.index.stamp == stamp { index = previous.index }
            else {
                do { index = try AgentAttribution.Index(ledger, stamp: stamp) }
                catch { issue = "本次未能关联任务，" + error.localizedDescription }
            }
        }
        let (owners, paths) = await ProcessTree.runningApps()
        let nodes = try ProcessTree.processes()
        let identities = index.resolve(nodes, owners: owners)
        let groups = ProcessTree.group(nodes, owners: owners, paths: paths, identities: identities)
        var result = Self(system: try PhysicalMemory.read(), apps: groups)
        result.index = index
        result.taskIssue = issue
        return result
    }
}

package struct MemoryProcess: Identifiable, Sendable {
    package var id: String { "\(pid):\(startMicros)" }
    package let startMicros: UInt64
    package let attribution: AgentAttribution?
    package let pid: pid_t
    package let name: String
    package let bytes: UInt64
    package init(_ pid: pid_t, _ name: String, _ bytes: UInt64, startMicros: UInt64 = 0,
                 attribution: AgentAttribution? = nil) {
        self.attribution = attribution
        self.startMicros = startMicros
        self.pid = pid
        self.name = name
        self.bytes = bytes
    }
}

package struct ApplicationUsage: Identifiable, Sendable {
    package var id: String { group?.key ?? path }
    package let group: MemoryGroup?
    package let name, path, bundleID: String
    package let bytes: UInt64
    package let pid: pid_t
    package let processes: [MemoryProcess]
    package let canQuit: Bool
    package var mainProcess: MemoryProcess? { processes.first { $0.pid == pid } }
    package var background: Bool { path == "background" }
    package init(name: String, path: String, bundleID: String = "", pid: pid_t = 0,
                 processes: [MemoryProcess], canQuit: Bool = false, group: MemoryGroup? = nil) {
        self.group = group
        self.name = name
        self.path = path
        self.bundleID = bundleID
        self.pid = pid
        self.processes = processes.sorted { $0.bytes == $1.bytes ? $0.pid < $1.pid : $0.bytes > $1.bytes }
        bytes = processes.reduce(0) { $0 + $1.bytes }
        self.canQuit = canQuit
    }
}

enum ProcessTree {
    struct Node {
        let pid, parent: pid_t
        let executable: String
        let bytes: UInt64
        var startMicros: UInt64 = 0
    }
    struct Owner: Sendable {
        let pid: pid_t
        let name, id: String
        let regular, canQuit: Bool
        let score: Int
    }

    struct BundlePaths: Sendable {
        private var resolved = [String: String]()

        mutating func outerBundle(_ path: String) -> String? {
            let full = path + "/"
            guard let end = full.range(of: ".app/")?.upperBound else { return nil }
            let root = String(full[..<end].dropLast())
            if let known = resolved[root] { return known }
            let bundle = URL(fileURLWithPath: root).resolvingSymlinksInPath().path
            resolved[root] = bundle
            return bundle
        }
    }

    // Process termination checks must always resolve the current path independently of a sample.
    static func outerBundle(_ path: String) -> String? {
        var paths = BundlePaths()
        return paths.outerBundle(path)
    }

    @MainActor static func runningApps() -> ([String: Owner], BundlePaths) {
        var paths = BundlePaths()
        var owners = [String: Owner]()
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated && app.processIdentifier > 0 {
            guard let path = app.bundleURL?.path, let bundle = paths.outerBundle(path) else { continue }
            let regular = app.activationPolicy == .regular
            let score = (regular ? 100 : app.activationPolicy == .accessory ? 50 : 0) + (path == bundle ? 10 : 0)
            guard score > (owners[bundle]?.score ?? -1) else { continue }
            owners[bundle] = Owner(pid: app.processIdentifier, name: app.localizedName ?? "",
                                   id: app.bundleIdentifier ?? "", regular: regular,
                                   canQuit: app.isFinishedLaunching && app.activationPolicy != .prohibited,
                                   score: score)
        }
        return (owners, paths)
    }

    static func info(_ pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid() else { return nil }
        return info
    }

    static func executable(_ pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let n = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return n > 0 ? String(decoding: buffer.prefix(Int(n)), as: UTF8.self) : nil
    }

    static func processes() throws -> [pid_t: Node] {
        let capacity = Int(proc_listallpids(nil, 0)) + 256
        var pids = [pid_t](repeating: 0, count: capacity)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard count > 0 else { throw Problem("无法读取进程列表。") }
        var nodes = [pid_t: Node]()
        for pid in pids.prefix(Int(count)) where pid > 0 && pid != getpid() {
            guard let info = info(pid), let path = executable(pid), let usage = ProcessSample(pid) else { continue }
            nodes[pid] = Node(pid: pid, parent: pid_t(info.pbi_ppid), executable: path, bytes: usage.footprint,
                              startMicros: info.startMicros)
        }
        return nodes
    }

    static func group(_ nodes: [pid_t: Node], owners: [String: Owner], paths: BundlePaths = .init(),
                      identities: [pid_t: AgentAttribution] = [:]) -> [ApplicationUsage] {
        var paths = paths
        var bundles = [pid_t: String]()
        var groups = [String: [MemoryProcess]]()
        for node in nodes.values {
            var chain = [pid_t]()
            var cursor: Node? = node
            var path = "background"
            while let current = cursor, !chain.contains(current.pid) {
                if let found = bundles[current.pid] { path = found; break }
                chain.append(current.pid)
                if let bundle = paths.outerBundle(current.executable) {
                    if !bundle.hasPrefix("/System/") || owners[bundle]?.regular == true { path = bundle }
                    break
                }
                guard let parent = nodes[current.parent], parent.startMicros <= current.startMicros else { break }
                cursor = parent
            }
            for pid in chain { bundles[pid] = path }
            let name = (node.executable as NSString).lastPathComponent
            let process = MemoryProcess(node.pid, name, node.bytes, startMicros: node.startMicros,
                                        attribution: identities[node.pid])
            groups[path, default: []].append(process)
        }
        return groups.compactMap { path, processes -> ApplicationUsage? in
            guard processes.contains(where: { $0.bytes > 0 }) else { return nil }
            let owner = owners[path]
            let bundle = owner == nil && path != "background" ? Bundle(path: path) : nil
            let name = owner?.name ?? bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String ?? ""
            let fallback = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            let pid = owner?.pid ?? 0
            return ApplicationUsage(name: path == "background" ? "系统与后台" : name.isEmpty ? fallback : name,
                                    path: path, bundleID: owner?.id ?? bundle?.bundleIdentifier ?? "", pid: pid,
                                    processes: processes, canQuit: owner?.canQuit == true && bundles[pid] == path
                                        && !path.hasPrefix("/System/Library/") && pid != getpid())
        }.sorted { $0.bytes == $1.bytes ? $0.path < $1.path : $0.bytes > $1.bytes }
    }
}
