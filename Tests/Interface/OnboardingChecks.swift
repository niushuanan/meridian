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
        let repo = profile.appending(path: "demo-repo")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try store.update { $0.agentDisplayName = "Mr.Zhuang" }
        prefs.set(true, forKey: "sidebarCollapsed")
        let ledger = BoardLedger(root: store.root)
        try ledger.setMeta("welcomeSeenDay", value: "2026-12-24")
        func launch() -> Workspace {
            Workspace(profile: profile, root: store.root, now: Scenes.now, preferences: prefs,
                      actions: Scenes.inertConversations, autoOnboarding: true)
        }
        let model = launch()
        model.board.snapshot = BoardSample.snapshot(now: Scenes.now, latest: [])
        let seen = model.board.snapshot.seenWelcomeDay
        let tour = model.tour
        let controller = DashboardWindow(model)
        let window = controller.window
        defer { window.close() }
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
        func checkIntro(_ id: String, _ name: String) async throws {
            for (size, suffix) in [(DashboardWindow.compact, "-compact"), (DashboardWindow.standard, "")] {
                window.setContentSize(size)
                try await Capture.settle(window)
                let panel = try frame(id)
                try require(root.bounds.contains(panel), "导览面板越界 \(name)\(suffix)")
                try snap(name + suffix)
            }
        }
        func dismissed() throws {
            try require(tour.phase == .inactive && !model.tourActive, "导览状态未释放")
            for id in ["tour-overlay", "tour-art", "tour-concept", "tour-callout"] {
                try require(Capture.target(window, id) == nil, "导览关闭后残留 \(id)")
            }
            try require(try store.load().onboardingDismissed, "没有持久化关闭标记")
            let reopened = launch()
            try require(!reopened.tourActive, "再次启动仍自动弹出")
            reopened.stop()
        }

        try require(tour.phase == .welcome && tour.stations == [.commander, .overview, .accounts, .monitor],
                    "新用户未进入 4 步直填导览")
        try require(Capture.frame(window, "tour-mark-×10") != nil && Capture.frame(window, "tour-mark-×100") == nil,
                    "开场页应只出现一次 ×10 字标")
        try await checkIntro("tour-welcome", "welcome")
        for name in ["1", "2", "3", "4", "5", "6", "k", "\\", ","] {
            NSApp.sendEvent(event(name, command: true))
        }
        try require(!model.commands.visible && tour.phase == .welcome, "后台快捷键未阻断")
        for name in ["w", "q"] { try require(!model.shortcut(event(name, command: true)), "拦截了关闭或退出") }

        try await click("tour-start")
        try require(tour.phase == .concept, "未进入工作原理页")
        try await checkIntro("tour-concept", "concept")
        try await click("tour-concept-next")
        try require(tour.currentStep == .commander && !model.sidebarCollapsed, "未展开侧栏并进入第 1 步")

        try await checkInteractiveFlow(model: model, window: window, work: work, repo: repo, store: store)
        try require(try ledger.meta("welcomeSeenDay") == "2026-12-24" && model.board.snapshot.seenWelcomeDay == seen,
                    "导览误把看板每日简报标记为已读")
        try dismissed()
        try require(model.sidebarCollapsed && prefs.bool(forKey: "sidebarCollapsed"), "完成后没有恢复折叠偏好")

        try await click("page-switcher")
        try require(SelectSurface.current(in: window) != nil, "收起态菜单未打开")
        try await key(",", 43, command: true)
        try require(model.page == .settings && SelectSurface.current(in: window) == nil, "⌘, 未关闭菜单并进入设置")
        try await click("sidebar-toggle")
        try await click("settings-anchor-5")
        try await click("settings-replay")
        try require(tour.phase == .welcome, "系统设置未重开导览")
        try await click("tour-skip")
        try await click("sidebar-tour-replay")
        try await click("sidebar-tour-start")
        try require(try store.load().onboardingDismissed && tour.phase == .welcome, "重播清除了持久化标记")
        try await key("\r", 36)
        try require(tour.phase == .concept, "回车未进入原理页")
        try await key("\u{f703}", 124)
        try require(tour.currentStep == .commander, "右箭头未进入 Commander 步")
        try await key("\u{f703}", 124)
        try require(tour.currentStep == .overview, "右箭头未进入效能总览步")
        try await key("\u{f702}", 123)
        try require(tour.currentStep == .commander, "左箭头未返回 Commander 步")
        try await key("\u{1b}", 53)
        try dismissed()

        model.config.save { $0.sidebar = ["pipeline", "agent", "token"] }
        model.handle(Message.destination(URL(string: "meridian://tour")!)!)
        try require(tour.stations == [.commander, .overview], "未跳过已隐藏或左侧停靠板块")
        tour.dismiss()
        try await Capture.withLiveMotion { try await stillArt() }
        let isolated = Workspace(profile: nil, root: nil, autoOnboarding: true)
        isolated.tour.next()
        isolated.handle(Message(.voicePrepare))
        isolated.handle(Message(.voiceStart))
        try require(isolated.agent.stage == .idle && isolated.agent.panel == nil, "导览期间快捷键唤醒了录音面板")
        isolated.tour.dismiss()
        isolated.stop()
        try launchModes(profile.appending(path: "prior"))
        print("PASS Onboarding · welcome ×10, live concept diagram, 4 spotlight direct-fill steps, persistence and replay")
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
        let view = NSHostingView(rootView: TourWelcomeArt(reducedMotion: true).frame(width: 512))
        let window = NSWindow(contentRect: .init(origin: .zero, size: view.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        defer { window.close() }
        Capture.isolatePointer(in: window)
        func pixels(_ image: NSBitmapImageRep) -> Data {
            Data(bytes: image.bitmapData!, count: image.bytesPerRow * image.pixelsHigh)
        }
        try await Capture.settle(window)
        let still = try Capture.raster(view)
        let first = pixels(still)
        try await Capture.settle(window)
        try require(try first.contains(where: { $0 != 0 }) && pixels(Capture.raster(view)) == first, "减少动态效果时没有使用静帧")
        view.rootView = TourWelcomeArt(reducedMotion: false).frame(width: 512)
        try await Capture.settle(window)
        let live = try Capture.raster(view)
        guard let frame = Capture.frame(window, "tour-mark-×10") else { throw Problem("缺少手绘字标 ×10") }
        let area = frame.applying(CGAffineTransform(scaleX: 2, y: 2)).integral
        guard let fixed = still.cgImage?.cropping(to: area), let normal = live.cgImage?.cropping(to: area) else {
            throw Problem("未能截取手绘字标 ×10")
        }
        let ink = try BrandChecks.pixels(fixed)
        func colored(_ p: BrandChecks.Pixel) -> Bool { Int(p.b) - Int(p.r) > 45 }
        try require(try ink == BrandChecks.pixels(normal) && ink.contains(where: colored), "×10 字标为空或随动效变化")
        print("PASS Tour art · single ×10 brush mark and static reduced-motion frame")
    }
}
