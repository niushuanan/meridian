import AppKit
@testable import Dashboard
@testable import Instrument

extension InterfaceChecks {
    func checkBoardRange(_ state: BoardState, _ window: NSWindow, snap: (String) throws -> Void) async throws -> String {
        func select(_ name: String, _ value: String) async throws {
            try await Capture.click(window, name)
            try await boardText(value, in: window)
            try await boardKey(window, 36)
        }
        try await Capture.click(window, "board-window-custom")
        try require(state.collectWindows.isEmpty && Capture.frame(window, "board-range-picker") != nil,
                    "自定义时间段没有替换默认时段")
        try await Capture.click(window, "board-range-today")
        let today = BoardClock.dayKey(zone: state.config.monitor.zone)
        try require(state.customWindow?.start.day == today && state.customWindow?.end.day == today, "未切至今天")
        try await Capture.click(window, "board-range-yesterday")
        try require(state.customWindow?.start.day == BoardClock.shifted(today, by: -1), "未切至昨天")
        try await Capture.click(window, "board-range-today")
        try await Capture.click(window, "board-range-prev")
        let month = String(BoardClock.shifted(String(today.prefix(7)) + "-01", by: -1).prefix(7))
        var columns = [CGFloat]()
        for day in 1...7 {
            let cell = try headerFrame(window, "board-range-\(month)-0\(day)")
            if !columns.contains(cell.minX) { columns.append(cell.minX) }
        }
        try require(columns.count == 7, "月历没有按七列显示")
        try await Capture.click(window, ["board-range-\(month)-15", "board-range-\(month)-15"])
        try await select("board-start-hour", "14")
        try await select("board-end-hour", "09")
        try require(state.customWindow?.issue != nil && state.customWindow?.label == nil, "起止时间颠倒仍可发送")
        try await select("board-start-minute", "25")
        try await select("board-end-hour", "18")
        try await select("board-end-minute", "40")
        let expected = "\(month)-15 14:25–\(month)-15 18:40"
        try require(state.customWindow?.label == expected, "起止时间没有完整序列化")
        try snap("board-range-custom")
        return expected
    }
}
