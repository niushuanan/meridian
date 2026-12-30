import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testPresetPicker(_ work: URL) async throws {
        let model = Workspace(profile: nil, root: work.appending(path: "router-sample"), now: Scenes.now)
        model.navigate(.agent)
        let agent = model.agent
        let controller = DashboardWindow(model, size: Capture.wide)
        let window = controller.window
        defer { agent.stop(); window.close() }
        agent.stage = .composing
        agent.pose = .readyToConfirm
        agent.poster = 0.4
        let prompt = "把门店排班导出改成按周分组，补齐缺省空态并走完测试站验收。"
        let candidates = [
            RouterCandidate(client: .antigravity, folderPath: "/Preview/acme-web", conversationId: "schedule",
                            lastUserQuestion: "帮我看看昨天门店那个导出怎么一直转圈圈还报 500", topic: "门店排班按周导出重构"),
            RouterCandidate(client: .codex, folderPath: "/Preview/门店系统", topic: "排班表按周导出"),
            RouterCandidate(client: .codex, folderPath: "/Preview/acme-web", conversationId: "export",
                            lastUserQuestion: "继续核对门店编号导出时的前导零", topic: "门店编号导出核对")
        ]
        agent.candidates = candidates
        agent.prompt = prompt
        agent.selectedPresetID = agent.presets.first?.id
        controller.show(activate: false)
        Capture.isolatePointer(in: window)
        guard let root = window.contentView?.superview else { throw Problem("预设验收窗口未加载") }
        try await Capture.settle(window)
        let route = Capture.frame(window, "agent-route")
        let editor = Capture.frame(window, "agent-editor")
        try await Capture.click(window, "agent-preset")
        try Capture.save(root, work, "agent-presets-wide")
        try require(agent.presetMenuOpen, "未打开预设菜单")
        try require(agent.availablePresets.count == 3, "未显示三个种子预设")
        try require(Capture.frame(window, "agent-preset-edit") != nil, "编辑预设入口不可见")
        let openRoute = Capture.frame(window, "agent-route")
        let openEditor = Capture.frame(window, "agent-editor")
        try require(route != nil && openRoute == route && editor != nil && openEditor == editor,
                    "预设菜单挤动了输入区 \(String(describing: route)) \(String(describing: openRoute)) \(String(describing: editor)) \(String(describing: openEditor))")
        try await Capture.click(window, x: 310, y: 170)
        try require(!agent.presetMenuOpen, "点击空白处未关闭预设")
        window.setContentSize(DashboardWindow.compact)
        try await Capture.settle(window)
        try await Capture.click(window, "agent-preset")
        guard let small = Capture.frame(window, "agent-preset-list"),
              let last = Capture.frame(window, "agent-preset-none"),
              let first = Capture.frame(window, "agent-preset-standard-dev") else {
            throw Problem("小窗里未同时显示全部预设")
        }
        try require(small.minY > Theme.headerHeight && small.maxY < window.frame.height &&
                    small.contains(first) && small.contains(last), "小窗的短草稿遮住了预设选项")
        try Capture.save(root, work, "agent-presets-compact")
        try await Capture.click(window, "agent-preset")
        window.setContentSize(Capture.wide)
        try await Capture.settle(window)
        try await Capture.click(window, "agent-route")
        try Capture.save(root, work, "agent-topics-wide")
        try await Capture.click(window, "agent-candidate-1")
        try require(agent.target?.isNew == true && agent.activePreset?.id == "standard-dev" &&
                    agent.availablePresets.count == 3, "切换文件夹后通用预设失效")
        try await Capture.click(window, ["agent-preset", "agent-preset-turbo-direct"])
        try require(agent.activePreset?.codexPersistent == true && !agent.presetMenuOpen, "未选中狂暴直干")
        try Capture.save(root, work, "agent-new-topic-wide")
        window.setContentSize(DashboardWindow.compact)
        agent.prompt = String(repeating: agent.prompt + "\n", count: 10)
        try await Capture.settle(window)
        try await Capture.click(window, "agent-preset")
        guard let menu = Capture.frame(window, "agent-preset-list") else { throw Problem("未显示预设菜单") }
        try require(menu.minY > Theme.headerHeight && menu.maxY < window.frame.height, "小窗预设菜单超出画面")
        try await Capture.click(window, "agent-preset-none")
        try require(agent.activePreset == nil && agent.presetPinned && !agent.presetMenuOpen, "不能明确取消后缀")
        agent.reset()
        try await Capture.focusForGesture(window)
        model.handle(Message(.voiceToggle))
        guard let panel = agent.panel, let host = panel.contentView else { throw Problem("未打开桌面快捷路由") }
        Capture.isolatePointer(in: panel)
        Scenes.composed(agent)
        agent.candidates = candidates
        agent.prompt = prompt
        agent.selectedPresetID = agent.presets.first?.id
        try await Capture.settle(panel)
        try await Capture.click(panel, "agent-preset")
        guard let list = Capture.frame(panel, "agent-preset-list") else { throw Problem("桌面预设未展开") }
        let hit = CGPoint(x: list.midX, y: panel.frame.height - list.midY)
        try require(list.maxY <= panel.frame.height && panel.containsSurface(hit), "桌面预设菜单被裁切或不能点击")
        try Capture.save(host, work, "hud-presets")
        try await Capture.click(panel, "agent-preset-turbo-direct")
        try require(agent.activePreset?.codexPersistent == true && !agent.presetMenuOpen, "桌面浮层未切换到狂暴预设")
        agent.add([work])
        await agent.importing?.value
        try await Capture.settle(panel)
        try require(!agent.issue.isEmpty && Capture.frame(panel, "agent-issue") != nil &&
                    agent.activePreset?.id == "turbo-direct", "附件失败后浮窗没有保留预设与提示")
        try await Capture.click(panel, ["agent-preset", "agent-preset-none"])
        try require(agent.activePreset == nil && !agent.presetMenuOpen, "附件失败后浮窗无法取消预设")
        print("PASS Preset UI · stable composer, topics, folder change, turbo, compact draft, dismissal and HUD errors")
    }

    func testPanelFocus(_ model: Workspace) async throws {
        let state = model.agent
        guard let panel = state.panel else { throw Problem("Missing agent panel") }
        Capture.isolatePointer(in: panel)
        Scenes.composed(state)
        let draft = state.prompt
        try await Capture.settle(panel)
        model.showCommands()
        try require(model.commands.visible && !panel.acceptsKeys, "Command bar shared the Return key with a draft")
        panel.sendEvent(key("\r", code: 36, cmd: false, panel))
        try require(state.prompt == draft && state.issue.isEmpty, "A paused panel submitted the draft")
        model.commands.close()
        try await Capture.click(panel, "agent-editor")
        try require(panel.acceptsKeys, "Click did not restore HUD keyboard input")
        NSApp.sendEvent(key("k", code: 40, cmd: true, panel))
        try require(model.commands.visible && !panel.acceptsKeys, "Command shortcut failed with the panel editor focused")
        model.commands.close()
        try await Capture.click(panel, "agent-editor")
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared)
        try require(!panel.acceptsKeys && !state.focusRequested, "Application switch left the panel listening to keys")
        try require(panel.firstResponder !== state.editor, "Application switch left the editor active")
        try require(state.prompt == draft && !state.sending, "Application switch changed the draft")
        try await Capture.click(panel, "agent-route")
        try require(panel.acceptsKeys && state.expanded && state.prompt == draft, "Click did not restore candidate selection")
    }

    func testDraftRouting(_ work: URL) async throws {
        let profile = work.appending(path: UUID().uuidString)
        let stub = try AgentFixture.install(at: profile)
        let bridge = HarnessBridge(home: profile, cli: stub)
        let state = AgentState(profile: nil, root: profile, client: bridge, preferences: nil)
        defer { state.stop() }
        let rows = [RouterCandidate(client: .antigravity, folderPath: "/sample", conversationId: "c1"),
                    RouterCandidate(client: .antigravity, folderPath: "/acme-web", conversationId: "c2")]
        state.snapshot = Task { ContextSnapshot(candidates: rows, profile: profile) }
        state.add([], image: Data([1, 2]))
        await state.importing?.value
        await state.locating?.value
        try require(state.target == rows.first && state.attachments.count == 1, "Drop did not seed the local candidates")
        let scoped = try AgentFixture.scopedPreset()
        state.presets = [scoped]
        state.candidates = [rows[1], rows[0]]
        state.selectPreset(scoped.id)
        try require(state.activePreset?.id == scoped.id, "没有选中当前目录的预设")
        state.mode = "plan"
        state.title = "旧标题"
        state.edited("改动测试先给方案")
        try require(state.mode == "execute" && state.title.isEmpty && !state.canSend, "Edit kept an earlier plan")
        try await Task.sleep(for: .milliseconds(140))
        try require(state.target == rows.first && state.activePreset?.id == scoped.id && state.presetPinned &&
                    state.availablePresets.contains(scoped),
                    "本地临时候选清除了手选预设")
        let final = "改动测试直接修改代码"
        state.edited(final)
        let began = ContinuousClock.now
        await state.locating?.value
        try require(ContinuousClock.now - began >= .milliseconds(550) && state.target == rows.last && state.canSend &&
                    state.prompt == final && state.title == "直接修改", "Debounced routing did not replace the local suggestion")
        try require(state.activePreset?.id == scoped.id && state.presetPinned, "路由回到原目录后手选预设丢失")
        state.edited("改动测试手动指定")
        guard let other = state.candidates.firstIndex(of: rows[0]) else { throw Problem("缺少其他目录的候选") }
        state.select(other)
        try require(state.target == rows.first && state.activePreset == nil && state.selectedPresetID == nil &&
                    !state.presetPinned, "手动切换目录后没有取消限定预设")
        let pinned = state.target
        state.mode = "plan"
        state.edited(final)
        try require(state.target == pinned && state.mode == "execute" && state.locating == nil, "Manual target or updated intent lost")
        state.handle(.voiceStart, onPage: true)
        state.preview = "这句取消"
        state.handle(.voiceCancel, onPage: true)
        try require(state.preview.isEmpty && state.prompt == final && state.target == pinned, "Cancelled preview entered the draft")
        state.mode = "plan"
        state.process(VoiceDraft(text: "直接修改", wav: nil))
        try require(state.mode == "execute" && state.target == pinned, "Appended speech kept an earlier plan")
        state.stopPolishing()
        await bridge.shutdown()
        let seen = try String(contentsOf: bridge.workspace.appending(path: "routes"), encoding: .utf8)
        try require(seen == final + "\n", "Routing used stale text or ran after a manual selection")
        print("PASS Agent · application focus, drop, edit debounce, scoped preset, pinned destination, cancellation and final intent")
    }

    func testCommandIsolation(_ work: URL) async throws {
        let profile = work.appending(path: UUID().uuidString)
        _ = try AgentFixture.install(at: profile)
        let command = CommandState(profile: profile)
        let until = ContinuousClock.now + .seconds(6)
        command.open()
        command.query = "same question"
        command.ask(page: .agent, task: "")
        while command.approvals.isEmpty && command.busy && ContinuousClock.now < until {
            try await Task.sleep(for: .milliseconds(10))
        }
        try require(command.approvals.first?.copyText == "first", "No permission before cancellation")
        command.escape()
        command.query = "same question"
        command.ask(page: .agent, task: "")
        while command.busy && ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(10)) }
        await command.client?.shutdown()
        try require(command.answer == "fresh" && command.issue.isEmpty && command.approvals.isEmpty,
                    "Cancelled events escaped into the next command")
        print("PASS Command bar · re-asking the same question after Escape isolates text and approvals")
    }
}
