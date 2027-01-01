import Foundation
import Instrument

package struct AgentAttribution: Equatable, Sendable {
    package struct TaskLink: Equatable, Sendable {
        package let id, title: String
        package init(id: String, title: String) { self.id = id; self.title = title }
    }

    package let client: WorkClient
    package let task: TaskLink?

    package init(_ client: WorkClient, task: TaskLink? = nil) {
        self.client = client
        self.task = task
    }

    // One active task can have several contributors. A conversation reused by two tasks is ambiguous.
    struct Index: Sendable {
        var stamp: FileStamp?
        private var links = [String: [String: [TaskLink]]]()

        init() {}

        init(_ ledger: FactoryLedger, stamp: FileStamp) throws {
            self.stamp = stamp
            for events in try ledger.activeHistories() {
                guard let last = events.last else { continue }
                let task = TaskLink(id: last.taskID, title: last.title)
                for event in events { add(task, source: event.source) }
            }
        }

        mutating func add(_ task: TaskLink, source: WorkSource) {
            let key = source.conversation
            let client = source.client.rawValue
            guard !key.isEmpty, links[client]?[key]?.last?.id != task.id else { return }
            links[client, default: [:]][key, default: []].append(task)
        }

        func resolve(_ nodes: [pid_t: ProcessTree.Node], owners: [String: ProcessTree.Owner],
                     conversation: (pid_t, WorkClient) -> String? = ProcessConversation.read) -> [pid_t: AgentAttribution] {
            var desktops = [pid_t: WorkClient]()
            for app in owners.values where app.id == CodexClient.identifier { desktops[app.pid] = .codex }
            var children = [pid_t: [ProcessTree.Node]]()
            var pending = [ProcessTree.Node]()
            for node in nodes.values {
                if let parent = nodes[node.parent], parent.startMicros <= node.startMicros {
                    children[node.parent, default: []].append(node)
                } else { pending.append(node) }
            }
            var identities = [pid_t: AgentAttribution]()
            while let node = pending.popLast() {
                pending.append(contentsOf: children[node.pid] ?? [])
                let inherited = nodes[node.parent].flatMap { $0.startMicros <= node.startMicros ? identities[$0.pid] : nil }
                guard let client = desktops[node.pid] ?? Self.agent(node.executable) ?? inherited?.client else { continue }
                var task = inherited?.client == client ? inherited?.task : nil
                if let entries = links[client.rawValue], let id = conversation(node.pid, client) {
                    let matches = entries[id] ?? []
                    task = matches.count == 1 ? matches[0] : nil
                }
                identities[node.pid] = AgentAttribution(client, task: task)
            }
            return identities
        }

        private static func agent(_ executable: String) -> WorkClient? {
            let name = (executable as NSString).lastPathComponent
            if name == "codex" || name == "Codex" || name.hasPrefix("codex-") && name.hasSuffix("-apple-darwin")
                || executable.contains("/Codex.app/") { return .codex }
            if name == "agy" || name == "antigravity" || name == "Antigravity"
                || executable.contains("/Antigravity.app/") { return .antigravity }
            return nil
        }
    }
}

// Read only for known agent trees with active conversations. Retain neither commands nor environment values.
enum ProcessConversation {
    static func read(_ pid: pid_t, _ client: WorkClient) -> String? {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = Int(sysconf(_SC_ARG_MAX))
        guard size > 0 else { return nil }
        return withUnsafeTemporaryAllocation(of: UInt8.self, capacity: size) { bytes in
            guard sysctl(&mib, 3, bytes.baseAddress, &size, nil, 0) == 0 else { return nil }
            return find(in: UnsafeRawBufferPointer(start: bytes.baseAddress, count: size), client: client)
        }
    }

    static func find(in bytes: UnsafeRawBufferPointer, client: WorkClient) -> String? {
        let offset = MemoryLayout<Int32>.size
        guard bytes.count > offset else { return nil }
        let count = Int(bytes.loadUnaligned(as: Int32.self))
        guard count > 0 else { return nil }
        // argc, executable, NUL padding, argv, environment. Only decode the selected identifier.
        let fields = bytes.dropFirst(offset).split(separator: 0, omittingEmptySubsequences: true).dropFirst()
        let flags = ["--thread-id", "--conversation-id", "--session-id", "--conversation", "--resume"]
        var next = false
        for (index, field) in fields.prefix(count).enumerated() {
            if next { return String(decoding: field, as: UTF8.self) }
            if index == 1 && field.elementsEqual("resume".utf8) { next = true; continue }
            guard field.first == 45 else { continue }
            for flag in flags {
                if field.elementsEqual(flag.utf8) { next = true; break }
                let prefix = flag + "="
                if field.starts(with: prefix.utf8) {
                    return String(decoding: field.dropFirst(prefix.utf8.count), as: UTF8.self)
                }
            }
        }
        let keys = client == .codex ? ["CODEX_THREAD_ID="] : ["AGY_CONVERSATION_ID=", "ANTIGRAVITY_CONVERSATION_ID="]
        for field in fields.dropFirst(count) {
            for key in keys where field.starts(with: key.utf8) {
                return String(decoding: field.dropFirst(key.utf8.count), as: UTF8.self)
            }
        }
        return nil
    }
}
