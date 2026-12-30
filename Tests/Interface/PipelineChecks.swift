import AppKit
@testable import Dashboard
@testable import MenuPanel
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testPipelineCache(_ work: URL) async throws {
        let profile = work.appending(path: "skill-cache")
        defer { try? FileManager.default.removeItem(at: profile) }
        let store = ConfigStore(profile: profile)
        var config = Scenes.legacyConfig
        config.monitor = MonitorConfig()
        config.agents.append(.init(id: "reader", name: "仅查看"))
        config.agents.append(.init(id: "paused", name: "已停用", enabled: false, skillDir: "~/paused"))
        try store.save(config)
        let state = DeliveryState(root: store.root, profile: profile, now: Scenes.now, actions: Scenes.inertConversations)
        defer { state.stop() }
        let sample = SkillInstallation(profile: profile, executable: Bundle.main.executableURL!, agents: config.agents)
        try sample.install(sample.clients)
        state.start()
        await state.reload().value
        await state.skillCheck?.value
        try require(state.installed == WorkClient.builtins.map(\.client) && state.skillAgents.count == 5,
                    "Skill status must include every enabled agent with a directory")
        // A ledger refresh must not reopen the templates. The sync event invalidates the cached result.
        let fixture = profile.appending(path: ".claude/skills/meridian/SKILL.md")
        try FileManager.default.removeItem(at: fixture)
        config.agents[2].name = "评审助手"
        config.workflow = WorkflowConfig()
        state.configure(config)
        await state.reload().value
        await state.skillCheck?.value
        try require(state.installed.contains(.claudeCode) && state.agents[2].name == "评审助手",
                    "An unrelated configuration change or ledger refresh re-read the Skill templates")
        let channel = FactoryLedger(root: store.root).channel
        DistributedNotificationCenter.default().postNotificationName(FactoryLedger.skillsChanged, object: channel,
                                                                      userInfo: nil, deliverImmediately: true)
        let until = ContinuousClock.now + .seconds(2)
        while state.installed.contains(.claudeCode), ContinuousClock.now < until {
            try await Task.sleep(for: .milliseconds(20))
        }
        try require(!state.installed.contains(.claudeCode) && state.installed.count == 4,
                    "Skill change notification did not refresh sync status")
        print("PASS Skill cache · 5 configured directories, disabled and directory-free agents, selective refresh")
    }

    func testFactoryNotifications(_ work: URL) async throws {
        guard let binary = ProcessInfo.processInfo.environment["MERIDIAN_RELEASE_BINARY"] else {
            throw Problem("Missing signed CLI")
        }
        let profile = work.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: profile) }
        let root = profile.appending(path: "Library/Application Support/BigBrother")
        var config = Scenes.legacyConfig
        config.monitor = MonitorConfig()
        config = try ConfigStore(profile: profile, root: root).save(config)
        let ledger = FactoryLedger(root: root)
        let state = DeliveryState(root: root, profile: profile, now: Date(), actions: Scenes.inertConversations)
        state.configure(config)
        state.start()
        await state.reload().value
        try require(state.data.tasks.isEmpty && state.installed.isEmpty, "Expected an empty test profile")
        let panel = StatusPanel(PanelContent())
        let initialHeight = panel.preferredSize.height
        var selected: PanelAction?
        panel.activate = { selected = $0 }
        var notices = 0
        let token = ledger.observe {
            notices += 1
            panel.content.tasks = (try? ledger.active()) ?? []
        }
        defer {
            state.stop()
            DistributedNotificationCenter.default().removeObserver(token)
        }
        func report(_ args: [String], expected: Int32 = 0) throws {
            let process = Process(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: binary)
            process.arguments = args + ["--json"]
            process.environment = ["MERIDIAN_TEST_HOME": profile.path, "TMPDIR": FileManager.default.temporaryDirectory.path + "/"]
            process.standardOutput = output
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            try require(process.terminationStatus == expected, "Unexpected CLI result: " + String(decoding: data, as: UTF8.self))
        }
        func waitFor(_ label: String, _ test: () -> Bool) async throws {
            for _ in 0..<100 {
                if test() { return }
                try await Task.sleep(for: .milliseconds(25))
            }
            throw Problem("Missing distributed notification: \(label), notices=\(notices), \(state.notice)")
        }
        let check = SkillInstallation(profile: profile, executable: Bundle.main.executableURL!, agents: config.agents)
        let codex = profile.appending(path: ".codex/skills/meridian")
        try FileManager.default.createDirectory(at: codex.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: codex, withDestinationURL: profile)
        try report(["skill", "install", "--target", "all"], expected: 1)
        try require(!check.ready(.antigravity), "Codex 目录异常时不应单独更新 Antigravity")
        try FileManager.default.removeItem(at: codex)
        try report(["skill", "install", "--target", "all"])
        try require(check.clients.count > 2 && check.clients.allSatisfy(check.ready), "Cannot verify packaged skill on disk")
        try await waitFor("skill installation") { state.installed == check.clients }
        try report(["work", "update", "--client", "codex", "--project", "设计", "--id", "demo", "--title", "录屏",
                    "--step", "验收", "--progress", "75", "--note", "两台机器都试过啦。"])
        try await waitFor("open") { state.queue.first?.id == "demo" && panel.content.tasks.first?.progress == 75 }
        try require(state.queue.first?.latest.stage == .verify, "验收任务未进入 04")
        try report(["work", "update", "--id", "demo", "--client", "antigravity", "--step", "复核",
                    "--stage", "verify", "--state", "needs_you", "--ask", "现在合入吗？"])
        try await waitFor("handoff") { state.decision?.sources.count == 2 && panel.content.tasks.first?.headline == "现在合入吗？" }
        try require(state.decision?.latest.stage == .ok && panel.content.tasks.first?.stage == .ok,
                    "换端带着 verify 等拍板，主窗和菜单栏应同时进入 05")
        let layout = panel.layoutInfo
        try require(layout.size.height > initialHeight, "菜单面板没有展开任务行")
        let point = NSPoint(x: 94, y: layout.pipeline.minY + layout.tasks[0].frame.midY)
        let target = panel.subviews.compactMap { $0 as? NSButton }.first { $0.frame.contains(point) }
        target?.performClick(nil)
        try require(selected?.message?.id == "work:demo", "菜单里的打卡未指向对应任务")
        try report(["work", "done", "--id", "demo", "--note", "录屏收好啦。", "--deliverable", "双机实测录像"])
        try await waitFor("finish") {
            state.history.first?.deliverable == "双机实测录像" && panel.content.tasks.isEmpty &&
                panel.preferredSize.height == initialHeight
        }
        try require(state.data.feed.count == 3 && notices == 3, "Duplicate or missing check-ins")
        print("PASS Signed CLI → distributed notifications → dashboard and menu row click · install, start, handoff, finish")
        try await testManualCompletion(profile.appending(path: "manual"))
        let conversationID = UUID().uuidString.lowercased()
        let link = WorkSource(.antigravity, conversationID, title: "交班清单")
        let named = WorkSource(.antigravity, "", title: link.title)
        try require(LaunchFeedback(link, agent: config.agents.identity(link.client), result: .needsAccessibility).title == "已复制会话 ID" &&
                    LaunchFeedback(named, agent: config.agents.identity(named.client), result: .needsAccessibility).title == "已复制对话标题", "权限提示与复制内容不符")
        try await testMediaControls(profile.appending(path: "media"))
    }

    func testPalette() throws {
        let image = NSImage(size: CGSize(width: 64, height: 64), flipped: false) { rect in
            NSColor(deviceRed: 0.08, green: 0.78, blue: 0.23, alpha: 1).setFill()
            rect.fill()
            NSColor(deviceRed: 0.95, green: 0.25, blue: 0.05, alpha: 1).setFill()
            CGRect(x: 0, y: 0, width: 8, height: 64).fill()
            return true
        }
        let rgb = MemoryArtwork.dominant(image)
        try require((rgb >> 8) & 255 > 170 && (rgb >> 16) < 40 && (rgb & 255) < 90, "Dominant icon color")
        print("PASS Memory artwork · dominant color from native 12-bin hue calculation")
    }
}
