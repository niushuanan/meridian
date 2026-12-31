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
    static func agentLayout(_ window: NSWindow, idle: Bool) throws -> (hero: CGRect, route: CGRect, prompt: CGRect) {
        let prefix = idle ? "agent-idle-" : "agent-"
        guard let hero = frame(window, "agent-hero"), let route = frame(window, prefix + "route"),
              let prompt = frame(window, prefix + "prompt") else { throw Problem("找不到精灵或双胶囊") }
        if idle {
            try require(frame(window, "agent-idle-card") == route.union(prompt) &&
                        route.height == 42 && prompt.height == 96 && prompt.minY == route.maxY + 10 &&
                        prompt.minX == route.minX && prompt.width == route.width,
                        "待机双胶囊的外框或间距有误 \(route) \(prompt)")
        } else {
            try require(frame(window, "agent-idle-card") == nil, "待机胶囊遮挡了编辑器")
        }
        return (hero, route, prompt)
    }

    // Freeze just the animation time. Each image comes from a mounted native view at its actual display size.
    static func agent(_ directory: URL) async throws {
        let model = Scenes.make()
        let agent = model.agent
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
        func checkStage(_ control: String? = nil) throws {
            guard let hero = frame(window, "agent-hero") else { throw Problem("找不到精灵") }
            let page = window.frame.width - Theme.sidebarWidth
            let gap: CGFloat = page < 820 ? 20 : 28
            let width: CGFloat = page < 820 ? 448 : 480
            let expectedX = Theme.sidebarWidth + (page - gap - width) / 2
            let expectedY = Theme.headerHeight + (window.frame.height - Theme.headerHeight) * 0.46
            try require(hero.size == CGSize(width: 252, height: 252) && abs(hero.midY - expectedY) < 1,
                        "精灵尺寸或垂直基线发生变化")
            try require(hero.midX == expectedX && hero.minX >= Theme.sidebarWidth,
                        "精灵偏离左锚点 \(expectedX)，实际为 \(hero.midX)")
            guard let control else { return }
            guard let panel = frame(window, control) else { throw Problem("找不到精灵右侧面板") }
            let pulse = control == "agent-listening"
            let idle = control == "agent-idle-card"
            let y = pulse ? panel.midY : panel.minY + 96
            try require(panel.minX == expectedX + 120 + gap && panel.width == (pulse ? 162 : width) &&
                        abs(y - hero.midY) < 1 && !hero.intersects(panel) && panel.maxX <= window.frame.width &&
                        panel.minY >= Theme.headerHeight && panel.maxY <= window.frame.height,
                        "\(control) 偏离锚点或超出窗口 \(panel)")
            if !idle { try require(frame(window, "agent-idle-card") == nil, "待机胶囊遮挡了对话") }
        }
        try await shot("home")
        try checkStage("agent-idle-card")
        let standard = try agentLayout(window, idle: true)
        try await click(window, "agent-scope")
        try require(agent.routing.presented, "未打开路由范围")
        try await shot("scope")
        try checkStage()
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
        try checkStage()
        guard let bounds = frame(window, "scope-panel") else { throw Problem("找不到路由范围弹窗") }
        try require(bounds.minY >= Theme.headerHeight && bounds.maxY < window.frame.height &&
                    abs(bounds.midX - (window.frame.width + Theme.sidebarWidth) / 2) < 1,
                    "路由范围没有居中覆盖精灵")
        try await click(window, x: Theme.sidebarWidth + 28, y: 120)
        try require(!agent.routing.presented, "点击弹窗外部未关闭路由范围")
        try checkStage("agent-idle-card")
        let compact = try agentLayout(window, idle: true)
        window.setContentSize(DashboardWindow.standard)
        try await settle(window)
        try await click(window, "agent-hero")
        try require(agent.stage == .listening && !agent.floating, "点击精灵未在主窗开始聆听")
        agent.poster = 0.86
        agent.rms = 0.71
        try await shot("listening")
        try checkStage("agent-listening")
        window.setContentSize(DashboardWindow.compact)
        try await settle(window)
        try checkStage("agent-listening")
        window.setContentSize(DashboardWindow.standard)
        Scenes.composed(agent)
        try await shot("commander")
        try checkStage("agent-route")
        try require(frame(window, "agent-route") == standard.route, "标准窗口待机和编辑态的路由位置不一致")
        try await click(window, "sidebar-tour-replay")
        try await shot("info")
        try await click(window, x: 300, y: 100)
        try require(SelectSurface.current(in: window) == nil, "未关闭侧栏信息菜单")
        let picture = directory.appending(path: "agent-home.png")
        let files = [
            RouterAttachment(url: picture, name: "界面参考.png", mimeType: "image/png", bytes: 0),
            RouterAttachment(url: directory.appending(path: "排版说明.pdf"), name: "排版说明.pdf",
                             mimeType: "application/pdf", bytes: 24576)
        ]
        agent.attachments = files
        try await shot("confirm")
        try checkStage("agent-route")
        try await click(window, "agent-route")
        try require(agent.expanded, "主窗没有展开候选")
        agent.highlighted = 1
        try await shot("top3")
        try await click(window, "agent-candidate-2")
        try require(agent.target?.isNew == true && !agent.expanded, "候选无法切换到新对话")
        window.setContentSize(DashboardWindow.compact)
        try await shot("confirm-compact")
        try checkStage("agent-route")
        try require(frame(window, "agent-route") == compact.route, "小窗口待机和编辑态的路由位置不一致")
        window.setContentSize(DashboardWindow.standard)
        agent.flight.receipt = Scenes.receipt
        agent.stage = .dispatched
        agent.pose = .dispatching
        agent.flight.start = Date()
        agent.poster = 0.22
        try await shot("dispatch")
        try checkStage()
        agent.poster = 0.42
        try await shot("flight")
        window.setContentSize(DashboardWindow.compact)
        try await settle(window)
        try checkStage()
        agent.flight.start = nil
        agent.reset()
        agent.poster = 3.8
        try await settle(window)
        try checkStage("agent-idle-card")
        window.setContentSize(DashboardWindow.standard)
        var dispatch = WorkUpdate()
        dispatch.title = "调整每日简报卡片间距"
        dispatch.client = .antigravity
        dispatch.project = Scenes.receipt.folderName
        dispatch.id = "preview"
        let first = try dispatch.event(after: [], at: Scenes.now)
        model.delivery.data = FactorySnapshot(model.delivery.data.tasks.map(\.events) + [[first]])
        agent.flight.landing = true
        agent.flight.arrived = true
        try await shot("delivered")
        try checkStage("agent-idle-card")
        agent.flight.clear()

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
