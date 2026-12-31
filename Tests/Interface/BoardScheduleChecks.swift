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
        func checkTimeOnly() throws {
            let panel = try headerFrame(window, "board-schedule-panel")
            try require(panel.width <= 360 && panel.height < 220, "时间面板仍占用过多空间")
            for id in ["board-schedule-conflict", "board-schedule-clear", "board-schedule-suggest",
                       "board-schedule-unassessed", "board-schedule-list", "board-slot-sync",
                       "board-slot-cleanup", "board-slot-reports", "board-slot-midnight", "board-slot-monthly"] {
                try require(Capture.frame(window, id) == nil, "定时浮层仍显示 \(id)")
            }
        }
        let schedule = BoardSchedule(profile: profile)
        try await Capture.click(window, "board-schedule")
        try checkTimeOnly()
        try await select("board-schedule-hour", value: "03时")
        try require(Capture.frame(window, "03时") != nil && state.schedule?.time == "02:00", "修改小时提前生效或未回显")
        try snap("board-08-schedule")
        try await Capture.click(window, "board-schedule-cancel")
        try require(try schedule.read().time == "02:00" && state.tool == nil, "取消后仍修改了巡检时间")
        try await Capture.click(window, "board-schedule")
        try await select("board-schedule-minute", value: "30分")
        try checkTimeOnly()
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
                    Capture.frame(window, "board-schedule-toggle") != nil, "面板没有同步外部恢复的开关")
        try await Capture.click(window, ["board-schedule-toggle", "board-schedule-save"])
        try require(state.schedule == nil && schedule.pausedFile.exists && !schedule.file.exists, "外部新增的任务没有真正暂停")
        try await Capture.click(window, "board-schedule")
        try checkTimeOnly()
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
        try require(try schedule.read().unassessed.first?.contains("月度汇总") == true, "巡检排班漏了月度任务")
        try checkTimeOnly()
        try await Capture.click(window, "board-schedule-save")
        try require(try schedule.read().time == "02:45", "其他任务刷新时丢失了当前正在编辑的时刻")
    }
}
