import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testMemoryBoard(_ work: URL) async throws {
        let model = Scenes.make()
        let state = model.memory
        let task = AgentAttribution.TaskLink(id: "sample", title: "多 Agent 联动验证")
        func app(_ name: String, _ client: WorkClient, _ pid: pid_t, _ sizes: [UInt64]) -> ApplicationUsage {
            let names = [name, name + " Helper (Renderer)", name + " Helper (GPU)", "worker"]
            let processes = sizes.enumerated().map { i, size in
                let start = UInt64(Scenes.now.timeIntervalSince1970 - 5280 + Double(i) * 60) * 1_000_000
                return MemoryProcess(pid + Int32(i), names[i], size * 1_048_576, startMicros: start,
                                     attribution: AgentAttribution(client, task: names[i] == "worker" ? nil : task))
            }
            return ApplicationUsage(name: name, path: "/Applications/" + name + ".app", bundleID: client.rawValue,
                                    pid: pid, processes: processes, canQuit: true)
        }
        // A standalone agy is background usage by application, but belongs to Antigravity by agent.
        let standalone = MemoryProcess(2893, "agy", 345 * 1_048_576,
                                       startMicros: UInt64(Scenes.now.timeIntervalSince1970 - 5100) * 1_000_000,
                                       attribution: AgentAttribution(.antigravity))
        guard let chrome = state.apps.first(where: { $0.name == "Google Chrome" }),
              let background = state.apps.first(where: \.background) else { throw Problem("缺少内存样本") }
        let groups = [app("Codex", .codex, 2851, [1147, 640, 410, 260]),
                      app("Antigravity", .antigravity, 2891, [980, 620]), chrome,
                      ApplicationUsage(name: background.name, path: background.path, processes: background.processes + [standalone])]
            .sorted { $0.bytes > $1.bytes }
        let system = PhysicalMemory(total: 17_179_869_184, page: 16384, internalPages: 466_200, purgeable: 14_000,
                                    wiredPages: 144_200, compressedPages: 176_900, externalPages: 169_000,
                                    swapUsed: 1_181_116_006, swapTotal: 2_147_483_648, pressure: 2)
        let sample = MemorySample(system: system, apps: groups)
        state.snapshot = sample
        state.snapshot = sample
        model.navigate(.memory)
        let controller = DashboardWindow(model, size: Capture.wide)
        let window = controller.window
        defer { window.close() }
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)
        try await Capture.settle(window)
        guard let root = window.contentView?.superview else { throw Problem("未显示内存看板") }
        try await Capture.click(window, "memory-antigravity")
        try require(state.rows.count == 2 && state.current?.canQuit == true, "应用视图错误包含了独立的 agy")
        try Capture.save(root, work, "memory-apps-wide")
        try await Capture.click(window, "按 Agent")
        try require(state.dimension == .agent && state.rows.count == 4 && state.rows[0].started == "10:14",
                    "按 Agent 查看未保留启动时刻")
        try Capture.save(root, work, "memory-agents-wide")
        try await Capture.click(window, "全部应用")
        try await Capture.click(window, "memory-agent:antigravity")
        try require(state.dimension == .agent && state.rows.count == 3, "从全部应用选取 Agent 后没有返回正确的进程明细")
        try require(state.rows.last?.pid == standalone.pid && state.current?.canQuit == false,
                    "跨应用汇总未关联独立的 agy 或错误开放整组退出")
        try Capture.save(root, work, "memory-agent-workers-wide")
        try await Capture.click(window, "按任务")
        try require(state.current?.id == "task:sample" && state.rows.count == 5 && state.current?.canQuit == false,
                    "任务聚合错误或允许整组退出")
        try Capture.save(root, work, "memory-tasks-wide")
        try await Capture.click(window, "memory-shared:codex")
        try require(state.rows.map(\.pid) == [2854], "共享进程归属错误")
        try await Capture.click(window, "memory-ignore")
        state.snapshot = sample
        try require(!state.pressure.visible && state.current?.id == "shared:codex", "刷新后又弹出了已忽略的告警")
        try await Capture.click(window, "按应用")
        try require(state.dimension == .application && state.apps.count == 4, "应用视图未恢复")
        window.setContentSize(DashboardWindow.compact)
        try await Capture.settle(window)
        try await Capture.click(window, "按 Agent")
        try Capture.save(root, work, "memory-agents-compact")
        print("PASS Memory UI · three dimensions, process start, task detail, safe drill-down and mute")
    }
}
