import SwiftUI
import Instrument
import WorkbenchCore

extension BoardState {
    func refreshSchedule(ifChanged: Bool = true) {
        guard let profile else { return }
        let job = BoardSchedule(profile: profile)
        let paused = job.isPaused
        let stamp = FileStamp(paused ? job.pausedFile : job.file)
        // While editing, other jobs may change without touching the board's own file.
        if ifChanged && tool != .schedule && stamp == scheduleStamp && paused == (pausedSchedule != nil),
           schedule != nil || pausedSchedule != nil || !scheduleIssue.isEmpty { return }
        scheduleStamp = stamp
        var plan: BoardScheduleState?
        if stamp != nil {
            do {
                plan = try job.read(paused: paused)
                scheduleIssue = ""
            } catch { scheduleIssue = error.localizedDescription }
        } else {
            scheduleIssue = config.monitor.schedule == nil ? "本机还没有自动巡检任务。" : "本机未找到巡检任务，排班尚未生效。"
        }
        schedule = paused ? nil : plan
        pausedSchedule = paused ? plan : nil
    }

    func saveSchedule(_ plan: BoardScheduleState, enabled: Bool) {
        guard let workspace else { return }
        let time = MonitorScheduleConfig(hour: plan.hour, minute: plan.minute, timeZone: plan.timeZone)
        guard workspace.config.save(syncSchedule: true, { $0.monitor.schedule = enabled ? time : nil }) else {
            flash(workspace.config.error, isError: true)
            return
        }
        if profile == nil {
            schedule = enabled ? plan : nil
            pausedSchedule = enabled ? nil : plan
        } else { refreshSchedule(ifChanged: false) }
        tool = nil
    }
}

struct BoardSchedulePanel: View {
    let state: BoardState
    private struct Draft: Equatable {
        var enabled: Bool
        var hour, minute: Int
        let timeZone: String?
    }

    @State private var draft = Draft(enabled: false, hour: 2, minute: 0, timeZone: nil)
    @State private var expanded = false

    var body: some View {
        let schedule = state.schedule ?? state.pausedSchedule
        let saved = Draft(enabled: state.schedule != nil, hour: schedule?.hour ?? 2,
                          minute: schedule?.minute ?? 0, timeZone: schedule?.timeZone)
        VStack(alignment: .leading, spacing: 13) {
            ToggleSwitch(title: "自动巡检", value: $draft.enabled).disabled(schedule == nil)
                .controlID("board-schedule-toggle")
            if let schedule {
                let plan = schedule.preview(hour: draft.hour, minute: draft.minute)
                HStack(spacing: 6) {
                    Text("每天启动").ui(13, .medium)
                    Text(plan.timeZone).ui(11.5, .regular, Theme.control)
                    Spacer()
                    timeChoice($draft.hour, end: 24, step: 1, unit: "时").controlID("board-schedule-hour")
                    timeChoice($draft.minute, end: 60, step: 5, unit: "分").controlID("board-schedule-minute")
                }.disabled(!draft.enabled)
                if draft.enabled { timetable(plan) }
                else { Text("暂停后保留原来的排班和巡检指令。").ui(12, .regular, Theme.control) }
                HStack(spacing: 8) {
                    Spacer()
                    ActionButton("取消") { state.tool = nil }.controlID("board-schedule-cancel")
                    ActionButton("保存", kind: .primary) { state.saveSchedule(plan, enabled: draft.enabled) }
                        .controlID("board-schedule-save")
                }
            } else {
                Text(state.scheduleIssue).ui(13, .medium).fixedSize(horizontal: false, vertical: true)
                Text("先在 Antigravity 中创建每日巡检任务，创建后再来调整时间。")
                    .ui(12, .regular, Theme.control).fixedSize(horizontal: false, vertical: true)
                ActionButton("复制巡检配置提示词") {
                    guard let config = state.workspace?.config else { return }
                    config.copy("请检查本机 Meridian 的监控环境和排班，按 meridian Skill 中的监控看板手册配置 daily-monitor-board 每日只读巡检任务。保留已有任务和私有配置，创建后用 meridian board schedule --json 核对实际排班。")
                    state.flash(config.error.isEmpty ? "已复制，请发给 Antigravity" : config.error, isError: !config.error.isEmpty)
                }.controlID("board-schedule-setup")
            }
        }
        .padding(20).frame(width: 406)
        .onChange(of: saved, initial: true) { draft = saved }
        .controlID("board-schedule-panel")
    }

    private func timeChoice(_ value: Binding<Int>, end: Int, step: Int, unit: String) -> some View {
        let options = stride(from: 0, to: end, by: step).map { SelectOption($0, String(format: "%02d", $0) + unit) }
        return SelectMenu(value: value.wrappedValue, options: options, maxWidth: 62,
                          triggerTitle: String(format: "%02d", value.wrappedValue) + unit) {
            value.wrappedValue = $0
        }
    }

    @ViewBuilder private func timetable(_ plan: BoardScheduleState) -> some View {
        let count = plan.slots.count + plan.unassessed.count
        if plan.conflicts.isEmpty {
            let label = plan.unassessed.isEmpty ? "定时任务" : "每日定时任务"
            Text("与本机其他 \(plan.slots.count) 个\(label)无冲突").ui(12, .regular, Theme.control)
                .controlID("board-schedule-clear")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(plan.conflictHint).ui(12, .medium, Theme.waiting).fixedSize(horizontal: false, vertical: true)
                if let suggested = plan.suggestion {
                    ActionButton("建议空闲时段　" + suggested.time) {
                        draft.hour = suggested.hour
                        draft.minute = suggested.minute
                    }.controlID("board-schedule-suggest")
                } else { Text("本日没有连续的空闲时段").ui(12, .regular, Theme.control) }
            }
            .controlID("board-schedule-conflict")
        }
        if !plan.unassessed.isEmpty {
            Text("另有 \(plan.unassessed.count) 项未纳入每日冲突检查，请展开核对。")
                .ui(12, .regular, Theme.control).controlID("board-schedule-unassessed")
        }
        if count > 0 {
            VStack(spacing: 0) {
                FoldHeader(title: "查看本机定时任务 (\(count))", expanded: expanded, fullWidth: true) {
                    expanded.toggle()
                }.controlID("board-schedule-list")
                SectionFold(expanded: expanded) {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(plan.slots) { slot in
                                HStack {
                                    Text(slot.time).fontWeight(.medium)
                                    Text(slot.name).fixedSize(horizontal: false, vertical: true)
                                    Spacer()
                                    if slot.timeZone != plan.timeZone { Text(slot.timeZone).font(.ui(11)) }
                                }
                                .ui(12, .regular, plan.conflicts.contains(slot) ? Theme.waiting : Theme.ink2)
                                .padding(.vertical, 6).controlID("board-slot-" + slot.id)
                            }
                            ForEach(plan.unassessed.indices, id: \.self) { index in
                                Text(plan.unassessed[index]).ui(12, .regular, Theme.control)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true).padding(.vertical, 6)
                            }
                        }
                    }.frame(maxHeight: 186).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
