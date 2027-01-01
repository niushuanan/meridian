import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testBoardRecovery(_ folder: URL?) async throws {
        let sample = ContextFixture()
        defer { try? FileManager.default.removeItem(at: sample.profile) }
        try sample.prepare()
        let store = ConfigStore(profile: sample.profile)
        var config = WorkbenchConfig()
        config.agents = Array(WorkClient.builtins.prefix(2))
        config.workflow = .v8
        try store.save(config)
        let board = BoardLedger(root: store.root)
        let runner = CollaborationRunner(profile: sample.profile)
        var input = BoardPinInput()
        input.title = "核对门店订单与月度汇总的差额"
        input.summary = "有两笔退款需要与门店清单核对。"
        input.steps = ["查看退款记录", "核对本月合计"]
        let pin = try board.add(input)
        var work = WorkUpdate()
        work.id = "orders"
        work.project = "门店"
        work.title = input.title
        work.workspace = sample.folder.path
        let plan = CollabLoop(id: "review", name: "并行核验", steps: [
            .init(id: "check", agentID: "antigravity", stageID: "check", action: "核对订单")
        ])
        let root = try runner.launch(work, loop: plan, brief: input.summary, key: "board:" + pin.id, access: .verify)
        let first = try runner.outbox.claim(.turns, taskID: root.taskID)!
        let parent = try runner.bind(first.executionID, session: sample.ag)
        let child = Execution(taskID: root.taskID, parentID: parent.id, client: .codex,
                              workspace: sample.folder.path, privilegeCap: .verify, requestKey: "refund")
        try runner.ledger.orchestrate { db in
            try db.insert(child)
            try DispatchOutbox.enqueue(db, child, .start, key: "refund", payload: "查看退款记录")
        }
        let second = try runner.outbox.claim(.turns, taskID: root.taskID)!
        _ = try runner.bind(child.id, session: sample.codex)
        try runner.ledger.orchestrate { db in
            try db.execute("UPDATE dispatches SET owner=2147483647 WHERE state='claimed'")
            try db.execute("UPDATE executions SET host_pid=2147483647 WHERE id=?", [root.id])
        }
        try board.update(pin.id) {
            $0.status = .active
            $0.linkedTaskID = root.taskID
            $0.conversationID = sample.ag
        }
        let spy = ConversationSpy()
        spy.accessibilityTrusted = true
        let model = Workspace(profile: sample.profile, root: store.root,
                              actions: ConversationActions(profile: sample.profile, temporary: sample.profile, executor: spy))
        let controller = DashboardWindow(model)
        let window = controller.window
        defer { model.stop(); window.close() }
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)
        model.setWindowVisible(true)
        model.navigate(.board)
        let state = model.board
        try await waitForControl(window, "board-recovery-" + pin.id)
        try await Capture.click(window, "board-recovery-" + pin.id)
        try await waitForControl(window, "board-delivered")
        try require(state.current?.recovery?.dispatchID == first.id && Capture.frame(window, "board-missing") != nil,
                    "看板未显示原派发的两个核实选项")
        try await Capture.click(window, "board-source")
        try require(spy.chosen?.conversation == sample.ag, "待核实的派发打开了其他会话")
        try await Capture.click(window, "launch-toast")
        try await Capture.settle(window)
        if let folder, let frame = window.contentView?.superview { try Capture.save(frame, folder, "wave2-recovery") }
        try await Capture.click(window, "board-delivered")
        try await waitForControl(window, "board-source") { !state.sending && state.current?.recovery?.dispatchID == second.id }
        try require(try runner.outbox.job(first.id)?.state == .confirmed && runner.outbox.job(second.id)?.state == .uncertain,
                    "核实一笔派发时错误地确认了其他执行")
        try require(state.current?.recovery?.source.conversation == sample.codex, "未切到下一笔待核实派发")
        print("PASS Board recovery UI · native card opens correct session and confirms only one pending dispatch")
    }
}
