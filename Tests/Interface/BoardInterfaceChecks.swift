import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testBoardInterface(captureTo folder: URL? = nil) async throws {
        let model = Scenes.make()
        let state = model.board
        let date = BoardClock.date(from: "2026-12-30")!
        state.snapshot = BoardSample.snapshot(now: date, latest: model.delivery.data.tasks.map(\.latest))
        state.selectedDay = state.snapshot.today
        let controller = DashboardWindow(model)
        let window = controller.window
        let previous = NSWorkspace.shared.frontmostApplication
        defer { window.close(); if NSApp.isActive { previous?.activate() } }
        controller.show(activate: true)
        Capture.isolatePointer(in: window)
        window.setContentSize(DashboardWindow.standard)
        try await Capture.settle(window)
        try await Capture.focusForGesture(window)
        try await Capture.click(window, "page-\(Page.board.rawValue)")

        func snap(_ name: String) throws {
            if let folder, let frame = window.contentView?.superview { try Capture.save(frame, folder, name) }
        }
        func esc() async throws {
            NSApp.sendEvent(key("\u{1b}", code: 53, cmd: false, window))
            try await Capture.settle(window)
        }
        func cards() throws -> [CGRect] {
            let frames = try state.canvasEntries.map { try headerFrame(window, "board-pin-" + $0.id) }
            let bar = try headerFrame(window, "board-dates")
            for (i, card) in frames.enumerated() {
                try require(card.minX >= Theme.sidebarWidth && card.maxX <= window.frame.width &&
                            card.minY >= Theme.headerHeight && card.maxY < bar.minY, "Card outside canvas \(card)")
                for neighbor in frames.prefix(i) {
                    try require(!card.insetBy(dx: -18, dy: -18).intersects(neighbor), "Overlapping cards \(card) \(neighbor)")
                }
            }
            return frames
        }

        try require(model.page == .board && state.briefOpen, "New findings should open the brief")
        try await Capture.click(window, "前一天")
        try require(Capture.frame(window, "board-quiet") != nil, "Today's brief obscured another day")
        try await Capture.click(window, "后一天")
        try require(state.briefOpen, "Browsing a different day dismissed today's brief")
        let brief = try headerFrame(window, "board-brief-card")
        try await Capture.click(window, ["board-brief-covers", "board-brief-polling"])
        let first = try headerFrame(window, "board-sheet-covers")
        let top = try headerFrame(window, "board-sheet-polling")
        try require(state.briefOpen && state.reviews.map(\.id) == ["covers", "polling"], "Brief lost a review")
        try require(brief == Capture.frame(window, "board-brief-card") && first.minX > brief.maxX &&
                    first.intersects(top) && top.minY > first.minY + 35, "Unusable review stack \(brief), \(first), \(top)")
        try snap("board-01-brief-reviews")
        try await Capture.focusForGesture(window)
        let title = try headerFrame(window, "board-sheet-title-covers")
        try await Capture.click(window, "board-sheet-title-covers")
        try require(state.reviews.last?.id == "covers",
                    "Review at \(title) not raised on click, stack \(state.reviews), window key \(window.isKeyWindow)")
        let start = try Capture.center(window, "board-sheet-title-covers")
        try await Capture.drag(window, from: start, to: .init(x: start.x - 18, y: start.y + 24))
        let moved = try headerFrame(window, "board-sheet-covers")
        try require(moved.minY > first.minY + 15 && top == Capture.frame(window, "board-sheet-polling"),
                    "Dragging a title did not move only that sheet")
        try await esc()
        try require(state.reviews.map(\.id) == ["polling"] && state.briefOpen, "Escape must close the top review only")
        try await Capture.click(window, "board-close-polling")
        try require(state.briefOpen && state.reviews.isEmpty, "Closing a review also closed the brief")
        try await Capture.click(window, "收起看画布")
        try require(!state.briefOpen && !state.snapshot.shouldShowWelcome, "Brief dismissal did not persist")
        let frames = try cards()
        try require(frames.count == 6 && frames[0].minY != frames[1].minY && frames[0].width != frames[4].width,
                    "Expected six staggered cards with different widths")
        try require(state.canvasEntries[4].deliveryLabel == "处理中 65%", "Missing linked task progress")
        try snap("board-02-canvas")
        try await Capture.click(window, "board-flow-review")
        try require(model.page == .pipeline && model.delivery.inspected?.id == "work-1" && state.reviews.isEmpty,
                    "Progress must go directly to its delivery task")
        try await Capture.click(window, "page-\(Page.board.rawValue)")
        try await openCanvasPin("polling", in: window, state: state)
        try require(!state.briefOpen && state.reviews.map(\.id) == ["polling"] &&
                    Capture.frame(window, "board-log-polling") == nil,
                    "Direct review on \(model.page), brief \(state.briefOpen), reviews \(state.reviews), key \(window.isKeyWindow)")
        try await Capture.click(window, "board-logs-polling")
        try require(Capture.frame(window, "board-log-polling") != nil, "Sample log did not expand")
        try await esc()
        let origin = try Capture.center(window, "board-pin-covers")
        let destination = try Capture.center(window, "board-pin-polling")
        try await Capture.drag(window, from: origin, to: destination)
        try require(state.canvasEntries[0].pin.posX > 0 && state.reviews.isEmpty, "Drag became a click or lost position")
        let dropped = try cards()
        try require(dropped[0] != frames[0] && dropped[1] == frames[1], "Drop moved a neighbor or did not move")
        try snap("board-03-dropped")

        try await Capture.click(window, "前一天")
        try require(state.selectedDay == "2026-12-29" && state.canvasEntries.isEmpty, "Date arrow did not step back")
        try await Capture.click(window, "board-quiet-collect")
        try require(state.tool == .collector && Capture.frame(window, "board-collector-card") != nil,
                    "Quiet-day collection failed")
        try snap("board-04-quiet-collect")
        try await esc()
        try await Capture.click(window, "近 7 天")
        try require(state.selectedDay == nil && state.canvasEntries.count == 7, "Week should include the older pin")
        try await Capture.click(window, "12月30日 今天")
        try require(try headerFrame(window, "board-pin-covers") == dropped[0], "Day switch lost saved drop")
        try await Capture.click(window, ["board-brief", "board-brief-covers", "board-brief-polling", "board-brief-tunnel"])
        try require(state.reviews.count == 3 && state.briefOpen, "Cannot open three reviews continuously")
        try await Capture.click(window, "board-brief-covers")
        try require(state.reviews.last?.id == "covers" && state.reviews.count == 3, "Duplicate on reselect")
        for _ in 0..<3 { try await esc() }
        try require(state.reviews.isEmpty && state.briefOpen, "Last Escape dismissed the brief")
        try await Capture.click(window, "关闭早报")

        try await checkBoardFilters(model, window, date: date, snap: snap)
        try await checkBoardScroll(state, window, date: date, snap: snap)
        try await checkBoardDecisions(model, window)
        try await checkBoardMedia(model, window)
        try await Capture.click(window, ["board-collect-trigger", "board-collect-submit"])
        try require(state.tool == nil && state.snapshot.runs.first?.status == "running" &&
                    Capture.frame(window, "board-inspecting") != nil, "Collection lost the in-place running state")
        try await checkBoardActivity(window)
        print("PASS Board UI · brief, stacked draggable reviews, collision-free canvas, delivery, dates, filters and media")
    }

    private func checkBoardScroll(_ state: BoardState, _ window: NSWindow, date: Date,
                                  snap: (String) throws -> Void) async throws {
        let original = state.snapshot
        let pins = (0..<16).map { i in
            BoardPin(id: "many-\(i)", day: original.today, environment: "示例站 \(i + 1)",
                     kind: i.isMultiple(of: 2) ? .perf : .error,
                     title: "同时导出多份月报时，其他门店需要等待上一批报表完成才能开始下载",
                     summary: "18 次等待 · 8.6s 平均耗时", createdAt: date.addingTimeInterval(Double(i)))
        }
        window.setContentSize(DashboardWindow.compact)
        state.snapshot = BoardSnapshot(pins: pins, runs: original.runs, now: date)
        try await Capture.settle(window)
        try await Capture.scroll(window, at: "board-pin-many-0", dy: 4000)
        let last = try headerFrame(window, "board-pin-many-15")
        let dates = try headerFrame(window, "board-dates")
        try require(last.minY > Theme.headerHeight && last.maxY + 18 <= dates.minY, "Last card blocked by dates")
        try snap("board-06-scrolled-compact")
        state.snapshot = original
        window.setContentSize(DashboardWindow.standard)
        try await Capture.settle(window)
    }

    private func checkBoardActivity(_ window: NSWindow) async throws {
        let root = URL(filePath: FileManager.default.currentDirectoryPath).appending(path: "board-live")
        defer { try? FileManager.default.removeItem(at: root) }
        let ledger = BoardLedger(root: root)
        let live = BoardState(root: root, profile: root)
        defer { live.stop() }
        var input = BoardPinInput()
        input.title = "导入后封面无法显示"
        let saved = try ledger.add(input)
        live.setVisible(true)
        try await Capture.settle(window)
        try require(live.briefOpen && live.canvasEntries.first?.id == saved.id, "Live board missed the first brief")
        live.toggle(.collector)
        live.triggerCollect()
        try require(live.noticeError && live.tool == .collector && live.snapshot.runs.isEmpty,
                    "An unavailable channel should leave the collection form open")
        live.openPin(saved.id)
        live.execute(saved, note: "保留意见")
        try require(live.noticeError && live.reviews.last?.id == saved.id && live.canvasEntries.first?.status == .unread,
                    "A failed handoff closed the review or changed the decision")
        live.close(saved.id)
        live.dismissBrief()
        live.movePin(saved.id, to: CGPoint(x: 0.63, y: 1.4))
        try await Capture.settle(window)
        try require(try ledger.pin(id: saved.id)?.posY == 1.4, "Dropped position did not reach SQLite")
        live.setVisible(false)
        input.title = "根盘空间不足"
        try ledger.add(input)
        try await Capture.settle(window)
        try require(live.canvasEntries.count == 1, "Hidden board loaded the incoming pin")
        live.setVisible(true)
        try await Capture.settle(window)
        try require(live.canvasEntries.count == 2 && !live.briefOpen, "Re-entry lost data or repeated the brief")
        input.title = "缺少阶段提示"
        try ledger.add(input)
        try await Capture.settle(window)
        try require(live.canvasEntries.count == 3, "Visible board did not resume updates")
    }

    // Each canvas card uses a zero-distance drag even for a single click.
    private func openCanvasPin(_ id: String, in window: NSWindow, state: BoardState) async throws {
        try await Capture.focusForGesture(window)
        let frame = try headerFrame(window, "board-pin-" + id)
        try await Capture.click(window, x: frame.midX, y: frame.midY)
        try require(state.reviews.last?.id == id, "Missed \(id) at \(frame), key \(window.isKeyWindow)")
    }

    private func checkBoardDecisions(_ model: Workspace, _ window: NSWindow) async throws {
        let state = model.board
        try await openCanvasPin("waiting", in: window, state: state)
        try await Capture.click(window, "board-decline-waiting")
        guard let editor = window.firstResponder as? NSTextView else { throw Problem("No decline field") }
        editor.insertText("保留现有提示", replacementRange: editor.selectedRange())
        try await Capture.click(window, "board-confirm-waiting")
        try require(!state.canvasEntries.contains { $0.id == "waiting" } && state.reviews.isEmpty,
                    "Declined item is still on the canvas")
        try await Capture.click(window, ["board-memories", "board-restore-waiting"])
        try require(state.canvasEntries.contains { $0.id == "waiting" && $0.status == .unread },
                    "Restore did not return the item to today's canvas")
        try await openCanvasPin("waiting", in: window, state: state)
        try await Capture.click(window, "board-note-waiting")
        guard let note = window.firstResponder as? NSTextView else { throw Problem("No note field") }
        note.insertText("只改进度提示", replacementRange: note.selectedRange())
        try await Capture.click(window, "board-confirm-waiting")
        try require(state.canvasEntries.contains { $0.pin.userNote == "只改进度提示" && $0.status == .active },
                    "Decision lost the note")
        try await openCanvasPin("storage", in: window, state: state)
        try await Capture.click(window, "board-execute-storage")
        try require(state.canvasEntries.contains { $0.id == "storage" && $0.status == .active }, "Direct execution failed")
    }

    private func checkBoardMedia(_ model: Workspace, _ window: NSWindow) async throws {
        let state = model.board
        let folder = URL(filePath: FileManager.default.currentDirectoryPath).appending(path: "board-images")
        let files = try MediaFixture(folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        guard let index = state.snapshot.entries.firstIndex(where: { $0.id == "tunnel" }) else { throw Problem("No media pin") }
        state.snapshot.entries[index].pin.media = [WorkMedia(path: files.png.path)]
        model.setWindowVisible(true)
        try await Capture.settle(window)
        try await openCanvasPin("tunnel", in: window, state: state)
        let key = "board-image-tunnel"
        try require(Capture.frame(window, key) != nil, "Proposal image not loaded, visible \(model.delivery.windowVisible)")
        model.setWindowVisible(false)
        try await Capture.settle(window)
        try require(Capture.frame(window, key) == nil, "Hidden window retained a decoded board image")
        model.setWindowVisible(true)
        try await Capture.settle(window)
        try require(Capture.frame(window, key) != nil, "Visible window did not reload its image")
        model.navigate(.token)
        try await Capture.settle(window)
        try files.discardOriginals()
        model.navigate(.board)
        try await Capture.settle(window)
        try require(Capture.frame(window, key) == nil, "Returning to a deleted attachment reused a hidden image")
        try await Capture.click(window, "board-close-tunnel")
    }

    private func checkBoardFilters(_ model: Workspace, _ window: NSWindow, date: Date,
                                   snap: (String) throws -> Void) async throws {
        let state = model.board
        let names = BoardSample.environments + (1...32).map { "测试站 \($0)" }
        state.snapshot = BoardSnapshot(pins: state.snapshot.entries.map(\.pin), runs: state.snapshot.runs,
            latest: model.delivery.data.tasks.map(\.latest), seenWelcomeDay: state.snapshot.today,
            configuredEnvironments: names, now: date)
        try await Capture.settle(window)
        try await Capture.click(window, "board-env-filter")
        guard SelectSurface.current(in: window) != nil, let search = window.firstResponder as? NSTextView else {
            throw Problem("Environment list must support search")
        }
        search.insertText("Linlee", replacementRange: search.selectedRange())
        try await Capture.settle(window)
        try snap("board-05-environment-search")
        NSApp.sendEvent(key("\r", code: 36, cmd: false, window))
        try await Capture.settle(window)
        try require(state.environment == "Linlee 客户机" && state.canvasEntries.map(\.id) == ["tunnel"],
                    "Search did not filter the canvas")
        try await Capture.click(window, "board-env-filter")
        NSApp.sendEvent(key("\r", code: 36, cmd: false, window))
        try await Capture.settle(window)
        try require(state.environment.isEmpty && state.canvasEntries.count == 6, "All environments did not reset")
    }
}
