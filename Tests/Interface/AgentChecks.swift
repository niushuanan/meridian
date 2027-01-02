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
        let coordinator = model.coordinator
        state.routing.overview = Scenes.sampleScope()
        let controller = DashboardWindow(model, size: Capture.wide)
        let window = showIdleWindow(controller)
        defer { window.close() }
        try await waitForControl(window, "superadmin-composer") { model.agentPageVisible }
        try await Capture.settle(window)
        guard let root = window.contentView?.superview, let view = window.contentView else {
            throw Problem("主对话窗口未挂载")
        }
        let wideLayout = try Capture.superadminLayout(window, dockOpen: true)
        try require(Capture.frame(window, "page-\(Page.pipeline.rawValue)") == nil &&
                    Capture.frame(window, "agent-idle-card") == nil,
                    "左上侧栏仍出现交付流水线，或主对话仍停留在旧待机卡片")
        try checkBorderlessSurfaces(view, dock: wideLayout.dock!, chat: wideLayout.chat, composer: wideLayout.composer)
        try Capture.save(root, work, "agent-home-wide")

        func press(_ value: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = [], type: NSEvent.EventType = .keyDown) {
            let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
                                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                         context: nil, characters: value, charactersIgnoringModifiers: value,
                                         isARepeat: false, keyCode: code)!
            NSApp.sendEvent(event)
        }

        // Dock filters, decision drawer over chat only, and quote-to-composer.
        try await Capture.click(window, "dock-filter-needs")
        try require(Capture.frame(window, "dock-task-work-0") != nil, "左侧交付栏待拍板筛选丢失任务")
        try await Capture.click(window, "dock-filter-today")
        try require(Capture.frame(window, "dock-task-work-5") != nil, "左侧交付栏今日筛选丢失已收工任务")
        try await Capture.click(window, "dock-filter-active")
        try await Capture.click(window, "dock-task-work-0")
        try await Capture.settle(window)
        guard let drawer = Capture.frame(window, "decision-drawer") else { throw Problem("点击左侧交付栏未打开详情抽屉") }
        try require(drawer.minX >= wideLayout.dock!.maxX - 1 && Capture.frame(window, "delivery-dock") != nil,
                    "详情抽屉遮挡了左侧交付栏")
        try Capture.save(root, work, "agent-drawer-wide")
        press("\u{1B}", 53)
        try await Capture.settle(window)
        try require(model.delivery.inspected == nil, "Esc 未能关闭主对话页上的任务详情抽屉")

        try await Capture.click(window, "dock-quote-work-0")
        try require(coordinator.quoted?.taskID == "work-0" && Capture.frame(window, "composer-quote") != nil,
                    "点击引用按钮未在白底输入区显示引用条")
        try await Capture.click(window, "composer-quote-clear")
        try require(coordinator.quoted == nil && Capture.frame(window, "composer-quote") == nil, "未能取消引用任务")

        // Working-state preferences tray: open, add rule, dismiss, Esc close.
        try await Capture.click(window, "agent-preferences")
        try await waitForControl(window, "preferences-tray")
        try await Task.sleep(for: .milliseconds(280))
        try await Capture.settle(window)
        try require(coordinator.preferencesOpen && Capture.frame(window, "preferences-tray") != nil, "未展开偏好面板")
        try Capture.save(root, work, "agent-preferences-wide")
        try await Capture.click(window, "preferences-input")
        guard let prefField = window.firstResponder as? NSTextView else { throw Problem("偏好输入框未获焦点") }
        prefField.insertText("始终保持零描边纯白输入区", replacementRange: prefField.selectedRange())
        try await Capture.settle(window)
        let beforeRules = coordinator.activeConstraints.count
        try await Capture.click(window, "preferences-add")
        try require(coordinator.activeConstraints.count == beforeRules + 1 &&
                    coordinator.activeConstraints.first?.text == "始终保持零描边纯白输入区", "未新增偏好规则")
        let addedID = coordinator.activeConstraints[0].id
        try await Capture.click(window, "pref-dismiss-" + addedID)
        try require(!coordinator.activeConstraints.contains { $0.id == addedID }, "未移除刚新增的偏好规则")
        window.makeFirstResponder(nil)
        press("\u{1B}", 53)
        try await Capture.settle(window)
        try require(!coordinator.preferencesOpen, "Esc 未收起偏好面板")

        // Keyboard shortcut ⌘⇧D toggles dock; wide header keycaps record wake & capture bindings.
        press("d", 2, [.command, .shift])
        try await Capture.settle(window)
        try require(!coordinator.dockOpen && Capture.frame(window, "delivery-dock") == nil, "⌘⇧D 未收起左侧交付栏")
        press("d", 2, [.command, .shift])
        try await Capture.settle(window)
        try require(coordinator.dockOpen && Capture.frame(window, "delivery-dock") != nil, "⌘⇧D 未恢复左侧交付栏")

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

        // Compact 960×640 keeps Left Dock open at 248pt and white composer unobstructed.
        window.setContentSize(DashboardWindow.compact)
        try await Capture.settle(window)
        _ = try Capture.superadminLayout(window, dockOpen: true)
        try Capture.save(root, work, "agent-home-compact")

        // Main-window inline voice dictation, typing takeover, IME isolation, and send.
        window.setContentSize(DashboardWindow.standard)
        try await Capture.settle(window)
        try Capture.save(root, work, "agent-home-standard")
        try await Capture.click(window, "composer-mic")
        try require(state.stage == .listening && !state.floating && Capture.frame(window, "composer-listening") != nil,
                    "点击麦克风未在主窗输入区开始内联聆听")
        press("A", 0)
        try await Capture.settle(window)
        try require(coordinator.draft == "A" && state.stage == .idle && window.firstResponder === coordinator.editor,
                    "聆听中直接打字未切换到主对话白底输入框")
        guard let editor = coordinator.editor, editor.window === window else { throw Problem("Missing coordinator editor") }
        editor.setSelectedRange(.init(location: editor.string.utf16.count, length: 0))
        press("\r", 36, .shift)
        editor.insertText("保留原功能", replacementRange: editor.selectedRange())
        try require(coordinator.draft == "A\n保留原功能" && coordinator.canSend, "Shift Return or Chinese editing failed")
        let countBeforeSend = coordinator.messages.count
        editor.setMarkedText("ni", selectedRange: .init(location: 2, length: 0), replacementRange: editor.selectedRange())
        let confirm = key("\r", code: 36, cmd: false, window)
        try require(editor.hasMarkedText() && !model.shortcut(confirm) && coordinator.messages.count == countBeforeSend,
                    "IME confirmation triggered send")
        editor.unmarkText()
        try await Capture.click(window, "agent-send")
        try require(coordinator.messages.count == countBeforeSend + 1 && coordinator.draft.isEmpty, "发送消息未写入主对话流")

        try await Capture.click(window, "dock-open-full")
        try require(model.page == .pipeline, "左侧交付栏展开按钮未切到完整交付看板")

        // Global floating AgentHudPanel remains 100% isolated from main window navigation & closure.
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
        print("PASS Agent · Superadmin borderless chat, left dock, #FFFFFF composer, preferences, voice/IME, HUD isolation & receipts")
    }

    private func checkBorderlessSurfaces(_ view: NSView, dock: CGRect, chat: CGRect, composer: CGRect) throws {
        let image = try Capture.raster(view)
        var pixel = [Int](repeating: 0, count: image.samplesPerPixel)
        func sample(_ x: CGFloat, _ y: CGFloat, _ expected: [Int], _ label: String) throws {
            image.getPixel(&pixel, atX: Int(x * 2), y: Int(y * 2))
            try require(zip(pixel, expected).allSatisfy { abs($0 - $1) <= 2 },
                        "\(label) at (\(Int(x)),\(Int(y))) read \(pixel), expected \(expected)")
        }
        try sample(dock.minX + 6, dock.maxY - 6, [255, 255, 255], "Left Delivery Dock ground")
        try sample(chat.minX + 6, chat.minY + 18, [244, 244, 246], "Superadmin Chat ground")
        try sample(composer.midX, composer.minY + 14, [255, 255, 255], "Pure-white App Composer interior")
        try sample(composer.midX, composer.minY + 3, [244, 244, 246], "Borderless gap above App Composer")
        try sample(composer.midX, composer.maxY - 12, [244, 244, 246], "Zero-shadow ground below App Composer")
    }

    private func checkCaptureConsent(_ state: AgentState, _ coordinator: CoordinatorState,
                                     _ target: WindowTarget, _ png: Data) async throws {
        state.stage = .composing
        state.captureWindow(target, onPage: true, image: { _ in throw Problem("截屏被拒绝") })
        await state.windowCapture?.value
        try require(coordinator.issue == "截屏被拒绝" && coordinator.attachments.isEmpty, "拒绝截屏后仍附上了图片")
        state.captureWindow(target, onPage: true, image: { _ in png })
        let cancelled = state.windowCapture
        state.reset()
        await cancelled?.value
        try require(cancelled != nil && coordinator.attachments.isEmpty, "取消截图后仍附上了图片")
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
        let coordinator = model.coordinator
        defer {
            state.stop()
            coordinator.stop()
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
        try await checkCaptureConsent(state, coordinator, target, png)
        state.stage = .listening
        state.held = true
        try require(coordinator.attach(paste), "主窗粘贴截图失败")
        await coordinator.finish()
        try require(state.stage == .listening && state.held && coordinator.attachments.count == 1,
                    "粘贴图片中断了录音或未附到主对话输入区")
        state.captureWindow(target, onPage: true, image: { _ in png })
        await state.windowCapture?.value
        print("PASS Snap-Shot · denied and cancelled captures stay clean, PNG attaches to Superadmin without interrupting recording")
        try require(state.stage == .listening && state.held && coordinator.attachments.count == 2 &&
                    coordinator.attachments.last?.isImage == true && coordinator.draft.isEmpty,
                    "窗口截图脱离了当前主对话草稿")
        state.held = false; state.stage = .idle
        try await Capture.settle(window)
        try require(Capture.frame(window, "agent-capture") != nil, "未找到窗口截图按钮")
        try Capture.save(root, work, "commander-snapshot-compact")
        try await Capture.click(window, "agent-attachment-0")
        try await Capture.settle(window)
        try require(model.delivery.preview != nil, "点击主对话附件缩略图未打开大图预览")
        try require(model.shortcut(key("\u{1B}", code: 53, cmd: false, window)) && model.delivery.preview == nil,
                    "Esc 未关闭附件大图预览")
        window.close()

        // Verify HUD bridge retry, preset cancel, passive receipt, uncertain creation & Codex unverified submit.
        state.reset()
        state.floating = true
        Scenes.composed(state)
        state.selectPreset("standard-dev")
        try require(state.attach(paste), "No screenshot on the pasteboard")
        let file = profile.appending(path: "说明.txt")
        try Data("说明".utf8).write(to: file)
        state.add([file])
        try require(!state.canSend, "The send action enabled during import")
        await state.importing?.value
        let files = state.attachments, prompt = state.prompt
        try require(files.count == 2 && files[0].isImage && files[1].name == "说明.txt" &&
                    files.allSatisfy { $0.url.exists } && state.canSend, "Import did not preserve both attachments in order")
        let hud = AgentHudPanel(state)
        state.panel = hud
        Capture.isolatePointer(in: hud)
        hud.orderBack(nil)
        state.send()
        await state.shipment?.value
        try require(!state.issue.isEmpty && state.retry && !state.sending &&
                    state.prompt == prompt && state.attachments == files, "Bridge failure lost the draft")
        try await Capture.settle(hud)
        try await Capture.click(hud, ["agent-preset", "agent-preset-none"])
        try require(state.activePreset == nil && state.retry && !state.issue.isEmpty, "重试前没有取消原预设")
        try Data().write(to: desk.appending(path: "dispatch-bridge.alive"))
        try await Capture.click(hud, "agent-send")
        let queue = desk.appending(path: "queue")
        let stop = ContinuousClock.now + .seconds(3)
        var path: URL?
        while path == nil && ContinuousClock.now < stop {
            path = try? FileManager.default.contentsOfDirectory(at: queue, includingPropertiesForKeys: nil)
                .first { $0.pathExtension == "json" }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard let path else { throw Problem("Retry did not submit to the local queue") }
        try require(object(try Data(contentsOf: path))?.text("prompt") == prompt, "重试仍然追加了已取消的预设")
        let parent = desk.appending(path: "receipts")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try Data(#"{"ok":true,"conversationId":"board","projectId":"sample","mode":"agentapi-as-user"}"#.utf8)
            .write(to: parent.appending(path: path.lastPathComponent), options: .atomic)
        await state.shipment?.value
        try require(state.stage == .dispatched && state.flight.receipt?.conversationID == "board" &&
                    state.flight.receipt?.taskID.isEmpty == false, "Confirmed request was not linked to its task")
        state.stop()
        Scenes.composed(state)
        state.attachments = files
        state.select(2)
        state.send()
        var next: URL?
        let timeout = ContinuousClock.now + .seconds(3)
        while next == nil && ContinuousClock.now < timeout {
            next = try? FileManager.default.contentsOfDirectory(at: queue, includingPropertiesForKeys: nil)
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
        state.stage = .composing; state.prompt = prompt; state.attachments = files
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
