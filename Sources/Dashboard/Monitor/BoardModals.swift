import SwiftUI
import Instrument

struct BoardProdConfirmDialog: View {
    let environment: String
    let production: String
    let development: String
    let codeOnly: () -> Void
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        ConfirmDialog(title: "确认执行线上操作？", dialogID: "board-prod-dialog",
                      width: 500, dismiss: cancel) {
            ViewThatFits(in: .vertical) {
                scope.fixedSize(horizontal: false, vertical: true)
                ScrollView { scope }
            }
            .frame(maxHeight: 324).fixedSize(horizontal: false, vertical: true)
            .padding(.top, 15)
        } actions: {
            ActionButton("仅改代码不动线上", height: 30, action: codeOnly)
                .controlID("board-prod-code-only")
            Spacer(minLength: 0)
            ActionButton("取消", kind: .outline, height: 30, action: cancel)
                .keyboardShortcut(.cancelAction).controlID("board-prod-cancel")
            ActionButton("确认并开始干活", kind: .primary, tint: Theme.ink, height: 30, action: confirm)
                .controlID("board-prod-confirm")
        }
    }

    private var scope: some View {
        VStack(alignment: .leading, spacing: 12) {
            boundary("线上操作 · " + environment, production, live: true)
                .controlID("board-prod-boundary")
            boundary("处理方案", development, live: false)
                .controlID("board-prod-development")
        }
    }

    private func boundary(_ title: String, _ text: String, live: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).ui(12, .semibold, live ? Theme.waiting : Theme.ink2)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(live ? BoardPalette.caution.opacity(0.18) : Theme.pill, in: Capsule())
            Text(text).ui(13, .regular, Theme.ink).lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .padding(13).frame(maxWidth: .infinity, alignment: .leading)
        .insetWell(radius: 10, color: live ? BoardPalette.caution.opacity(0.09) : Theme.inset)
        .hairline(radius: 10)
    }
}

struct BoardSchedulePanel: View {
    let state: BoardState
    let schedule: BoardScheduleState
    @State private var hour: Int
    @State private var minute: Int

    init(state: BoardState, schedule: BoardScheduleState) {
        self.state = state
        self.schedule = schedule
        _hour = State(initialValue: schedule.hour)
        _minute = State(initialValue: schedule.minute)
    }

    var body: some View {
        let plan = schedule.preview(hour: hour, minute: minute)
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("定时巡检").ui(15, .semibold)
                Spacer()
                Text(TimeZone(identifier: plan.timeZone)?.localizedName(for: .generic, locale: .current) ?? plan.timeZone)
                    .ui(11.5, .regular, Theme.control)
            }
            HStack(spacing: 6) {
                Text("每天启动").ui(13, .medium)
                Spacer()
                timeChoice($hour, count: 24, unit: "时").controlID("board-schedule-hour")
                timeChoice($minute, count: 60, unit: "分").controlID("board-schedule-minute")
            }
            timetable(plan)
            HStack(spacing: 8) {
                Spacer()
                ActionButton("取消", kind: .outline) { state.tool = nil }
                    .controlID("board-schedule-cancel")
                ActionButton("保存", kind: .primary) { state.saveSchedule(hour: hour, minute: minute) }
                    .controlID("board-schedule-save")
            }
        }
        .padding(18).frame(width: 350)
        .floatingPanel(radius: Theme.cardRadius)
        .controlID("board-schedule-panel")
    }

    private func timeChoice(_ value: Binding<Int>, count: Int, unit: String) -> some View {
        let options = (0..<count).map { SelectOption($0, String(format: "%02d", $0) + unit) }
        return SelectMenu(value: value.wrappedValue, options: options, maxWidth: 62) {
            value.wrappedValue = $0
        }.insetWell(radius: Theme.rowRadius)
    }

    private func timetable(_ plan: BoardScheduleState) -> some View {
        let conflict = !plan.conflicts.isEmpty
        let tone = conflict ? Theme.waiting : BoardPalette.sage
        let nearby = plan.slots.sorted { plan.distance(to: $0) < plan.distance(to: $1) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if nearby.count > 1, let before = nearby.last {
                    slot(before)
                    Hairline().frame(maxWidth: .infinity)
                }
                VStack(spacing: 3) {
                    Text(plan.time + "–" + plan.end).ui(12, .semibold, tone).fixedSize()
                    Text("画板深研").ui(11.5, .regular, tone).fixedSize()
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .insetWell(radius: Theme.rowRadius, color: tone.opacity(0.09))
                if let after = nearby.first {
                    Hairline().frame(maxWidth: .infinity)
                    slot(after)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: conflict ? "exclamationmark.triangle" : "checkmark")
                Text(conflict ? plan.conflictHint : "已避开其他定时任务")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .ui(11.5, .medium, tone)
            .controlID(conflict ? "board-schedule-conflict" : "board-schedule-clear")
        }
        .padding(13).frame(maxWidth: .infinity, alignment: .leading)
        .insetWell(radius: 10).hairline(radius: 10, color: Theme.lineSoft)
    }

    private func slot(_ item: BoardScheduleSlot) -> some View {
        VStack(spacing: 3) {
            Text(item.time).ui(12, .semibold, Theme.ink2).fixedSize()
            Text(item.name).ui(11.5, .regular, Theme.ink2).lineLimit(2).help(item.name)
        }.frame(width: 68)
    }
}
