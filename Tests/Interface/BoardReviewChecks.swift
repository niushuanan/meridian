import AppKit
@testable import Dashboard
@testable import WorkbenchCore
@testable import Instrument

extension InterfaceChecks {
    func checkPartialFailure(_ state: BoardState, _ window: NSWindow, snap: (String) throws -> Void) async throws {
        let note = "Linlee 客户机 · 无法读取应用日志"
        let custom = "2025-03-12 09:15–2025-03-12 11:30"
        state.snapshot.runs.insert(.init(id: "partial", day: state.snapshot.today, environments: ["Linlee 客户机"],
                                         windows: ["近 6 小时实时日志", custom], status: "failed", note: "无法读取应用日志"), at: 0)
        state.showBrief()
        try await Capture.settle(window)
        try require(!state.cards.isEmpty && Capture.frame(window, note) != nil && Capture.frame(window, "board-retry") != nil,
                    "简报已有发现时隐藏了其他环境的失败")
        try snap("board-failed-brief")
        try await checkCompactBrief(state, window, snap: snap)
        try await Capture.click(window, "board-brief-enter")
        try require(Capture.frame(window, note) != nil && Capture.frame(window, "board-card") != nil,
                    "审阅时未同时展示发现和采集失败的原因")
        try snap("board-failed-review")
        try await Capture.click(window, "board-retry")
        try require(state.tool == .collector && state.collectEnvs == ["Linlee 客户机"] &&
                    state.collectWindows == ["近 6 小时实时日志"] && state.customWindow?.label == custom,
                    "快速补采没有带入失败的环境和时段")
        try await boardKey(window, 53)
        state.snapshot.runs[0].status = "done"
        try await Capture.settle(window)
        try require(Capture.frame(window, "board-retry") == nil, "采集成功后仍显示失败")
    }

    private func checkCompactBrief(_ state: BoardState, _ window: NSWindow, snap: (String) throws -> Void) async throws {
        let original = state.snapshot.entries
        window.setContentSize(DashboardWindow.compact)
        for status in [BoardPinStatus.unread, .done] {
            for index in original.indices { state.snapshot.entries[index].pin.status = status }
            try await Capture.settle(window)
            let pending = status == .unread
            let prefix = pending ? "board-brief-" : "board-result-"
            let retry = try headerFrame(window, "board-retry")
            let card = try headerFrame(window, "board-brief-hero")
            let bottomID = pending ? "board-brief-enter" : "board-results"
            let footer = try headerFrame(window, bottomID)
            try require(state.cards.count == 6 && retry.minY >= Theme.headerHeight && retry.maxY < card.minY &&
                        card.maxY <= window.frame.height && card.contains(footer),
                        "窄窗下巡检提示或简报操作越界 \(retry) \(card) \(footer)")
            try await Capture.scroll(window, at: prefix + "covers", dy: 900)
            let last = try headerFrame(window, prefix + "waiting")
            try require(try last.maxY <= (pending ? footer.minY : footer.maxY) &&
                        headerFrame(window, "board-retry") == retry &&
                        headerFrame(window, bottomID) == footer,
                        "窄窗列表未能独立滚到最后一项 \(last)")
            try snap(pending ? "board-failed-brief-compact" : "board-failed-results-compact")
        }
        state.snapshot.entries = original
        window.setContentSize(DashboardWindow.standard)
        try await Capture.settle(window)
    }

    func checkBoardGrid(_ state: BoardState, _ window: NSWindow, snap: (String) throws -> Void) async throws {
        func toggle() async throws {
            NSApp.sendEvent(key("g", code: 5, cmd: false, window))
            try await Capture.settle(window)
        }
        try await Capture.click(window, "board-brief-grid")
        try require(state.layout == .grid && state.mode == .review && state.cards.count == 6, "没有进入画布")
        for (size, columns) in [(Capture.wide, 3), (DashboardWindow.compact, 2)] {
            window.setContentSize(size)
            try await Capture.settle(window)
            let frames = try state.cards.map { try headerFrame(window, "board-grid-card-" + $0.id) }
            for (i, rect) in frames.enumerated() {
                try require(abs(rect.height - 168) < 1 && abs(rect.width - frames[0].width) < 1 &&
                            abs(rect.minY - frames[i / columns * columns].minY) < 1 &&
                            abs(rect.minX - frames[i % columns].minX) < 1 &&
                            rect.maxX <= size.width && (i < columns || abs(rect.minY - frames[i - columns].maxY - 14) < 1),
                            "画布列数、对齐或间隔不正确 \(frames)")
            }
            try snap(columns == 3 ? "board-grid-wide" : "board-grid-compact")
        }
        window.setContentSize(DashboardWindow.standard)
        try await Capture.settle(window)
        let original = state.cards.map(\.id)
        guard let first = state.cards.first else { throw Problem("缺少画布数据") }
        state.ignore(first.pin)
        try await Capture.settle(window)
        try require(state.layout == .grid && state.cards.map(\.id) == Array(original.dropFirst()) &&
                    Capture.target(window, "board-grid-card-" + first.id) == nil, "画布忽略未收拢卡片")
        try snap("board-grid-ignore")
        try await Capture.click(window, "board-ignore-undo")
        try require(state.cards.map(\.id) == original && state.layout == .grid, "撤销没有保留画布顺序")
        try await Capture.click(window, "board-filter-2")
        try require(Capture.frame(window, "board-grid-card-review") != nil &&
                    Capture.frame(window, "board-grid-card-polling") == nil, "处理中筛选无效")
        try await Capture.click(window, "board-grid-card-review")
        try require(state.current?.id == "review" && state.layout == .carousel, "无法聚焦已派发的发现")
        try await Capture.click(window, "board-grid-back")
        try require(state.gridFilter == .active && state.layout == .grid, "返回画布丢失状态筛选")
        try await Capture.click(window, ["board-filter-0", "board-grid-card-polling"])
        try require(state.current?.id == "polling", "画布聚焦错位")
        try await toggle()
        try require(state.layout == .grid, "G 未切换画布")
        try await toggle()
        try require(state.current?.id == "polling" && state.layout == .carousel, "G 未返回原发现")
        try await Capture.click(window, ["board-layout-grid", "board-layout-carousel"])
        try require(state.layout == .carousel, "布局按钮未切换")
    }

    func checkIgnore(_ state: BoardState, _ window: NSWindow, snap: (String) throws -> Void) async throws {
        let before = state.cards.map(\.id)
        try await Capture.click(window, "board-carousel-decline")
        try require(state.current?.id == "tunnel" && !state.cards.contains { $0.id == "polling" } &&
                    Capture.frame(window, "board-ignore-undo") != nil, "忽略没有立即移走发现")
        try snap("board-ignore")
        try await Capture.click(window, "board-ignore-undo")
        try require(state.current?.id == "polling" && state.cards.map(\.id) == before && state.ignored == nil,
                    "撤销没有恢复到跳过调整后的原位置")
    }

    func checkIgnoreReason(_ state: BoardState, _ window: NSWindow) async throws {
        let id = state.current?.id
        try await Capture.click(window, "board-carousel-decline")
        try require(state.ignored?.id == id, "没有忽略当前发现")
        try await waitForControl(window, "board-ignore-edit")
        try await Capture.click(window, "board-ignore-edit")
        let next = state.current?.id
        try await boardText("保留现有交互", in: window)
        try await boardKey(window, 124)
        NSApp.sendEvent(key("g", code: 5, cmd: false, window))
        try await Capture.settle(window)
        try require(state.current?.id == next && state.layout == .carousel, "编辑原因时触发了导航")
        try require(state.ignored?.reason?.contains("g") == true, "输入的 g 没有进入原因编辑框")
        try await boardText("保留现有交互", in: window)
        try await Capture.click(window, "board-ignore-save")
        try require(state.ignored == nil && state.snapshot.entries.first { $0.id == id }?.pin.declinedReason == "保留现有交互",
                    "没有保存到已忽略的发现")
    }

    func checkIgnoreLedger(_ folder: URL) async throws {
        let ledger = BoardLedger(root: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        var input = BoardPinInput()
        input.title = "昨天的告警"
        input.day = BoardClock.shifted(BoardClock.dayKey(), by: -1)
        let pin = try ledger.add(input)
        let state = BoardState(root: folder, profile: nil)
        state.snapshot = BoardSnapshot(pins: [pin], runs: [])
        state.openPin(pin.id)
        state.ignore(pin)
        try require(try state.cards.isEmpty && ledger.pin(id: pin.id)?.status == .declined, "最后一项仍然可见")
        state.undoIgnore()
        let restored = try ledger.pin(id: pin.id)
        try require(restored?.day == pin.day && restored?.status == .unread && state.selectedDay == pin.day,
                    "撤销历史记录意外改为今天")
        state.ignore(pin)
        state.ignored?.reason = "已由上游处理"
        state.saveReason()
        try require(try ledger.pins(status: .declined).first?.declinedReason == "已由上游处理", "CLI 无法读取原因")

        input.title = "过期的告警"
        let other = try ledger.add(input)
        state.snapshot = BoardSnapshot(pins: [other], runs: [])
        state.openPin(other.id)
        let start = ContinuousClock.now
        state.ignore(other)
        await state.undoTimer?.value
        try require(try start.duration(to: .now) >= .seconds(6) && state.ignored == nil &&
                    ledger.pin(id: other.id)?.status == .declined, "6 秒后应只关闭提示，保留忽略记录")
    }
}
