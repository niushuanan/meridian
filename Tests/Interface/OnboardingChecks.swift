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
        try store.update { $0.agentDisplayName = "Mr.Zhuang" }
        prefs.set(true, forKey: "sidebarCollapsed")
        let ledger = BoardLedger(root: store.root)
        try ledger.setMeta("welcomeSeenDay", value: "2026-12-24")
        func launch() -> Workspace {
            Workspace(profile: profile, root: store.root, now: Scenes.now, preferences: prefs,
                      actions: Scenes.inertConversations, autoOnboarding: true)
        }
        let model = launch()
        let configAtLaunch = try Data(contentsOf: store.file)
        let presentation = WorkbenchConfig.current
        let savedPrefs = prefs.persistentDomain(forName: suite) ?? [:]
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
        func checkWorkflow(_ workflow: WorkflowConfig, finale: Bool) throws {
            let preview = try frame(finale ? "tour-workflow" : "settings-preview")
            for stage in workflow.stages {
                try require(try preview.contains(frame("settings-stage-" + stage.id)) &&
                            preview.contains(frame("preview-" + stage.name)), "流程预览缺少当前阶段 \(stage.name)")
                let progress = Capture.frame(window, "preview-\(stage.id)-\(stage.progress)")
                try require((progress == nil) == finale, "收官页或设置页的阶段进度显示错误")
            }
            if finale, let outside = workflow.outside {
                try require(try preview.contains(frame("tour-outside-" + outside.name)), "收官页没有显示当前外轨")
            }
        }
        func checkPanel(_ name: String, workflow: WorkflowConfig? = nil) async throws {
            for (size, suffix) in [(DashboardWindow.compact, "-compact"), (Capture.wide, "-wide"), (DashboardWindow.standard, "")] {
                window.setContentSize(size)
                try await Capture.settle(window)
                let panel = try frame(workflow == nil ? "tour-welcome" : "tour-finale")
                let title = try frame("tour-headline"), hundred = try frame("tour-mark-×100")
                try require(root.bounds.contains(panel) && panel.contains(title) && abs(title.midX - panel.midX) < 1,
                            "导览标题偏移或面板越界 \(name)\(suffix)")
                if let workflow {
                    try require(try title.contains(hundred) && title.maxY < frame("tour-workflow").minY &&
                                panel.contains(frame("tour-copy")) && panel.contains(frame("tour-enter")), "收官页标题或入口越界")
                    try checkWorkflow(workflow, finale: true)
                } else {
                    let ten = try frame("tour-mark-×10"), value = try frame("tour-value")
                    try require(try frame("tour-art").maxY < title.minY && title.contains(frame("tour-mark-MAX")) &&
                                title.maxY < hundred.minY && ten.maxX < hundred.minX && hundred.height > ten.height &&
                                max(ten.maxY, hundred.maxY) < value.minY && value.height < 52 &&
                                value.maxY < frame("tour-start").minY && panel.contains(frame("tour-skip")),
                                "欢迎页字标、说明或按钮挤在一起")
                }
                try snap(name + suffix)
            }
        }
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
            try require(model.sidebarCollapsed && prefs.bool(forKey: "sidebarCollapsed"), "演示改写了折叠偏好")
            try require(try Data(contentsOf: store.file) == configAtLaunch && WorkbenchConfig.current == presentation &&
                        NSDictionary(dictionary: savedPrefs).isEqual(to: prefs.persistentDomain(forName: suite) ?? [:]),
                        "演示修改了配置文件、共享展示配置或用户偏好")
        }
        func dismissed() throws {
            try require(tour.phase == .inactive && !model.tourActive && tour.showcase == nil, "导览状态未释放")
            for id in ["tour-overlay", "tour-art", "tour-callout", "tour-finale"] {
                try require(Capture.target(window, id) == nil, "导览关闭后残留 \(id)")
            }
            try require(try store.load().onboardingDismissed, "没有持久化关闭标记")
            let reopened = launch()
            try require(!reopened.tourActive, "再次启动仍自动弹出")
            reopened.stop()
        }

        try require(tour.phase == .welcome && tour.stations == [.agent, .token, .efficiency, .board, .pipeline, .settings], "新用户未进入完整导览")
        try unchanged()
        weak var welcomeArt = Capture.target(window, "tour-art")
        try require(welcomeArt != nil, "欢迎图未挂载")
        try await checkPanel("welcome")
        for name in ["1", "2", "3", "4", "5", "6", "k", "\\", ","] {
            NSApp.sendEvent(event(name, command: true))
        }
        try require(!model.commands.visible && tour.phase == .welcome, "后台快捷键未阻断")
        for name in ["w", "q"] { try require(!model.shortcut(event(name, command: true)), "拦截了关闭或退出") }
        try unchanged()
        try await click("tour-start")
        try require(welcomeArt == nil, "离开欢迎页后动效视图仍驻留")
        try require(tour.showcase?.agentName == "Mr.Zhuang", "导览没有沿用精灵名称")
        weak var demoWorkspace = tour.showcase
        try await checkPlayback(tour, window, work, unchanged: unchanged)
        try await Capture.settle(window)
        try require(demoWorkspace == nil, "演示工作台未释放")
        try unchanged()
        try require(tour.phase == .finale && tour.showcase == nil, "未进入收官页")
        let initial = model.config.value.workflow
        try require(initial == WorkflowConfig() && Capture.frame(window, "settings-stage-check") == nil &&
                    Capture.frame(window, "tour-outside-外轨") == nil, "新用户收官页沿用了演示流程")
        try await checkPanel("finale", workflow: initial)
        let settings = try frame("tour-settings"), enter = try frame("tour-enter")
        try require(settings.midY == enter.midY && settings.height == enter.height && settings.maxX < enter.minX,
                    "收官页两个入口没有对齐")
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
        try await click("settings-anchor-5")
        try await click("settings-replay")
        try require(tour.phase == .welcome, "系统设置没有重新打开导览")
        try await click("tour-skip")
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
        try await key("\u{f703}", 124)
        try require(tour.target == .token && tour.showcase?.overviewTab == 0, "右箭头没有进入 Token 统计")
        try await key("\u{f703}", 124)
        try require(tour.target == .efficiency && tour.showcase?.overviewTab == 1, "右箭头没有进入开发效能")
        try await key("\u{f702}", 123)
        try require(tour.target == .token && tour.showcase?.overviewTab == 0, "后退没有切回 Token 统计")
        try await key("\u{f702}", 123)
        try require(tour.target == .agent, "左箭头没有返回 Commander")
        weak var replayWorkspace = tour.showcase
        try await key("\u{1b}", 53)
        try require(replayWorkspace == nil && !tour.active, "Esc 没有退出并释放演示工作台")
        for action in ["tour-skip", "tour-close"] {
            model.startOnboarding(replay: true)
            try await key("\r", 36)
            try await click(action)
            try dismissed()
        }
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
        model.agent.prompt = "等待继续的真实任务"
        model.handle(Message.destination(URL(string: "meridian://tour")!)!)
        try require(tour.stations == [.agent, .pipeline, .settings], "没有跳过已隐藏模块")
        tour.next()
        tour.next()
        try await Capture.settle(window)
        try require(model.agent.stage == .listening && model.agent.prompt == "等待继续的真实任务" && model.page == .agent && tour.showcase?.page == .pipeline,
                    "走读打断了录音或切换了真实页面")
        tour.dismiss()
        model.agent.stage = .idle
        try await key(",", command: true)
        try require(model.page == .settings, "⌘, 没有打开系统设置")
        model.config.save { $0.sidebar = ["pipeline"] }
        model.startOnboarding(replay: true)
        try require(tour.stations == [.pipeline, .settings], "隐藏模块仍在走读")
        for _ in 0...tour.stations.count { tour.next() }
        try await Capture.settle(window)
        try await click("settings-expand")
        try require(try frame("settings-step-3").minY < 100 && !model.tourActive, "调整阶段未定位到交付阶段")
        try checkWorkflow(initial, finale: false)
        try snap("workflow-default")
        try require(model.config.save { $0.workflow = .v8 }, "无法切换到已有用户的交付流程")
        model.navigate(.pipeline)
        model.startOnboarding(replay: true)
        for _ in 0...tour.stations.count { tour.next() }
        try await Capture.settle(window)
        try await checkPanel("finale-v8", workflow: .v8)
        try await click("settings-expand")
        try checkWorkflow(.v8, finale: false)
        try snap("workflow-v8")
        print("PASS Finale · four default stages, eight stages with outside lane and matching settings")
        model.startOnboarding(replay: true)
        for _ in 0...tour.stations.count { tour.next() }
        try await Capture.settle(window)
        try await click("tour-settings")
        try require(try frame("settings-step-1").minY < 100 && !model.tourActive, "配置全局引擎未定位到 AI 引擎")
        try await Capture.withLiveMotion { try await stillArt() }
        let isolated = Workspace(profile: nil, root: nil, autoOnboarding: true)
        isolated.tour.next()
        isolated.handle(Message(.voicePrepare))
        isolated.handle(Message(.voiceStart))
        try require(isolated.agent.stage == .idle && isolated.agent.panel == nil, "导览期间全局快捷键唤醒了录音面板")
        isolated.tour.dismiss()
        isolated.stop()
        try launchModes(profile.appending(path: "prior"))
        print("PASS Onboarding · six native scenes, data and input isolation, dismissal, replay, deep link, reduced motion")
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
        let view = NSHostingView(rootView: TourWelcomeArt(reducedMotion: true).frame(width: 542))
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
        let a = pixels(still)
        try await Capture.settle(window)
        try require(try a.contains(where: { $0 != 0 }) && pixels(Capture.raster(view)) == a, "减少动态效果时没有使用静帧")

        view.rootView = TourWelcomeArt(reducedMotion: false).frame(width: 542)
        try await Capture.settle(window)
        let live = try Capture.raster(view)
        for label in ["MAX", "×10", "×100"] {
            guard let frame = Capture.frame(window, "tour-mark-" + label) else { throw Problem("缺少手绘字标 \(label)") }
            let area = frame.applying(CGAffineTransform(scaleX: 2, y: 2)).integral
            guard let fixed = still.cgImage?.cropping(to: area), let normal = live.cgImage?.cropping(to: area) else {
                throw Problem("未能截取手绘字标 \(label)")
            }
            let ink = try BrandChecks.pixels(fixed)
            func colored(_ p: BrandChecks.Pixel) -> Bool { Int(p.b) - Int(p.r) > 45 }
            try require(try ink == BrandChecks.pixels(normal) && ink.contains(where: colored), "字标为空或随动效变化 \(label)")
            try require(!ink.prefix(fixed.width).contains(where: colored) && !ink.suffix(fixed.width).contains(where: colored),
                        "字标笔锋触及画布上下边缘 \(label)")
        }
        print("PASS Tour art · 2× lettering, clear brush edges and identical pixels with reduced motion")
    }
}
