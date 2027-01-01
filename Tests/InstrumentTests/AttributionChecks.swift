import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testAttribution(_ system: PhysicalMemory) throws {
        let root = Self.scratch.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let ledger = FactoryLedger(root: root)
        var work = WorkUpdate()
        work.project = "库存"
        work.title = "核对任务归属"
        work.client = .codex
        work.conversation = "C-1"
        work.note = "核对进程"
        let id = try ledger.append(work).taskID
        work.id = id
        work.client = .antigravity
        work.conversation = "A-1"
        try ledger.append(work)
        let index = try AgentAttribution.Index(ledger, stamp: FileStamp(ledger.file)!)
        let nodes: [ProcessTree.Node] = [
            .init(pid: 10, parent: 1, executable: "/Applications/Codex.app/Codex", bytes: 100, startMicros: 10),
            .init(pid: 11, parent: 10, executable: "/bin/zsh", bytes: 60, startMicros: 11),
            .init(pid: 12, parent: 11, executable: "/usr/bin/swift", bytes: 50, startMicros: 12),
            .init(pid: 13, parent: 10, executable: "/bin/worker", bytes: 5, startMicros: 9),
            .init(pid: 20, parent: 10, executable: "/tmp/agy", bytes: 45, startMicros: 11),
            .init(pid: 21, parent: 20, executable: "/usr/bin/cc", bytes: 15, startMicros: 12)
        ]
        let tree = Dictionary(uniqueKeysWithValues: nodes.map { ($0.pid, $0) })
        func conversation(_ pid: pid_t, _: WorkClient) -> String? { [11: "C-1", 20: "A-1"][pid] }
        let owners = index.resolve(tree, owners: [:], conversation: conversation)
        equal(owners[12]?.task?.id, id)
        equal(owners[13], nil)
        equal(owners[21]?.client, .antigravity)
        let apps = ProcessTree.group(tree, owners: [:], identities: owners)
        let sample = MemorySample(system: system, apps: apps)
        for dimension in MemoryDimension.allCases {
            let groups = sample.groups(by: dimension)
            equal(groups.reduce(0) { $0 + $1.bytes }, 275)
            equal(groups.flatMap(\.processes).map(\.pid).sorted(), nodes.map(\.pid))
        }
        let agents = sample.groups(by: .agent)
        equal(agents.map(\.bytes), [210, 60, 5])
        let tasks = sample.groups(by: .task)
        equal(tasks.map(\.bytes), [170, 100, 5])
        equal(tasks[0].id, "task:" + id)
        equal(tasks[1].id, "shared:codex")
        equal(tasks[0].canQuit, false)

        var desktop = tree
        let path = "/Applications/ChatGPT.app"
        desktop[10] = .init(pid: 10, parent: 1, executable: path + "/Contents/MacOS/ChatGPT", bytes: 100, startMicros: 10)
        func desktopOwners(_ identifier: String) -> [pid_t: AgentAttribution] {
            let app = ProcessTree.Owner(pid: 10, name: "ChatGPT", id: identifier, regular: true, canQuit: true, score: 110)
            return index.resolve(desktop, owners: [path: app], conversation: conversation)
        }
        equal(desktopOwners(CodexClient.identifier), owners)
        equal(desktopOwners("example.chat")[10], nil)

        func read(_ raw: String, _ client: WorkClient, count: Int32) -> String? {
            var argc = count
            var data = withUnsafeBytes(of: &argc) { Data($0) }
            data.append(contentsOf: raw.utf8)
            return data.withUnsafeBytes { ProcessConversation.find(in: $0, client: client) }
        }
        equal(read("/bin/zsh\0\0zsh\0-l\0CODEX_THREAD_ID=C-1\0", .codex, count: 2), "C-1")
        equal(read("/tmp/agy\0agy\0--conversation-id\0A-1\0", .antigravity, count: 3), "A-1")
        equal(read("/tmp/agy\0agy\0CODEX_THREAD_ID=C-1\0", .antigravity, count: 1), nil)
        var pressure = MemoryPressure()
        for (level, visible): (Int32, Bool) in [(2, false), (1, false), (2, false), (2, true), (1, true), (2, true)] {
            pressure.update(level)
            equal(pressure.visible, visible)
        }
        pressure.ignore()
        pressure.update(4)
        equal(pressure.visible, false)
        pressure.update(1)
        pressure.update(1)
        pressure.update(4)
        equal(pressure.visible, true)
        print("PASS Attribution · Codex desktop ID, task inheritance, shared processes, PID reuse, totals and pressure")
    }
}
