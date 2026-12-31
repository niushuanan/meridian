import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    private func checkIdleDocuments(_ sample: ContextFixture) async throws {
        let notes = sample.profile.appending(path: "Notes")
        let files = FileManager.default
        try files.createDirectory(at: notes, withIntermediateDirectories: true)
        let spaces = [WorkspaceEntry(id: "notes", path: "~/Notes"),
                      WorkspaceEntry(id: "closed", path: "~/Notes/Closed", enabled: false)]
        let local = AgentIdleFeed(scope: .init(), workspaces: spaces, profile: sample.profile)
        let empty = await local.load([])
        try require(empty.count > 1 && empty.map(\.text).sorted() == local.fallback.map(\.text).sorted(),
                    "空目录没有回退到内置对话")
        try Data("# 登录验收清单 ~/Private/notes.md\n不应读取正文".utf8).write(to: notes.appending(path: "README.md"))
        try Data("普通正文".utf8).write(to: notes.appending(path: "部署流程.txt"))
        try Data("# 隐藏文件".utf8).write(to: notes.appending(path: ".private.md"))
        let folder = notes.appending(path: "订单管理")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("# 嵌套内容".utf8).write(to: folder.appending(path: "detail.md"))
        for name in ["node_modules", "dist", "Closed"] {
            try files.createDirectory(at: notes.appending(path: name), withIntermediateDirectories: true)
        }
        for name in ["secret.txt", "credentials.md"] {
            try Data("# 不应显示".utf8).write(to: notes.appending(path: name))
        }
        try files.createSymbolicLink(at: notes.appending(path: "link.md"), withDestinationURL: notes.appending(path: "secret.txt"))
        let scope = RouterScope(folders: [.init(.codex, path: notes.path),
                                          .init(.codex, path: notes.appending(path: "Closed").path, enabled: false)])
        for feed in [local, AgentIdleFeed(scope: scope, workspaces: [], profile: sample.profile)] {
            let documents = await feed.load([])
            let text = documents.map(\.text).joined()
            try require(documents.count == 3 && text.contains("登录验收清单") && text.contains("部署流程") &&
                        text.contains("订单管理") && !text.contains("正文") && !text.contains("Private"),
                        "待机卡片越过目录、凭据或链接边界，或遗漏可见文档")
        }
    }

    func testIdleFeed(_ work: URL) async throws {
        let sample = ContextFixture()
        defer { try? FileManager.default.removeItem(at: sample.profile) }
        try sample.prepare()
        try await checkIdleDocuments(sample)
        try sample.database(".codex/state_5.sqlite", """
            UPDATE threads SET title='修复扫码重连后丢失的订单 ~/Private/orders、/Volumes/Disk/private.txt，保留草稿 password=fixture-only' WHERE id='\(sample.codex)';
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
        try require(target.conversationId == sample.codex && first.text.contains("修复扫码重连") && first.text.contains("保留草稿") &&
                    !first.text.contains("Private") && !first.text.contains("Volumes") && !first.text.contains("private.txt") &&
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
        agent.reset()
        agent.snapshot = Task { ContextSnapshot(candidates: [short], profile: sample.profile) }
        agent.manual(preferred: target)
        agent.edited("核对订单退款")
        await agent.locating?.value
        try require(agent.prompt == "核对订单退款" && agent.expanded && agent.target == nil && !agent.canSend,
                    "原对话失效后，提前输入的草稿丢失或自动选中了其他目标")
        agent.reset()
        try await waitForControl(window, "agent-idle-conversation")
        model.navigate(.token)
        try await Capture.settle(window)
        try sample.database(".codex/state_5.sqlite", "UPDATE threads SET archived=1 WHERE id='\(sample.codex)'")
        model.navigate(.agent)
        try await waitForControl(window, "agent-idle-card") { Capture.frame(window, "agent-idle-conversation") == nil }
        model.navigate(.token)
        try await Capture.settle(window)
        try sample.database(".codex/state_5.sqlite", "UPDATE threads SET archived=0 WHERE id='\(sample.codex)'")
        model.navigate(.agent)
        try await waitForControl(window, "agent-idle-conversation")

        // Archive the displayed conversation before the click. The replacement must stay unselected.
        try sample.database(".codex/state_5.sqlite", """
            UPDATE threads SET archived=1 WHERE id='\(sample.codex)';
            INSERT INTO threads(id,title) VALUES('other','修复订单筛选');
            """)
        try await Capture.click(window, "agent-idle-card")
        await agent.locating?.value
        try await waitForControl(window, "agent-list") { Capture.frame(window, "agent-reselect") != nil }
        try require(agent.target == nil && agent.expanded && agent.highlighted == nil && !agent.canSend,
                    "已失效的对话被自动改投到了别的目标")
        guard let root = window.contentView?.superview, let editor = agent.editor else { throw Problem("缺少会话草稿窗口") }
        try await Capture.settle(window)
        try Capture.save(root, work, "agent-idle-reselect-compact")
        NSApp.sendEvent(key("\r", code: 36, cmd: false, window))
        try require(agent.target == nil && !agent.sending, "未选中候选时回车改投了其他对话")
        NSApp.sendEvent(key("\u{1B}", code: 53, cmd: false, window))
        editor.insertText("继续处理这份草稿", replacementRange: editor.selectedRange())
        NSApp.sendEvent(key("\r", code: 36, cmd: false, window))
        try require(!agent.expanded && agent.target == nil && agent.locating == nil && !agent.canSend &&
                    agent.shipment == nil, "收起列表后编辑草稿自动恢复了发送目标")
        try await Capture.click(window, "agent-route")
        guard let index = agent.candidates.firstIndex(where: { $0.conversationId == "other" }) else {
            throw Problem("缺少可供重新选择的会话")
        }
        try await Capture.click(window, "agent-candidate-\(index)")
        try require(agent.target?.conversationId == "other" && agent.canSend && agent.prompt == "继续处理这份草稿",
                    "明确改选后没有恢复发送或草稿丢失")
        try Capture.save(root, work, "agent-idle-selected-compact")
        print("PASS Idle cards · safe workspace entries, redaction, re-entry refresh, stale target and explicit reselection")
    }
}
