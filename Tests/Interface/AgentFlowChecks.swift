import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testPresetPicker(_ work: URL) async throws {
        let model = Workspace(profile: nil, root: work.appending(path: "router-sample"), now: Scenes.now)
        model.config.save { $0 = Scenes.legacyConfig }
        model.agent.configure(model.config.value)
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
        try require(small.width == 350 && small.minY > Theme.headerHeight && small.maxY < window.frame.height &&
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
        try require(agent.activePreset?.codexPersistent == true && !agent.presetMenuOpen, "未选中狂暴开发")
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
        agent.floating = true
        Scenes.composed(agent)
        agent.candidates = candidates
        agent.prompt = prompt
        agent.selectedPresetID = agent.presets.first?.id
        try await checkHudMenus(agent, work)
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
        try require(state.prompt == draft, "点击悬浮编辑框时草稿发生了变化")
        NSApp.sendEvent(key("k", code: 40, cmd: true, panel))
        try require(model.commands.visible && !panel.acceptsKeys, "Command shortcut failed with the panel editor focused")
        model.commands.close()
        try await Capture.click(panel, "agent-editor")
        state.togglePresets()
        try require(state.presetMenuOpen, "切换应用前预设菜单未打开")
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared)
        try require(!panel.acceptsKeys && !state.focusRequested && !state.presetMenuOpen, "切换应用后仍在接收按键或显示预设")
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
        try require(state.target == rows.last && state.activePreset?.id == scoped.id && state.presetPinned &&
                    state.availablePresets.contains(scoped), "复核中替换了原目标或清除了手选预设")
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
        state.reset()
        state.stage = .composing
        state.candidates = [rows[1], rows[0]]
        state.selectPreset(scoped.id)
        let previous = state.target
        let codex = RouterCandidate(client: .codex, folderPath: "/Other", conversationId: "c3")
        state.snapshot = Task { ContextSnapshot(candidates: rows + [codex], profile: profile) }
        state.edited("invalid 改发到 Codex 的 Other 项目")
        try await Task.sleep(for: .milliseconds(140))
        try require(previous == rows.last && state.target == previous && state.routeBusy && !state.canSend,
                    "Editing cleared the selected conversation during the second lookup")
        await state.locating?.value
        try require(state.target == codex && state.plan?.matched == false && state.canSend &&
                    state.activePreset == nil && !state.presetPinned, "复核未命中后，本地匹配或预设目录限制未更新")
        state.expanded = true
        state.edited("invalid 转回 sample 项目")
        await state.locating?.value
        try require(state.target == codex && state.expanded, "候选列表展开时被复核结果替换")
        state.edited("改动测试手动指定")
        state.select(0)
        let pinned = state.target
        state.mode = "plan"
        state.edited(final)
        try require(state.target == pinned && state.mode == "execute" && state.locating == nil, "Manual target or updated intent lost")
        state.handle(.voiceStart, onPage: true)
        state.recordingSeconds = 2.5
        state.handle(.voiceCancel, onPage: true)
        try require(state.recordingSeconds == 0 && state.prompt == final && state.target == pinned, "Cancelled speech entered the draft")
        state.mode = "plan"
        state.spoken = "原口述"
        state.promptBusy = true
        let partial = VoiceAudio(data: Data("partial".utf8), format: .m4a, duration: 1.0)
        var sawPartial = false
        state.process(partial) { _, _ in
            sawPartial = state.streaming && state.prompt == final + "\n只写了半句"
            return ""
        }
        try require(state.mode == "execute" && state.target == pinned && state.locating == nil,
                    "手选目标后追加口述不应重新路由")
        await state.polishing?.value
        try require(sawPartial && state.prompt == final && state.spoken == "原口述" &&
                    !state.promptBusy && !state.streaming && state.issue == "没听清这段话，请再说一次或直接输入。",
                    "在线流式中断且离线无结果时，未恢复口述前的草稿")
        state.promptBusy = true
        state.process(partial) { _, _ in
            state.edited("我接着输入")
            return ""
        }
        await state.polishing?.value
        try require(state.prompt == "我接着输入" && state.issue.isEmpty, "离线失败覆盖了用户接管后的编辑")
        let folder = RouterScope.Folder(.codex, path: codex.folderPath)
        state.routing.overview.scope = RouterScope(folders: [folder, .init(.antigravity, path: "/sample")])
        state.handle(.voiceStart, onPage: true)
        state.routing.enable(folder, false)
        try require(state.stage == .listening && !state.pinned && state.target?.client == .antigravity &&
                    !state.candidates.contains(codex) && state.locating == nil, "聆听时停用目录后仍锁定旧目标")
        state.reset()
        state.stage = .composing
        state.snapshot = Task { ContextSnapshot(candidates: rows, profile: profile) }
        let samples = try recording(rate: 48_000, level: 0.15)
        guard let audio = try samples.draft() else { throw Problem("没有收到编码后的录音。") }
        state.routeBusy = true
        state.promptBusy = true
        state.process(audio)
        await state.polishing?.value
        await state.locating?.value
        try require(state.prompt == "保留对比。" && state.target == rows.last && state.canSend,
                    "Same M4A did not reach both concurrent sessions")
        state.reset()
        state.stage = .composing
        state.promptBusy = true
        state.routeBusy = true
        state.snapshot = Task { ContextSnapshot(candidates: rows, profile: profile) }
        state.process(audio)
        state.manual()
        state.edited("自己输入")
        await state.locating?.value
        try require(state.prompt == "自己输入" && !state.promptBusy && !state.routeBusy && state.canSend,
                    "First manual input was overwritten by speech")
        await bridge.shutdown()
        let seen = try String(contentsOf: bridge.workspace.appending(path: "routes"), encoding: .utf8)
        try require(seen == final + "\n", "Routing used stale text or ran after a manual selection")
        try await checkTextDictation(work, audio)
        print("PASS Agent · scoped preset, edit fallback, listening scope, pinned destination, partial rollback, shared M4A and typing takeover")
    }

    private func checkTextDictation(_ work: URL, _ audio: VoiceAudio) async throws {
        let store = ConfigStore(profile: work.appending(path: "dictation"))
        let reply = #"{"candidates":[{"client":"codex","action":"new","folderPath":"/notes"}],"recommendedTitle":"语音路由"}"#
        try store.update {
            $0.agents = WorkClient.builtins
            $0.runtime.providers = [
                .init(id: "polish", name: "润色", driver: .cli, command: ["/usr/bin/sed", "-n", "$s/原话/整理后/p"]),
                .init(id: "route", name: "路由", driver: .cli, command: ["/usr/bin/awk", "END {if ($0 == \"原话\") print \"\(reply.replacingOccurrences(of: "\"", with: "\\\""))\"}"])
            ]
            $0.runtime.defaultProvider = "polish"
            $0.runtime.bindings.route = "route"
        }
        let bridge = HarnessBridge(home: store.profile)
        let state = AgentState(profile: store.profile, root: store.root, client: bridge, preferences: nil)
        defer { state.stop() }
        state.stage = .composing
        state.snapshot = Task { ContextSnapshot(candidates: [.init(client: .codex, folderPath: "/notes")], profile: store.profile) }
        state.promptBusy = true
        state.routeBusy = true
        var calls = 0
        state.process(audio) { _, _ in calls += 1; return "原话" }
        await state.polishing?.value
        await state.locating?.value
        try require(calls == 1 && state.prompt == "整理后" && state.title == "语音路由" && state.canSend,
                    "文字基座未收到同一份本地转写正文 \(state.issue)")
        await bridge.shutdown()
    }

    func testScopeEditing() async throws {
        let sample = ContextFixture()
        defer { try? FileManager.default.removeItem(at: sample.profile) }
        try sample.prepare()
        let bridge = HarnessBridge(home: sample.profile, cli: try AgentFixture.install(at: sample.profile))
        let agent = AgentState(profile: sample.profile, root: nil, client: bridge, preferences: nil)
        defer { agent.stop() }
        let state = agent.routing
        await state.refresh()
        guard let ag = state.overview.scope.folders.first(where: { $0.client == .antigravity }),
              let codex = state.overview.scope.folders.first(where: { $0.client == .codex }) else {
            throw Problem("没有发现两端的项目目录。")
        }
        agent.stage = .composing
        agent.candidates = await agent.beginSnapshot().value.candidates
        guard let index = agent.candidates.firstIndex(where: { $0.client == .antigravity }) else {
            throw Problem("无法选择项目对话。")
        }
        agent.select(index)
        state.editAlias(ag)
        state.draft = "扫码端"
        state.select(.codex)
        state.editAlias(codex)
        state.draft = "客户端"
        state.close()
        state.enable(ag, false)
        await agent.locating?.value
        try require(agent.target?.client == .codex && !agent.pinned &&
                    !agent.candidates.contains { $0.client == .antigravity }, "停用目录仍在确认候选里")
        let saved = try await RouterOverview.load(profile: sample.profile)
        try require(!saved.scope.allows(.antigravity, ag.path) && saved.scope.allows(.codex, codex.path) &&
                    saved.scope.folders.map(\.alias).sorted() == ["扫码端", "客户端"].sorted(), "未分端保存备注和开关")
        state.update(backfill: true)
        let until = ContinuousClock.now + .seconds(6)
        while state.updating && ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(10)) }
        await bridge.shutdown()
        try require(state.overview.counts == [codex.id: 1] && state.status == "已更新 1 个项目和 1 条对话的摘要" &&
                    state.error.isEmpty, "手动补齐摘要没有遵循已保存的路由范围")
        let newFolder = sample.profile.appending(path: "Shop", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: newFolder, withIntermediateDirectories: true)
        state.add([newFolder, URL(fileURLWithPath: codex.path)])
        guard let shop = state.overview.scope.folders.first(where: { $0.name == "Shop" }) else {
            throw Problem("新目录没有加入路由范围")
        }
        state.editAlias(shop)
        state.draft = "商品服务"
        state.enable(shop, false)
        state.add([newFolder])
        let updated = try await RouterOverview.load(profile: sample.profile).scope
        try require(updated.folders.count == 3 && updated.allows(.codex, shop.path) &&
                    !updated.allows(.antigravity, shop.path) && updated.folders.first { $0.id == shop.id }?.alias == "商品服务" &&
                    updated.folders.first { $0.id == codex.id }?.alias == "客户端", "重新添加目录丢失备注、重复或跨端启用")
        print("PASS Agent · project aliases, scope persistence, pinned removal, scoped backfill and counters")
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
