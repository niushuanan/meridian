import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testParallelPipeline(_ output: URL) async throws {
        let model = Scenes.make()
        let controller = DashboardWindow(model)
        let window = controller.window
        defer { window.close() }
        controller.show(activate: false)
        window.setContentSize(DashboardWindow.standard)
        Capture.isolatePointer(in: window)
        model.navigate(.pipeline)
        let state = model.delivery
        state.tab = .timeline
        let samples = state.data.tasks.filter { $0.state == .working }
        guard let pair = samples.first(where: { $0.id == "work-1" }),
              let root = window.contentView?.superview else { throw Problem("缺少并行任务样本") }
        state.data = FactorySnapshot(samples.map(\.events))
        try await Capture.settle(window)
        let order = state.queue.map(\.id)
        let row = "queue-" + pair.id
        let shortcut = row + "-codex"
        guard let before = Capture.frame(window, row), let button = Capture.frame(window, shortcut),
              pair.parallel.count == 2,
              Capture.frame(window, "parallel-" + pair.id) != nil else { throw Problem("时间线未展示两个并行步骤") }
        try Capture.save(root, output, "wave2-timeline-before")
        var progress = WorkUpdate()
        progress.client = .antigravity
        progress.stage = .code
        progress.step = pair.steps[0].name
        progress.note = "已核对卡片顺序，接着检查紧凑窗口。"
        var event = try progress.event(after: pair.events, at: Scenes.now, workflow: .v8)
        event.id = 500
        state.data = FactorySnapshot(samples.map { $0.id == pair.id ? $0.events + [event] : $0.events })
        try await Capture.settle(window)
        try require(order == state.queue.map(\.id) && state.data.feed.first?.id == event.id &&
                    Capture.frame(window, row)?.minY == before.minY && Capture.frame(window, "feed-500") != nil,
                    "进展更新后卡片换位或最新播报缺失")
        try require(Capture.frame(window, shortcut)?.minX == button.minX &&
                    state.queue.first(where: { $0.id == pair.id })?.sources == pair.sources,
                    "并行打卡后会话按钮换位")
        try Capture.save(root, output, "wave2-timeline")
        try await Capture.click(window, "交付总览")
        try await Capture.settle(window)
        try require(Capture.frame(window, "parallel-" + pair.id) != nil, "看板未展示并行步骤")
        try Capture.save(root, output, "wave2-kanban")
        try await Capture.click(window, "stage-" + pair.id)
        try await Capture.settle(window)
        try require(state.inspected?.parallel.map(\.name) == pair.parallel.map(\.name) &&
                    Capture.frame(window, "decision-drawer") != nil, "抽屉漏了正在执行的步骤")
        try Capture.save(root, output, "wave2-drawer")
        print("PASS Parallel UI · stable card and shortcuts, latest broadcast, two active steps in timeline, board and drawer")
    }
}
