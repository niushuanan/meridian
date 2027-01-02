import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func checkInsetSegments(_ folder: URL?) async throws {
        let model = Scenes.make()
        let controller = DashboardWindow(model)
        let window = controller.window
        defer { window.close() }
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)
        try await Capture.settle(window)
        guard let view = window.contentView else { throw Problem("No dashboard") }
        func check(_ selected: String, _ other: String, _ name: String) async throws {
            // Selection precedes the end of the thumb spring. Sample the settled surface.
            try await Capture.settle(window)
            let active = try headerFrame(window, selected)
            let idle = try headerFrame(window, other)
            let image = try Capture.raster(view)
            var pixel = [Int](repeating: 0, count: image.samplesPerPixel)
            func sample(_ x: CGFloat, _ y: CGFloat, _ expected: [Int]) throws {
                image.getPixel(&pixel, atX: Int(2 * x), y: Int(2 * y))
                try require(zip(pixel, expected).allSatisfy { abs($0 - $1) <= 1 },
                            "\(name) · \(selected) at \(x),\(y) read \(pixel), expected \(expected)")
            }
            try require(active.height == 24 && active.midY == idle.midY, "Inconsistent segment dimensions")
            try sample(active.midX, active.minY + 2, [255, 255, 255])
            try sample(active.midX, active.minY - 1, [241, 241, 244])
            try sample(idle.midX, idle.minY + 2, [241, 241, 244])
            if let folder, let root = view.superview { try Capture.save(root, folder, "tabs-" + name) }
        }

        try await Capture.click(window, "今日时段")
        try require(model.token.forecastView == 1, "Forecast segment missed")
        try await check("今日时段", "累计走势", "token")
        model.token.position.scrollTo(id: "ranking", anchor: .top)
        try await Capture.settle(window)
        try await Capture.click(window, "按客户端")
        try require(model.token.detailTab == 1, "Breakdown segment missed")
        try await check("按客户端", "按模型", "breakdown")
        model.token.position.scrollTo(id: "lenses", anchor: .top)
        try await Capture.settle(window)
        try await Capture.click(window, "用量结构与帕累托")
        model.token.position.scrollTo(id: "lenses", anchor: .top)
        try await Capture.settle(window)
        try await Capture.click(window, "帕累托集中度")
        try require(model.token.structureTab == 1, "Insight segment missed")
        try await check("帕累托集中度", "用量构成", "lenses")
        try await Capture.click(window, ["page-\(Page.accounts.rawValue)", "卡片", "列表"])
        try require(model.accounts.layout == 0, "Account list segment missed")
        try await check("列表", "卡片", "accounts")
        try await Capture.click(window, ["page-\(Page.agent.rawValue)", "dock-open-full", "时间线", "交付总览"])
        try await check("交付总览", "时间线", "pipeline")
        try await Capture.click(window, ["page-\(Page.memory.rawValue)", "全部应用", "子进程"])
        try require(model.memory.table == 0 && model.memory.rows.count == 9, "Process count or segment lost")
        try await check("子进程", "全部应用", "memory")
        print("PASS Segments · real tab clicks and 2× track, thumb and inactive surface samples")
    }

    func headerFrame(_ window: NSWindow, _ id: String) throws -> CGRect {
        guard let rect = Capture.frame(window, id) else { throw Problem("Missing toolbar item \(id)") }
        return rect
    }

    @discardableResult
    func checkPipelineRow(_ window: NSWindow, collapsed: Bool) throws -> [CGRect] {
        let size = window.frame.size
        let compact = size == DashboardWindow.compact
        let titles = DeliveryTab.allCases.map(\.title)
        let buttons = ["focus-needs_you", "focus-working", "focus-done", "pipeline-project", "刷新打卡记录"]
        let tabs = try titles.map { try headerFrame(window, $0) }
        let title = try headerFrame(window, collapsed ? "page-switcher" : "page-title")
        let row = [title] + tabs + (try buttons.map { try headerFrame(window, $0) })
        try require(row.allSatisfy { abs($0.midY - 22) <= 0.5 && $0.minY >= 0 && $0.maxY <= 44 &&
                        $0.minX >= (collapsed ? 0 : Theme.sidebarWidth) && $0.maxX <= size.width } &&
                    zip(row, row.dropFirst()).allSatisfy { $0.maxX <= $1.minX },
                    "Misaligned or clipped toolbar at \(size): \(row)")
        for (label, rect) in zip(titles, tabs) {
            let font = NSFont.systemFont(ofSize: compact ? 11.5 : 12.5, weight: .semibold)
            let text = (label as NSString).size(withAttributes: [.font: font]).width
            try require(rect.width >= text + 10 && rect.height == 24, "Clipped \(label)")
        }
        return tabs
    }

    func testPipelineToolbar() async throws {
        let model = Scenes.make()
        let state = model.delivery
        model.navigate(.pipeline)
        let controller = DashboardWindow(model)
        let window = controller.window
        defer { window.close() }
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)

        let titles = DeliveryTab.allCases.map(\.title)
        try require(titles == ["交付总览", "时间线", "历史交付", "工作总结"] && state.tab == .factory,
                    "Overview must sit left of timeline and open by default")
        for size in [DashboardWindow.standard, DashboardWindow.compact] {
            window.setContentSize(size)
            try await Capture.settle(window)
            try await Capture.click(window, "时间线")
            try require(state.tab == .timeline, "Timeline button did not display the live queue")
            if Capture.frame(window, "attention-queue") == nil { try await Capture.settle(window) }
            let tabs = try checkPipelineRow(window, collapsed: false)
            if size == DashboardWindow.compact {
                try await Capture.click(window, "实时播报流")
                try require(state.compactPage == 1 && Capture.frame(window, "broadcast-feed") != nil, "No feed")
                try await Capture.click(window, "注意力队列")
            } else {
                let queue = try headerFrame(window, "attention-queue")
                let feed = try headerFrame(window, "broadcast-feed")
                try require(abs(queue.width / (queue.width + feed.width) - 0.58) < 0.01, "Unexpected timeline split")
            }
            try await Capture.click(window, "pipeline-project")
            try checkOpenFilter(window, "pipeline-project")
            NSApp.sendEvent(key("\u{1b}", code: 53, cmd: false, window))
            try await Capture.settle(window)
            for (index, label) in titles.enumerated() {
                try await Capture.click(window, label)
                try require(state.tab.rawValue == index && (try titles.map { try headerFrame(window, $0) }) == tabs,
                            "Tab moved or failed to activate: \(label)")
            }
            try await Capture.click(window, "focus-done")
            try require(state.tab == .factory && state.queue.count == 2 &&
                        state.stageFocusID == state.workflow.terminal.rawValue &&
                        state.queue.allSatisfy { $0.state == .done && $0.latest.stage == state.workflow.terminal }, "Today filter includes old deliveries")
            try await Capture.click(window, "focus-done")
            print("PASS Toolbar · \(Int(size.width))×\(Int(size.height)) · four tabs and three filters · 44pt")
        }
    }

    // Sample the outermost half point along all four edges of the open trigger.
    func checkOpenFilter(_ window: NSWindow, _ id: String) throws {
        guard let view = window.contentView, let rect = Capture.frame(window, id),
              let surface = SelectSurface.current(in: window) else { throw Problem("Missing filter \(id)") }
        try checkEdges(rect, surface.optionsRect, width: view.bounds.width, id: id)
        try require(rect.height == 28 && surface.optionsRect.minY >= rect.maxY, "Popup covers \(id)")
        let image = try Capture.raster(view)
        let left = Int((2 * rect.minX).rounded()), right = Int((2 * rect.maxX).rounded()) - 1
        let top = Int((2 * rect.minY).rounded()), bottom = top + 55
        var pixel = [Int](repeating: 0, count: image.samplesPerPixel)
        func check(_ x: Int, _ y: Int) throws {
            image.getPixel(&pixel, atX: x, y: y)
            guard (224...238).contains(pixel[0]), abs(pixel[0] - pixel[1]) <= 1,
                  (2...4).contains(pixel[2] - pixel[0]) else {
                throw Problem("\(id) unexpected outline at \(x),\(y) · \(pixel)")
            }
        }
        for x in (left + 20)...(right - 20) {
            try check(x, top)
            try check(x, bottom)
        }
        for y in (top + 20)...(bottom - 20) {
            try check(left, y)
            try check(right, y)
        }
        print("PASS Borderless filter · \(id) · \(rect) · 2× four edges")
    }
}
