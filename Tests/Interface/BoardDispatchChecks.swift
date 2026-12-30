import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func checkBoardDispatch(_ folder: URL?) async throws {
        let sample = ContextFixture()
        let profile = sample.profile
        let root = profile.appending(path: "Library/Application Support/BigBrother")
        let ledger = BoardLedger(root: root)
        let bridge = profile.appending(path: ".gemini/config/meridian-monitor")
        defer { try? FileManager.default.removeItem(at: profile) }
        try sample.prepare()
        try prepareBoard(sample, bridge: bridge, ledger: ledger)
        let config = try ConfigStore(profile: profile).initialize()
        try require(config.monitor.defaultWorkspace.hasSuffix("limix-mono") &&
                    config.monitor.environments == ["Limix 主站"], "Migration missed the board targets")
        let spy = ConversationSpy()
        spy.accessibilityTrusted = true
        let model = Workspace(profile: profile, root: root,
                              actions: ConversationActions(profile: profile, temporary: profile, executor: spy))
        await model.accounts.load()
        model.accounts.list = Scenes.accounts()
        let state = model.board
        state.setVisible(true)
        let deadline = ContinuousClock.now + .seconds(2)
        while !state.briefOpen && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try require(state.visible && state.briefOpen && state.snapshot.shouldShowWelcome,
                    "The isolated board did not show an unread brief")
        state.markBriefSeen(duringTour: true)
        try require(try ledger.meta("welcomeSeenDay") == nil && state.snapshot.shouldShowWelcome,
                    "An onboarding preview marked the daily brief as read")
        state.setVisible(false)
        let controller = DashboardWindow(model)
        let window = controller.window
        defer { model.stop(); window.close() }
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)
        try await Capture.settle(window)
        model.setWindowVisible(true)
        try await Capture.click(window, "page-\(Page.board.rawValue)")
        func snap(_ name: String) throws {
            if let folder, let frame = window.contentView?.superview { try Capture.save(frame, folder, name) }
        }
        func queueEmpty() throws -> Bool {
            try FileManager.default.contentsOfDirectory(atPath: bridge.appending(path: "queue").path).isEmpty
        }
        try require(state.briefOpen && state.cards.count == 3 && state.schedule?.time == "02:00", "Live board initial read")
        try require(try ledger.meta("welcomeSeenDay") == state.snapshot.today, "A normal visit failed to mark the brief as read")
        try await checkBoardSchedule(state, window, profile: profile, snap: snap)
        try await Capture.click(window, "board-brief-enter")
        try require(state.current?.id == "covers" && !state.dossierOpen, "Unexpected first review")
        try await Capture.click(window, "board-dossier")
        let drawer = try headerFrame(window, "board-dossier-drawer")
        try require(drawer.width == Theme.inspectorWidth && drawer.maxX == window.frame.width &&
                    Capture.frame(window, "board-dossier-report") != nil, "Missing full archived dossier")
        try snap("board-06-dossier")
        try await wheel(window, dy: -55, at: "board-dossier-drawer", expected: false)
        try require(state.current?.id == "covers", "Scrolling dossier moved the card")
        try await Capture.click(window, "board-carousel-supplement")
        let draft = "先在测试站抽查三张封面"
        try await boardText(draft, in: window)
        try await Capture.click(window, "board-editor-submit")
        try require(try queueEmpty() && state.production?.note == draft, "Note bypassed production confirmation")
        try await boardKey(window, 53)
        try require(state.production == nil && state.dossierOpen && state.editor == .note && state.notes["covers"] == draft,
                    "Escape discarded the draft or closed the drawer")
        try await boardKey(window, 53)
        try require(state.editor == nil && state.dossierOpen, "Escape did not dismiss the editor first")
        try await boardKey(window, 53)
        try require(!state.dossierOpen && Capture.frame(window, "board-dossier-report") == nil, "Drawer retained report content")
        try await checkRoute(state, sample: sample, window: window, snap: snap)
        try await Capture.click(window, "board-carousel-start")
        let dialog = try headerFrame(window, "board-prod-dialog")
        try require(try queueEmpty() && abs(dialog.midX - window.frame.width / 2) < 1 &&
                    abs(dialog.midY - window.frame.height / 2) < 1, "Production dialog not centered over the whole window")
        try snap("board-07-production")
        try await Capture.click(window, "board-prod-cancel")
        try require(try queueEmpty() && state.production == nil && state.notes["covers"] == draft, "Cancel dispatched a task")
        try await Capture.click(window, "board-carousel-supplement")
        try require((window.firstResponder as? NSTextView)?.string == draft, "Reopening lost the draft")
        try await Capture.click(window, ["board-editor-submit", "board-prod-code-only"])
        try require(try ledger.pin(id: "covers")?.status == .unread && state.sending, "Accepted without a receipt")
        _ = try await boardReply(bridge, conversation: "", ok: false)
        try await Capture.settle(window)
        try require(state.noticeError && state.notice.contains("拒绝投递") && !state.sending && state.editor == .note &&
                    state.notes["covers"] == draft && state.current?.id == "covers" && state.current?.status == .unread,
                    "Rejected receipt changed the review or lost the note")
        try await Capture.click(window, ["board-editor-submit", "board-prod-code-only"])
        _ = try await boardReply(bridge, conversation: "unexpected")
        try await Capture.settle(window)
        try require(state.pendingDispatches["covers"] != nil && state.notes["covers"] == draft &&
                    Capture.frame(window, "board-carousel-start") == nil, "Uncertain receipt allowed another dispatch")
        try await Capture.click(window, "board-abandon")
        try require(try queueEmpty() && state.pendingDispatches["covers"] == nil && state.editor == .note &&
                    state.notes["covers"] == draft, "Abandonment resent the request or discarded the draft")
        try await Capture.click(window, ["board-editor-submit", "board-prod-code-only"])
        let request = object(try await boardReply(bridge, conversation: sample.ag, ok: false, mode: "agentapi-as-user"))!
        try await waitForControl(window, "board-check-receipt")
        try await Capture.settle(window)
        try require(state.badgeText == "3" && state.cards.allSatisfy { $0.pin.linkedTaskID.isEmpty } &&
                    state.pendingDispatches["covers"]?.taskID == request.text("taskId"), "Lost the first pending task")
        try snap("board-07b-before-checkin")
        var checkIn = WorkUpdate()
        checkIn.id = request.text("taskId")
        checkIn.project = "画板"
        checkIn.title = "核对封面"
        checkIn.client = .antigravity
        checkIn.conversation = sample.ag
        checkIn.progress = 42
        try FactoryLedger(root: root).append(checkIn)
        try await waitForControl(window, "board-flow-covers") { state.current?.deliveryLabel == "处理中 42%" }
        try await Capture.settle(window)
        try require(try queueEmpty() && state.badgeText == "2" && state.pendingDispatches.isEmpty && !state.sending &&
                    Capture.frame(window, "board-check-receipt") == nil, "Check-in did not resolve the pending dispatch")
        try snap("board-07c-recovered")
        try await Capture.click(window, "board-carousel-next")
        let prompt = request.text("prompt")
        let delivered = try ledger.pin(id: "covers")!
        try require(request.number("version") == 2 && request.text("action") == "send" && delivered.linkedTaskID == checkIn.id &&
                    request.text("conversationId") == sample.ag && prompt.contains("禁止任何生产写操作") &&
                    prompt.contains("Antigravity 独立执行") && prompt.contains(draft) && !prompt.contains(delivered.prodAction) &&
                    delivered.userNote == draft && delivered.conversationID == sample.ag && state.notes["covers"] == nil &&
                    state.current?.id == "storage", "Bad code-only handoff")
        try await Capture.click(window, ["board-carousel-start", "board-prod-confirm"])
        try await waitForControl(window, "board-check-receipt", timeout: .seconds(13))
        guard let pending = state.pendingDispatches["storage"] else { throw Problem("Timeout lost the request") }
        try require(try ledger.pin(id: "storage")?.status == .unread && !state.sending &&
                    Capture.frame(window, "board-route") == nil, "Timeout changed the card or allowed changing the sent route")
        try await Capture.settle(window)
        try snap("board-07a-pending")
        try await Capture.click(window, "board-check-receipt")
        try require(state.pendingDispatches["storage"]?.requestID == pending.requestID && state.production == nil,
                    "Checking a missing receipt prompted or resent")
        let productionID = UUID().uuidString.lowercased()
        let full = object(try await boardReply(bridge, conversation: productionID))!
        try require(try queueEmpty() && full.text("id") == pending.requestID.uuidString.lowercased(), "Duplicate request")
        try await Capture.click(window, "board-check-receipt")
        let approved = try ledger.pin(id: "storage")!
        try require(try queueEmpty() && full.text("prompt").contains(approved.prodAction) && approved.conversationID == productionID &&
                    approved.linkedTaskID == pending.taskID && state.pendingDispatches.isEmpty && state.current?.id == "polling",
                    "Late production receipt did not bind the original task")
        try await Capture.click(window, "board-carousel-start")
        try require(state.production == nil && state.sending, "Extra confirmation for code-only work")
        _ = try await boardReply(bridge, conversation: UUID().uuidString.lowercased())
        try await Capture.settle(window)
        try require(Capture.frame(window, "board-results") != nil, "Last receipt did not complete review")
        try await checkBoardLinks(model, window, spy: spy, delivered: delivered, approved: approved, root: root, snap: snap)
        try await checkCollection(model, window, sample: sample, bridge: bridge, ledger: ledger)
    }

    private func checkBoardSchedule(_ state: BoardState, _ window: NSWindow, profile: URL,
                                    snap: (String) throws -> Void) async throws {
        func select(_ name: String, value: String) async throws {
            try await Capture.click(window, name)
            try await boardText(value, in: window)
            try await boardKey(window, 36)
        }
        try await Capture.click(window, "board-schedule")
        try require(Capture.frame(window, "board-schedule-clear") != nil, "Initial schedule conflict")
        try await select("board-schedule-hour", value: "03时")
        try require(Capture.frame(window, "board-schedule-conflict") != nil &&
                    state.schedule?.time == "02:00", "Conflict preview wrote a change or missed the overlap")
        try snap("board-08-schedule")
        try await boardKey(window, 53)
        let schedule = BoardSchedule(profile: profile)
        try require(try schedule.read().time == "02:00", "Cancel changed the schedule")
        try await Capture.click(window, "board-schedule")
        try await select("board-schedule-minute", value: "30分")
        try await Capture.click(window, "board-schedule-save")
        try require(try schedule.read().time == "02:30" && state.schedule?.time == "02:30" &&
                    state.config.monitor.schedule?.minute == 30 &&
                    Capture.frame(window, "定时 02:30") != nil && state.tool == nil, "Schedule write or toolbar refresh failed")
        let original = try Data(contentsOf: schedule.file)
        let change = MonitorScheduleConfig(hour: 4, minute: 0, timeZone: "Asia/Shanghai")
        try schedule.updatedData(change).write(to: schedule.file, options: .atomic)
        state.refreshSchedule()
        try require(state.schedule?.time == "04:00", "未回读外部排班变更")
        try FileManager.default.removeItem(at: schedule.file)
        state.refreshSchedule()
        try require(state.schedule == nil && state.scheduleIssue.contains("未生效"), "没有本机调度仍显示自动巡检")
        try original.write(to: schedule.file)
        state.refreshSchedule()
        state.workspace?.config.save { $0.monitor.schedule = nil }
        try require(state.schedule == nil && !schedule.file.exists && !state.scheduleIssue.isEmpty, "清除排班后仍显示自动巡检")
    }

    private func checkRoute(_ state: BoardState, sample: ContextFixture, window: NSWindow,
                            snap: (String) throws -> Void) async throws {
        try await Capture.click(window, "board-route")
        try require(Capture.frame(window, "board-route-list") != nil, "No route choices")
        try await wheel(window, dy: -55, expected: false)
        guard let flow = state.collaborationChoices.first(where: { $0 == .agSolo }) else {
            throw Problem("Missing migrated solo workflow")
        }
        try await Capture.click(window, state.loopName(flow))
        try snap("board-09-route")
        try await Capture.click(window, "board-target-" + sample.ag)
        guard let plan = state.routes["covers"] else { throw Problem("Missing selected route") }
        try require(plan.collab == .agSolo && plan.workspace == sample.folder.path && plan.conversationID == sample.ag,
                    "New project / conversation / collaboration not applied")
    }

    private func checkBoardLinks(_ model: Workspace, _ window: NSWindow, spy: ConversationSpy, delivered: BoardPin,
                                 approved: BoardPin, root: URL, snap: (String) throws -> Void) async throws {
        let ledger = BoardLedger(root: root)
        var update = WorkUpdate()
        update.id = approved.linkedTaskID
        update.state = .done
        try FactoryLedger(root: root).append(update)
        try ledger.verify(id: delivered.id, cleared: true, note: "抽查封面均能正常读取")
        await model.delivery.reload().value
        try await Capture.settle(window)
        let state = model.board
        try require(state.cards.first(where: { $0.id == approved.id })?.status == .verifying &&
                    state.cards.first(where: { $0.id == delivered.id })?.status == .done, "Recheck states missing")
        for card in state.cards {
            _ = try headerFrame(window, "board-open-" + card.id)
            _ = try headerFrame(window, "board-flow-" + card.id)
        }
        try await Capture.click(window, "board-open-covers")
        try require(spy.chosen?.conversation == delivered.conversationID && spy.chosen?.client == .antigravity,
                    "Completion view opened the wrong conversation")
        try await Capture.click(window, "launch-toast")
        try await Capture.click(window, "board-result-storage")
        try require(state.current?.status == .verifying, "Cannot revisit a reviewed discovery")
        try await Capture.click(window, "board-open-storage")
        try require(spy.chosen?.conversation == approved.conversationID, "Card opened the wrong desktop conversation")
        try await Capture.click(window, "board-flow-storage")
        try require(model.page == .pipeline && model.delivery.selected == approved.linkedTaskID,
                    "Recheck card linked the wrong pipeline task")
        try await Capture.click(window, "page-\(Page.board.rawValue)")
        try await Capture.click(window, "每日简报")
        try require(!state.briefOpen && Capture.frame(window, "board-results") != nil, "First visit repeated or no results")
        try snap("board-10-completed")
        try await Capture.click(window, "board-flow-covers")
        try require(model.page == .pipeline && model.delivery.selected == delivered.linkedTaskID,
                    "Summary did not open the approved task")
    }

    private func checkCollection(_ model: Workspace, _ window: NSWindow, sample: ContextFixture, bridge: URL,
                                 ledger: BoardLedger) async throws {
        var input = BoardPinInput()
        input.title = "新增巡检发现"
        input.route = BoardRoutePlan(workspace: sample.folder.path, conversationID: sample.codex, collab: .agSolo, agentID: "codex")
        let pin = try ledger.add(input)
        try ledger.update(pin.id) {
            $0.linkedTaskID = "queued"
            $0.conversationID = sample.codex
        }
        try await Capture.settle(window)
        let state = model.board
        try require(!state.visible && state.cards.count == 3, "Offscreen board loaded incoming rows")
        try await Capture.click(window, "page-\(Page.board.rawValue)")
        try require(state.cards.count == 4 && !state.briefOpen, "On return, found \(state.cards.count) items, mode \(state.mode), seen \(state.snapshot.seenWelcomeDay)")
        state.openPin(pin.id)
        try await Capture.settle(window)
        try await Capture.click(window, "board-check-receipt")
        let pending = state.pendingDispatches[pin.id]
        try require(pending?.taskID == "queued" && pending?.target.plan == input.route &&
                    Capture.frame(window, "board-carousel-start") == nil && Capture.frame(window, "board-abandon") == nil,
                    "排队中的原会话或查收状态丢失")
        try await Capture.click(window, "board-collect-trigger")
        let selected = state.current?.id
        let saved = model.config.save { config in
            config.monitor.defaultWorkspace = sample.folder.path
            config.monitor.targets = [.init(id: "previous", name: "原站", enabled: false), .init(id: "new", name: "新站")]
        }
        try require(saved, "Board config save failed · \(model.config.error)")
        try await Capture.settle(window)
        try require(state.current?.id == selected && state.collectEnvs == ["新站"] && state.tool == .collector &&
                    state.workspacePath == sample.folder.path, "Target change moved the review or closed the collection form")
        try await Capture.click(window, "board-collect-submit")
        _ = try await boardReply(bridge, conversation: sample.ag)
        try await Capture.settle(window)
        let run = try ledger.runs().first
        try require(run?.environments == ["新站"] && run?.conversationID == sample.ag && state.tool == nil &&
                    Capture.frame(window, "board-inspecting") != nil, "Collection lost its targets or the receipt")
    }

    private func prepareBoard(_ sample: ContextFixture, bridge: URL, ledger: BoardLedger) throws {
        let profile = sample.profile
        let files = FileManager.default
        try sample.database(".gemini/antigravity/conversation_summaries.db",
                            "UPDATE conversation_summaries SET last_modified_time=datetime('now')")
        let project = profile.appending(path: "Workspace/limix-mono")
        for folder in [bridge.appending(path: "queue"), bridge.appending(path: "receipts"), project] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let extra = #"{"id":"limix","name":"Limix","projectResources":{"resources":[{"folderUri":"\#(project.absoluteString)"}]}}"#
        try Data(extra.utf8).write(to: profile.appending(path: ".gemini/config/projects/limix.json"))
        try Data().write(to: bridge.appending(path: "dispatch-bridge.alive"))
        let config = #"{"workspace":"\#(project.path)","targets":[{"name":"Limix 主站"}]}"#
        try Data(config.utf8).write(to: bridge.appending(path: "targets.json"))
        for (id, name, cron) in [("daily-monitor-board", "画板深研", "0 2"), ("sync", "主干同步", "30 1"),
                                 ("cleanup", "磁盘清理", "30 5"), ("reports", "经营日报", "0 5")] {
            let folder = profile.appending(path: ".gemini/config/sidecars/" + id)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            let json = #"{"builtin":"schedule","display_name":"\#(name)","args":["CRON_TZ=Asia/Shanghai \#(cron) * * *","keep"]}"#
            try Data(json.utf8).write(to: folder.appending(path: "sidecar.json"))
        }
        let dossier = profile.appending(path: "dossier.md")
        try Data("""
        **复现路径**　进入客户展示页，切到第二页。新导入的封面不可见，历史封面正常。

        **核对结果**　同一张封面在导入进程中能读到，静态服务访问时返回 403。问题集中在新导入文件的读取权限。

        **验收与回退**　先抽查三张新封面，再核对翻页。若权限调整影响其他目录，立即恢复原设置。
        """.utf8).write(to: dossier)
        let samplePins = BoardSample.snapshot(now: Date(), latest: []).entries
        for (i, id) in ["covers", "storage", "polling"].enumerated() {
            let pin = samplePins.first { $0.id == id }!.pin
            var input = BoardPinInput()
            input.id = id
            input.environment = pin.environment
            input.kind = pin.kind
            input.title = pin.title
            input.metrics = pin.metrics
            input.summary = pin.summary
            input.evidence = pin.evidence
            input.origin = pin.origin
            input.steps = pin.resolvedSteps
            input.severity = pin.severity
            input.rawSample = pin.rawSample
            input.prodAction = id == "storage" ? "只清理已确认无引用的旧镜像，保留两个可回退版本。" : pin.prodAction
            if id == "covers" { input.dossierSourcePath = dossier.path }
            try ledger.add(input, now: Date().addingTimeInterval(Double(i)))
        }
        try files.removeItem(at: dossier)
    }
}
