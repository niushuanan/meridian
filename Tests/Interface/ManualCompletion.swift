import AppKit
@testable import Dashboard
@testable import MenuPanel
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testManualCompletion(_ root: URL) async throws {
        var config = Scenes.legacyConfig
        config.monitor = MonitorConfig()
        _ = try ConfigStore(profile: root, root: root).save(config)
        let ledger = FactoryLedger(root: root)
        let model = Workspace(profile: nil, root: root)
        model.config.save { $0 = config }
        let state = model.delivery
        state.start()
        model.navigate(.pipeline)
        let controller = DashboardWindow(model)
        let window = controller.window
        let previous = NSWorkspace.shared.frontmostApplication
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)
        let panel = StatusPanel(PanelContent())
        let token = ledger.observe { panel.content.tasks = (try? ledger.active()) ?? [] }
        defer {
            DistributedNotificationCenter.default().removeObserver(token)
            window.close()
            if NSApp.isActive { previous?.activate() }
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

        func checkPending(_ event: WorkEvent, open: Bool) throws {
            let dialog = Capture.frame(window, "finish-confirm-dialog")
            if open {
                guard let dialog else { throw Problem("没有弹出收工确认框 · \(event.taskID) · 布局 \(state.layout)") }
                try require(state.finishPrompt?.latest == event && dialog.width == 368 &&
                            abs(dialog.midX - window.frame.width / 2) <= 0.25 &&
                            abs(dialog.midY - window.frame.height / 2) <= 0.25, "收工对象不对或弹窗未居中")
            } else {
                try require(dialog == nil && state.finishPrompt == nil, "取消后仍在等待收工")
            }
            let events = try ledger.histories().first { $0.first?.taskID == event.taskID }
            try require(events == [event] && state.queue.contains { $0.id == event.taskID } && state.launch == nil,
                        "确认前改写了任务或移出了队列 · " + event.taskID)
        }

        func checkNavigation() async throws {
            var input = WorkUpdate()
            input.client = .codex
            input.project = "手工验收"
            input.title = "核对门店库存"
            let first = try ledger.append(input)
            input.title = "核对门店订单"
            let second = try ledger.append(input)
            try await waitFor("切换任务") { state.activeCount == 2 && panel.content.tasks.count == 2 }
            model.navigate(.pipeline, id: "work:" + first.taskID)
            try await Capture.settle(window)
            try await Capture.click(window, "drawer-finish")
            try checkPending(first, open: true)
            try menuButton("Codex · " + second.title).performClick(nil)
            try await Capture.settle(window)
            try require(state.selected == second.taskID, "菜单未切换到第二项任务")
            try checkPending(first, open: false)
            try await Capture.click(window, "drawer-finish")
            try checkPending(second, open: true)
            model.handle(Message.destination(URL(string: "meridian://digest?hours=24")!)!)
            try await Capture.settle(window)
            try require(state.tab == .digest, "链接未打开工作总结")
            try checkPending(second, open: false)
        }

        func confirmFromPanel(_ event: WorkEvent) async throws {
            try menuButton("标记收工").performClick(nil)
            try menuButton("刷新本机数据").performClick(nil)
            try require(selected == .refresh && panel.confirmingTask == nil, "刷新按钮未取消收工确认")
            try menuButton("标记收工").performClick(nil)
            panel.content.tasks = []
            panel.content.tasks = [event]
            try require(panel.confirmingTask == nil, "任务列表变动后仍可直接收工")
            let menu = MenuWindow(panel)
            menu.level = .normal
            Capture.isolatePointer(in: menu)
            menu.orderBack(nil)
            try menuButton("标记收工").performClick(nil)
            menu.close()
            try require(panel.confirmingTask == nil, "关闭面板未取消收工确认")
            selected = nil
            menu.orderBack(nil)
            defer { menu.close() }
            let button = try menuButton("标记收工")
            let rect = button.convert(button.bounds, to: nil)
            let layout = panel.layoutInfo
            let row = layout.tasks[0]
            let barY = layout.pipeline.minY + row.barY
            try require(button.frame == layout.finishRect(for: row) && button.frame.maxY < barY,
                        "收工热区与按钮不符或盖住了进度条")
            for point in [CGPoint(x: 210, y: 23), CGPoint(x: button.frame.midX, y: barY + 1)] {
                try await Capture.click(menu, x: rect.midX, y: menu.frame.height - rect.midY)
                try require(panel.confirmingTask == event.taskID, "未进入菜单收工确认")
                let hit = panel.convert(point, to: nil)
                try await Capture.click(menu, x: hit.x, y: menu.frame.height - hit.y)
                try require(selected == nil && panel.confirmingTask == nil && menu.isVisible,
                            "点面板空白或进度条误触了操作，或保留了收工确认")
            }
            try await Capture.click(menu, x: rect.midX, y: menu.frame.height - rect.midY)
            panel.content.now = Date()
            try require(try menuButton("确认收工") === button && selected == nil && panel.confirmingTask == event.taskID,
                        "菜单首次点击未原位确认或提前触发收工")
            try checkPending(event, open: false)
            try await Capture.click(menu, x: rect.midX, y: menu.frame.height - rect.midY)
            try require(selected == .finish(event.taskID) && panel.confirmingTask == nil, "菜单确认未收工或指向了其他任务")
        }

        try require(state.tab == .factory, "交付流水线默认未打开交付总览")
        state.tab = .timeline
        let ids = ["drawer", "more", "queue", "row", "stage", "panel"]
        for id in ids {
            var input = WorkUpdate()
            input.id = id
            input.project = "手工验收"
            input.title = "核对门店明细"
            input.stage = id == "stage" ? .other : .check
            input.client = .antigravity
            input.conversation = UUID().uuidString.lowercased()
            input.conversationTitle = "门店明细复核"
            input.progress = 81
            if id != "row" { input.ask = "明细可以交付了吗？" }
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
                    try checkPending(before, open: true)
                    try await Capture.click(window, "cancel-finish")
                    try checkPending(before, open: false)
                    try require(state.selected == id, "取消收工误关了详情")
                    try await Capture.click(window, "drawer-finish")
                } else {
                    try await Capture.click(window, "更多操作")
                    guard let menu = SelectSurface.current(in: window) else { throw Problem("未打开更多操作") }
                    let rect = menu.optionsRect
                    try await Capture.click(window, x: rect.midX, y: rect.minY + 6 + SelectMetrics.row / 2)
                }
            case "panel":
                let agent = state.agents.identity(before.source.client)
                let direct = LaunchFeedback(before.source, agent: agent, result: .opened)
                let terminal = LaunchFeedback(before.source, agent: agent, result: .terminal)
                try require(direct.title == "已打开 \(agent.name) 对话" && !direct.permission &&
                            terminal.title == "已在终端打开 \(agent.name)" && !terminal.permission, "直达与终端反馈不明确")
                try menuButton("打开 Antigravity").performClick(nil)
                try await Capture.settle(window)
                try require(selected == .conversation(before.id) && state.launch?.permission == true &&
                            Capture.frame(window, "accessibility-settings") != nil, "菜单没有共用对话入口或缺少权限引导")
                try await Capture.click(window, "accessibility-settings")
                try require(state.launch == nil, "权限设置按钮没有响应")
                try await confirmFromPanel(before)
                try await ledger.finish(id)
            default:
                if id == "stage" {
                    try await Capture.click(window, "交付总览")
                    try await Capture.settle(window)
                    try require(Capture.frame(window, "stage-" + id) != nil, "仅剩外轨任务时首屏未显示活跃项")
                    for (index, layout) in ["项目车间", "按状态"].enumerated() {
                        try await Capture.click(window, "finish-" + id)
                        try checkPending(before, open: true)
                        try await Capture.click(window, "cancel-finish")
                        try checkPending(before, open: false)
                        try await Capture.click(window, layout)
                        // The outgoing layout has the same finish ID until its transition ends.
                        try await Capture.settle(window)
                        try require(state.layout == index + 1 && Capture.frame(window, "factory-" + id) != nil,
                                    "未切到" + layout)
                    }
                }
                if id == "queue" {
                    try await Capture.focusForGesture(window)
                    try await Capture.click(window, "finish-" + id)
                    NSApp.sendEvent(key("k", code: 40, cmd: true, window))
                    try require(!model.commands.visible, "确认收工时打开了命令栏")
                    try checkPending(before, open: true)
                    try await Capture.click(window, "page-0")
                    try require(model.page == .pipeline, "点击遮罩穿透到了侧栏")
                    try checkPending(before, open: false)
                }
                try await Capture.click(window, "finish-" + id)
            }
            if id != "panel" {
                try checkPending(before, open: true)
                try await Capture.click(window, "confirm-finish")
            }
            try await waitFor("finish " + id) {
                state.activeCount == 0 && state.queue.isEmpty && panel.content.tasks.isEmpty && state.selected == nil
            }
            let events = try ledger.histories().first { $0.first?.taskID == id }
            try require(events?.count == 2 && events?.first == before && events?.last?.state == .done &&
                        events?.last?.stage == state.workflow.terminal && events?.last?.progress == 100 && events?.last?.note == "已标记收工" &&
                        events?.last?.ask.isEmpty == true && events?.last?.source == before.source,
                        "收工未追加到原任务或丢失了历史提问 · " + id)
            if id != "panel" {
                try require(state.finishPrompt == nil && Capture.frame(window, "finish-confirm-dialog") == nil &&
                            state.launch?.title == "已标记收工", "确认框未关闭或缺少收工反馈")
                try await Capture.click(window, "launch-toast")
            }
            if id == "stage" { try await Capture.click(window, "时间线") }
        }
        try require(state.history.count == ids.count && state.completedToday.count == ids.count, "收工数与历史不一致")
        try await Capture.click(window, "focus-done")
        try require(Capture.frame(window, "finish-panel") == nil, "已收工任务仍能再次收工")
        try await Capture.click(window, "queue-panel")
        try require(Capture.frame(window, "drawer-finish") == nil, "已收工抽屉仍有收工按钮")
        try await checkNavigation()
        print("PASS Manual finish · drawer, more, timeline, all boards, task and digest links, menu gaps and progress bar")
    }
}
