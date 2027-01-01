import AppKit
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    @MainActor func testMemory() async throws {
        let system = PhysicalMemory(total: 1_000, page: 10, internalPages: 54, purgeable: 4,
                                  wiredPages: 12, compressedPages: 8, externalPages: 20,
                                  swapUsed: 123, swapTotal: 456, pressure: 2)
        equal(system.appMemory, 500)
        equal([system.used, system.cached, system.free], [700, 240, 60])
        equal(system.pressure, "偏紧")
        let bundle = "/Applications/Example.app"
        let owner = ProcessTree.Owner(pid: 10, name: "Example", id: "com.apple.Safari", regular: true, canQuit: true, score: 110)
        let nodes: [ProcessTree.Node] = [
            .init(pid: 10, parent: 1, executable: bundle + "/Contents/MacOS/main", bytes: 40),
            .init(pid: 11, parent: 10, executable: "/bin/zsh", bytes: 15),
            .init(pid: 12, parent: 11, executable: "/bin/worker", bytes: 5),
            .init(pid: 13, parent: 10, executable: bundle + "/Helpers/Child.app/helper", bytes: 10),
            .init(pid: 14, parent: 1, executable: "/System/Library/Background.app/main", bytes: 21),
            .init(pid: 15, parent: 16, executable: "/bin/child", bytes: 4),
            .init(pid: 16, parent: 15, executable: "/bin/child2", bytes: 5)
        ]
        let apps = ProcessTree.group(Dictionary(uniqueKeysWithValues: nodes.map { ($0.pid, $0) }), owners: [bundle: owner])
        equal(apps.map(\.bytes), [70, 30])
        equal(apps[0].processes.map(\.pid), [10, 11, 13, 12])
        equal(apps[1].name, "系统与后台")
        equal(apps[1].canQuit, false)
        equal(MemoryArtwork.shared.color(for: apps[0]), 0x13a6e8)
        let artwork = MemoryArtwork.shared
        let icon = artwork.icon(for: apps[1])
        equal(icon.representations.count, 1)
        equal(icon.representations.first?.pixelsWide, 64)
        equal(icon.representations.first?.pixelsHigh, 64)
        artwork.retainIcons(for: apps)
        equal(artwork.icon(for: apps[1]) === icon, true)
        artwork.retainIcons(for: [apps[0]])
        equal(artwork.icon(for: apps[1]) === icon, false)
        let tiles = MemoryTile.layout(apps, width: 600, height: 300)
        equal(tiles.map(\.density), [.normal, .normal])
        equal(tiles[0].frame, CGRect(x: 0, y: 0, width: 0.7, height: 1))
        equal(MemoryTile.layout(apps, width: 210, height: 120).map(\.density), [.small, .tiny])
        equal(MemoryTile.layout(apps, width: 100, height: 300)[0].frame.height, 0.7)
        // No process is signalled: the force confirmation is denied, and background isn't an app.
        let cancelled = try await ApplicationActions.quit(apps[0], force: true) { _ in false }
        equal(cancelled == nil, true)
        do { _ = try await ApplicationActions.quit(apps[1]); preconditionFailure() } catch is Problem {}
        equal(try await ApplicationActions.poll { false }, .exited)
        equal(try await ApplicationActions.poll(timeout: .zero) { true }, .waiting)
        try testProcessIdentity()
        try testAttribution(system)
        print("PASS Memory · VM counters, parent tree, nested bundle, protected exit, PID reuse and treemap area")
    }

    private func testProcessIdentity() throws {
        // Only our short-lived fixture can receive a signal.
        let child = Process()
        let ready = Pipe()
        child.standardOutput = ready
        child.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        child.arguments = ["-I", "-B", "-c", "import time; print('ready', flush=True); time.sleep(8)"]
        child.environment = ["HOME": Self.scratch.path, "CODEX_THREAD_ID": "local-test-thread"]
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        _ = ready.fileHandleForReading.readData(ofLength: 1)
        let pid = child.processIdentifier
        guard let start = ProcessTree.info(pid)?.startMicros, start > 0 else { throw Problem("无法识别隔离子进程") }
        equal(ProcessConversation.read(pid, .codex), "local-test-thread")
        let old = MemoryProcess(pid, "python3", 0, startMicros: start - 1)
        let current = MemoryProcess(pid, "python3", 0, startMicros: start)
        equal(old.id == current.id, false)
        do {
            try AuditSignal.send(old, force: true)
            preconditionFailure("不应向复用的 PID 发送信号")
        } catch is Problem {}
        equal(child.isRunning, true)
        try AuditSignal.send(current, force: false)
        child.waitUntilExit()
        equal(child.terminationReason, .uncaughtSignal)
        equal(child.terminationStatus, SIGTERM)
        equal(AuditSignal.isCurrent(current), false)
    }
}
