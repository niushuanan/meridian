#if !RELEASE_BUNDLE
import AppKit
import Instrument
import WorkbenchCore

extension Scenes {
    static func sampleScope() -> RouterOverview {
        var folders = [RouterScope.Folder]()
        var counts = [String: Int]()
        var latest = [String: Date]()
        let projects = [("Meridian", "桌面工作台", 12, 0), ("Storefront", "商品与库存管理", 16, 3),
                        ("考试平台", "教务考试端与题库系统", 8, 14), ("研发工具", "研发效能与工具链", 5, 28),
                        ("历史项目", "已归档", 0, 0), ("设计试验", "", 0, 0)]
        for client in legacyConfig.routeAgents.map(\.client) {
            for (name, alias, count, minutes) in projects {
                let folder = RouterScope.Folder(client, path: "~/Projects/" + name,
                    alias: client == .codex && name == "Meridian" ? "桌面端验证" : alias, enabled: count > 0)
                folders.append(folder)
                if count > 0 {
                    counts[folder.id] = count
                    latest[folder.id] = Date().addingTimeInterval(-Double(minutes * 60))
                }
            }
        }
        return RouterOverview(scope: RouterScope(folders: folders), counts: counts, latest: latest)
    }

    static var destinations: [RouterCandidate] {
        [
            RouterCandidate(client: .antigravity, folderPath: "/Preview/Meridian", projectId: "sample",
                            conversationId: "board", lastUserQuestion: "继续",
                            updatedAt: Date().addingTimeInterval(-720), title: "监控看板 · 调整每日简报卡片间距", topic: "简报卡片间距调整"),
            RouterCandidate(client: .codex, folderPath: "/Preview/Workspace", conversationId: "editor",
                            lastUserQuestion: "好", updatedAt: Date().addingTimeInterval(-1680),
                            title: "对话编辑器 · 修复长代码块的滚动回弹", topic: "长代码块滚动回弹"),
            RouterCandidate(client: .antigravity, folderPath: "/Preview/Meridian", projectId: "sample", topic: "监控看板每日简报")
        ]
    }

    static func composed(_ agent: AgentState) {
        agent.stage = .composing
        agent.pose = .readyToConfirm
        agent.poster = 0.4
        agent.candidates = destinations
        agent.routeBusy = false
        agent.promptBusy = false
        agent.prompt = "把监控看板每日简报卡片的内部间距从 14pt 收紧到 10pt，保持 0.5pt 冷灰细线和白底风格不变。请参考附图。"
    }

    static let receipt = DispatchReceipt(client: .antigravity, folderName: "Meridian", conversationID: "board",
                                         projectID: "sample", mode: "new", taskID: "work-0")
}

extension Capture {
    static func superadminLayout(_ window: NSWindow, dockOpen: Bool = true) throws -> (dock: CGRect?, chat: CGRect, composer: CGRect) {
        guard let chat = frame(window, "superadmin-chat"), let composer = frame(window, "superadmin-composer") else {
            throw Problem("找不到主对话画布或纯白输入区")
        }
        let dock = frame(window, "delivery-dock")
        if dockOpen {
            guard let dock else { throw Problem("左侧交付栏未默认展开") }
            let contentWidth = window.frame.width - Theme.sidebarWidth
            let expectedDock = AgentPageView.dockWidth(for: contentWidth)
            try require(abs(dock.width - expectedDock) <= 1 && dock.minX >= Theme.sidebarWidth - 1 &&
                        chat.minX >= dock.maxX - 1 && composer.minX >= dock.maxX - 1 &&
                        composer.maxX <= window.frame.width + 1 && composer.maxY <= window.frame.height + 1,
                        "主对话与左侧交付栏几何异常 dock=\(dock) chat=\(chat) composer=\(composer)")
        } else {
            try require(dock == nil && chat.minX <= Theme.sidebarWidth + 1 &&
                        composer.maxX <= window.frame.width + 1, "收起交付栏后对话画布未回收宽度")
        }
        return (dock, chat, composer)
    }

    // Freeze just the animation time. Each image comes from a mounted native view at its actual display size.
    static func agent(_ directory: URL) async throws {
        let model = Scenes.make()
        let agent = model.agent
        let coordinator = model.coordinator
        model.navigate(.agent)
        agent.poster = 3.8
        agent.routing.overview = Scenes.sampleScope()
        let controller = DashboardWindow(model)
        let window = controller.window
        controller.show(activate: false)
        isolatePointer(in: window)
        defer { window.close() }
        guard let root = window.contentView?.superview else { throw Problem("主窗尚未显示") }
        func shot(_ name: String) async throws {
            try await settle(window)
            try save(root, directory, "agent-" + name)
        }

        try await shot("home")
        let home = try superadminLayout(window, dockOpen: true)
        try require(frame(window, "page-\(Page.pipeline.rawValue)") == nil, "左上侧栏仍保留交付流水线入口")

        try await click(window, "agent-preferences")
        try await Task.sleep(for: .milliseconds(320))
        try await settle(window)
        try require(coordinator.preferencesOpen && frame(window, "preferences-tray") != nil, "未展开偏好与约束面板")
        try await shot("preferences")
        try await click(window, "agent-preferences")
        try await Task.sleep(for: .milliseconds(280))
        try await settle(window)
        try require(!coordinator.preferencesOpen, "未收起偏好与约束面板")

        try await click(window, "dock-task-work-0")
        try await settle(window)
        guard let drawer = frame(window, "decision-drawer"), let dock = home.dock else {
            throw Problem("点击左侧交付栏任务未展开右侧详情抽屉")
        }
        try require(drawer.minX >= dock.maxX - 1 && frame(window, "delivery-dock") != nil, "详情抽屉遮挡了左侧交付栏")
        try await shot("drawer")
        try await click(window, "关闭任务详情")
        try require(model.delivery.inspected == nil, "未能关闭详情抽屉")

        try flush()
        let picture = directory.appending(path: "agent-home.png")
        let files = [
            RouterAttachment(url: picture, name: "界面参考.png", mimeType: "image/png", bytes: 0),
            RouterAttachment(url: directory.appending(path: "排版说明.pdf"), name: "排版说明.pdf",
                             mimeType: "application/pdf", bytes: 24576)
        ]
        try await click(window, "dock-quote-work-0")
        try require(coordinator.quoted?.taskID == "work-0" && frame(window, "composer-quote") != nil, "引用任务到对话失败")
        coordinator.attachments = files
        coordinator.draft = "保持无边框白底输入区，确认左侧交付栏与右侧抽屉在窄窗下都不裁切。"
        try await Task.sleep(for: .milliseconds(160))
        try await shot("reply")
        coordinator.clearQuote()
        coordinator.attachments = []
        coordinator.draft = ""

        try await click(window, "agent-scope")
        try require(agent.routing.presented, "未打开路由范围")
        try await shot("scope")
        try require(frame(window, "scope-add") != nil && frame(window, "scope-available") != nil,
                    "路由浮层缺少添加目录入口或可用目录")
        try await click(window, "scope-edit-0")
        try require(agent.routing.editing != nil, "项目备注不能编辑")
        try await shot("scope-edit")
        guard let editor = window.firstResponder as? NSTextView else { throw Problem("项目备注没有获得输入焦点") }
        editor.selectAll(nil)
        editor.insertText("工作台验收", replacementRange: editor.selectedRange())
        try await settle(window)
        try require(agent.routing.draft == "工作台验收", "项目备注没有接收输入")
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await settle(window)
        try require(agent.routing.overview.scope.folders.first?.alias == "工作台验收", "回车后项目备注没有保存")
        try await settle(window)
        try await click(window, "scope-toggle-0")
        try require(agent.routing.overview.scope.folders.first?.enabled == false, "路由目录没有停用")
        try await click(window, "scope-toggle-0")
        try require(agent.routing.overview.scope.folders.first?.enabled == true, "路由目录不能重新启用")
        try await click(window, "Codex")
        try require(agent.routing.client == .codex, "两端路由范围切换失败")
        try require(agent.routing.overview.scope.folders.first(where: { $0.client == .codex })?.alias == "桌面端验证",
                    "另一端的同名目录被改写")
        window.setContentSize(DashboardWindow.compact)
        try await shot("scope-compact")
        guard let bounds = frame(window, "scope-panel") else { throw Problem("找不到路由范围弹窗") }
        try require(bounds.minY >= Theme.headerHeight && bounds.maxY < window.frame.height &&
                    abs(bounds.midX - (window.frame.width + Theme.sidebarWidth) / 2) < 1,
                    "路由范围没有居中覆盖主画布")
        try await click(window, x: Theme.sidebarWidth + 28, y: 120)
        try require(!agent.routing.presented, "点击弹窗外部未关闭路由范围")
        _ = try superadminLayout(window, dockOpen: true)
        try require(frame(window, "agent-more") != nil, "紧凑顶栏缺少更多操作入口")
        try await shot("home-compact")

        window.setContentSize(DashboardWindow.standard)
        try await settle(window)
        agent.floating = false
        agent.stage = .listening
        agent.poster = 0.86
        agent.rms = 0.71
        agent.recordingSeconds = 1.6
        try await shot("listening")
        try require(frame(window, "composer-listening") != nil, "纯白输入区未切到内联语音聆听态")
        agent.stage = .idle
        agent.recordingSeconds = 0

        try await click(window, "sidebar-tour-replay")
        try await shot("info")
        try await click(window, x: 300, y: 100)
        try require(SelectSurface.current(in: window) == nil, "未关闭侧栏信息菜单")

        try await click(window, "agent-dock-toggle")
        try require(!coordinator.dockOpen, "未能收起左侧交付栏")
        try await shot("dock-collapsed")
        _ = try superadminLayout(window, dockOpen: false)
        try await click(window, "agent-dock-toggle")
        try require(coordinator.dockOpen, "未能重新展开左侧交付栏")

        // Floating desktop AgentHudPanel quick-routing captures remain 100% intact.
        agent.floating = true
        agent.stage = .listening
        agent.poster = 0.86
        agent.pose = .listening
        agent.rms = 0.74
        let panel = AgentHudPanel(agent)
        agent.panel = panel
        panel.show()
        defer { agent.stop() }
        guard let host = panel.contentView else { throw Problem("悬浮窗未加载") }
        try require(!panel.isKeyWindow && !panel.isMainWindow, "聆听时不应切走键盘焦点")
        isolatePointer(in: panel)
        func hud(_ name: String) async throws {
            try await settle(panel)
            try save(host, directory, "hud-" + name)
        }
        try await hud("listening")
        try require(!panel.containsSurface(.init(x: 12, y: 30)) && panel.containsSurface(.init(x: 300, y: 417)),
                    "悬浮窗未区分胶囊和透明区")
        agent.stage = .composing
        agent.pose = .thinking
        agent.recordingSeconds = 4.2
        agent.routeBusy = true
        agent.promptBusy = true
        try await hud("locating")
        let routeFrame = frame(panel, "agent-route")
        try require(agent.awaitingText && frame(panel, "agent-editor") == nil, "录音等待时显示了转写草稿")
        agent.candidates = [RouterCandidate(client: .antigravity, folderPath: "/Preview/Meridian",
            conversationId: "routing", lastUserQuestion: "继续", title: "语音路由 · 项目范围与增量摘要")]
        agent.routeBusy = true
        agent.streaming = true
        agent.prompt = "在桌面端加入「路由范围」，让两个客户端分别选择项目目录，并且每 5 分钟更新对话摘要"
        try await hud("streaming")
        try require(routeFrame != nil && frame(panel, "agent-route") == routeFrame &&
                    frame(panel, "agent-editor") != nil, "首字出现时弹窗移位或编辑区未就位")
        agent.streaming = false
        agent.promptBusy = false
        agent.prompt = "让 Antigravity 和 Codex 分别选择项目目录，每 5 分钟只更新有新问答的对话摘要。"
        try await hud("rerouting")
        try require(frame(panel, "agent-route") == routeFrame && agent.target?.conversationId == "routing",
                    "复核时不应清空或移动原候选")
        Scenes.composed(agent)
        let prompt = agent.prompt
        agent.prompt = "把监控看板每日简报卡片的内部间距从 14pt 收紧到 10pt。"
        try await hud("plain")
        let upper = CGPoint(x: 50, y: host.bounds.height - 42)
        let lower = CGPoint(x: 50, y: host.bounds.height - 98)
        try require(panel.containsSurface(upper) && !panel.containsSurface(lower), "无附件时精灵点击区偏移")
        agent.prompt = prompt
        agent.attachments = files
        try await hud("confirm")
        try require(!panel.containsSurface(upper) && panel.containsSurface(lower), "添加附件后精灵点击区没有跟随")
        agent.showCandidates()
        agent.highlighted = 1
        try await hud("top3")
        agent.select(2)
        agent.pending = .unknown(.antigravity, request: UUID(), conversation: "")
        agent.issue = agent.pending?.localizedDescription ?? ""
        agent.pose = .readyToConfirm
        try require(!agent.canSend && !agent.retry, "未确认回执不应开放重发")
        try await hud("unconfirmed")
        agent.pending = nil
        agent.select(1)
        agent.prompt = "修复长代码块输出时的滚动回弹。请按附件中的排版说明检查。"
        agent.delivered(DispatchReceipt(client: .codex, folderName: "Workspace", conversationID: "editor",
                                        projectID: "", mode: "desktop_queue", taskID: "work-0", queued: true))
        try require(agent.stage == .dispatched && !agent.canSend, "已排队的消息不应重复派发")
        try await hud("queued")
    }
}
#endif
