import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testBoardInterface(captureTo folder: URL? = nil) async throws {
        try await checkReviewSurface(folder)
        try await checkBoardDispatch(folder)
        print("PASS Board UI · brief, 64 cards, navigation, media, reports, routes, production scope, receipts, schedule and delivery")
    }

    private func checkReviewSurface(_ folder: URL?) async throws {
        let model = Scenes.make()
        let state = model.board
        let date = BoardClock.date(from: "2026-12-30")!
        state.snapshot = BoardSample.snapshot(now: date, latest: model.delivery.data.tasks.map(\.latest))
        state.selectedDay = state.snapshot.today
        let controller = DashboardWindow(model)
        let window = controller.window
        defer { model.stop(); window.close() }
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)
        try await Capture.settle(window)
        model.setWindowVisible(true)

        // Use a native, isolated delivery view as the sample of an existing progress display.
        let image = URL(filePath: FileManager.default.currentDirectoryPath).appending(path: "progress-example.png")
        defer { try? FileManager.default.removeItem(at: image) }
        model.delivery.tab = .timeline
        model.navigate(.pipeline)
        try await Capture.settle(window)
        guard let frame = window.contentView?.superview, let row = state.snapshot.entries.firstIndex(where: { $0.id == "polling" }),
              let png = try Capture.raster(frame).representation(using: .png, properties: [:]) else {
            throw Problem("Missing sample progress view")
        }
        try png.write(to: image)
        state.snapshot.entries[row].pin.media = [WorkMedia(path: image.path, caption: "现有任务进度展示")]
        try await Capture.click(window, "page-\(Page.board.rawValue)")
        func snap(_ name: String) throws {
            if let folder { try Capture.save(frame, folder, name) }
        }
        try require(model.page == .board && state.briefOpen, "Unread findings missed the brief")
        try checkBoardHeader(window)
        try snap("board-01-brief")
        try await Capture.click(window, "前一天")
        try require(Capture.frame(window, "board-quiet") != nil && state.cards.isEmpty, "Today's brief obscured another day")
        try snap("board-02-quiet")
        state.environment = "Linlee 客户机"
        try await Capture.settle(window)
        try require(Capture.frame(window, "board-uninspected") != nil && Capture.frame(window, "board-quiet") == nil &&
                    Capture.frame(window, "board-quiet-collect") != nil, "No inspection appeared healthy or hid collection")
        try snap("board-02c-uninspected")
        state.environment = ""
        try await Capture.settle(window)
        try await Capture.click(window, ["轮盘审阅", "每日简报"])
        try require(state.mode == .brief && state.cards.isEmpty, "Quiet day ignored the selected review mode")
        try await Capture.click(window, "board-quiet-sprite")
        try require(state.tool == nil, "Quiet sprite should not trigger collection")
        try await Capture.click(window, "board-quiet-collect")
        try await waitForControl(window, "board-collector-card")
        try require(state.tool == .collector, "Quiet day collection")
        try snap("board-02a-collect")
        try await boardKey(window, 53)
        try await Capture.click(window, "前一天")
        try require(state.selectedDay == "2026-12-28", "Missed earliest discovery")
        window.setContentSize(DashboardWindow.compact)
        try await Capture.settle(window)
        guard let row = Capture.target(window, "board-brief-import") else { throw Problem("Missing historical brief") }
        try require(row.bounds.height > 53 && row.visibleRect.height >= row.bounds.height - 1,
                    "Single wrapped title clipped to \(row.visibleRect) in \(row.bounds)")
        try snap("board-02b-brief-compact")
        window.setContentSize(DashboardWindow.standard)
        try await Capture.settle(window)
        state.selectDay("2026-12-27")
        try require(state.selectedDay == "2026-12-28", "Date stepped past the earliest day")
        try await Capture.click(window, "board-date-menu")
        guard let days = SelectSurface.current(in: window)?.optionsRect else { throw Problem("No board date choices") }
        try await Capture.click(window, x: days.midX, y: days.minY + 6 + 3.5 * SelectMetrics.row)
        try require(state.selectedDay == nil && state.cards.count == 8, "Week must include the older pin")
        try await Capture.click(window, "board-date-menu")
        guard let list = SelectSurface.current(in: window)?.optionsRect else { throw Problem("Missing date menu") }
        try await Capture.click(window, x: list.midX, y: list.minY + 6 + 0.5 * SelectMetrics.row)
        try require(state.selectedDay == state.snapshot.today && state.briefOpen, "Today lost the brief")
        try await waitForControl(window, "board-brief-polling")
        try await Capture.click(window, "board-brief-polling")
        try require(state.current?.id == "polling" && state.mode == .carousel, "Brief selected \(state.current?.id ?? "none") in \(state.mode), key \(window.isKeyWindow)")
        try await checkMonitorChanges(model, window)
        for size in [Capture.wide, DashboardWindow.compact] {
            window.setContentSize(size)
            try await Capture.settle(window)
            try checkBoardHeader(window)
            try checkBoardCard(window)
            try snap(size == Capture.wide ? "board-03-carousel-wide" : "board-04-carousel-compact")
        }
        window.setContentSize(DashboardWindow.standard)
        try await Capture.settle(window)
        try await Capture.click(window, "board-image")
        try require(Capture.frame(window, "board-image-full") != nil, "Thumbnail did not open the large image")
        try snap("board-05-image")
        model.setWindowVisible(false)
        try await Capture.settle(window)
        try require(Capture.frame(window, "board-image-full") == nil && Capture.frame(window, "board-image") == nil,
                    "Hidden board kept image decoders alive")
        model.setWindowVisible(true)
        try await Capture.settle(window)
        try await boardKey(window, 53)
        try require(state.preview == nil && Capture.frame(window, "board-image") != nil, "Preview did not restore the card")
        try await Capture.click(window, "board-carousel-next")
        try require(state.current?.id == "tunnel" && Capture.frame(window, "board-image") == nil, "Right neighbor selected \(state.current?.id ?? "none"), image \(Capture.frame(window, "board-image") as Any), " +
                    "key \(window.isKeyWindow), visible \(state.visible)")
        try await Capture.click(window, "board-carousel-previous")
        try require(state.current?.id == "polling", "Left neighbor did not reach center")
        try await boardKey(window, 123)
        try require(state.current?.id == "covers", "Left key skipped a card")
        try await boardKey(window, 124)
        try require(state.current?.id == "polling", "Right key skipped a card")
        try await wheel(window, dy: -55)
        try require(state.current?.id == "tunnel", "Vertical wheel did not advance")
        try await wheel(window, dx: 55)
        try require(state.current?.id == "polling", "Horizontal wheel did not go back: \(state.current?.id ?? "none")")
        try await Capture.click(window, "board-env-filter")
        try await wheel(window, dy: -55, expected: false)
        try await boardKey(window, 53)
        try require(state.current?.id == "polling", "A menu allowed scroll-through")
        try await Capture.click(window, ["每日简报", "board-brief-enter"])
        try require(state.current?.id == "covers", "Entry action should start at the first pending card")
        try await Capture.click(window, "board-carousel-skip")
        try require(state.current?.id == "polling" && state.cards.filter { $0.status == .unread }.last?.id == "covers",
                    "Skip must move exactly one pending item to the back")
        try await Capture.click(window, "board-carousel-decline")
        try await boardText("保留现有交互", in: window)
        try await boardKey(window, 124)
        try require(state.current?.id == "polling", "An editor allowed navigation")
        try await Capture.click(window, "board-editor-submit")
        try require(state.current?.id == "tunnel" && !state.cards.contains { $0.id == "polling" }, "Decline did not advance")
        try await Capture.click(window, ["board-memories", "board-restore-polling"])
        try require(state.current?.id == "polling" && state.current?.status == .unread, "Restore did not reopen the discovery")
        model.navigate(.token)
        try await Capture.settle(window)
        try FileManager.default.removeItem(at: image)
        model.navigate(.board)
        try await Capture.settle(window)
        try require(Capture.frame(window, "board-image") == nil, "Off-page image was cached after its file disappeared")
        try await checkBoardFilters(state, window, date: date)
        try await checkManyCards(model, window, date: date)
    }

    private func checkMonitorChanges(_ model: Workspace, _ window: NSWindow) async throws {
        let state = model.board
        let position = state.position
        let original = model.config.value
        guard let pin = state.current?.pin else { throw Problem("Expected an active review") }
        model.config.save { value in
            value.monitor.targets[0].name = "线上站"
            value.monitor.targets.append(.init(id: "sandbox", name: "联调站"))
            value.monitor.defaultWorkspace = "/Preview/Storefront"
            value.monitor.dispatchAgentID = "codex"
            value.collaboration.loops.append(.init(id: "audit", name: "业务复核", steps: [
                .init(id: "confirm", agentID: "codex", stageID: "ok", action: "复核结果")
            ]))
            value.monitor.defaultLoopID = "audit"
        }
        try await Capture.settle(window)
        let plan = state.route(for: pin)
        try require(state.current?.id == pin.id && state.position == position && state.collectEnvs.contains("线上站") &&
                    state.collectEnvs.contains("联调站") && state.collaborationChoices.count == 3 &&
                    state.receiver(plan)?.client == .codex && state.workspacePath == "/Preview/Storefront" &&
                    state.loopName(.preferred(model.config.value)) == "业务复核",
                    "Monitor changes lost the current review or retained stale targets")
        model.config.save { $0 = original }
        try await Capture.settle(window)
        try require(state.current?.id == pin.id && state.position == position &&
                    !state.collectEnvs.contains("联调站"), "Deleting a target restarted the review")
    }

    private func checkBoardHeader(_ window: NSWindow) throws {
        let ids = ["board-mode", "board-dates", "board-env-filter", "board-memories", "board-schedule", "board-collect-trigger"]
        var right = Theme.sidebarWidth
        for id in ids {
            let frame = try headerFrame(window, id)
            try require(frame.minX >= right && frame.maxX <= window.frame.width && frame.minY >= 0 &&
                        frame.maxY <= Theme.headerHeight, "\(id) outside the 44pt toolbar or overlapping: \(frame)")
            right = frame.maxX
        }
    }

    private func checkBoardCard(_ window: NSWindow) throws {
        let card = try headerFrame(window, "board-card")
        let steps = try headerFrame(window, "board-steps")
        let image = try headerFrame(window, "board-image")
        let start = try headerFrame(window, "board-carousel-start")
        let route = try headerFrame(window, "board-route")
        let end = try headerFrame(window, "board-carousel-position")
        let center = (window.frame.width + Theme.sidebarWidth) / 2
        try require(abs(card.midX - center) <= 1 && abs(route.midX - center) <= 1 && card.contains(steps) &&
                    card.contains(image) && !steps.intersects(image) && max(steps.maxY, image.maxY) < start.minY &&
                    start.maxY < route.minY && route.maxY < end.minY && end.maxY < window.frame.height,
                    "Card, steps, thumbnail or footer clipped: \(card) \(steps) \(image) \(start) \(route) \(end)")
        let side = try headerFrame(window, "board-carousel-next")
        try require(abs(side.height / card.height - 0.94) < 0.01 && side.minX > card.maxX, "Side card scale or gap: \(side)")
    }

    private func checkManyCards(_ model: Workspace, _ window: NSWindow, date: Date) async throws {
        let state = model.board
        let pins = (0..<64).map { i in
            BoardPin(id: "many-\(i)", day: state.snapshot.today, environment: "示例站", kind: .perf,
                     title: "并发导出时，门店需要等待上一批报表完成", proposal: "限制并发 → 复测下载",
                     createdAt: date.addingTimeInterval(Double(i)))
        }
        state.snapshot = BoardSnapshot(pins: pins, runs: [], now: date)
        model.navigate(.board, id: "pin:many-0")
        try await Capture.settle(window)
        func mounted(_ view: NSView) -> Int {
            let name = view.identifier?.rawValue ?? ""
            return (name == "board-card" || name.hasPrefix("board-side-") ? 1 : 0) +
                view.subviews.reduce(0) { $0 + mounted($1) }
        }
        try require(Capture.frame(window, "board-dates") == nil && state.cards.count == 64, "Single-day history")
        try await wheel(window, dx: 12, at: "board-carousel", phase: .began)
        try await wheel(window, dx: 550, at: "board-carousel", phase: .changed)
        let moving = mounted(window.contentView!)
        try require(state.current?.id == "many-0" && (3...4).contains(moving), "Trackpad mounted \(moving) of 64 cards")
        try await wheel(window, at: "board-carousel", phase: .ended)
        try require(state.current?.id == "many-63", "Trackpad wrap lost the last card")
        for _ in 0..<12 { NSApp.sendEvent(key("\u{f703}", code: 124, cmd: false, window)) }
        try await Capture.settle(window)
        let count = mounted(window.contentView!)
        try require(state.current?.id == "many-11" && count == 3, "Mounted \(count) cards for 64 entries")
        model.showCommands()
        try await Capture.settle(window)
        try await boardKey(window, 123)
        try require(state.current?.id == "many-11", "Command bar leaked an arrow event")
        model.commands.close()
    }

    private func checkBoardFilters(_ state: BoardState, _ window: NSWindow, date: Date) async throws {
        state.snapshot.configuredEnvironments += (1...12).map { "测试站 \($0)" }
        try await Capture.settle(window)
        try await Capture.click(window, "board-env-filter")
        try await boardText("Linlee", in: window)
        try await boardKey(window, 36)
        try require(state.environment == "Linlee 客户机" && state.cards.map(\.id) == ["tunnel"], "Environment search")
        try await Capture.click(window, "board-env-filter")
        try await boardKey(window, 36)
        try require(state.environment.isEmpty && state.cards.count == 6, "Environment reset failed")
        try await Capture.click(window, "前一天")
        state.snapshot.runs.insert(BoardRun(id: "failed", day: "2026-12-29", environments: ["Limix 主站"],
                                            windows: [], status: "failed"), at: 0)
        try await Capture.settle(window)
        try require(Capture.frame(window, "board-failed") != nil && Capture.frame(window, "board-quiet") == nil,
                    "A failed inspection appeared healthy")
        state.environment = "Linlee 客户机"
        try await Capture.settle(window)
        try require(Capture.frame(window, "board-uninspected") != nil, "Inspection status leaked across environments")
        state.environment = ""
        state.selectDay(BoardClock.dayKey(date))
    }

    func boardKey(_ window: NSWindow, _ code: UInt16) async throws {
        let text: String = switch code {
        case 123: "\u{f702}"
        case 124: "\u{f703}"
        case 36: "\r"
        default: "\u{1b}"
        }
        NSApp.sendEvent(key(text, code: code, cmd: false, window))
        try await Capture.settle(window)
    }

    func boardText(_ text: String, in window: NSWindow) async throws {
        let deadline = ContinuousClock.now + .seconds(1)
        while !(window.firstResponder is NSTextView), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        guard let editor = window.firstResponder as? NSTextView else {
            throw Problem("Missing board input for \(text), key \(window.isKeyWindow), menu \(SelectSurface.current(in: window) != nil)")
        }
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
        try await Capture.settle(window)
    }

    func wheel(_ window: NSWindow, dx: Int32 = 0, dy: Int32 = 0, at id: String = "board-card",
               phase: CGScrollPhase? = nil, expected: Bool = true) async throws {
        func receiver(_ view: NSView) -> BoardWheelInput.Receiver? {
            if let input = view as? BoardWheelInput.Receiver { return input }
            for child in view.subviews { if let input = receiver(child) { return input } }
            return nil
        }
        guard let input = receiver(window.contentView!),
              let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                  wheel1: dy, wheel2: dx, wheel3: 0) else { throw Problem("No mounted wheel receiver") }
        wheel.timestamp = DispatchTime.now().uptimeNanoseconds
        if let phase { wheel.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue)) }
        guard let event = NSEvent(cgEvent: wheel) else { throw Problem("Invalid scroll event") }
        let center = try Capture.center(window, id)
        let point = input.convert(CGPoint(x: center.x, y: window.frame.height - center.y), from: nil)
        try require(input.consume(event, at: point) == expected, "Wheel routing at \(id) failed: \(dx),\(dy) phase \(event.phase.rawValue), expected \(expected), " +
                    "point \(point) in \(input.bounds), menu \(SelectSurface.current(in: window) != nil), key \(window.isKeyWindow)")
        try await Capture.settle(window)
    }
}
