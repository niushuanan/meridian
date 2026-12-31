import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension OnboardingChecks {
    static func checkPlayback(_ tour: TourState, _ window: NSWindow, _ work: URL,
                              unchanged: () throws -> Void) async throws {
        guard let demo = tour.showcase, let root = window.contentView?.superview else {
            throw Problem("演示工作台未挂载")
        }
        demo.config.clipboard = .withUniqueName()
        defer { demo.config.clipboard.releaseGlobally() }
        try require(demo.sample && demo.config.store == nil && demo.commands.client == nil && demo.delivery.profile == nil &&
                    demo.board.ledger == nil && demo.agent.dispatcher == nil && demo.agent.router == nil &&
                    demo.agent.profile == nil, "演示连接了真实派发、账本或配置")

        func frame(_ id: String) throws -> CGRect {
            guard let rect = Capture.frame(window, id) else { throw Problem("演示中未显示 \(id)") }
            return rect
        }
        func click(_ id: String) async throws { try await Capture.click(window, id) }
        func card(_ index: Int) throws -> CGRect {
            let rect = try frame("tour-callout")
            let area = root.bounds
            try require(try frame("tour-shade") == area && rect.width == 560 && abs(area.midX - rect.midX) < 1 &&
                        abs(area.maxY - rect.maxY - 24) < 1 && area.contains(rect), "遮罩或导览浮窗位置不对 \(rect)")
            let page = "\(index + 1) / \(tour.stations.count)"
            for id in ["tour-title", "tour-body", "tour-close", "tour-back", "tour-skip", "tour-next", page] {
                try require(try rect.contains(frame(id)), "导览内容越界 \(id)")
            }
            let title = try frame("tour-title"), text = try frame("tour-body"), next = try frame("tour-next")
            let counter = try frame(page)
            try require(try title.height < 28 && title.maxX < counter.minX && title.maxY < text.minY &&
                        text.height >= 32 && text.height < 50 &&
                        text.maxY < next.minY && frame("tour-back").maxX < next.minX, "说明被截断或压住按钮 \(text)")
            let target = tour.stations[index]
            if target == .agent || target == .pipeline {
                let mark = try frame(target == .agent ? "tour-mark-×10" : "tour-mark-×100")
                try require(title.maxX < mark.minX && mark.maxX < counter.minX && abs(mark.midY - title.midY) < 1 &&
                            mark.maxY < text.minY, "手绘字标与标题、页码或说明重叠 \(mark)")
            }
            for id in ["tour-step-0", "tour-pause", "tour-replay", "tour-cursor", "tour-proof", "tour-thumbnail"] {
                try require(Capture.frame(window, id) == nil, "仍显示旧导览控件 \(id)")
            }
            return rect
        }
        func verify(_ index: Int, size: String) async throws {
            let target = tour.stations[index]
            try require(tour.phase == .spotlight(index) && tour.target == target && demo.page == target.page &&
                        demo === tour.showcase, "手动切换与演示页面不一致 \(index)")
            let dock = try card(index)
            func exposed(_ id: String) throws {
                let rect = try frame(id)
                try require(root.bounds.contains(rect) && !dock.intersects(rect), "导览遮住或截断了 \(id) · \(rect) / \(dock)")
            }
            switch target {
            case .agent:
                let layout = try Capture.agentLayout(window, idle: true)
                try exposed("agent-hero")
                try exposed("agent-idle-card")
                try require(layout.hero.maxX < layout.route.minX && !demo.agent.routing.presented &&
                            Capture.frame(window, "agent-send") == nil, "导览未展示精灵和待机双胶囊")
                try checkShade(root, dock: dock)
                try await click("agent-hero")
                try await click("agent-idle-route")
                try await click("agent-idle-send")
                try require(demo.agent.stage == .idle && demo.agent.capture == nil && demo.agent.shipment == nil,
                            "点击穿透到了录音或派发入口")
            case .token:
                try require(demo.overviewTab == 0, "账本导览没有切回 Token 统计")
                try checkLedger(demo.token)
                try exposed("scrub-bars")
                try await click("30 天")
                try require(demo.token.range == 3 && !demo.token.filtersOpen, "点击切换了示范账本")
            case .efficiency:
                let report = demo.efficiency.report
                try require(demo.overviewTab == 1 && !demo.efficiency.refreshing && report?.commits == 1486 &&
                            report?.completed == 64 && report?.ci.firstPassed == 48 && report?.ci.firstCount == 57,
                            "开发效能演示数据或切页有误")
                try exposed("scrub-efficiency")
                try exposed("efficiency-settings")
                try await click("Token 统计")
                try require(demo.overviewTab == 1, "遮罩未拦住总览切页")
            case .board:
                let board = demo.board
                try require(board.briefOpen && board.cards.count == 6 && board.schedule != nil &&
                            board.cards.contains { $0.pin.severity == .p0 && !$0.pin.metrics.isEmpty }, "每日简报缺少高危发现或指标")
                try exposed("board-brief-summary")
                try exposed("board-brief-covers")
                try await click("board-brief-covers")
                try require(board.briefOpen && board.tool == nil && board.selection == nil, "导览点穿到审阅看板")
            case .pipeline:
                let state = demo.delivery
                try require(state.workflow == .v8 && state.tab == .factory && state.layout == 0 &&
                            state.decision?.sources.count == 2 && state.items.contains { $0.state == .working } &&
                            !state.completedToday.isEmpty && state.inspected == nil, "交付总览缺少接力、待拍板、在办或今日交付任务")
                let lazyDeadline = ContinuousClock.now + .milliseconds(450)
                while Capture.frame(window, "stage-work-0") == nil && ContinuousClock.now < lazyDeadline {
                    try await Capture.settle(window)
                }
                for key in ["8 环节", "focus-needs_you", "focus-working", "focus-done", "stage-work-0", "sprite-work-0"] {
                    try exposed(key)
                }
                let first = try frame("column-ok")
                let last = try frame(size == "wide" ? "column-delivered" : "column-ci")
                try require(first.minX >= Theme.sidebarWidth && last.maxX <= root.bounds.maxX &&
                            first.minX - Theme.sidebarWidth <= 12, "交付总览左右截断了任务卡片 \(first) · \(last)")
                try await click("stage-work-0")
                try require(state.inspected == nil && state.preview == nil, "点击打开了演示任务或大图")
            case .settings:
                try exposed("runtime-antigravity")
                try exposed("runtime-codex")
                try exposed("settings-step-1")
                try exposed("settings-step-2")
                try exposed("settings-agent-antigravity")
                try exposed("settings-agent-dsh")
                if size == "wide" {
                    try require(try frame("settings-anchor-1").maxX < frame("settings-step-1").minX, "演示目录未放在左侧")
                } else { try require(Capture.frame(window, "settings-anchor-1") == nil, "窄窗演示仍显示目录") }
                try await click("settings-header-export")
                try require(demo.config.clipboard.string(forType: .string) == nil &&
                            tour.workspace?.config.clipboard.string(forType: .string) == nil, "设置按钮透传到了演示或真实工作台")
                try require(try dock.contains(frame("完成导览")), "最后一步没有显示完成导览")
            }
            try require(demo.page == target.page && tour.phase == .spotlight(index), "背景点击改变了导览步骤")
            try unchanged()
            try Capture.save(root, work, "tour-\(target.rawValue)-\(size)")
        }

        window.setContentSize(Capture.wide)
        try await Capture.settle(window)
        let first = try card(0)
        try await verify(0, size: "wide")
        // Confirm the manual tour stays pinned on station 0 without an auto-advance timer.
        try await Task.sleep(for: .milliseconds(1500))
        try require(try tour.phase == .spotlight(0) && demo.agent.stage == .idle && card(0) == first &&
                    Capture.frame(window, "agent-idle-item-0") != nil, "导览自行轮播或跳幕")
        try await click("sidebar-settings")
        try require(demo.page == .agent, "遮罩没有拦住侧栏点击")
        for index in 1..<tour.stations.count {
            try await click("tour-next")
            try await verify(index, size: "wide")
        }
        window.setContentSize(DashboardWindow.compact)
        try await Capture.settle(window)
        for index in tour.stations.indices.reversed() {
            try await verify(index, size: "compact")
            if index > 0 { try await click("tour-back") }
        }
        for _ in 1..<tour.stations.count { try await click("tour-next") }
        window.setContentSize(DashboardWindow.standard)
        try await Capture.settle(window)
        try await click("tour-next")
        print("PASS Tour · manual navigation, full-window shade, isolated native pages and unobstructed controls at both sizes")
    }

    private static func checkShade(_ root: NSView, dock: CGRect) throws {
        let image = try Capture.raster(root)
        func brightness(_ x: CGFloat, _ y: CGFloat) -> Int {
            var pixel = [Int](repeating: 0, count: image.samplesPerPixel)
            image.getPixel(&pixel, atX: Int(x * 2), y: Int(y * 2))
            return pixel[0]
        }
        let sidebar = brightness(16, 400)
        let canvas = brightness(root.bounds.maxX - 20, 160)
        let panel = brightness(dock.midX, dock.minY + 8)
        try require((155...213).contains(sidebar) && (155...213).contains(canvas) &&
                    abs(sidebar - canvas) < 16 && panel > 245, "侧栏和画布遮罩或白窗亮度不符 \(sidebar) / \(canvas) / \(panel)")
    }
}
