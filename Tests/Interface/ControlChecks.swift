import AppKit
import SwiftUI
@testable import Instrument
@testable import Dashboard
@testable import WorkbenchCore
@testable import MenuPanel

@MainActor
func waitForControl(_ window: NSWindow, _ name: String, timeout: Duration = .seconds(2),
                    ready: () -> Bool = { true }) async throws {
    let deadline = ContinuousClock.now + timeout
    while Capture.frame(window, name) == nil || !ready() {
        guard ContinuousClock.now < deadline else { throw Problem("Control not ready: \(name)") }
        try await Task.sleep(for: .milliseconds(20))
    }
}

extension InterfaceChecks {
    func checkEdges(_ rect: CGRect, _ list: CGRect, width: CGFloat, id: String) throws {
        let right = rect.midX >= (Theme.sidebarWidth + width) / 2
        let delta = right ? list.maxX - rect.maxX : list.minX - rect.minX
        try require(abs(delta) < 0.5 && list.minX >= 220 && list.maxX <= width - 12,
                    "\(id) edges · trigger \(rect) · list \(list) · window \(width)")
        print("PASS Alignment · \(id) · \(right ? "right" : "left") · trigger \(rect.minX)…\(rect.maxX) · list \(list.minX)…\(list.maxX)")
    }

    func testControls() async throws {
        func position(_ x: CGFloat) -> CGFloat {
            SelectSurface.leftEdge(anchor: CGRect(x: x, y: 50, width: 78, height: 28), width: 320, windowWidth: 1180)
        }
        try require(position(236) == 236 && position(212) == 220 && position(998) == 756 && position(1100) == 848,
                    "Selection must align to its own edge, leaving the sidebar and right margin clear")
        try require(SelectMetrics.height == 28 &&
                    SelectMetrics.row == 30 && Theme.popRadius == 11 && SelectMetrics.search == 34 &&
                    SelectMetrics.width(8) == 248 && SelectMetrics.width(9) == 320 &&
                    SelectMetrics.width(3, triggerLimit: 244) == 320, "Selection metrics")
        try require(Daylight.quota(19) == Daylight.failed && Daylight.quota(20) == Daylight.waiting &&
                    Daylight.quota(35) == Daylight.waiting && Daylight.quota(36) == Daylight.graphite, "Quota bands")
        let elapsed = Daylight.elapsed(reset: Scenes.now.addingTimeInterval(9000), seconds: 18000, now: Scenes.now)
        try require(elapsed == 0.5 && Daylight.quota(42, elapsed: elapsed) == Daylight.waiting &&
                    Daylight.quota(60, elapsed: elapsed) == Daylight.graphite &&
                    Daylight.elapsed(reset: nil, seconds: 18000, now: Scenes.now) == nil, "Elapsed quota marker and pacing")
        let model = Scenes.make()
        let controller = DashboardWindow(model)
        let main = controller.window
        defer { main.close() }
        controller.show(activate: false)
        main.makeKey()
        Capture.isolatePointer(in: main)
        try await Capture.settle(main)
        try await checkMenuPlacement(controller)
        func select(_ id: String, _ term: String) async throws -> NSSize {
            if !model.token.filtersOpen { try await Capture.click(main, "token-filters") }
            try await waitForControl(main, id)
            try await Capture.click(main, id)
            // AppKit assigns the field editor on the next main-queue turn after the popup mounts.
            try await waitForControl(main, id) { main.firstResponder is NSTextView }
            guard let popup = SelectSurface.current(in: main),
                  let editor = main.firstResponder as? NSTextView,
                  let field = editor.delegate as? NSTextField, field.isDescendant(of: popup)
            else { throw Problem("Popup search was not focused for \(id)") }
            let size = popup.optionsRect.size
            try checkOpenFilter(main, id)
            try require(size.width == 320 && size.height <= 280 && field.focusRingType == .none,
                        "Popup metrics or native focus ring")
            editor.insertText(term, replacementRange: editor.selectedRange())
            try await Capture.settle(main)
            NSApp.sendEvent(key("\r", code: 36, cmd: false, main))
            try await Capture.settle(main)
            try require(SelectSurface.current(in: main) == nil, "Return did not choose an item")
            return size
        }
        try await Capture.click(main, "token-filters")
        try await Capture.click(main, "token-client")
        guard let menu = SelectSurface.current(in: main) else { throw Problem("Missing client menu") }
        let frame = menu.optionsRect
        try checkOpenFilter(main, "token-client")
        try await Capture.click(main, x: frame.midX, y: frame.minY + SelectMetrics.search + 6 + SelectMetrics.row * 1.5)
        try require(model.token.client == "codex" && SelectSurface.current(in: main) == nil, "List click")
        model.token.reset()
        try await Capture.settle(main)
        try await Capture.click(main, "token-filters")
        try await Capture.click(main, "token-model")
        NSApp.sendEvent(key("\u{1b}", code: 53, cmd: false, main))
        try await Capture.settle(main)
        try require(SelectSurface.current(in: main) == nil && model.token.model.isEmpty, "Escape must cancel selection")
        let client = try await select("token-client", "codex")
        try require(model.token.client == "codex" && model.token.report?.clients.count == 1,
                    "Client popup did not filter the ledger")
        model.token.reset()
        try await Capture.settle(main)
        _ = try await select("token-vendor", "Anthropic")
        try require(model.token.vendor == "Anthropic" && model.token.names == ["claude-sonnet-4.6"],
                    "Vendor popup did not filter the models")
        model.token.reset()
        try await Capture.settle(main)
        let item = try await select("token-model", "Astra6.3")
        try require(item == client && model.token.model == "gpt-6.3-astra", "Model popup inconsistent with client popup")
        model.token.range = 1
        model.navigate(.memory)
        try await Capture.settle(main)
        let memory = model.memory
        let snapshot = memory.snapshot?.system.generatedAt
        try await Capture.click(main, "memory-com.google.Chrome")
        try require(memory.current?.name == "Google Chrome" && memory.rows.count == 14, "Treemap did not drill down")
        memory.table = 1
        memory.query = "chatgpt"
        try require(memory.rows.count == 1 && memory.rows.first?.name == "ChatGPT", "Application search")
        memory.query = ""
        memory.sort(.pid)
        try require(memory.rows.map(\.pid) == memory.rows.map(\.pid).sorted(), "PID sort")
        memory.select(memory.apps[0])
        memory.requestForce()
        try require(memory.table == 0 && memory.rows.count == 9 && memory.quitting == nil,
                    "No real process control for sample data")
        model.navigate(.token)
        try await Capture.settle(main)
        try require(model.token.model == "gpt-6.3-astra" && model.token.range == 1 &&
                    memory.snapshot?.system.generatedAt == snapshot, "Page state was lost")
        print("PASS Controls · vendor + Astra6.3 search, click/Return, matching popups, quota bands, treemap, PID sort, state retention")
    }

    private func checkMenuPlacement(_ controller: DashboardWindow) async throws {
        let window = controller.window
        guard let parent = window.contentView else { throw Problem("下拉菜单所在窗口未挂载") }
        let options = (1...9).map { SelectOption($0, "选项 \($0)") }
        let short = Array(options.prefix(3))
        let footer = SelectFooter(title: "管理", id: "placement-footer", perform: {})
        let controls = HStack(spacing: 20) {
            SelectMenu(value: 1, options: short, choose: { _ in }).controlID("short")
            SelectMenu(value: 1, options: short, footer: footer, choose: { _ in }).controlID("footer")
            SelectMenu(value: 1, options: options, choose: { _ in }).controlID("search")
        }.environment(controller.model).workbenchStyle()
        let host = NSHostingView(rootView: controls)
        host.sizingOptions = []
        parent.addSubview(host)
        defer { host.removeFromSuperview() }
        func check(_ id: String, room: CGFloat, above: Bool) async throws {
            host.frame = CGRect(x: 340, y: room + 6, width: 490, height: SelectMetrics.height)
            try await Capture.settle(window)
            try await Capture.click(window, id)
            guard let trigger = Capture.frame(window, id), let list = SelectSurface.current(in: window)?.optionsRect else {
                throw Problem("未打开菜单 \(id)")
            }
            let gap = above ? trigger.minY - list.maxY : list.minY - trigger.maxY
            try require(abs(gap - 6) <= 0.5 && (list.height > room) == above && parent.bounds.contains(list),
                        "菜单方向或高度错误 \(id) · \(trigger) · \(list)")
            NSApp.sendEvent(key("\u{1b}", code: 53, cmd: false, window))
            try await Capture.settle(window)
        }
        try await check("short", room: 125, above: false)
        try await check("footer", room: 125, above: true)
        try await check("search", room: 235, above: true)
        try await check("short", room: 75, above: true)
        print("PASS SelectMenu · short list below, footer, search and insufficient room above")
    }

    func testDeliveryKeys() async throws {
        let model = Scenes.make()
        model.navigate(.pipeline)
        let state = model.delivery
        let controller = DashboardWindow(model)
        let window = controller.window
        defer { window.close() }
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)
        try await Capture.settle(window)
        try require(state.tab == .factory && DeliveryTab.allCases == [.factory, .timeline, .history, .digest],
                    "Overview must be the first and default delivery tab")
        func type(_ input: String, _ code: UInt16) {
            NSApp.sendEvent(key(input, code: code, cmd: false, window))
        }
        for (index, tab) in DeliveryTab.allCases.enumerated() {
            type(String(index + 1), UInt16([18, 19, 20, 21][index]))
            try require(state.tab == tab, "Shortcut missed \(tab.title)")
        }
        type("1", 18)
        try await Capture.settle(window)
        try require(state.layout == 0 && Capture.frame(window, "column-code") != nil, "Missing default stage board")
        for index in 1...4 {
            type("\u{f703}", 124)
            try require(state.stageFocusID == state.workflow.stages[index].id, "Right arrow missed stage \(index)")
        }
        try await Capture.settle(window)
        try await Capture.settle(window)
        guard let focus = Capture.frame(window, "column-ok") else { throw Problem("Decision column is offscreen") }
        try require(abs(focus.midX - (window.frame.width + Theme.sidebarWidth) / 2) <= 1,
                    "Decision column did not center: \(focus)")
        try await Capture.click(window, "stage-work-0")
        type("\u{f702}", 123)
        try require(state.inspected?.id == "work-0" && state.stageFocusID == state.workflow.approval?.rawValue, "Arrow escaped the drawer")
        type("\u{1b}", 53)
        type("\u{f702}", 123)
        try require(state.selected == nil && state.stageFocusID == WorkStage.verify.rawValue, "Left arrow did not return to verification")
        try await Capture.settle(window)
        for filter in [WorkState.needsYou, .working, .done] {
            try await Capture.click(window, "focus-" + filter.rawValue)
            try require(state.tab == .factory && state.filter == filter && !state.queue.isEmpty &&
                        state.queue.allSatisfy { $0.state == filter }, "Overview filter \(filter)")
            try await Capture.click(window, "focus-" + filter.rawValue)
            try require(state.filter == nil && state.tab == .factory, "Overview filter did not clear")
        }
        try await Capture.click(window, "项目车间")
        try require(!model.shortcut(key("\u{f703}", code: 124, cmd: false, window)), "Workshop consumed an arrow")
        try await Capture.click(window, "focus-needs_you")
        try require(model.page == .pipeline && state.tab == .factory && state.layout == 1 &&
                    state.filter == .needsYou && !state.queue.isEmpty, "Workshop lost its filter")
        let stages = "\(state.workflow.stages.count) 环节"
        try await waitForControl(window, stages)
        try await Capture.click(window, stages)
        try await Capture.settle(window)
        guard let restored = Capture.frame(window, "column-ok"), let card = Capture.frame(window, "stage-work-0") else {
            throw Problem("Filtered decision was offscreen after returning from the workshop")
        }
        try require(state.filter == .needsYou && abs(restored.midX - focus.midX) <= 1 && restored.contains(card),
                    "Filtered task was not centered on the first board screen: \(restored) · \(card)")
        print("PASS Stage board · arrows, drawer isolation, filters and workshop return · 05 centered at \(restored.midX) pt")
        model.navigate(.pipeline, id: "work:work-0")
        try await Capture.settle(window)
        try require(state.inspected?.id == "work-0" && state.tab == .factory && state.stageFocusID == state.workflow.approval?.rawValue,
                    "Deep link lost task")
        type("\u{1b}", 53)
        try require(state.inspected == nil, "Escape did not close drawer")
        model.handle(Message.destination(URL(string: "meridian://digest?period=week&offset=-1&project=limix-wt-ui")!)!)
        try require(state.summaryWindow.granularity == .week && state.offset == -1 && state.project == "Limix",
                    "Weekly summary link")
        try require(state.elapsedThrough == state.summaryWindow.end && state.elapsedThrough < state.now,
                    "上周的任务耗时没有停在周末")
        for hours in [1, 3, 6, 12, 24] {
            let url = URL(string: "meridian://digest?hours=\(hours)&project=Limix")!
            model.handle(Message.destination(url)!)
            let summary = state.summaryWindow
            try require(state.tab == .digest && summary.rollingHours == hours && summary.end == state.now &&
                        summary.end.timeIntervalSince(summary.start) == Double(hours * 3600) &&
                        state.elapsedThrough == state.now &&
                        state.offset == 0 && state.project == "Limix", "Rolling summary link \(hours)h")
        }
        model.handle(PanelAction.task("work-4").message!)
        try require(state.inspected?.id == "work-4" && state.project.isEmpty && state.tab == .history, "Menu result")
        print("PASS Factory · four keyboard shortcuts, task and summary deep links, Escape")
    }
}
