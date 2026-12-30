import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testScrollIndicators(_ work: URL) async throws {
        let model = Scenes.make()
        let controller = DashboardWindow(model, size: DashboardWindow.compact)
        let window = controller.window
        defer { model.agent.stop(); window.close() }
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)
        try await Capture.settle(window)
        guard let root = window.contentView else { throw Problem("Missing dashboard root view") }
        guard let stack = mountedStack(in: root) else { throw Problem("Missing MountedPages.Stack") }

        for page in Page.allCases {
            model.navigate(page)
            if page == .agent {
                Scenes.composed(model.agent)
                model.agent.prompt = (1...24).map { "第 \($0) 行长文本用于验证提示词编辑器的滚动与无滑条表现。" }.joined(separator: "\n")
            } else if page == .board {
                let today = model.board.snapshot.today
                let extra = (1...5).map { i in
                    BoardPin(id: "scroll-brief-\(i)", day: today, environment: "Limix 主站", kind: .perf,
                             title: "第 \(i) 条巡检发现用于验证简报列表超出 280pt 时隐藏滚动条并正常滚动",
                             createdAt: Scenes.now.addingTimeInterval(Double(100 + i)))
                }
                model.board.snapshot = BoardSnapshot(
                    pins: model.board.snapshot.entries.map(\.pin) + extra,
                    runs: model.board.snapshot.runs, now: Scenes.now
                )
            }
            try await Capture.settle(window)
            let visible = stack.subviews.filter { !$0.isHidden && $0.alphaValue > 0 }
            try require(visible.count == 1, "page \(page) expected 1 active host, got \(visible.count)")
            let pageScrolls = try requireHiddenScrollers(in: visible[0], label: "page \(page)")
            try require(!pageScrolls.isEmpty, "page \(page) mounted zero scroll views")
            _ = try requireHiddenScrollers(in: root, label: "window on \(page)")
            if page == .board {
                guard let brief = Capture.target(window, "board-brief-covers")?.enclosingScrollView else {
                    throw Problem("Missing board brief scroll view")
                }
                try await verifyScroll(brief.contentView, in: window, dy: 200, label: "board brief")
            } else if page == .agent {
                guard let editor = model.agent.editor?.enclosingScrollView else {
                    throw Problem("Missing PromptEditor scroll view")
                }
                editor.contentView.scroll(to: .zero)
                editor.reflectScrolledClipView(editor.contentView)
                try await Capture.settle(window)
                try await verifyScroll(editor.contentView, in: window, dy: 160, label: "PromptEditor")
            } else if page == .settings {
                try await verifyScroll(pageScrolls[0], in: window, dy: 240, label: "settings")
            }
        }

        // WorkspaceView root overlay: CommandPalette.
        let beforePalette = try requireHiddenScrollers(in: root, label: "before CommandPalette")
        Scenes.answer(model)
        model.commands.answer = (1...16).map { "第 \($0) 条查证结论：窗口根部已全局禁用滚动滑条。" }.joined(separator: "\n")
        try await Capture.settle(window)
        let afterPalette = try requireHiddenScrollers(in: root, label: "CommandPalette")
        let addedPalette = afterPalette.filter { candidate in !beforePalette.contains { $0 === candidate } }
        try require(!addedPalette.isEmpty, "CommandPalette mounted zero new scroll views")
        guard let answerScroll = addedPalette.first(where: {
            ($0.documentView?.bounds.height ?? 0) > $0.bounds.height
        }) else {
            throw Problem("CommandPalette mounted zero overflowing scroll views")
        }
        try await verifyScroll(answerScroll, in: window, dy: 120, label: "CommandPalette answer")
        model.commands.visible = false
        try await Capture.settle(window)

        // SelectSurface root: overflowing OptionList dropdown.
        model.navigate(.board)
        let original = model.board.snapshot
        let pins = (1...12).map { i in
            BoardPin(id: "env-\(i)", day: original.today, environment: "环境站点 \(i)", kind: .perf,
                     title: "环境 \(i) 巡检样例", summary: "用于撑开下拉列表",
                     createdAt: Scenes.now.addingTimeInterval(Double(i)))
        }
        model.board.snapshot = BoardSnapshot(pins: pins, runs: original.runs, now: Scenes.now)
        try await Capture.settle(window)
        try await Capture.click(window, "board-env-filter")
        guard let surface = SelectSurface.current(in: window) else {
            throw Problem("SelectSurface did not open for board-env-filter")
        }
        let surfaceScrolls = try requireHiddenScrollers(in: surface, label: "SelectSurface")
        try require(!surfaceScrolls.isEmpty, "SelectSurface mounted zero scroll views")
        try await verifyScroll(surfaceScrolls[0], in: window, dy: 180, label: "SelectSurface options")
        surface.dismiss()
        try await Capture.settle(window)

        // AgentHudPanel root: AppKit PromptEditor + overflowing SwiftUI PresetDropdown.
        var config = Scenes.legacyConfig
        config.routing.presets = (1...7).map { RouterPreset(id: "scroll-\($0)", name: "滚动预设 \($0)", suffix: "输出验收结果") }
        let hudModel = Scenes.make(config: config)
        let agent = hudModel.agent
        defer { agent.stop() }
        agent.stage = .composing
        agent.pose = .readyToConfirm
        agent.poster = 0.4
        agent.prompt = (1...20).map { "HUD 第 \($0) 行草稿" }.joined(separator: "\n")
        let panel = AgentHudPanel(agent)
        defer { panel.hide() }
        guard let hudRoot = panel.contentView else { throw Problem("Missing AgentHudPanel root view") }
        Capture.isolatePointer(in: panel)
        panel.orderBack(nil)
        try await Capture.settle(panel)
        try await Capture.click(panel, "agent-preset")
        let hudScrolls = try requireHiddenScrollers(in: hudRoot, label: "AgentHudPanel")
        try require(hudScrolls.count >= 2, "AgentHudPanel expected PromptEditor + PresetDropdown, got \(hudScrolls.count)")
        guard let presetScroll = Capture.target(panel, "agent-preset-scroll-1")?.enclosingScrollView else {
            throw Problem("Missing HUD preset scroll view")
        }
        try await verifyScroll(presetScroll.contentView, in: panel, dy: 240, label: "AgentHudPanel presets")
        print("PASS Scrollbars · \(Page.allCases.count) pages without scrollers · native scrolling in brief, editor, answer, options and presets")
    }

    private func mountedStack(in view: NSView) -> MountedPages.Stack? {
        if let stack = view as? MountedPages.Stack { return stack }
        for child in view.subviews {
            if let stack = mountedStack(in: child) { return stack }
        }
        return nil
    }

    private func requireHiddenScrollers(in root: NSView, label: String) throws -> [NSClipView] {
        var scrolls = [NSClipView]()
        var scrollers = 0
        func walk(_ view: NSView) {
            if view is NSScroller { scrollers += 1 }
            if let clip = view as? NSClipView, clip.enclosingScrollView?.contentView === clip { scrolls.append(clip) }
            for child in view.subviews { walk(child) }
        }
        walk(root)
        try require(scrollers == 0, "\(label) mounted \(scrollers) NSScroller view(s)")
        for clip in scrolls {
            guard let scroll = clip.enclosingScrollView else { throw Problem("Missing native scroll container") }
            try require(!scroll.hasVerticalScroller && !scroll.hasHorizontalScroller &&
                        scroll.verticalScroller == nil && scroll.horizontalScroller == nil,
                        "\(label) exposed a scroller on \(type(of: scroll))")
        }
        return scrolls
    }

    private func verifyScroll(_ clip: NSClipView, in window: NSWindow, dy: CGFloat, label: String) async throws {
        guard let scroll = clip.enclosingScrollView else { throw Problem("Missing scroll container for \(label)") }
        let before = clip.bounds.origin.y
        guard let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                  wheel1: -Int32(dy), wheel2: 0, wheel3: 0),
              let event = NSEvent(cgEvent: wheel) else {
            throw Problem("\(label) could not build scroll wheel event")
        }
        scroll.scrollWheel(with: event)
        scroll.flashScrollers()
        try await Capture.settle(window)
        let after = scroll.contentView.bounds.origin.y
        try require(after > before, "\(label) did not move on scroll (\(before) -> \(after))")
        if let root = window.contentView {
            _ = try requireHiddenScrollers(in: root, label: "\(label) after scroll")
        }
    }
}
