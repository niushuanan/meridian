import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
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
            try require(rect.width >= text + 10 && rect.height == 27, "Clipped \(label)")
        }
        return tabs
    }

    func testPipelineToolbar() async throws {
        let model = Scenes.make()
        let state = model.delivery
        model.navigate(.pipeline)
        let controller = DashboardWindow(model)
        let window = controller.window
        let previous = NSWorkspace.shared.frontmostApplication
        defer { window.close(); if NSApp.isActive { previous?.activate() } }
        controller.show(activate: true)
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
                        state.queue.allSatisfy { $0.state == .done }, "Today filter includes old deliveries")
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
