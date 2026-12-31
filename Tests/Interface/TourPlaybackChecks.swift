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
        let model = demo.model
        try require(model.sample && model.config.store == nil && model.commands.client == nil &&
                    model.board.ledger == nil && model.agent.dispatcher == nil && model.agent.router == nil &&
                    model.agent.profile == nil, "演示连接了真实派发、账本或配置")
        func frame(_ key: String) throws -> CGRect {
            guard let rect = Capture.frame(window, key) else { throw Problem("演示中未显示 \(key)") }
            return rect
        }
        func shot(_ name: String) throws {
            try Capture.save(root, work, "tour-" + name)
        }
        func advance(_ time: Double, _ name: String) async throws {
            demo.advance(to: time)
            if demo.beat.event == .projects {
                try await waitForControl(window, "factory-projects") {
                    Capture.frame(window, "column-review") == nil && Capture.frame(window, "decision-drawer") == nil
                }
            }
            try await Capture.settle(window)
            try shot(name + "-wide")
            try unchanged()
        }
        func select(_ index: Int) async throws {
            try await Capture.click(window, "tour-step-\(index)")
            try require(tour.phase == .spotlight(index) && tour.target?.page == model.page &&
                        model === tour.showcase?.model, "分镜按钮切换错误 \(index)")
            if !demo.paused { demo.togglePause() }
        }
        func topSix() throws {
            let dock = try frame("tour-callout")
            for name in model.token.details.prefix(6).map(\.name) {
                let row = try frame("token-model-" + name)
                try require(row.maxY <= dock.minY && row.minX >= Theme.sidebarWidth,
                            "字幕遮住了 \(name) \(row) / \(dock)")
            }
        }

        try checkLedger(model.token)
        let collapsed = try frame("tour-callout")
        let center = (root.bounds.width + Theme.sidebarWidth) / 2
        try require(collapsed.height == 82 && collapsed.width == 580 && abs(center - collapsed.midX) < 1 &&
                    collapsed.maxY <= root.bounds.height, "演示字幕栏位置错误 \(collapsed)")
        if !demo.reduced {
            let pause = try frame("tour-pause")
            try require(try pause.size == CGSize(width: 24, height: 24) && collapsed.contains(pause) &&
                        collapsed.contains(frame("tour-replay")), "暂停图标或重播按钮偏离底栏")
            let before = try frame("tour-cursor")
            try await Capture.settle(window)
            try require(try frame("tour-cursor") != before, "播放时鼠标没有移动")
            try await Capture.click(window, "tour-pause")
            try require(try demo.paused && frame("tour-pause") == pause, "暂停后播放图标移位")
            let stopped = demo.elapsed
            try await Capture.click(window, "tour-pause")
            try require(demo.playing && demo.elapsed > stopped, "点击播放图标没有继续导览")
        }
        window.setContentSize(Capture.wide)
        try await Capture.settle(window)
        demo.setReduced(false)
        try await select(0)
        let hero = try frame("agent-hero")
        try await advance(1.55, "scope")
        try require(try frame("agent-hero") == hero && model.agent.routing.presented, "路由浮层挤动了精灵")
        try await advance(3.45, "listen")
        try require(try model.agent.stage == .listening && model.agent.capture == nil && frame("agent-hero") == hero,
                    "导览聆听时移动了精灵或开启了真实录音")
        try await advance(5.4, "agent")
        let send = try frame("agent-send")
        try require(model.agent.canSend && model.agent.target?.client == .antigravity && model.agent.prompt.contains("高危"),
                    "演示任务或接收方错误")
        try await Capture.click(window, x: send.midX, y: send.midY)
        try require(model.agent.shipment == nil && model.agent.stage == .composing, "点击穿透到了派发按钮")
        let count = model.delivery.activeCount
        try await advance(6.25, "flight")
        try await advance(7.2, "sent")
        try require(model.delivery.activeCount == count + 1 && model.agent.flight.arrived, "派发后没有更新侧栏或回执")

        try await select(1)
        try await advance(0.72, "token")
        try topSix()
        try await advance(2.1, "token-detail")
        let cursor = try frame("tour-cursor"), chart = demo.cues[.chart] ?? .zero
        let ratio = (cursor.midX - Theme.sidebarWidth - chart.minX) / chart.width
        try require(abs(ratio - demo.chartFraction) < 0.01 && demo.chartHover != nil, "指针和实际趋势图没有对齐")
        try await advance(4.65, "token-month")
        try require(model.token.range == 2 && model.token.count(model.token.report?.total.tokens ?? 0) == "604.62亿",
                    "演示没有切换真实统计区间")
        try await advance(6.65, "token-clients")
        try require(model.token.detailTab == 1, "未展示按客户端拆解")
        try await select(2)
        try await advance(1.85, "board")
        try require(model.board.cards.count == 6 && model.board.layout == .grid, "演示画布未呈现 6 条发现")
        try await advance(3.1, "board-focus")
        try require(model.board.current?.id == "polling" && model.board.layout == .carousel, "画布点击焦点错误")
        try await advance(4.65, "board-active")
        try require(model.board.current?.status == .active && model.board.ledger == nil, "发现未在内存中切换状态")
        try await advance(5.7, "board-menu")
        try await advance(7, "board-environments")
        try require(model.board.tool == .environments, "导览没有显示看板内的环境管理")
        try await select(3)
        try await advance(0.85, "pipeline")
        try await advance(1.95, "pipeline-drawer")
        try require(model.delivery.inspected?.state == .needsYou && model.delivery.inspected?.sources.count == 2,
                    "没有打开多人接力的确认任务")
        try await advance(3.6, "pipeline-proof")
        let proof = try frame("tour-proof")
        try require(try proof.maxY <= frame("tour-callout").minY && proof.contains(frame("board-image-close")),
                    "验收图说明被导览字幕遮挡或关闭按钮越界")
        try await advance(6.8, "pipeline-projects")
        try require(model.delivery.layout == 1 && model.delivery.inspected == nil && !demo.showingProof,
                    "大图或任务详情未收起")
        try await select(4)
        try await advance(2, "settings")
        try await Capture.click(window, "settings-copy")
        try require(tour.workspace?.config.clipboard.string(forType: .string) == nil, "设置按钮透传到了真实工作台")
        try await advance(3.9, "settings-advanced")
        try await checkBindings(window)
        let pointer = try frame("tour-cursor")
        try require(try frame("runtime-overrides").contains(CGPoint(x: pointer.midX, y: pointer.midY)), "导览指针偏离高级设置")
        try await checkBindings(window, resizeTo: DashboardWindow.compact)
        try shot("settings-resized-compact")
        try await checkBindings(window, resizeTo: Capture.wide)
        try await advance(6, "settings-stages")
        try require(try frame("settings-step-3").minY < 110, "阶段锚点未定位")
        try require(demo.beat.subtitle == "全局交付阶段在这里调整。", "交付阶段字幕错误")
        try await Capture.click(window, "tour-replay")
        try require(demo.elapsed < 2 && tour.target == .settings, "重播没有从当前一幕开头播放")
        try await checkLoop(tour, demo, window, work, unchanged: unchanged)
        try await checkReduced(tour, demo, window, work, topSix: topSix)
        window.setContentSize(DashboardWindow.standard)
        try await Capture.settle(window)
        try await Capture.click(window, "tour-next")
    }

    private static func checkLoop(_ tour: TourState, _ demo: TourShowcase, _ window: NSWindow, _ work: URL,
                                  unchanged: () throws -> Void) async throws {
        guard let root = window.contentView?.superview else { throw Problem("导览窗口未挂载") }
        // Let the actual playback clock run through the last scene and one complete cycle.
        let sequence: [(TourTarget, Double)] = [(.settings, 2), (.agent, 5.3), (.token, 1.7),
                                                (.board, 1.6), (.pipeline, 2), (.settings, 0.2)]
        let deadline = ContinuousClock.now + .seconds(50)
        for (index, frame) in sequence.enumerated() {
            let (scene, time) = frame
            while demo.target != scene || demo.elapsed < time {
                try require(demo.playing && ContinuousClock.now < deadline, "自动导览未能播放到 \(scene)")
                try await Task.sleep(for: .milliseconds(60))
            }
            try require(demo.model.page == scene.page && tour.target == scene, "自动分镜与当前页不一致")
            try unchanged()
            if index < sequence.count - 1 { try Capture.save(root, work, "tour-live-\(scene.rawValue)-wide") }
        }
    }

    private static func checkBindings(_ window: NSWindow, resizeTo size: CGSize? = nil) async throws {
        if let size {
            window.setContentSize(size)
            try await Capture.settle(window)
        }
        guard let bindings = Capture.frame(window, "runtime-bindings"), let dock = Capture.frame(window, "tour-callout"),
              bindings.minY >= Theme.headerHeight, bindings.maxY < dock.minY else {
            throw Problem("分场景引擎设置未完整显示在导览字幕上方")
        }
    }

    private static func checkReduced(_ tour: TourState, _ demo: TourShowcase, _ window: NSWindow, _ work: URL,
                                     topSix: () throws -> Void) async throws {
        guard let root = window.contentView?.superview else { throw Problem("导览窗口未挂载") }
        window.setContentSize(DashboardWindow.compact)
        demo.setReduced(true)
        for (index, scene) in tour.stations.enumerated() {
            tour.visit(index)
            try await Capture.settle(window)
            try require(demo.elapsed == demo.director.still && Capture.frame(window, "tour-cursor") == nil &&
                        Capture.frame(window, "tour-pause") == nil, "减少动态效果仍在播放或显示暂停按钮")
            if scene == .token { try topSix() }
            if scene == .settings {
                try await checkBindings(window)
                try await checkBindings(window, resizeTo: Capture.wide)
                try await checkBindings(window, resizeTo: DashboardWindow.compact)
            }
            if scene == .board {
                guard let last = demo.model.board.cards.last,
                      let card = Capture.frame(window, "board-grid-card-" + last.id),
                      let bar = Capture.frame(window, "tour-callout") else { throw Problem("窄窗缺少画布末行") }
                try require(card.maxY < bar.minY, "字幕遮挡画布最后一行 \(card) \(bar)")
            }
            try Capture.save(root, work, "tour-static-\(scene.rawValue)-compact")
        }
    }
}
