import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func checkBoardSchedule(_ state: BoardState, _ window: NSWindow, profile: URL,
                            snap: (String) throws -> Void) async throws {
        func select(_ name: String, value: String) async throws {
            try await Capture.click(window, name)
            try await boardText(value, in: window)
            try await boardKey(window, 36)
        }
        try await Capture.click(window, "board-schedule")
        try require(Capture.frame(window, "board-schedule-conflict") != nil, "漏报前 30 分钟启动的任务")
        try await Capture.click(window, "board-schedule-suggest")
        try require(Capture.frame(window, "board-schedule-clear") != nil && state.schedule?.time == "02:00",
                    "建议时间没有避开冲突，或在确认前写盘")
        try await Capture.click(window, "board-schedule-list")
        for id in ["sync", "cleanup", "reports", "midnight"] {
            _ = try headerFrame(window, "board-slot-" + id)
        }
        try snap("board-08a-schedule-list")
        try await select("board-schedule-hour", value: "03时")
        try require(Capture.frame(window, "board-schedule-conflict") != nil &&
                    state.schedule?.time == "02:00", "Conflict preview wrote a change or missed the overlap")
        try snap("board-08-schedule")
        try await boardKey(window, 53)
        let schedule = BoardSchedule(profile: profile)
        try require(try schedule.read().time == "02:00", "Cancel changed the schedule")
        try await Capture.click(window, "board-schedule")
        try await select("board-schedule-minute", value: "30分")
        try await Capture.click(window, "board-schedule-save")
        try require(try schedule.read().time == "02:30" && state.schedule?.time == "02:30" &&
                    state.config.monitor.schedule?.minute == 30 &&
                    Capture.frame(window, "定时 02:30") != nil && state.tool == nil, "Schedule write or toolbar refresh failed")
        let original = try Data(contentsOf: schedule.file)
        let change = MonitorScheduleConfig(hour: 4, minute: 0, timeZone: "Asia/Shanghai")
        let external = try schedule.updatedData(change)
        try await Capture.click(window, "board-schedule")
        try external.write(to: schedule.file, options: .atomic)
        state.refreshSchedule()
        try await Capture.settle(window)
        try await Capture.click(window, "board-schedule-save")
        try require(try schedule.read().time == "04:00", "面板用打开时的时间覆盖了外部调整")
        try FileManager.default.removeItem(at: schedule.file)
        state.refreshSchedule()
        try require(state.schedule == nil && state.scheduleIssue.contains("未生效"), "没有本机调度仍显示自动巡检")
        try await Capture.click(window, "board-schedule")
        _ = try headerFrame(window, "board-schedule-setup")
        try snap("board-08b-schedule-setup")
        try original.write(to: schedule.file)
        state.refreshSchedule()
        try await Capture.settle(window)
        try snap("board-08e-schedule-created")
        try await Capture.click(window, "board-schedule-save")
        try require(try schedule.read().time == "02:30" && !schedule.pausedFile.exists,
                    "面板打开期间外部创建的任务被暂停或覆盖")
        try await Capture.click(window, ["board-schedule", "board-schedule-toggle", "board-schedule-save"])
        try require(state.schedule == nil && schedule.pausedFile.exists && !schedule.file.exists, "暂停未停掉原任务")
        try await Capture.click(window, "board-schedule")
        try FileManager.default.moveItem(at: schedule.pausedFile, to: schedule.file)
        state.refreshSchedule()
        try await Capture.settle(window)
        try require(state.schedule != nil && state.config.monitor.schedule == nil &&
                    Capture.frame(window, "board-schedule-list") != nil, "面板没有同步外部恢复的开关")
        try await Capture.click(window, ["board-schedule-toggle", "board-schedule-save"])
        try require(state.schedule == nil && schedule.pausedFile.exists && !schedule.file.exists, "外部新增的任务没有真正暂停")
        try await Capture.click(window, "board-schedule")
        try snap("board-08c-schedule-paused")
        try await Capture.click(window, ["board-schedule-toggle", "board-schedule-save"])
        let job = object(try Data(contentsOf: schedule.file))
        try require(state.schedule?.time == "02:30" && !schedule.pausedFile.exists &&
                    (job?["args"] as? [String])?.last == "keep", "恢复后丢失了原巡检参数")

        try await Capture.click(window, "board-schedule")
        try await select("board-schedule-minute", value: "45分")
        let monthly = profile.appending(path: ".gemini/config/sidecars/monthly/")
        try FileManager.default.createDirectory(at: monthly, withIntermediateDirectories: true)
        let jobData = #"{"builtin":"schedule","display_name":"月度汇总","args":["0 4 1 * *","keep"]}"#
        try Data(jobData.utf8).write(to: monthly.appending(path: "sidecar.json"))
        state.refreshSchedule()
        try await Capture.settle(window)
        try await Capture.click(window, "board-schedule-list")
        try require(Capture.frame(window, "board-schedule-unassessed") != nil &&
                    state.schedule?.unassessed.first?.contains("月度汇总") == true, "没有标明未参与冲突计算的任务")
        try snap("board-08d-schedule-other")
        try await Capture.click(window, "board-schedule-save")
        try require(try schedule.read().time == "02:45", "其他任务刷新时丢失了当前正在编辑的时刻")
    }
}
