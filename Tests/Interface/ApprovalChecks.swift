import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testApprovalCards(_ work: URL) async throws {
        let profile = work.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: profile) }
        _ = try AgentFixture.install(at: profile)
        let model = Workspace(profile: profile, root: nil, now: Scenes.now, actions: Scenes.inertConversations)
        model.config.save { $0 = Scenes.legacyConfig }
        model.delivery.data = Scenes.factory()
        let center = model.approvals
        let controller = DashboardWindow(model)
        let window = showIdleWindow(controller)
        defer { window.close() }
        let root = window.contentView!.superview!
        model.navigate(.pipeline)
        model.showCommands()
        let commands = model.commands
        commands.query = "连续审批"
        commands.ask(page: .pipeline, task: "")
        let limit = ContinuousClock.now + .seconds(5)
        while center.items.count != 2 && .now < limit {
            try await Task.sleep(for: .milliseconds(20))
        }
        try require(center.items.count == 2, "未收到两次授权请求 · " + commands.issue)
        let ids = center.items.map(\.id)
        let first = "approve-" + ids[0], second = "reject-" + ids[1]
        try await waitForControl(window, first)
        try await Capture.settle(window)
        try Capture.save(root, work, "wave3-command")
        model.navigate(.accounts)
        try require(commands.busy && !commands.visible, "切页误停审批")
        try await Capture.settle(window)
        try await Capture.click(window, ["page-\(Page.agent.rawValue)", "dock-open-full"])
        try await Capture.settle(window)
        try Capture.save(root, work, "wave3-timeline")
        try require(model.page == .pipeline && model.delivery.tab == .timeline && center.items.map(\.id) == ids, "审批未随会话保留")
        try await waitForControl(window, second)
        try await Capture.click(window, "expand-approval-" + ids[0])
        try Capture.save(root, work, "wave3-expanded")
        try await Capture.click(window, "expand-approval-" + ids[0])
        let before = try headerFrame(window, second)
        try await Capture.click(window, first)
        try require(center.items[0].status == .sending, "尚未回执就显示已处理")
        try Capture.save(root, work, "wave3-waiting")
        try Data().write(to: center.client!.workspace.appending(path: "continue"))
        try await waitForControl(window, "receipt-" + ids[0])
        try await Capture.settle(window)
        let after = try headerFrame(window, second)
        try require(center.items[0].status == .approved && before == after, "连续审批按钮发生位移 \(before) → \(after)")
        try Capture.save(root, work, "wave3-next")
        try await Capture.click(window, second)
        try await waitForControl(window, "receipt-" + ids[1]) { !commands.busy }
        try require(center.items.map(\.status) == [.approved, .rejected] && commands.answer == "已处理两项权限请求。",
                    "审批结果没有回到原会话")
        try Capture.save(root, work, "wave3-receipts")
        model.showCommands()
        try await waitForControl(window, "receipt-" + ids[1])
        try require(commands.answer == "已处理两项权限请求。", "重开命令栏丢失后台完成的答复")
        try await Capture.settle(window)
        try Capture.save(root, work, "wave3-command-result")
        commands.close()
        try await Capture.settle(window)
        try await Capture.click(window, "approval-clear")
        try require(center.items.isEmpty && model.delivery.decision != nil, "清理权限记录影响了业务拍板")
        await center.client?.shutdown()
        print("PASS Approval cards · same ACP across pages, expand, wait, approve, refuse, clear · next button \(after)")
    }
}
