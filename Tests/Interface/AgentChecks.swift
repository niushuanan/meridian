import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testAgent(_ work: URL) async throws {
        let model = Scenes.make()
        model.navigate(.agent)
        let state = model.agent
        state.routing.overview = Scenes.sampleScope()
        let controller = DashboardWindow(model)
        let window = controller.window
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)
        defer { window.close() }
        model.setWindowVisible(true)
        try await Capture.settle(window)
        let home = Capture.frame(window, "agent-hero")
        try require(home != nil && Capture.frame(window, "agent-idle-item-0") != nil, "没有显示待机首张卡片")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            if CommandLine.arguments.contains("--chrome"), let root = window.contentView?.superview {
                let film = try NativeFilm(work, "agent-idle-carousel", frames: 72)
                let clock = ContinuousClock(), start = clock.now
                for frame in 0..<72 {
                    try await clock.sleep(until: start + .milliseconds(frame * 50))
                    try autoreleasepool { film.add(try NativeFilm.image(root, scale: 1), delay: 0.05) }
                }
                try film.finish()
            }
            try await waitForControl(window, "agent-idle-item-1", timeout: .seconds(4)) {
                Capture.frame(window, "agent-idle-item-0") == nil
            }
            model.navigate(.token)
            try await Task.sleep(for: .seconds(3))
            model.navigate(.agent)
            try await Capture.settle(window)
            try require(Capture.frame(window, "agent-idle-item-1") != nil, "切走页面后待机卡片仍在轮播")
        }
        try await Capture.click(window, "agent-idle-card")
        try require(state.stage == .composing && state.prompt.isEmpty && window.firstResponder === state.editor &&
                    state.editor != nil && Capture.frame(window, "agent-hero") == home, "点击待机卡片没有原地聚焦空草稿")
        state.reset()
        try await Capture.settle(window)
        func press(_ value: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = [], type: NSEvent.EventType = .keyDown) {
            let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
                                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                         context: nil, characters: value, charactersIgnoringModifiers: value,
                                         isARepeat: false, keyCode: code)!
            NSApp.sendEvent(event)
        }
        var keys = [Message.Action]()
        state.recorder.notify = { keys.append($0.action) }
        try await Capture.click(window, "agent-key")
        try require(state.recorder.recording, "The keycap did not start recording")
        press("", 61, .option, type: .flagsChanged)
        press("", 61, [], type: .flagsChanged)
        try require(state.recorder.binding.label == "Right ⌥" && keys == [.keyCapture, .keyResume], "Modifier release")
        try await Capture.click(window, "agent-key")
        press(" ", 49, .option)
        try require(state.recorder.binding.label == "⌥ Space", "Combination not captured")
        try await Capture.click(window, "agent-key")
        press("\u{1B}", 53)
        try require(state.recorder.binding.label == "⌥ Space" && !state.recorder.recording, "Cancel changed the binding")

        press("b", 11)
        try await Capture.settle(window)
        try require(state.prompt == "b" && state.stage == .composing && !state.floating && Capture.frame(window, "agent-hero") == home,
                    "Typing on the idle page did not open the draft directly")
        state.reset()
        try await Capture.settle(window)
        try await Capture.click(window, "agent-hero")
        try require(state.stage == .listening && !state.floating, "Page opened the desktop HUD")
        press("A", 0)
        try require(state.prompt.isEmpty && state.inputKeys.first?.keyCode == 0, "First key bypassed the input method")
        try await Capture.settle(window)
        try require(state.prompt == "A" && state.stage == .composing && state.inputKeys.isEmpty &&
                    window.firstResponder === state.editor, "First key did not reach the native editor")
        Scenes.composed(state)
        try await Capture.settle(window)
        press("\t", 48)
        try require(state.expanded && state.selected == 0, "Tab did not open the route selector")
        press("\u{F701}", 125)
        press("\r", 36)
        try require(state.target?.client == .codex && !state.expanded && !state.sending, "Return sent while choosing a route")
        press("\t", 48)
        press("3", 20)
        try require(state.target?.isNew == true, "Numeric route selection")
        press("\t", 48)
        press("\u{1B}", 53)
        try require(!state.expanded && state.stage == .composing, "Escape lost a pending prompt")
        try await Capture.click(window, "agent-editor")
        guard let editor = state.editor, editor.window === window else { throw Problem("Missing prompt editor") }
        window.makeFirstResponder(editor)
        editor.setSelectedRange(.init(location: editor.string.utf16.count, length: 0))
        state.streaming = true
        state.promptBusy = true
        try require(!state.canSend && !state.awaitingText, "Streaming prompt should be editable before send")
        press("\r", 36, .shift)
        editor.insertText("保留原功能", replacementRange: editor.selectedRange())
        try require(state.prompt.hasSuffix("\n保留原功能") && !state.streaming && state.canSend,
                    "Shift Return or Chinese editing did not take over the draft")
        editor.setMarkedText("ni", selectedRange: .init(location: 2, length: 0), replacementRange: editor.selectedRange())
        let confirm = key("\r", code: 36, cmd: false, window)
        try require(editor.hasMarkedText() && !model.shortcut(confirm) && !state.sending, "IME confirmation triggered delivery")
        editor.unmarkText()
        try require(state.flight.runway == nil, "Idle navigation opened a desktop runway")
        try await Capture.click(window, "sidebar-toggle")
        guard let title = Capture.frame(window, "page-switcher") else { throw Problem("Missing compact page title") }
        state.delivered(Scenes.receipt)
        try await Task.sleep(for: .milliseconds(950))
        try await Capture.settle(window)
        try require(state.flight.arrived && state.prompt.isEmpty && state.stage == .idle, "Failed dispatch handoff")
        try require(Capture.frame(window, "page-switcher") == title && state.flight.runway == nil,
                    "Main window dispatch moved the switcher or opened a desktop runway")
        try await Capture.click(window, "agent-pipeline")
        try require(model.page == .pipeline && state.flight.receipt == nil, "Handoff did not open the pipeline")
        model.handle(Message(.voiceToggle))
        try await Capture.settle(window)
        try require(state.floating && state.panel?.isVisible == true && model.page == .pipeline, "Global wake navigated the main window")
        try await testPanelFocus(model)
        state.reset()
        try require(state.panel == nil && state.stage == .idle, "Panel did not release its content")
        model.handle(Message(.voiceStart))
        let live = state.panel
        state.recordingSeconds = 1.2
        window.performClose(nil)
        try require(live?.isVisible == true && live === state.panel && state.stage == .listening &&
                    state.recordingSeconds == 1.2 && state.held, "Closing the main window cancelled a live HUD")
        model.handle(Message(.voiceCancel))
        await state.closing?.value
        try require(state.panel == nil && state.stage == .idle, "Detached HUD did not retire")
        try await testAgentDelivery(work)
        try await testCommandIsolation(work)
        try await testDraftRouting(work)
        try await testScopeEditing()
        try await testIdleFeed()
        print("PASS Agent · keycap, typing, IME, Tab, candidate selection, pipeline handoff, panel isolation, attachment retry")
    }

    private func testIdleFeed() async throws {
        let sample = ContextFixture()
        defer { try? FileManager.default.removeItem(at: sample.profile) }
        try sample.prepare()
        let notes = sample.profile.appending(path: "Notes")
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        let local = AgentIdleFeed(scope: .init(), workspaces: [.init(id: "notes", path: "~/Notes")], profile: sample.profile)
        let empty = await local.load([])
        try require(empty.count > 1 && empty.map(\.text).sorted() == local.fallback.map(\.text).sorted(),
                    "空目录没有回退到内置对话")
        try Data("# 登录验收清单\n不应读取正文".utf8).write(to: notes.appending(path: "README.md"))
        try Data("普通正文".utf8).write(to: notes.appending(path: "部署流程.txt"))
        try Data("# 隐藏文件".utf8).write(to: notes.appending(path: ".private.md"))
        let folder = notes.appending(path: "订单管理")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("# 嵌套内容".utf8).write(to: folder.appending(path: "detail.md"))
        let documents = await local.load([])
        let text = documents.map(\.text).joined()
        try require(documents.count == 3 && text.contains("登录验收清单") && text.contains("部署流程") &&
                    text.contains("订单管理") && !text.contains("正文"), "没有按顶层可见文档和目录生成卡片")

        try sample.database(".codex/state_5.sqlite", """
            UPDATE threads SET title='修复扫码重连后丢失的订单 password=fixture-only' WHERE id='\(sample.codex)';
            """)
        var config = Scenes.legacyConfig
        config.monitor = MonitorConfig()
        config.workspaces = [.init(id: "orders", path: sample.folder.path, agentAliases: ["codex": ""])]
        let store = ConfigStore(profile: sample.profile)
        try store.save(config)
        let snapshot = await ContextSnapshot.capture(profile: sample.profile)
        let source = AgentIdleFeed(scope: snapshot.scope, workspaces: [], profile: sample.profile)
        let items = await source.load(snapshot.candidates)
        guard let first = items.first, let target = first.target else { throw Problem("缺少本地对话卡片") }
        try require(target.conversationId == sample.codex && first.text.contains("修复扫码重连") &&
                    first.text.contains("〔已隐藏〕") && !first.text.contains("fixture-only"), "本地会话来源或脱敏错误")
        let short = RouterCandidate(client: .codex, folderPath: sample.folder.path, conversationId: "other",
                                    lastUserQuestion: "继续", title: "修复订单筛选")
        let disabled = RouterCandidate(client: .antigravity, folderPath: sample.folder.path, conversationId: "off",
                                       lastUserQuestion: "已停用的项目会话")
        try require(source.conversations([short, disabled, short]).map(\.text) == [short.title],
                    "短句回退、同目录分端启用或去重错误")
        let model = Workspace(profile: sample.profile, root: store.root, actions: Scenes.inertConversations)
        model.navigate(.agent)
        let controller = DashboardWindow(model, size: DashboardWindow.compact)
        let window = controller.window
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)
        defer { window.close(); model.stop() }
        model.setWindowVisible(true)
        try await waitForControl(window, "agent-idle-conversation", timeout: .seconds(4))
        try await Capture.click(window, "agent-idle-card")
        let agent = model.agent
        await agent.locating?.value
        try require(agent.stage == .composing && agent.prompt.isEmpty && agent.target?.conversationId == sample.codex &&
                    agent.pinned && agent.editor != nil && window.firstResponder === agent.editor, "会话卡片未选中目标或覆盖了空草稿")
        agent.reset()
        agent.snapshot = Task { ContextSnapshot(candidates: [short, target], profile: sample.profile) }
        agent.manual(preferred: target)
        agent.edited("改")
        await agent.locating?.value
        try require(agent.pinned && agent.target == target && agent.candidates.contains(short) && agent.prompt == "改",
                    "首字抢在目录读取前到达时，点选的会话或其他候选丢失")
        print("PASS Idle cards · local conversations, redaction, top-level documents, empty folder, rotation and focused drafts")
    }

    private func testAgentDelivery(_ work: URL) async throws {
        let profile = work.appending(path: UUID().uuidString)
        var config = Scenes.legacyConfig
        config.monitor = MonitorConfig()
        config.workspaces = ["/Preview/Meridian", "/Preview/Workspace", profile.path].enumerated().map {
            WorkspaceEntry(id: "sample-\($0.offset)", path: $0.element)
        }
        let store = ConfigStore(profile: profile)
        try store.save(config)
        let model = Workspace(profile: profile, root: store.root)
        let state = model.agent
        defer {
            state.stop()
            try? FileManager.default.removeItem(at: profile)
        }
        let desk = profile.appending(path: ".gemini/config/meridian-monitor")
        try FileManager.default.createDirectory(at: desk, withIntermediateDirectories: true)
        let paste = NSPasteboard.withUniqueName()
        defer { paste.releaseGlobally() }
        model.navigate(.agent)
        let controller = DashboardWindow(model, size: DashboardWindow.compact)
        let window = controller.window
        controller.show(activate: false)
        Capture.isolatePointer(in: window)
        guard let root = window.contentView?.superview else { throw Problem("缺少派发验收窗口") }
        try await Capture.settle(window)
        paste.setData(try Capture.raster(root).representation(using: .png, properties: [:]), forType: .png)
        Scenes.composed(state)
        state.selectPreset("standard-dev")
        try require(state.attach(paste), "No screenshot on the pasteboard")
        let file = profile.appending(path: "说明.txt")
        try Data("说明".utf8).write(to: file)
        state.add([file])
        try require(!state.canSend, "The send action enabled during import")
        await state.importing?.value
        let files = state.attachments
        let prompt = state.prompt
        try require(files.count == 2 && files[0].isImage && files[1].name == "说明.txt" &&
                    files.allSatisfy { $0.url.exists } && state.canSend, "Import did not preserve both attachments in order")
        state.send()
        await state.shipment?.value
        try require(!state.issue.isEmpty && state.retry && !state.sending &&
                    state.prompt == prompt && state.attachments == files, "Bridge failure lost the draft")
        try await Capture.settle(window)
        guard let issue = Capture.frame(window, "agent-issue"),
              let preset = Capture.frame(window, "agent-preset"),
              let retry = Capture.frame(window, "agent-send") else { throw Problem("报错时工具栏消失") }
        try require(issue.maxY <= preset.minY && preset.maxX < retry.minX && retry.maxY <= window.frame.height &&
                    state.activePreset?.id == "standard-dev", "小窗报错提示遮挡了预设或重试按钮")
        try Capture.save(root, work, "agent-issue-preset-compact")
        try await Capture.click(window, ["agent-preset", "agent-preset-none"])
        try require(state.activePreset == nil && state.retry && !state.issue.isEmpty, "重试前没有取消原预设")
        try Data().write(to: desk.appending(path: "dispatch-bridge.alive"))
        try await Capture.click(window, "agent-send")
        let queue = desk.appending(path: "queue")
        let stop = ContinuousClock.now + .seconds(3)
        var path: URL?
        while path == nil && ContinuousClock.now < stop {
            path = try? FileManager.default.contentsOfDirectory(at: queue, includingPropertiesForKeys: nil)
                .first { $0.pathExtension == "json" }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard let path else { throw Problem("Retry did not submit to the local queue") }
        let request = try Data(contentsOf: path)
        try require(object(request)?.text("prompt") == prompt, "重试仍然追加了已取消的预设")
        window.close()
        try require(state.sending && state.panel?.isVisible == true && state.panel?.acceptsKeys == false &&
                    state.prompt == prompt && state.attachments == files, "Closing the main window interrupted a delivery")
        let parent = desk.appending(path: "receipts")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try Data(#"{"ok":true,"conversationId":"board","projectId":"sample","mode":"agentapi-as-user"}"#.utf8)
            .write(to: parent.appending(path: path.lastPathComponent), options: .atomic)
        await state.shipment?.value
        try require(state.stage == .dispatched && state.flight.receipt?.conversationID == "board" &&
                    state.flight.receipt?.taskID.isEmpty == false, "Confirmed request was not linked to its task")
        print("PASS Window closure · live recording retained, pending page delivery attached to passive HUD until receipt")
        state.stop()
        Scenes.composed(state)
        state.attachments = files
        state.select(2)
        state.send()
        var next: URL?
        let timeout = ContinuousClock.now + .seconds(3)
        while next == nil && ContinuousClock.now < timeout {
            next = try FileManager.default.contentsOfDirectory(at: queue, includingPropertiesForKeys: nil)
                .first { $0 != path && $0.pathExtension == "json" }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard let next else { throw Problem("No new conversation request") }
        try Data(#"{"ok":false,"mode":"conversation-service","error":"新建对话结果未知"}"#.utf8)
            .write(to: parent.appending(path: next.lastPathComponent), options: .atomic)
        await state.shipment?.value
        state.send()
        try require(!state.sending && !state.canSend && !state.retry && state.stage == .composing &&
                    state.pending?.reference == next.deletingPathExtension().lastPathComponent &&
                    state.prompt == prompt && state.attachments == files && state.flight.receipt == nil,
                    "Uncertain creation must retain attachments and block repeat sends")
        state.stop()
        let relay = profile.appending(path: ".gemini/config/skills/codex-relay/scripts/codex_relay.py")
        try FileManager.default.createDirectory(at: relay.deletingLastPathComponent(), withIntermediateDirectories: true)
        let thread = UUID().uuidString.lowercased()
        let reply = """
        import json, sys
        sys.stdin.read()
        print(json.dumps(dict(ok=True, thread_id="\(thread)", delivered="unverified_gui_submit")))
        """
        try reply.write(to: relay, atomically: true, encoding: .utf8)
        state.stage = .composing
        state.prompt = prompt
        state.attachments = files
        state.candidates = [RouterCandidate(client: .codex, folderPath: profile.path, conversationId: thread)]
        state.send()
        await state.shipment?.value
        state.send()
        try require(!state.sending && !state.canSend && !state.retry && state.pending?.reference == thread &&
                    state.prompt == prompt && state.attachments == files && state.flight.receipt == nil,
                    "Unverified GUI submission lost the original thread or draft")
        print("PASS Receipts · uncertain creation and GUI submit retain references, draft and files without a second send")
    }
}
