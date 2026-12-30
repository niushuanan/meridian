import AppKit
import Instrument
import WorkbenchCore

extension Scenes {
    static var destinations: [RouterCandidate] {
        [
            RouterCandidate(client: .antigravity, folderPath: "/Preview/Meridian", projectId: "sample",
                            conversationId: "board", lastUserQuestion: "把监控画板的每日简报卡片间距调紧凑",
                            updatedAt: Date().addingTimeInterval(-720), topic: "简报卡片间距调整"),
            RouterCandidate(client: .codex, folderPath: "/Preview/Workspace", conversationId: "editor",
                            lastUserQuestion: "修复对话流式输出时长代码块的滚动回弹",
                            updatedAt: Date().addingTimeInterval(-1680), topic: "长代码块滚动回弹"),
            RouterCandidate(client: .antigravity, folderPath: "/Preview/Meridian", projectId: "sample", topic: "监控画板每日简报")
        ]
    }

    static func composed(_ agent: AgentState) {
        agent.stage = .composing
        agent.pose = .readyToConfirm
        agent.poster = 0.4
        agent.candidates = destinations
        agent.routeBusy = false
        agent.promptBusy = false
        agent.prompt = "把监控画板每日简报卡片的内部间距从 14pt 收紧到 10pt，保持 0.5pt 冷灰细线和白底风格不变。请参考附图。"
    }

    static let receipt = DispatchReceipt(client: .antigravity, folderName: "Meridian", conversationID: "board",
                                         projectID: "sample", mode: "new", taskID: "work-0")
}

extension Capture {
    // Freeze just the animation time. Each image comes from a mounted native view at its actual display size.
    static func agent(_ directory: URL) async throws {
        let model = Scenes.make()
        let agent = model.agent
        model.navigate(.agent)
        agent.poster = 3.8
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
        try await click(window, "agent-hero")
        try require(agent.stage == .listening && !agent.floating, "点击精灵未在主窗开始聆听")
        agent.poster = 0.86
        agent.rms = 0.71
        try await shot("listening")
        Scenes.composed(agent)
        let picture = directory.appending(path: "agent-home.png")
        let files = [
            RouterAttachment(url: picture, name: "界面参考.png", mimeType: "image/png", bytes: 0),
            RouterAttachment(url: directory.appending(path: "排版说明.pdf"), name: "排版说明.pdf",
                             mimeType: "application/pdf", bytes: 24576)
        ]
        agent.attachments = files
        try await shot("confirm")
        try await click(window, "agent-route")
        try require(agent.expanded, "主窗没有展开候选")
        agent.highlighted = 1
        try await shot("top3")
        try await click(window, "agent-candidate-2")
        try require(agent.target?.isNew == true && !agent.expanded, "候选无法切换到新对话")
        window.setContentSize(DashboardWindow.compact)
        try await shot("confirm-compact")
        window.setContentSize(DashboardWindow.standard)
        agent.flight.receipt = Scenes.receipt
        agent.stage = .dispatched
        agent.pose = .dispatching
        agent.poster = 0.22
        try await shot("dispatch")
        guard let destination = frame(window, "page-\(Page.pipeline.rawValue)") else { throw Problem("缺少交付流水线入口") }
        let flight = agent.flight
        let mid = (window.frame.width + Theme.sidebarWidth) / 2
        try require(abs(flight.origin.x - mid) <= 1 && destination.contains(flight.pipeline),
                    "派发动画未对准胶囊或侧栏，起点 \(flight.origin)，终点 \(flight.pipeline)")
        agent.flight.start = Date()
        agent.flight.poster = 0.42
        try await shot("flight")
        agent.reset()
        agent.poster = 3.8
        agent.flight.start = nil
        var dispatch = WorkUpdate()
        dispatch.title = "调整每日简报卡片间距"
        dispatch.client = .antigravity
        dispatch.project = Scenes.receipt.folderName
        dispatch.id = "preview"
        let first = try dispatch.event(after: [], at: Scenes.now)
        model.delivery.data = FactorySnapshot(model.delivery.data.tasks.map(\.events) + [[first]])
        agent.flight.landing = true
        agent.flight.arrived = Date()
        try await shot("delivered")
        agent.flight.clear()

        agent.floating = true
        agent.stage = .listening
        agent.poster = 0.86
        agent.pose = .listening
        agent.rms = 0.74
        let panel = AgentHudPanel(agent)
        panel.show()
        defer { panel.hide() }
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
        agent.preview = "把每日简报卡片的间距调紧凑"
        agent.routeBusy = true
        agent.promptBusy = true
        try await hud("locating")
        Scenes.composed(agent)
        let prompt = agent.prompt
        agent.prompt = "把监控画板每日简报卡片的内部间距从 14pt 收紧到 10pt。"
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
