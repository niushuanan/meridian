import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testPanelFocus(_ model: Workspace) async throws {
        let state = model.agent
        guard let panel = state.panel else { throw Problem("Missing agent panel") }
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
        try require(!panel.acceptsKeys && !state.focusRequested && panel.firstResponder !== state.editor &&
                    state.prompt == draft && !state.sending, "Application switch did not pause the panel")
        try await Capture.click(panel, "agent-route")
        try require(panel.acceptsKeys && state.expanded && state.prompt == draft, "Click did not restore candidate selection")
    }

    func testDraftRouting(_ work: URL) async throws {
        let profile = work.appending(path: UUID().uuidString)
        let stub = try AgentFixture.install(at: profile)
        let bridge = HarnessBridge(home: profile, cli: stub)
        let state = AgentState(profile: nil, root: profile, client: bridge, preferences: nil)
        defer { state.stop() }
        let rows = ["c1", "c2"].map { RouterCandidate(client: .antigravity, folderPath: "/sample", conversationId: $0) }
        state.snapshot = Task { ContextSnapshot(candidates: rows, profile: profile) }
        state.add([], image: Data([1, 2]))
        await state.importing?.value
        await state.locating?.value
        try require(state.target == rows.first && state.attachments.count == 1, "Drop did not seed the local candidates")
        state.mode = "plan"
        state.title = "旧标题"
        state.edited("改动测试先给方案")
        try require(state.mode == "execute" && state.title.isEmpty && !state.canSend, "Edit kept an earlier plan")
        try await Task.sleep(for: .milliseconds(140))
        let final = "改动测试直接修改代码"
        state.edited(final)
        let began = ContinuousClock.now
        await state.locating?.value
        try require(ContinuousClock.now - began >= .milliseconds(550) && state.target == rows.last && state.canSend &&
                    state.prompt == final && state.title == "直接修改", "Debounced routing did not replace the local suggestion")
        let previous = state.target
        let codex = RouterCandidate(client: .codex, folderPath: "/Other", conversationId: "c3")
        state.snapshot = Task { ContextSnapshot(candidates: rows + [codex], profile: profile) }
        state.edited("invalid 改发到 Codex 的 Other 项目")
        try await Task.sleep(for: .milliseconds(140))
        try require(previous == rows.last && state.target == previous && state.routeBusy && !state.canSend,
                    "Editing cleared the selected conversation during the second lookup")
        await state.locating?.value
        try require(state.target == codex && state.plan?.matched == false && state.canSend,
                    "在线复核未命中，未按最新输入改用本地匹配")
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
        print("PASS Agent · edit fallback, listening scope, pinned destination, partial rollback, shared M4A and typing takeover")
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
        try require(state.overview.counts == [codex.id: 1] && state.status == "已更新 1 条对话摘要" &&
                    state.error.isEmpty, "手动补齐摘要没有遵循已保存的路由范围")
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
