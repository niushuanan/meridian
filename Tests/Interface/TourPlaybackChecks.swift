import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension OnboardingChecks {
    static func checkInteractiveFlow(model: Workspace, window: NSWindow, work: URL,
                                     repo: URL, store: ConfigStore) async throws {
        guard let root = window.contentView?.superview else { throw Problem("主窗未挂载") }
        let tour = model.tour

        func frame(_ id: String) throws -> CGRect {
            guard let rect = Capture.frame(window, id) else { throw Problem("未显示 \(id)") }
            return rect
        }
        func click(_ id: String) async throws { try await Capture.click(window, id) }
        func typeIn(_ id: String, _ text: String) async throws {
            try await click(id)
            guard let editor = window.firstResponder as? NSTextView else { throw Problem("未能聚焦输入框 \(id)") }
            editor.selectAll(nil)
            editor.insertText(text, replacementRange: editor.selectedRange())
            try await Capture.settle(window)
        }
        func verifyCard(_ index: Int, size: String) async throws {
            let step = tour.stations[index]
            try require(tour.phase == .spotlight(index) && tour.currentStep == step && model.page == step.page,
                        "步骤与真实页面未同步 \(step.rawValue)")
            let rect = try frame("tour-callout")
            try require(root.bounds.contains(rect), "直填浮窗越界 \(step.rawValue)-\(size) · \(rect)")
            let pageLabel = "\(index + 1) / \(tour.stations.count)"
            for id in ["tour-title", "tour-body", "tour-close", "tour-back", "tour-next", pageLabel] {
                try require(try rect.contains(frame(id)), "浮窗内控件越界 \(id) · \(step.rawValue)-\(size)")
            }
            if size == "standard" {
                try checkScrimContrast(root, card: rect)
                try Capture.save(root, work, "tour-\(step.rawValue)-standard")
            } else {
                try Capture.save(root, work, "tour-\(step.rawValue)-\(size)")
            }
        }

        window.setContentSize(DashboardWindow.standard)
        try await Capture.settle(window)
        // Step 1: Commander — choose AI engine + bind a workspace directory directly in config
        try await verifyCard(0, size: "standard")
        try await click("tour-engine-codex")
        try require(try store.load().runtime.defaultProvider == "codex", "第 1 步选择 AI 引擎未落盘")
        model.config.save { draft in
            draft.workspaces.append(.init(id: "ws-demo", path: repo.path, name: "demo-repo"))
        }
        try await Capture.settle(window)
        try Capture.save(root, work, "tour-commander-filled")

        // Step 2: Overview — auto-reuses Step 1 folder, edits CI adapter + Git alias
        try await click("tour-next")
        try await verifyCard(1, size: "standard")
        try await click("GitHub")
        try require(try store.load().workspaces.first?.ciAdapter == .github, "第 2 步 CI 平台未落盘")
        try await typeIn("tour-git-aliases", "dev, builder")
        let rightArrow = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                          context: nil, characters: "\u{f703}", charactersIgnoringModifiers: "\u{f703}",
                                          isARepeat: false, keyCode: 124)!
        NSApp.sendEvent(rightArrow)
        try await Capture.settle(window)
        try require(tour.currentStep == .overview, "输入文字时右箭头误触发了切步")
        window.makeFirstResponder(nil)
        try await Capture.settle(window)
        try require(try store.load().gitAuthorAliases == ["dev", "builder"], "第 2 步 Git 别名未落盘")

        // Step 3: Accounts
        try await click("tour-next")
        try await verifyCard(2, size: "standard")

        // Step 4: Monitor — reuses Step 1 repo, fills SSH target and saves to 0600 targets.json
        try await click("tour-next")
        try await verifyCard(3, size: "standard")
        try await typeIn("tour-monitor-name", "测试站")
        try await typeIn("tour-monitor-host", "10.0.0.8")
        try await typeIn("tour-monitor-user", "deploy")
        try await click("tour-monitor-save")
        let saved = try store.load()
        let savedConns = try store.monitorConnections(for: saved.monitor.targets)
        try require(saved.monitor.enabled && saved.monitor.defaultWorkspace == repo.path &&
                    saved.monitor.targets.first?.name == "测试站" &&
                    savedConns.values.first?.hosts == ["10.0.0.8"] &&
                    savedConns.values.first?.user == "deploy",
                    "第 4 步监控环境与 SSH 凭据未落盘")
        try Capture.save(root, work, "tour-monitor-filled")

        // Step 5: Pipeline — toggle Agent directly in config
        try await click("tour-next")
        try await verifyCard(4, size: "standard")
        let hadCodex = model.config.value.agent("codex")?.enabled == true
        try await click("tour-agent-codex")
        try require((try store.load().agent("codex")?.enabled == true) == !hadCodex, "第 5 步 Agent 开关未落盘")

        // Compact window check across all 5 steps in reverse
        window.setContentSize(DashboardWindow.compact)
        try await Capture.settle(window)
        for index in tour.stations.indices.reversed() {
            try await verifyCard(index, size: "compact")
            if index > 0 { try await click("tour-back") }
        }
        window.setContentSize(DashboardWindow.standard)
        try await Capture.settle(window)
        for _ in 0..<tour.stations.count { try await click("tour-next") }
        print("PASS Tour · 5 interactive spotlight steps, real config persistence, typing isolation and compact layout")
    }

    private static func checkScrimContrast(_ root: NSView, card: CGRect) throws {
        let image = try Capture.raster(root)
        func brightness(_ x: CGFloat, _ y: CGFloat) -> Int {
            var pixel = [Int](repeating: 0, count: image.samplesPerPixel)
            image.getPixel(&pixel, atX: Int(x * 2), y: Int(y * 2))
            return pixel[0]
        }
        let panel = brightness(card.midX, card.minY + 10)
        let dimmed = brightness(root.bounds.maxX - 18, root.bounds.maxY - 18)
        try require(panel > 245 && dimmed < 225, "遮罩或白卡亮度对比异常 \(dimmed) / \(panel)")
    }
}
