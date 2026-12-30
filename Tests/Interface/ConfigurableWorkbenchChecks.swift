import AppKit
@testable import Dashboard
@testable import Instrument
@testable import MenuPanel
@testable import WorkbenchCore

extension InterfaceChecks {
    func testConfigurableWorkbench(_ work: URL) async throws {
        defer { WorkbenchConfig.present(Scenes.legacyConfig) }
        try await checkDynamicStages(work)
        try await checkConcurrentWindows(work)
        try await checkAgentConfig()
    }

    private func checkDynamicStages(_ work: URL) async throws {
        let model = Scenes.make(config: Scenes.expandedConfig(4))
        let state = model.delivery
        model.navigate(.pipeline)
        let controller = DashboardWindow(model, size: DashboardWindow.compact)
        let window = controller.window
        defer { model.stop(); window.close() }
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)
        try await Capture.settle(window)
        try require(Capture.frame(window, "4 环节") != nil && Capture.frame(window, "column-plan") != nil &&
                    state.workflow.all.count == 4 && state.data.tasks.count == 4, "Default workflow did not render four stages")
        guard let root = window.contentView?.superview else { throw Problem("Missing workflow window") }
        try Capture.save(root, work, "workflow-four-compact")
        try await Capture.click(window, "focus-done")
        var expanded = Scenes.expandedConfig(34)
        expanded.workflow.stages[32].id = "approve"
        expanded.workflow.stages[33].id = "shipped"
        expanded.workflow.stages[33].name = "已签收"
        expanded.workflow.outside = .init(id: "support", name: "日常支持", progress: 30)
        model.config.save { $0 = expanded }
        try await Capture.settle(window)
        try require(state.stageFocusID == "shipped" && state.workflow.columns(for: state.overviewItems) == state.workflow.all &&
                    state.overviewItems.map(\.latest.stage) == [state.workflow.terminal],
                    "切换流程后，今日搞定仍停在旧终态或多出历史列")
        try Capture.save(root, work, "workflow-shipped-compact")
        try await Capture.click(window, "stage-demo-delivered")
        guard let step = state.inspected?.steps.last else { throw Problem("未找到收工节点") }
        try require(step.stage == state.workflow.terminal && step.displayName(in: state.workflow) == "已签收" &&
                    step.stamp(at: state.now, workflow: state.workflow) == Display.date(step.start, "HH:mm"),
                    "收工节点没有显示新终态和收工时间")
        try await Capture.closeDrawer(window, state)
        try await Capture.click(window, "focus-done")
        try require(!state.workflow.columns(for: state.overviewItems).contains { $0.id == "delivered" },
                    "取消筛选后出现旧交付列")
        state.data = Scenes.dynamicFactory(expanded)
        try await Capture.settle(window)
        try require(Capture.frame(window, "34 环节") != nil && state.workflow.all.count == 35 &&
                    state.workflow.approval?.rawValue == "approve" && state.workflow.terminal.rawValue == "shipped",
                    "Hot reload lost a role or included the outside column in the count")
        let ids = state.workflow.all.map(\.id)
        state.stageFocusID = ids.first
        for expected in ids.dropFirst() {
            NSApp.sendEvent(key("\u{f703}", code: 124, cmd: false, window))
            try require(state.stageFocusID == expected, "Right arrow missed \(expected)")
        }
        try await Capture.settle(window)
        try await Capture.settle(window)
        try require(Capture.frame(window, "stage-demo-support") != nil &&
                    Capture.frame(window, "column-shipped") != nil, "Lazy columns did not reach the final task")
        try Capture.save(root, work, "workflow-34-end-compact")
        let focused = ids[22]
        state.stageFocusID = focused
        try await Capture.settle(window)
        model.config.save { config in
            var stage = config.workflow.stages.remove(at: 22)
            stage.name = "合规核对"
            config.workflow.stages.insert(stage, at: 2)
        }
        try await Capture.settle(window)
        try require(state.stageFocusID == focused && Capture.frame(window, "column-" + focused) != nil &&
                    state.workflow.caption(.init(rawValue: focused)) == "03 合规核对", "Stage reorder lost focus or numbering")
        NSApp.sendEvent(key("\u{f702}", code: 123, cmd: false, window))
        try require(state.stageFocusID == "code", "Left arrow used the old order")
        state.stageFocusID = focused
        model.config.save { $0.workflow.stages.remove(at: 2) }
        try await Capture.settle(window)
        try await Capture.settle(window)
        try require(state.workflow.columns(for: state.overviewItems).last?.id == focused &&
                    Capture.frame(window, "stage-demo-" + focused) != nil && Capture.frame(window, "33 环节") != nil,
                    "Removing a populated stage hid the old task")
        try await Capture.click(window, "stage-demo-" + focused)
        guard let item = state.inspected else { throw Problem("Cannot inspect removed stage") }
        try require(item.latest.stage.rawValue == focused && !state.canFinish(item) &&
                    Capture.frame(window, "finish-" + item.id) == nil, "An archived stage remained editable")
        model.config.save { $0.projects[1].name = "交付工作台" }
        try await Capture.settle(window)
        try require(state.inspected?.project == "交付工作台" && state.inspected?.id == item.id &&
                    state.stageFocusID == focused, "Renaming a project lost the inspected task")
        try Capture.save(root, work, "workflow-archived-compact")
        print("PASS Workflow · 4 → 34 stages + outside, keyboard, reorder, archive and live project aliases")
    }

    private func checkConcurrentWindows(_ work: URL) async throws {
        let spy = ConversationSpy()
        let actions = ConversationActions(profile: work.appending(path: "windows"), temporary: work, executor: spy)
        let model = Scenes.make(config: Scenes.expandedConfig(4), actions: actions)
        let state = model.delivery
        var events = [WorkEvent]()
        for index in 1...6 {
            var input = WorkUpdate()
            input.id = "parallel"
            input.title = "同端多会话"
            input.project = "Meridian"
            input.client = .codex
            input.conversation = String(format: "019c6912-1d2b-7220-8888-%012d", index)
            input.conversationTitle = "窗口 \(index)"
            input.stage = index == 1 ? .plan : .code
            var event = try input.event(after: events, at: Scenes.now.addingTimeInterval(Double(index - 7) * 60),
                                        names: .init(rules: state.projects), workflow: state.workflow)
            event.id = Int64(index)
            events.append(event)
        }
        state.data = FactorySnapshot([events], rules: state.projects)
        guard let item = state.data.tasks.first else { throw Problem("Missing conversation sample") }
        let groups = StageSummary.group(stages: state.workflow.stages.map(\.stage), tasks: [item], visits: item.visits)
        try require(item.sources.count == 6 && groups[0].average == 60 && groups[1].items.count == 1,
                    "Lost a concurrent window or counted an unfinished visit")
        model.navigate(.pipeline)
        let controller = DashboardWindow(model, size: DashboardWindow.compact)
        let window = controller.window
        defer { model.stop(); window.close() }
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)
        try await Capture.settle(window)
        try await Capture.click(window, "stage-parallel")
        try await Capture.settle(window)
        if let root = window.contentView?.superview { try Capture.save(root, work, "workflow-windows-compact") }
        model.config.save { config in
            if let index = config.agents.firstIndex(where: { $0.client == .codex }) {
                config.agents[index].name = "代码助手"
            }
        }
        try await Capture.settle(window)
        for source in item.sources.prefix(2) {
            let target = "drawer-" + source.windowID
            let point = try Capture.center(window, target)
            try await Capture.click(window, target)
            try require(spy.opened == CodexLink(source.conversation)?.url,
                        "Expected \(source.conversation) at \(point), got \(spy.opened?.lastPathComponent ?? "no window") · \(state.launch?.title ?? "no toast")")
            try require(state.launch?.title == "已打开 代码助手 对话" && state.launch?.detail == source.searchText,
                        "Feedback lost the renamed client or the chosen conversation")
        }
        try await Capture.click(window, "drawer-more")
        guard let menu = SelectSurface.current(in: window), let last = item.sources.last else {
            throw Problem("No selector for the extra two windows")
        }
        let list = menu.optionsRect
        try await Capture.click(window, x: list.midX, y: list.maxY - 6 - SelectMetrics.row / 2)
        try require(spy.opened == CodexLink(last.conversation)?.url, "The overflow list did not open the original window")
        if let root = window.contentView?.superview { try Capture.save(root, work, "workflow-conversations-compact") }
        print("PASS Conversations · 6 simultaneous windows, individual clicks and overflow route to the recorded IDs")
    }

    private func checkAgentConfig() async throws {
        let model = Scenes.make()
        model.navigate(.agent)
        let controller = DashboardWindow(model)
        let window = controller.window
        defer { model.stop(); window.close() }
        controller.show(activate: false)
        Capture.isolatePointer(in: window)
        try await Capture.settle(window)
        let agent = model.agent
        Scenes.composed(agent)
        let draft = agent.prompt
        model.config.save { config in
            config.agents[0].enabled = false
            config.agents[1].name = "研发助手"
            config.agents[2].dispatchCommand = ["/usr/bin/true"]
            config.routing.defaultAgentID = config.agents[1].id
            config.monitor.dispatchAgentID = config.routing.defaultAgentID
            config.routing.presets = [.init(id: "review", name: "评审", suffix: "说明验收结果")]
            config.runtime.providers[0].name = "本地推理"
            config.sidebar = ["agent", "pipeline"]
            config.home = "agent"
        }
        try await Capture.settle(window)
        try require(agent.routing.agents.map(\.name) == ["研发助手", "Claude Code"] &&
                    agent.routing.summaryProvider?.name == "本地推理" && agent.presets.map(\.id) == ["review"] &&
                    agent.prompt == draft && agent.target?.client == .codex, "Agent refresh lost the draft or retained an inactive agent")
        model.showCommands()
        try await Capture.settle(window)
        let pages = model.choices.compactMap { if case .page(let page) = $0.action { return page }; return nil }
        try require(pages == [.agent, .pipeline, .settings], "Command palette exposed a hidden page")
        model.commands.query = "查询昨日需求"
        try require(model.choices.last?.title.contains("本地推理") == true, "Stale command provider")
        model.config.save { $0.runtime.providers[0].name = "分析助手" }
        try await Capture.settle(window)
        try require(model.commands.providerName == "分析助手" && model.commands.query == "查询昨日需求",
                    "Changing the provider discarded the question")
        print("PASS Live configuration · agents, presets, summary provider, visible pages and command provider")
    }
}
