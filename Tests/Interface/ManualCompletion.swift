import AppKit
@testable import Dashboard
@testable import MenuPanel
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testManualCompletion(_ root: URL) async throws {
        let ledger = FactoryLedger(root: root)
        let model = Workspace(profile: nil, root: root)
        let state = model.delivery
        state.start()
        model.navigate(.pipeline)
        let controller = DashboardWindow(model)
        let window = controller.window
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)
        let panel = StatusPanel(PanelContent())
        let token = ledger.observe { panel.content.tasks = (try? ledger.active()) ?? [] }
        defer {
            DistributedNotificationCenter.default().removeObserver(token)
            window.close()
        }
        var selected: PanelAction?
        panel.activate = { action in
            selected = action
            if let message = action.message { model.handle(message) }
        }
        func waitFor(_ label: String, _ test: () -> Bool) async throws {
            for _ in 0..<100 {
                if test() { try await Capture.settle(window); return }
                try await Task.sleep(for: .milliseconds(25))
            }
            throw Problem("任务状态未同步 · " + label)
        }
        func menuButton(_ prefix: String) throws -> NSButton {
            let controls = panel.subviews.compactMap { $0 as? NSButton }
            guard let button = controls.first(where: { $0.toolTip?.hasPrefix(prefix) == true }) else {
                throw Problem("菜单缺少 " + prefix)
            }
            try require(controls.allSatisfy { $0 === button || !$0.frame.intersects(button.frame) },
                        "菜单按钮与其他操作重叠")
            return button
        }

        for id in ["drawer", "more", "queue", "stage", "panel"] {
            var input = WorkUpdate()
            input.id = id
            input.project = "手工验收"
            input.title = "核对门店明细"
            input.stage = id == "stage" ? .other : .check
            input.client = .antigravity
            input.conversation = UUID().uuidString.lowercased()
            input.conversationTitle = "门店明细复核"
            input.progress = 81
            input.ask = "明细可以交付了吗？"
            let before = try ledger.append(input)
            try await waitFor("open " + id) {
                state.queue.first?.id == id && panel.content.tasks.first?.taskID == id
            }
            try require(state.activeCount == 1, "历史任务回到了侧栏")
            switch id {
            case "drawer", "more":
                try await Capture.click(window, "queue-" + id)
                try await Capture.settle(window)
                if id == "drawer" {
                    try await Capture.click(window, "drawer-finish")
                } else {
                    try await Capture.click(window, "更多操作")
                    guard let menu = SelectSurface.current(in: window) else { throw Problem("未打开更多操作") }
                    let rect = menu.optionsRect
                    try await Capture.click(window, x: rect.midX, y: rect.minY + 6 + SelectMetrics.row / 2)
                }
            case "panel":
                let direct = LaunchFeedback(before.source, result: .opened)
                let terminal = LaunchFeedback(before.source, result: .terminal)
                try require(direct.title == "已直达 Antigravity 对话" && !direct.permission &&
                            terminal.title == "已在终端打开 agy" && !terminal.permission, "直达与终端反馈不明确")
                try menuButton("打开 Antigravity").performClick(nil)
                try await Capture.settle(window)
                try require(selected == .conversation(before.id) && state.launch?.permission == true &&
                            Capture.frame(window, "accessibility-settings") != nil, "菜单没有共用对话入口或缺少权限引导")
                try await Capture.click(window, "accessibility-settings")
                try require(state.launch == nil, "权限设置按钮没有响应")
                try menuButton("标记收工").performClick(nil)
                try require(selected == .finish(id), "菜单收工指向了其他任务")
                try await ledger.finish(id)
            default:
                if id == "stage" {
                    try await Capture.click(window, "交付总览")
                    try await Capture.settle(window)
                    try require(Capture.frame(window, "stage-" + id) != nil, "仅剩外轨任务时首屏未显示活跃项")
                }
                try await Capture.click(window, "finish-" + id)
            }
            try await waitFor("finish " + id) {
                state.activeCount == 0 && state.queue.isEmpty && panel.content.tasks.isEmpty && state.selected == nil
            }
            let events = try ledger.histories().first { $0.first?.taskID == id }
            try require(events?.count == 2 && events?.first == before && events?.last?.state == .done &&
                        events?.last?.progress == 100 && events?.last?.note == "已标记收工" &&
                        events?.last?.ask.isEmpty == true && events?.last?.source == before.source,
                        "收工未追加到原任务或丢失了历史提问 · " + id)
            if id != "panel" {
                try require(state.launch?.title == "已标记收工", "缺少收工反馈")
                try await Capture.click(window, "launch-toast")
            }
            if id == "stage" { try await Capture.click(window, "时间线") }
        }
        try require(state.history.count == 5 && state.completedToday.count == 5, "收工数与历史不一致")
        try await Capture.click(window, "focus-done")
        try require(Capture.frame(window, "finish-panel") == nil, "已收工任务仍能再次收工")
        try await Capture.click(window, "queue-panel")
        try require(Capture.frame(window, "drawer-finish") == nil, "已收工抽屉仍有收工按钮")
        print("PASS Manual finish · drawer, more menu, timeline, stage and status panel · notifications, history, permission")
    }
}
