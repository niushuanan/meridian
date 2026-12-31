import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    private func checkPairs(_ cards: [AgentIdleFeed.Card]) throws {
        try require(!cards.isEmpty && cards.allSatisfy {
            !$0.client.rawValue.isEmpty && !$0.folder.isEmpty && !$0.destination.isEmpty &&
                $0.prompt.count >= 6 && $0.destination != $0.prompt
        }, "待机路由或口述为空、过短，或上下两行复读")
    }

    private func checkIdleDocuments(_ sample: ContextFixture) async throws {
        let notes = sample.profile.appending(path: "Notes")
        let files = FileManager.default
        try files.createDirectory(at: notes, withIntermediateDirectories: true)
        var config = Scenes.legacyConfig
        config.workspaces = [WorkspaceEntry(id: "notes", path: "~/Notes"),
                             WorkspaceEntry(id: "closed", path: "~/Notes/Closed", enabled: false)]
        let local = AgentIdleFeed(scope: .init(), config: config, profile: sample.profile)
        let empty = await local.load([])
        try checkPairs(empty)
        try require(empty.count == 5 && empty.map(\.prompt).sorted() == local.fallback.map(\.prompt).sorted() &&
                    empty.allSatisfy { $0.target == nil && $0.folder == "Notes" && $0.destination.hasPrefix("新对话 · ") } &&
                    empty.contains { $0.client == .codex } && empty.contains { $0.client == .antigravity },
                    "空目录没有轮换可用客户端和五条内置口述")
        let blank = AgentIdleFeed(scope: .init(), config: .init(), profile: nil).fallback
        try checkPairs(blank)
        try require(blank.allSatisfy { $0.folder == "Meridian" && $0.target == nil }, "没有目录时待机路由缺少默认项目")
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
        let scoped = AgentIdleFeed(scope: scope, config: Scenes.legacyConfig, profile: sample.profile)
        for (feed, client) in [(local, WorkClient.antigravity), (scoped, .codex)] {
            let target = RouterCandidate(client: client, folderPath: notes.path, projectId: "notes")
            let documents = await feed.load([
                RouterCandidate(client: client, folderPath: sample.folder.appending(path: "Notes").path),
                RouterCandidate(client: client == .codex ? .antigravity : .codex, folderPath: notes.path),
                target
            ])
            try checkPairs(documents)
            let text = documents.map(\.prompt).joined()
            try require(documents.allSatisfy {
                $0.client == client && $0.folder == "Notes" && $0.destination == "新对话" && $0.target == target
            }, "文档卡未绑定正确客户端和完整目录的新对话")
            try require(documents.count == 3 && text.contains("登录验收清单") && text.contains("部署流程") &&
                        text.contains("订单管理") && !text.contains("正文") && !text.contains("Private"),
                        "待机口述越过目录、凭据或链接边界，或遗漏可见文档")
        }
    }

    func testIdleFeed(_ work: URL) async throws {
        let sample = ContextFixture()
        defer { try? FileManager.default.removeItem(at: sample.profile) }
        try sample.prepare()
        try await checkIdleDocuments(sample)
        let longTitle = "修复扫码重连后订单丢失并保留原来的筛选条件"
        try sample.database(".codex/state_5.sqlite", "UPDATE threads SET title='\(longTitle)' WHERE id='\(sample.codex)'")
        var config = Scenes.legacyConfig
        config.monitor = MonitorConfig()
        config.workspaces = [.init(id: "orders", path: sample.folder.path, agentAliases: ["codex": ""])]
        let store = ConfigStore(profile: sample.profile)
        try store.save(config)
        let snapshot = await ContextSnapshot.capture(profile: sample.profile)
        let source = AgentIdleFeed(scope: snapshot.scope, config: config, profile: sample.profile)
        let items = await source.load(snapshot.candidates)
        try checkPairs(items)
        guard let first = items.first, let target = first.target else { throw Problem("缺少本地对话") }
        try require(target.conversationId == sample.codex && first.client == .codex && first.folder == sample.folder.lastPathComponent &&
                    target.lastUserQuestion == longTitle && first.destination == String(longTitle.prefix(14)) &&
                    !first.prompt.hasPrefix(first.destination), "长标题截断后，口述仍在复读同一条会话标题")
        guard let fresh = snapshot.candidates.first(where: { $0.isNew && $0.client == .codex && $0.folderPath == sample.folder.path })
        else { throw Problem("缺少同目录的新对话候选") }
        try require(items.count > 1 && items.dropFirst().allSatisfy { $0.target == fresh } &&
                    snapshot.fallback(for: "").first == target, "有历史会话时补入的新对话卡未绑定真实候选")
        let sensitive = RouterCandidate(client: .codex, folderPath: sample.folder.path, conversationId: "private",
                                       lastUserQuestion: "检查 ~/Private/orders、/Volumes/Disk/private.txt，保留草稿 password=fixture-only",
                                       topic: "修复扫码重连 ~/Private/orders")
        guard let safe = source.conversations([sensitive]).first else { throw Problem("缺少脱敏后的会话") }
        let visible = safe.folder + safe.destination + safe.prompt
        try require(safe.destination.contains("修复扫码重连") && safe.prompt.contains("保留草稿") &&
                    !visible.contains("Private") && !visible.contains("Volumes") && !visible.contains("private.txt") &&
                    visible.contains("〔已隐藏〕") && !visible.contains("fixture-only"), "本地会话来源或脱敏错误")
        let short = RouterCandidate(client: .codex, folderPath: sample.folder.path, conversationId: "other",
                                    lastUserQuestion: "继续", title: "修复订单筛选")
        let disabled = RouterCandidate(client: .antigravity, folderPath: sample.folder.path, conversationId: "off",
                                       lastUserQuestion: "已停用的项目会话")
        let followUp = source.conversations([short, disabled, short])
        try checkPairs(followUp)
        try require(followUp.count == 1 && followUp.first?.target == short && followUp.first?.destination == short.title,
                    "短句回退、同目录分端启用或去重错误")
        let question = RouterCandidate(client: .codex, folderPath: sample.folder.path, conversationId: "question",
                                       lastUserQuestion: "筛选条件别丢", title: "订单列表回退后丢失筛选条件", topic: "筛选")
        var repeated = RouterCandidate(client: .codex, folderPath: sample.folder.path, conversationId: "summary",
                                       lastUserQuestion: "核对订单 password=first", title: "原订单问题",
                                       topic: "核对订单 password=second")
        repeated.summary = ConversationSummary(originAnchor: "检查订单", milestones: [],
                                               currentFocus: "检查重新登录后的订单列表", keywords: [])
        let pairs = source.conversations([question, repeated])
        try checkPairs(pairs)
        try require(pairs.first { $0.target == question }?.prompt == question.lastUserQuestion &&
                    pairs.first { $0.target == repeated }?.prompt == repeated.summaryText &&
                    pairs.first { $0.target == repeated }?.destination == "核对订单 〔已隐藏〕",
                    "没有优先使用六字问题，或脱敏后复读标题时没有改用摘要")
        let model = Workspace(profile: sample.profile, root: store.root, actions: Scenes.inertConversations)
        model.navigate(.agent)
        let controller = DashboardWindow(model, size: DashboardWindow.compact)
        let window = showIdleWindow(controller)
        defer { window.close(); model.stop() }
        guard let root = window.contentView?.superview else { throw Problem("缺少会话窗口") }
        try await waitForControl(window, "agent-idle-conversation", timeout: .seconds(4))
        try await Task.sleep(for: .milliseconds(420))
        let layout = try Capture.agentLayout(window, idle: true)
        try Capture.save(root, work, "agent-idle-conversation-compact")
        try await Capture.click(window, "agent-idle-route")
        let agent = model.agent
        await agent.locating?.value
        try require(Capture.agentLayout(window, idle: false) == layout && agent.stage == .composing && agent.prompt.isEmpty &&
                    agent.target?.conversationId == sample.codex && agent.pinned && agent.editor != nil &&
                    window.firstResponder === agent.editor && !agent.canSend && agent.shipment == nil,
                    "点击路由后外框移位、目标未锁定或口述混入了草稿")
        try Capture.save(root, work, "agent-idle-pinned-compact")
        agent.reset()
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            try await waitForControl(window, "agent-idle-new", timeout: .seconds(5))
            try await Capture.click(window, "agent-idle-new")
            await agent.locating?.value
            try require(agent.target == fresh && agent.pinned && agent.prompt.isEmpty && !agent.canSend &&
                        agent.candidates.contains(target), "点选新对话时误选了同目录的旧会话")
            guard let editor = agent.editor else { throw Problem("新对话没有打开编辑器") }
            editor.insertText("继续", replacementRange: editor.selectedRange())
            try require(agent.target == fresh && agent.prompt == "继续" && agent.canSend && agent.shipment == nil,
                        "输入短句后偏离了选中的新对话")
            agent.reset()
        }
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
        try await waitForControl(window, "agent-idle-new")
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
        guard let editor = agent.editor else { throw Problem("缺少会话草稿窗口") }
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
        print("PASS Idle capsules · long titles, redaction, document routes, new vs existing conversations, refresh and reselection")
    }
}
