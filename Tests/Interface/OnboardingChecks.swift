import SwiftUI
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

@MainActor enum OnboardingChecks {
    static func run(_ work: URL) async throws {
        let profile = work.appending(path: "tour-profile")
        let store = ConfigStore(profile: profile)
        let suite = "tour-" + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer {
            prefs.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: profile)
        }
        try store.initialize()
        prefs.set(true, forKey: "sidebarCollapsed")
        let ledger = BoardLedger(root: store.root)
        try ledger.setMeta("welcomeSeenDay", value: "2026-12-24")
        func launch() -> Workspace {
            Workspace(profile: profile, root: store.root, now: Scenes.now, preferences: prefs,
                      actions: Scenes.inertConversations, autoOnboarding: true)
        }
        let model = launch()
        model.config.clipboard = .withUniqueName()
        model.board.snapshot = BoardSample.snapshot(now: Scenes.now, latest: [])
        let seen = model.board.snapshot.seenWelcomeDay
        let tour = model.tour
        let controller = DashboardWindow(model)
        let window = controller.window
        defer { window.close(); model.config.clipboard.releaseGlobally() }
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)
        try await Capture.settle(window)
        guard let root = window.contentView?.superview else { throw Problem("导览窗口未挂载") }
        func frame(_ id: String) throws -> CGRect {
            guard let rect = Capture.frame(window, id) else { throw Problem("未显示 \(id)") }
            return rect
        }
        func click(_ id: String) async throws { try await Capture.click(window, id) }
        func snap(_ name: String) throws { try Capture.save(root, work, "tour-" + name) }
        func event(_ key: String, _ code: UInt16 = 0, command: Bool = false) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: command ? .command : [],
                              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                              context: nil, characters: key, charactersIgnoringModifiers: key,
                              isARepeat: false, keyCode: code)!
        }
        func key(_ name: String, _ code: UInt16 = 0, command: Bool = false) async throws {
            NSApp.sendEvent(event(name, code, command: command))
            try await Capture.settle(window)
        }
        func unchanged() throws {
            try require(try ledger.meta("welcomeSeenDay") == "2026-12-24" && model.board.snapshot.seenWelcomeDay == seen,
                        "导览把看板欢迎页记为已读")
            try require(model.page == .pipeline && !model.board.visible, "预览改写了真实页面或启动了看板")
            try require(!model.sidebarCollapsed && prefs.bool(forKey: "sidebarCollapsed"), "走读改写了折叠偏好")
        }
        func dismissed() throws {
            try require(tour.phase == .inactive && !model.tourActive && tour.anchors.isEmpty, "导览状态未释放")
            for id in ["tour-overlay", "tour-art", "tour-callout", "tour-finale"] {
                try require(Capture.target(window, id) == nil, "导览关闭后残留 \(id)")
            }
            try require(try store.load().onboardingDismissed, "没有持久化关闭标记")
            let reopened = launch()
            try require(!reopened.tourActive, "再次启动仍自动弹出")
            reopened.stop()
        }

        try require(tour.phase == .welcome && tour.stations == [.agent, .board, .pipeline, .toolbar], "新用户未进入完整导览")
        try unchanged()
        weak var welcomeArt = Capture.target(window, "tour-art")
        try require(welcomeArt != nil, "欢迎图未挂载")
        try snap("welcome")
        for name in ["1", "2", "3", "4", "5", "6", "k", "\\", ","] {
            NSApp.sendEvent(event(name, command: true))
        }
        try require(!model.commands.visible && tour.phase == .welcome, "后台快捷键未阻断")
        for name in ["w", "q"] { try require(!model.shortcut(event(name, command: true)), "拦截了关闭或退出") }
        try unchanged()
        try await click("tour-start")
        try require(welcomeArt == nil, "离开欢迎页后动效视图仍驻留")
        for (i, target) in tour.stations.enumerated() {
            try unchanged()
            try require(tour.phase == .spotlight(i) && model.displayedPage == target.page, "走读页与站点不一致")
            let id = target == .toolbar ? "sidebar-tools" : "page-\(target.page.rawValue)"
            let button = try frame(id)
            guard let hole = tour.anchors[target] else { throw Problem("缺少聚光灯坐标 \(id)") }
            try require(button.insetBy(dx: -1, dy: -1).contains(hole) && hole.insetBy(dx: -1, dy: -1).contains(button),
                        "\(id) 坐标偏移 \(button) / \(hole)")
            let panel = try frame("tour-callout")
            try require(panel.minX > button.maxX && panel.minY >= 0 && panel.maxY <= root.bounds.height,
                        "浮卡遮挡目标或超出窗口 \(panel)")
            try snap(target.rawValue)
            let data = try Data(contentsOf: work.appending(path: "tour-\(target.rawValue).png"))
            guard let image = NSBitmapImageRep(data: data) else { throw Problem("不能读取聚光灯截图") }
            for y in [button.minY + 3, button.maxY - 3] {
                let pixel = image.colorAt(x: Int((button.maxX - 72) * 2), y: Int(y * 2))
                try require((pixel?.usingColorSpace(.deviceRGB)?.redComponent ?? 0) > 0.91,
                            "\(id) 实际绘制的高亮与原生按钮未对齐")
            }
            try await Capture.click(window, x: button.midX, y: button.midY)
            try require(tour.phase == .spotlight(i) && model.page == .pipeline, "聚光灯洞口透传了点击")
            if target == .toolbar {
                try await click("settings-copy")
                try require(model.config.clipboard.string(forType: .string) == nil, "底层设置仍收到点击")
            }
            if i == 1 {
                try await key("\u{f702}", 123)
                try require(tour.target == .agent, "左键未退回上一站")
                try await key("\u{f703}", 124)
                try require(tour.target == .board, "右键未前进")
            }
            if i == 2 { try await key("\r", 36) } else { try await click("tour-next") }
        }
        try unchanged()
        try require(tour.phase == .finale && tour.targetPage == nil, "未进入收官页")
        for id in ["plan", "code", "review", "delivered"] { _ = try frame("settings-stage-" + id) }
        try snap("finale")
        try await click("tour-copy")
        let text = model.config.clipboard.string(forType: .string) ?? ""
        try require(text.contains("meridian config apply") && text.contains("meridian skill install"), "收官复制失败")
        try await click("tour-enter")
        try dismissed()
        try require(model.sidebarCollapsed && prefs.bool(forKey: "sidebarCollapsed"), "没有恢复折叠状态")
        try await click("page-switcher")
        try require(SelectSurface.current(in: window) != nil, "收起态菜单未打开")
        try await key(",", 43, command: true)
        try require(model.page == .settings && SelectSurface.current(in: window) == nil, "⌘, 未关闭菜单并进入设置")
        try await click("sidebar-toggle")
        try await click("sidebar-tour-replay")
        let info = try frame("sidebar-tour-replay")
        let replay = try frame("sidebar-tour-start")
        let about = try frame("sidebar-about")
        try require(info.size == CGSize(width: 26, height: 26) && replay.maxY <= about.minY && about.maxY < info.minY,
                    "侧栏菜单没有从信息按钮向上展开")
        try await key("\u{1b}", 53)
        try require(SelectSurface.current(in: window) == nil && !tour.active, "Esc 未关闭侧栏菜单")
        try await click("sidebar-tour-replay")
        try await click("sidebar-tour-start")
        try require(try store.load().onboardingDismissed && tour.phase == .welcome, "重播清除了持久化标记")
        try await key("\r", 36)
        try require(tour.target == .agent, "回车没有开始走读")
        try await click("tour-skip")
        for action in ["tour-skip", "tour-close", "escape"] {
            model.config.save { $0.onboardingDismissed = false }
            model.startOnboarding(replay: false)
            try await Capture.settle(window)
            try require(tour.phase == .welcome, "跳过测试没有进入欢迎页")
            if action == "escape" { try await key("\u{1b}", 53) } else { try await click(action) }
            try dismissed()
        }
        model.config.save { $0.sidebar = ["pipeline", "agent"] }
        try await key("2", command: true)
        try require(model.page == .agent, "快捷键未按可见顺序导航")
        model.agent.stage = .listening
        model.handle(Message.destination(URL(string: "meridian://tour")!)!)
        try require(tour.stations == [.agent, .pipeline, .toolbar], "没有跳过已隐藏模块")
        tour.next()
        tour.next()
        try await Capture.settle(window)
        try require(model.agent.stage == .listening && model.page == .agent && model.displayedPage == .pipeline,
                    "走读打断了录音或切换了真实页面")
        tour.dismiss()
        model.agent.stage = .idle
        try await key(",", command: true)
        try require(model.page == .settings, "⌘, 没有打开系统设置")
        model.config.save { $0.sidebar = ["pipeline"] }
        model.startOnboarding(replay: true)
        try require(tour.stations == [.pipeline, .toolbar], "隐藏模块仍在走读")
        for _ in 0...tour.stations.count { tour.next() }
        try await Capture.settle(window)
        try await click("settings-expand")
        try require(try frame("settings-step-3").minY < 100 && !model.tourActive, "扩展环节未跳转至第三步")
        try await stillArt()
        try launchModes(profile.appending(path: "prior"))
        print("PASS Onboarding · fresh launch, four real anchors, input isolation, dismissal, replay, deep link, reduced motion")
    }

    private static func launchModes(_ profile: URL) throws {
        let folder = DesktopBridge(profile: profile).directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"targets":[]}"#.utf8).write(to: folder.appending(path: "targets.json"))
        let store = ConfigStore(profile: profile)
        try store.initialize()
        let prior = Workspace(profile: profile, root: store.root, actions: Scenes.inertConversations, autoOnboarding: true)
        try require(prior.page == .token && !prior.tourActive && prior.config.value.workflow == .v8, "迁移后首页或导览有误")
        prior.stop()
        let measure = DashboardApp.makeWorkspace(arguments: ["--measure-root", store.root.path])
        try require(!measure.tourActive && measure.config.store == nil, "测量窗口启用了真实配置")
        measure.stop()
        let original = WorkbenchConfig.current
        defer { WorkbenchConfig.present(original) }
        let sample = DashboardApp.makeWorkspace(arguments: ["--sample"])
        try require(!sample.tourActive && !sample.delivery.data.tasks.isEmpty, "样例未载入或出现导览")
        sample.stop()
    }

    private static func stillArt() async throws {
        let view = NSHostingView(rootView: TourWelcomeArt(reducedMotion: true))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 540, height: 236),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        defer { window.close() }
        Capture.isolatePointer(in: window)
        func pixels() throws -> Data {
            let image = try Capture.raster(view)
            return Data(bytes: image.bitmapData!, count: image.bytesPerRow * image.pixelsHigh)
        }
        try await Capture.settle(window)
        let a = try pixels()
        try await Capture.settle(window)
        try require(try a.contains(where: { $0 != 0 }) && pixels() == a, "减少动态效果时没有使用静帧")
    }
}
