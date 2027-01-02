import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testWindowChrome(output: URL? = nil) async throws {
        try checkSidebarPreference()
        try await checkAgentName(output)
        let model = Scenes.make()
        let controller = DashboardWindow(model)
        let window = controller.window
        defer { window.close() }
        // All events target this window directly. Re-activating the app between
        // clicks can dismiss an open menu when another app takes focus back.
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)
        guard let root = window.contentView?.superview else { throw Problem("Missing native window") }
        func finishSlide() async throws {
            // During a move transition SwiftUI keeps the outgoing search control mounted.
            let outgoing = model.sidebarCollapsed ? "sidebar-name" : "sidebar-separator"
            if Capture.frame(window, outgoing) != nil { try await Capture.settle(window) }
        }
        func clickTop(_ name: String) async throws {
            let frame = try headerFrame(window, name)
            try await Capture.click(window, x: frame.midX, y: frame.minY + 4)
            if name == "sidebar-toggle" { try await finishSlide() }
        }
        func shortcut(_ text: String, _ code: UInt16, command: Bool = true) async throws {
            NSApp.sendEvent(key(text, code: code, cmd: command, window))
            try await Capture.settle(window)
            if text == "\\" { try await finishSlide() }
        }
        func shot(_ name: String) async throws {
            guard let output else { return }
            let suffix = window.frame.size == DashboardWindow.compact ? "-compact" : ""
            try Capture.save(root, output, name + suffix)
        }
        for size in [DashboardWindow.standard, DashboardWindow.compact] {
            window.setContentSize(size)
            model.delivery.tab = .timeline
            try await Capture.settle(window)
            try require(window.frame.size == size && window.minSize == DashboardWindow.compact,
                        "Toolbar changed window size \(window.frame.size) or minimum \(window.minSize)")
            try require(Capture.frame(window, "page-\(Page.pipeline.rawValue)") == nil, "Delivery Board must not appear in top-left sidebar")
            for page in model.sidebarPages {
                try await Capture.click(window, "page-\(page.rawValue)")
                try require(model.page == page && !model.sidebarCollapsed, "Sidebar missed \(page)")
                try checkHeader(window, collapsed: false)
                if page == .token {
                    try await shot("01-token-expanded")
                    if size == DashboardWindow.standard, let output {
                        try await Capture.click(window, ["token-filters", "CNY"])
                        try await Capture.enterSampleRate(window)
                        try await shot("01h-cny-input")
                        try Capture.flush()
                        let data = try Data(contentsOf: output.appending(path: "01h-cny-input.png"))
                        guard let image = NSBitmapImageRep(data: data) else { throw Problem("无法读取汇率输入框截图") }
                        try UsageSurfaceChecks(image, "01h-cny-input").check()
                        try await Capture.click(window, ["USD", "token-filters"])
                    }
                    try await clickTop("30 天")
                    try await clickTop("token-filters")
                    try require(model.token.range == 2 && model.token.filtersOpen, "Title bar intercepted token controls")
                    model.token.reset()
                }
                if page == .accounts && size == DashboardWindow.standard {
                    try Screens.accountMarks(Capture.raster(root), "02-codex-accounts")
                }
                if page == .board { try await shot("02a-board-expanded") }
            }
            try await Capture.click(window, "sidebar-settings")
            try require(model.page == .settings && !model.sidebarCollapsed, "Footer settings control missed settings")
            try await Capture.click(window, "page-\(Page.agent.rawValue)")
            try await shortcut(",", 43)
            try require(model.page == .settings, "⌘, did not open settings")
            try await Capture.click(window, ["page-\(Page.agent.rawValue)", "dock-open-full"])
            try require(model.page == .pipeline, "Dock full-board button did not open pipeline")
            try checkHeader(window, collapsed: false)
            try await shot("02-pipeline-expanded")
            try await clickTop("sidebar-toggle")
            try require(model.sidebarCollapsed && Capture.frame(window, "sidebar-name") == nil,
                        "Click did not collapse the sidebar")
            try checkHeader(window, collapsed: true)
            try checkPipelineRow(window, collapsed: true)
            let queue = try headerFrame(window, "attention-queue")
            let feed = try headerFrame(window, "broadcast-feed")
            try require(queue.minX == 0 && feed.maxX == size.width && abs(queue.width - size.width * 0.58) < 1,
                        "Timeline did not reclaim the sidebar: \(queue), \(feed)")
            try await clickTop("交付总览")
            try require(model.delivery.tab == .factory, "Overview missed the upper half of the tab")
            try await waitForControl(window, "column-code") {
                Capture.frame(window, "attention-queue") == nil
            }
            try await shot("03-overview-collapsed")
            for next in [Page.memory, .accounts, .token, .agent, .settings] {
                let primary = model.page == .pipeline ? model.sidebarPages + [.pipeline] : model.sidebarPages
                let pages = primary + [.settings]
                guard let index = pages.firstIndex(of: next) else { throw Problem("Missing page in the switcher") }
                let title = try headerFrame(window, "page-switcher")
                try await clickTop("page-switcher")
                guard let list = SelectSurface.current(in: window)?.optionsRect else {
                    throw Problem("No page list on \(model.page) at \(size), key=\(window.isKeyWindow)")
                }
                try require(list.minX == title.minX && list.minY >= Theme.headerHeight && list.maxX <= size.width &&
                            list.height == CGFloat(pages.count) * SelectMetrics.row + 12, "\(model.page) switcher detached or clipped · \(list) from \(title)")
                if next == .memory { try await shot("05-page-switcher") }
                let y = list.minY + 6 + (CGFloat(index) + 0.5) * SelectMetrics.row
                try await Capture.click(window, x: list.midX, y: y)
                try require(model.page == next && model.sidebarCollapsed && SelectSurface.current(in: window) == nil,
                            "Selecting \(next) changed the sidebar or left the list open")
                if next != .settings { try checkHeader(window, collapsed: true) }
                if next == .memory { try await shot("04-memory-collapsed") }
            }
            guard let agentIndex = model.sidebarPages.firstIndex(of: .agent) else { throw Problem("Agent is hidden") }
            try await shortcut(String(agentIndex + 1), 18)
            try require(model.page == .agent, "A business shortcut could not leave settings")
            model.navigate(.pipeline)
            model.delivery.tab = .factory
            try await Capture.settle(window)
            try await clickTop("搜索或提问")
            try require(model.commands.visible, "Search did not open the command bar")
            try await waitForControl(window, "搜索或提问") { window.firstResponder is NSTextView }
            guard let editor = window.firstResponder as? NSTextView else { throw Problem("Missing command editor") }
            editor.insertText("监控看板", replacementRange: editor.selectedRange())
            try await Capture.settle(window)
            try require(model.commands.query == "监控看板" && model.choices.first?.action == .page(.board),
                        "Search did not match the monitor board")
            try await shot("06-search-board")
            try await shortcut("\u{1B}", 53, command: false)
            try require(model.commands.visible && model.commands.query.isEmpty, "Escape did not clear the query")
            try await shortcut("\u{1B}", 53, command: false)
            try require(!model.commands.visible && model.sidebarCollapsed && model.delivery.tab == .factory,
                        "Search or navigation lost the collapsed overview")
            try await Capture.click(window, "page-switcher")
            try await shortcut("\\", 42)
            try require(!model.sidebarCollapsed && SelectSurface.current(in: window) == nil, "⌘\\ left the menu open")
            try await shortcut("\\", 42)
            try require(model.sidebarCollapsed, "⌘\\ did not collapse the sidebar")
            try await clickTop("sidebar-toggle")
            try require(!model.sidebarCollapsed && model.delivery.tab == .factory, "Handle did not restore the overview")
            try checkHeader(window, collapsed: false)
            print("PASS Chrome · \(size) · 44pt / 22pt · \(model.sidebarPages.count + 1) pages, search, switcher, both toggle paths, full timeline")
        }

        // Keep the decision card and today's completed row in view together at 960×640.
        model.delivery.project = "Limix"
        try await clickTop("时间线")
        try await checkDrawer(window, model.delivery)
        // The drawer and the card can still be moving after the standard capture delay.
        for id in ["expand-work-0", "today-fold"] {
            let deadline = ContinuousClock.now + .seconds(1)
            while Capture.frame(window, "decision-drawer") != nil || Capture.frame(window, id) == nil {
                guard ContinuousClock.now < deadline else {
                    try await shot("timeline-" + id)
                    throw Problem("Timeline control did not appear after transition: \(id)")
                }
                try await Task.sleep(for: .milliseconds(16))
            }
            try await Capture.click(window, id)
        }
        for collapsed in [true, false] {
            try await clickTop("sidebar-toggle")
            try require(model.sidebarCollapsed == collapsed && (Capture.frame(window, "broadcast-feed") != nil) == collapsed,
                        "Timeline did not cross the compact breakpoint")
            let card = try headerFrame(window, "expand-work-0")
            try require(Capture.frame(window, "展开") == card, "Sidebar reopened a folded decision card")
            try require(Capture.frame(window, "queue-work-5") != nil, "Sidebar hid today's completed work")
        }
        print("PASS Compact timeline · drawer drag area and dismissal · both folds survive sidebar toggles")
    }

    private func checkDrawer(_ window: NSWindow, _ state: DeliveryState) async throws {
        try await Capture.click(window, "queue-work-0")
        try await Capture.settle(window)
        let drawer = try headerFrame(window, "decision-drawer")
        let point = NSPoint(x: drawer.midX, y: window.frame.height - Theme.headerHeight / 2)
        guard let root = window.contentView?.superview,
              let handle = root.hitTest(root.convert(point, from: nil)) as? WindowHandle.Handle else {
            throw Problem("Drawer header lost window dragging")
        }
        try require(handle.bounds.size == CGSize(width: drawer.width, height: Theme.headerHeight),
                    "Drag area must cover only the drawer header")
        try await Capture.click(window, "关闭任务详情")
        try require(state.inspected == nil, "Drawer handle intercepted close")
        try await Capture.settle(window)
        try await Capture.click(window, "queue-work-0")
        try await Capture.settle(window)
        try require(state.inspected != nil, "Drawer did not reopen")
        try await Capture.focusForGesture(window)
        try await Capture.click(window, x: drawer.minX - 30, y: drawer.midY)
        try require(state.inspected == nil, "Clicking the backdrop did not close the drawer")
    }

    private func checkSidebarPreference() throws {
        let suite = UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        let store = ConfigStore(profile: URL.currentDirectory().appending(path: suite))
        defer { prefs.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: store.profile) }
        func reopen() -> Workspace {
            Workspace(profile: store.profile, root: store.root, preferences: prefs)
        }
        try store.update { $0.home = "settings" }
        prefs.set("旧助手", forKey: "agentDisplayName")
        reopen().sidebarCollapsed = true
        try require(try store.load().agentDisplayName == "旧助手" && prefs.object(forKey: "agentDisplayName") == nil,
                    "未将旧名称一次性迁入配置")
        let sample = Workspace(profile: nil, root: nil, preferences: prefs)
        try require(!sample.sidebarCollapsed && reopen().sidebarCollapsed, "Preferences missing or leaking into sample")
        reopen().sidebarCollapsed = false
        try require(!reopen().sidebarCollapsed, "Expanded state did not persist")
        let live = reopen()
        try require(live.page == .settings && !live.visiblePrimaryPages.isEmpty, "设置首页被侧栏覆盖")
        try store.apply(Data(#"{"agentDisplayName":"我的助手"}"#.utf8))
        live.config.reload()
        try require(live.title(for: .agent) == "我的助手", "CLI 改名未同步")
        live.agentNameDraft = "  小助手  "
        live.saveAgentName()
        sample.agentNameDraft = String(repeating: "云", count: 24)
        sample.saveAgentName()
        try require(sample.agentName.count == 20 && reopen().agentName == "小助手",
                    "Name length, persistence or sample isolation")
        live.agentNameDraft = "   "
        live.saveAgentName()
        try require(reopen().agentName == "Commander", "Blank name did not restore the default")
    }

    private func checkHeader(_ window: NSWindow, collapsed: Bool) throws {
        guard let content = window.contentView, let root = content.superview else { throw Problem("No window content") }
        func hit(_ x: CGFloat, _ y: CGFloat) -> NSView? {
            root.hitTest(root.convert(NSPoint(x: x, y: window.frame.height - y), from: nil))
        }
        let width = window.frame.width
        let origin = collapsed ? 0 : Theme.sidebarWidth
        let header = try headerFrame(window, "page-header")
        try require(header == CGRect(x: origin, y: 0, width: width - origin, height: 44), "Header \(header)")
        let toggle = try headerFrame(window, "sidebar-toggle")
        let search = try headerFrame(window, "搜索或提问")
        var right: CGFloat = 0
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = window.standardWindowButton(kind), !button.isHiddenOrHasHiddenAncestor,
                  button.isEnabled else { throw Problem("Missing native window button \(kind)") }
            let rect = button.convert(button.bounds, to: nil)
            right = max(right, rect.maxX)
            try require(window.frame.height - rect.midY == 22 &&
                        [17, 22, 27].allSatisfy { hit(rect.midX, $0)?.isDescendant(of: button) == true },
                        "Traffic light \(kind) misplaced or covered: \(rect), height \(window.frame.height)")
        }
        // AppKit keeps the top-right corner for diagonal resizing.
        try require(toggle.midY == 22 && hit(width - 7, 22) is WindowHandle.Handle &&
                    hit(right + 5, 22) is WindowHandle.Handle, "Header margins lost window dragging")
        if collapsed {
            let separator = try headerFrame(window, "sidebar-separator")
            let title = try headerFrame(window, "page-switcher")
            try require(right < search.minX && search.maxX < toggle.minX && toggle.maxX < separator.minX &&
                        separator.maxX < title.minX && separator.height == 14 &&
                        [search, separator, title].allSatisfy { $0.midY == 22 },
                        "Collapsed at \(width)pt · lights end \(right), search \(search), toggle \(toggle), separator \(separator), title \(title)")
        } else {
            let mark = try headerFrame(window, "sidebar-mark")
            let name = try headerFrame(window, "sidebar-name")
            let title = try headerFrame(window, "page-title")
            try require(right < mark.minX && mark.maxX < name.minX && name.maxX < toggle.minX &&
                        toggle.maxX <= origin && search.minY == 52 && title.minX >= origin &&
                        [mark, name, title].allSatisfy { abs($0.midY - 22) <= 0.5 && hit($0.midX, 22) is WindowHandle.Handle },
                        "Brand, handle, title or search misplaced: \(mark), \(name), \(toggle), \(title), \(search)")
        }
        let image = try Capture.raster(content)
        var pixel = [Int](repeating: 0, count: image.samplesPerPixel)
        for x in Int(origin * 2)..<image.pixelsWide {
            image.getPixel(&pixel, atX: x, y: 87)
            try require(pixel.starts(with: [236, 236, 240]), "Missing rule at \(x),87: \(pixel)")
            image.getPixel(&pixel, atX: x, y: 86)
            try require(pixel.starts(with: [255, 255, 255]), "Double rule at \(x),86: \(pixel)")
        }
        if !collapsed {
            image.getPixel(&pixel, atX: 200, y: 87)
            try require(pixel.starts(with: [244, 244, 246]), "Unexpected line across sidebar")
        }
    }
}
