import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testDispatchFilms(_ work: URL) async throws {
        try await hudFilm(work)
        try await pageFilm(work)
    }

    private func hudFilm(_ work: URL) async throws {
        let model = Scenes.make()
        let agent = model.agent
        defer { agent.stop() }
        model.handle(Message(.voiceToggle))
        guard let panel = agent.panel else { throw Problem("未呼出桌面浮窗") }
        Capture.isolatePointer(in: panel)
        Scenes.composed(agent)
        agent.poster = nil
        agent.prompt = "调整监控看板简报卡片的间距，保留现有字号。"
        try await Capture.settle(panel)
        try await Capture.settle(panel)
        let center = panel.spriteCenter
        let area = CGRect(x: panel.frame.minX - 31, y: panel.frame.maxY - 200, width: 622, height: 422)
        var track: CloneRunway?
        try await film(work, name: "hud-running", finished: { _ in agent.panel == nil }) {
            agent.delivered(Scenes.receipt)
            track = agent.flight.runway
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                guard let track else { throw Problem("浮窗未创建独立跑道") }
                try require(track.isVisible && track.frame.maxY > panel.frame.maxY && !track.isKeyWindow &&
                            !track.canBecomeKey && !track.canBecomeMain && track.ignoresMouseEvents &&
                            !track.isOpaque && !track.hasShadow, "跑道裁切、抢焦点或拦截了鼠标")
            }
        } frame: {
            try Self.desktop(panel, track, viewport: area)
        }
        try require(abs(center.x - panel.spriteCenter.x) < 1 && abs(center.y - panel.spriteCenter.y) < 1,
                    "派发时桌面主精灵移动了 \(center) → \(panel.spriteCenter)")
        try require(track?.contentView == nil && track?.isVisible != true && agent.flight.runway == nil,
                    "分身跑道未释放")
        try require(agent.panel == nil && agent.stage == .idle, "桌面浮窗淡出后未关闭")
        print("PASS HUD · transient pass-through panel, anchored hero, released runway and content")
    }

    // Draw both transparent windows at their screen positions on a neutral background.
    // Neither the desktop nor any other app is sampled.
    private static func desktop(_ hud: AgentHudPanel, _ track: CloneRunway?, viewport: CGRect) throws -> CGImage {
        let canvas = try buffer(viewport.width * 2, viewport.height * 2)
        canvas.scaleBy(x: 2, y: 2)
        canvas.setFillColor(CGColor(srgbRed: 0.897, green: 0.911, blue: 0.932, alpha: 1))
        canvas.fill(CGRect(origin: .zero, size: viewport.size))
        for window in [hud as NSPanel, track].compactMap({ $0 }) where window.isVisible {
            guard let host = window.contentView else { continue }
            canvas.draw(try NativeFilm.image(host), in: window.frame.offsetBy(dx: -viewport.minX, dy: -viewport.minY))
        }
        guard let result = canvas.makeImage() else { throw Problem("悬浮窗图像为空") }
        return result
    }

    private func pageFilm(_ work: URL) async throws {
        let model = Scenes.make()
        let agent = model.agent
        model.navigate(.agent)
        Scenes.composed(agent)
        agent.candidates = [Scenes.destinations[1]]
        agent.prompt = "修复长代码块流式输出时的滚动回弹。"
        agent.poster = nil
        let controller = DashboardWindow(model, size: Capture.wide)
        let window = controller.window
        controller.show(activate: false)
        Capture.isolatePointer(in: window)
        window.level = .floating
        window.orderFrontRegardless()
        defer { agent.stop(); window.close() }
        guard let root = window.contentView?.superview else { throw Problem("未载入主窗") }
        try await Capture.settle(window)
        model.setWindowVisible(true)
        try await Capture.settle(window)
        var dispatch = WorkUpdate()
        dispatch.id = "demo-delivery"
        dispatch.client = .codex
        dispatch.title = "长代码块滚动回弹"
        dispatch.project = "Workspace"
        let first = try dispatch.event(after: [], at: Scenes.now)
        let before = model.delivery.activeCount
        let ledger = FactorySnapshot(model.delivery.data.tasks.map(\.events) + [[first]])
        let receipt = DispatchReceipt(client: .codex, folderName: "Workspace", conversationID: "editor",
                                      projectID: "", mode: "new", taskID: first.taskID)
        var landed = false
        try await film(work, name: "app-running", finished: { $0 >= 1.55 && agent.flight.arrived }) {
            agent.flight.previousCount = agent.flight.activeCount()
            model.delivery.data = ledger
            agent.delivered(receipt)
            try require(model.badge(for: .pipeline) == String(before) && agent.flight.runway == nil,
                        "派发时侧栏提前跳数或主窗多开了桌面跑道")
        } frame: {
            if agent.flight.landing { landed = true }
            return try NativeFilm.image(root, scale: 1)
        }
        try require(landed && model.badge(for: .pipeline) == String(before + 1) &&
                    agent.flight.arrived && Capture.frame(window, "agent-pipeline") != nil, "派发后缺少侧栏反馈或回执")
        try await Capture.click(window, "agent-pipeline")
        try require(model.page == .pipeline && model.delivery.selected == first.taskID, "回执没有打开刚派发的任务")
        print("PASS Main · real ledger count \(before) → \(before + 1), sidebar feedback, receipt to task")
    }

    private static func buffer(_ width: CGFloat, _ height: CGFloat) throws -> CGContext {
        guard let canvas = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8,
                                     bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Problem("无法分配验收画布") }
        return canvas
    }

    // Keep encoding off the capture path. Sampling the live run includes the real panel teardown and sidebar transition.
    private func film(_ work: URL, name: String, finished: (Double) -> Bool, launch: () throws -> Void,
                      frame: () throws -> CGImage) async throws {
        let process = ProcessInfo.processInfo
        let activity = process.beginActivity(options: [.userInitiated, .latencyCritical], reason: "采样隔离窗口的派发动效")
        defer { process.endActivity(activity) }
        var frames = [(time: Double, image: CGImage)]()
        frames.append((-0.42, try autoreleasepool(invoking: frame)))
        try launch()
        let start = CACurrentMediaTime()
        var capture = 0.0, interruption = 0.0
        repeat {
            let before = CACurrentMediaTime()
            let wait = max(0.003, frames.last!.time + 1 / 30.0 - (before - start))
            try await Task.sleep(for: .seconds(wait), tolerance: .milliseconds(1))
            let sample = CACurrentMediaTime()
            frames.append((sample - start, try autoreleasepool(invoking: frame)))
            capture = max(capture, CACurrentMediaTime() - sample)
            interruption = max(interruption, sample - before - wait)
            if finished(sample - start) { break }
        } while CACurrentMediaTime() - start < 2.5
        print("Capture · \(name) · peak raster \(Int(capture * 1000))ms · peak scheduling delay \(Int(interruption * 1000))ms")
        let output = try NativeFilm(work, name, frames: frames.count)
        for index in frames.indices {
            let delay = index + 1 < frames.count ? frames[index + 1].time - frames[index].time : 0.48
            output.add(frames[index].image, delay: max(0.02, delay))
        }
        try output.finish()
        try require(frames.count > (NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 5 : 15), "实拍帧率不足")
        if let still = frames.first(where: { $0.time > 0.35 }) {
            try NSBitmapImageRep(cgImage: still.image).representation(using: .png, properties: [:])?
                .write(to: work.appending(path: name + ".png"))
        }
    }
}
