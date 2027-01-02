import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func showIdleWindow(_ controller: DashboardWindow) -> NSWindow {
        let window = controller.window
        controller.show(activate: false)
        Capture.isolatePointer(in: window)
        // Keep the visible edge clear of other capture windows so AppKit can report real visibility.
        window.level = .floating
        window.orderFrontRegardless()
        window.makeKey()
        return window
    }

    func testAgent(_ work: URL) async throws {
        let model = Scenes.make()
        model.navigate(.agent)
        let state = model.agent
        state.routing.overview = Scenes.sampleScope()
        let controller = DashboardWindow(model, size: Capture.wide)
        let window = showIdleWindow(controller)
        defer { window.close() }
        try await waitForControl(window, "agent-idle-card") { model.agentPageVisible }
        try await Capture.settle(window)
        let home = try Capture.agentLayout(window, idle: true)
        guard let root = window.contentView?.superview, let send = Capture.frame(window, "agent-idle-send") else {
            throw Problem("没有显示待机发送位")
        }
        try require(Capture.frame(window, "agent-idle-item-0") != nil && Capture.frame(window, "agent-send") == nil,
                    "待机首条未显示，或挂载了真实发送按钮")
        try Capture.save(root, work, "agent-home-wide")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            if CommandLine.arguments.contains("--chrome") {
                let film = try NativeFilm(work, "agent-idle-carousel", frames: 72)
                let clock = ContinuousClock(), start = clock.now
                for frame in 0..<72 {
                    try await clock.sleep(until: start + .milliseconds(frame * 50))
                    try autoreleasepool { film.add(try NativeFilm.image(root), delay: 0.05) }
                    try require(Capture.agentLayout(window, idle: true) == home && Capture.frame(window, "agent-idle-send") == send,
                                "轮播第 \(frame) 帧的外框或底栏发生位移")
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
            try require(Capture.frame(window, "agent-idle-item-1") != nil, "切走页面后待机胶囊仍在轮播")
        }
        let catalog = ContextSnapshot(candidates: [RouterCandidate(client: .antigravity, folderPath: "/Preview/Meridian")],
                                      profile: work)
        state.snapshot = Task { catalog }
        let tap = Task { @MainActor in try await Capture.click(window, "agent-idle-send") }
        try await waitForControl(window, "agent-editor")
        for _ in 0..<12 {
            try require(Capture.agentLayout(window, idle: false) == home, "点击接管时精灵或双胶囊跳动")
            try await Task.sleep(for: .milliseconds(16))
        }
        try await tap.value
        try require(state.stage == .composing && state.prompt.isEmpty && window.firstResponder === state.editor &&
                    state.editor != nil && state.target?.isNew == true && !state.canSend && state.shipment == nil,
                    "点击待机发送位没有聚焦新对话空草稿或发生误投")
        try Capture.save(root, work, "agent-idle-takeover-wide")
        state.reset()
        window.setContentSize(DashboardWindow.compact)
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
        try await Capture.click(window, "agent-capture-key")
        try require(state.recorder.recordingCapture, "Capture keycap did not start recording")
        press(" ", 49, .option)
        try require(state.recorder.recordingCapture && state.recorder.captureBinding == .captureStandard, "Capture accepted wake key conflict")
        press("a", 0, [.control, .shift])
        try require(state.recorder.captureBinding.label == "⌃ ⇧ A" && !state.recorder.recording, "Capture combination not saved")
        try await Capture.click(window, "agent-capture-key")
        press("", 97, .function)
        try require(state.recorder.captureBinding.label == "F6" && !state.recorder.recording, "Capture F-key not saved")
        try await Capture.click(window, "agent-capture-key")
        press("\u{1B}", 53)
        try require(state.recorder.captureBinding.label == "F6" && !state.recorder.recording, "Cancel changed capture binding")

        let compact = try Capture.agentLayout(window, idle: true)
        try Capture.save(root, work, "agent-home-compact")
        state.snapshot = Task { catalog }
        press("b", 11)
        try await Capture.settle(window)
        try require(Capture.agentLayout(window, idle: false) == compact && state.prompt == "b" && state.stage == .composing &&
                    !state.floating && window.firstResponder === state.editor && state.shipment == nil,
                    "直接打字时双胶囊移动、首字丢失或混入了待机口述")
        try Capture.save(root, work, "agent-idle-typing-compact")
        print("PASS Commander · idle → editor · wide \(home.route), compact \(compact.route) · identical hero and both capsules")
        state.reset()
        window.setContentSize(DashboardWindow.standard)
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
        try await testIdleFeed(work)
        try await testCandidatePreview(work)
        print("PASS Agent · keycap, typing, IME, Tab, candidate selection, pipeline handoff, panel isolation, attachment retry")
    }

    private func checkCaptureConsent(_ state: AgentState, _ target: WindowTarget, _ png: Data) async throws {
        state.stage = .composing
        state.captureWindow(target, onPage: true, image: { _ in throw Problem("截屏被拒绝") })
        await state.windowCapture?.value
        try require(state.issue == "截屏被拒绝" && state.attachments.isEmpty, "拒绝截屏后仍附上了图片")
        state.captureWindow(target, onPage: true, image: { _ in png })
        let cancelled = state.windowCapture
        state.reset()
        await cancelled?.value
        try require(cancelled != nil && state.attachments.isEmpty, "取消截图后仍附上了图片")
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
        guard let png = paste.data(forType: .png) else { throw Problem("缺少隔离窗口样本") }
        let target = WindowTarget(id: 73, pid: 72, bounds: CGRect(x: 0, y: 0, width: 960, height: 640))
        try await checkCaptureConsent(state, target, png)
        state.stage = .listening
        state.held = true
        try require(state.attach(paste), "录音中粘贴截图失败")
        await state.importing?.value
        try require(state.stage == .listening && state.held && state.attachments.count == 1 && !state.canSend,
                    "粘贴图片中断了录音或提前启用了发送")
        state.captureWindow(target, onPage: true, image: { _ in png })
        try require(state.savingFiles, "截图还没保存就允许发送")
        await state.windowCapture?.value
        print("PASS Snap-Shot · denied and cancelled captures stay clean, PNG attaches without interrupting recording")
        try require(state.stage == .listening && state.held && state.attachments.count == 2 &&
                    state.attachments.last?.isImage == true &&
                    state.shipment == nil && state.prompt.isEmpty, "窗口截图脱离了当前草稿或提前发送")
        state.held = false
        state.attachments.removeFirst()
        Scenes.composed(state)
        try await Capture.settle(window)
        try require(Capture.frame(window, "agent-capture") != nil, "未找到窗口截图按钮")
        try Capture.save(root, work, "commander-snapshot-compact")
        try await Capture.click(window, "agent-attachment-0")
        try await waitForControl(window, "agent-image-full")
        try require(state.previewAttachment?.id == state.attachments.first?.id, "点击输入框图片未打开放大预览")
        try require(model.shortcut(key("\u{1B}", code: 53, cmd: false, window)) && state.previewAttachment == nil &&
                    state.stage == .composing, "Esc 关闭大图预览不应清空当前草稿")
        state.reset()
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
        let thread = UUID().uuidString.lowercased()
        try CodexControlFixture.installCodexCLI(in: profile, newThreadID: thread, writeQueueDB: false)
        _ = try CodexControlFixture.seedThread(in: profile, id: thread, cwd: profile.path, title: "未确认投递", running: true)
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
