import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testIdleFeed(_ work: URL) async throws {
        let sample = ContextFixture()
        defer { try? FileManager.default.removeItem(at: sample.profile) }
        try sample.prepare()
        let longTitle = "修复扫码重连后订单丢失并保留原来的筛选条件"
        try sample.database(".codex/state_5.sqlite", "UPDATE threads SET title='\(longTitle)' WHERE id='\(sample.codex)'")
        var config = Scenes.legacyConfig
        config.monitor = MonitorConfig()
        config.workspaces = [.init(id: "orders", path: sample.folder.path, agentAliases: ["codex": ""])]
        let store = ConfigStore(profile: sample.profile)
        try store.save(config)
        let snapshot = await ContextSnapshot.capture(profile: sample.profile)
        guard let target = snapshot.candidates.first(where: { $0.conversationId == sample.codex }) else {
            throw Problem("缺少本地对话")
        }
        guard let fresh = snapshot.candidates.first(where: { $0.isNew && $0.client == .codex && $0.folderPath == sample.folder.path })
        else { throw Problem("缺少同目录的新对话候选") }
        try require(target.lastUserQuestion == longTitle && snapshot.fallback(for: "").first == target && fresh.isNew,
                    "本地会话快照或默认候选异常")
        let short = RouterCandidate(client: .codex, folderPath: sample.folder.path, conversationId: "other",
                                    lastUserQuestion: "继续", title: "修复订单筛选")
        let model = Workspace(profile: sample.profile, root: store.root, actions: Scenes.inertConversations)
        model.navigate(.agent)
        model.coordinator.messages = []
        let controller = DashboardWindow(model, size: DashboardWindow.compact)
        let window = showIdleWindow(controller)
        defer { window.close(); model.stop() }
        try await waitForControl(window, "superadmin-empty", timeout: .seconds(4))
        try await Capture.click(window, "starter-0")
        try await Capture.settle(window)
        try require(!model.coordinator.draft.isEmpty && window.firstResponder === model.coordinator.editor,
                    "点击空态起手提示未填入主对话输入区并聚焦")
        window.close()

        let agent = model.agent
        agent.snapshot = Task { ContextSnapshot(candidates: [short, target], profile: sample.profile) }
        agent.manual(preferred: target)
        agent.edited("改")
        await agent.locating?.value
        try require(agent.pinned && agent.target == target && agent.candidates.contains(short) && agent.prompt == "改",
                    "首字抢在目录读取前到达时，点选的会话或其他候选丢失")
        agent.reset()
        agent.snapshot = Task { ContextSnapshot(candidates: [short], profile: sample.profile) }
        agent.manual(preferred: target)
        agent.edited("核对订单退款")
        await agent.locating?.value
        try require(agent.prompt == "核对订单退款" && agent.expanded && agent.target == nil && !agent.canSend,
                    "原对话失效后，提前输入的草稿丢失或自动选中了其他目标")
        agent.reset()

        // Archive the displayed conversation before HUD takeover. The replacement must stay unselected.
        try sample.database(".codex/state_5.sqlite", """
            UPDATE threads SET archived=1 WHERE id='\(sample.codex)';
            INSERT INTO threads(id,title) VALUES('other','修复订单筛选');
            """)
        agent.floating = true
        agent.manual(preferred: target)
        await agent.locating?.value
        let hud = AgentHudPanel(agent)
        agent.panel = hud
        defer { hud.hide() }
        Capture.isolatePointer(in: hud)
        hud.orderBack(nil)
        try await waitForControl(hud, "agent-list") { Capture.frame(hud, "agent-reselect") != nil }
        try require(agent.target == nil && agent.expanded && agent.highlighted == nil && !agent.canSend,
                    "已失效的对话被自动改投到了别的目标")
        agent.edited("继续处理这份草稿")
        try require(!agent.canSend && agent.target == nil, "编辑草稿自动恢复了失效目标")
        guard let index = agent.candidates.firstIndex(where: { $0.conversationId == "other" }) else {
            throw Problem("缺少可供重新选择的会话")
        }
        try await Capture.click(hud, "agent-candidate-\(index)")
        try require(agent.target?.conversationId == "other" && agent.canSend && agent.prompt == "继续处理这份草稿",
                    "明确改选后没有恢复发送或草稿丢失")
        print("PASS Idle feed · empty starters, snapshot fallback, pre-load draft and HUD stale-target reselection")
    }
}
