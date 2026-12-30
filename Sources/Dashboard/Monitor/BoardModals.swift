import SwiftUI

struct BoardProdConfirmDialog: View {
    let environment: String
    let production: String
    let development: String
    var busy = false
    let codeOnly: () -> Void
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        ConfirmDialog(title: "确认直接操作线上生产环境？", dialogID: "board-prod-dialog",
                      width: 500, busy: busy, dismiss: cancel) {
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
            boundary("线上生产动作 · " + environment, production, live: true)
                .controlID("board-prod-boundary")
            boundary("代码研发闭环", development, live: false)
                .controlID("board-prod-development")
        }
    }

    private func boundary(_ title: String, _ text: String, live: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).ui(12, .semibold, live ? Theme.waiting : Theme.ink2)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(live ? BoardPalette.tint(.perf).opacity(0.18) : Theme.pill, in: Capsule())
            Text(text).ui(13, .regular, Theme.ink).lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .padding(13).frame(maxWidth: .infinity, alignment: .leading)
        .insetWell(radius: 10, color: live ? BoardPalette.tint(.perf).opacity(0.09) : Theme.inset)
        .hairline(radius: 10)
    }
}

struct BoardSchedulePanel: View {
    struct Schedule {
        var enabled: Bool
        var hour, minute: Int
    }

    struct Slot {
        let time, title: String
    }

    // The scheduler owns durations and conflicts. Preview the draft before committing it.
    struct Preview {
        let before, after: Slot
        let end: String
        var conflict = ""
    }

    @State private var draft: Schedule
    let preview: (Schedule) -> Preview
    let cancel: () -> Void
    let save: (Schedule) -> Void

    init(schedule: Schedule, preview: @escaping (Schedule) -> Preview,
         cancel: @escaping () -> Void, save: @escaping (Schedule) -> Void) {
        _draft = State(initialValue: schedule)
        self.preview = preview
        self.cancel = cancel
        self.save = save
    }

    var body: some View {
        let plan = preview(draft)
        VStack(alignment: .leading, spacing: 14) {
            ToggleSwitch(title: "夜间自动巡检", value: $draft.enabled)
                .controlID("board-schedule-enabled")
            Hairline()
            HStack(spacing: 4) {
                Text("每天启动").ui(12.5, .medium)
                Spacer(minLength: 4)
                timeChoice($draft.hour, count: 24, unit: "时").controlID("board-schedule-hour")
                timeChoice($draft.minute, count: 60, unit: "分").controlID("board-schedule-minute")
                Text("上海时间").ui(11.5, .regular, Theme.control)
            }
            timetable(plan)
            HStack(spacing: 8) {
                Spacer()
                ActionButton("取消", kind: .outline, action: cancel)
                    .keyboardShortcut(.cancelAction).controlID("board-schedule-cancel")
                ActionButton("保存", kind: .primary) { save(draft) }
                    .disabled(draft.enabled && !plan.conflict.isEmpty)
                    .controlID("board-schedule-save")
            }
        }
        .padding(18).frame(width: 340)
        .floatingPanel(radius: Theme.cardRadius)
        .controlID("board-schedule-panel")
    }

    private func timeChoice(_ value: Binding<Int>, count: Int, unit: String) -> some View {
        let options = (0..<count).map { SelectOption($0, String(format: "%02d", $0) + unit) }
        return SelectMenu(value: value.wrappedValue, options: options, maxWidth: 62) {
            value.wrappedValue = $0
        }.insetWell(radius: Theme.rowRadius)
    }

    private func timetable(_ plan: Preview) -> some View {
        let start = String(format: "%02d:%02d", draft.hour, draft.minute)
        let conflict = draft.enabled && !plan.conflict.isEmpty
        let tone = !draft.enabled ? Theme.control : conflict ? Theme.waiting : BoardPalette.sage
        let status = !draft.enabled ? "自动巡检已关闭" : conflict ? plan.conflict : "已避开其他夜间任务"
        return VStack(alignment: .leading, spacing: 12) {
            Text("夜间错峰排班").ui(12, .semibold, Theme.ink2)
            HStack(spacing: 8) {
                slot(plan.before)
                Hairline().frame(maxWidth: .infinity)
                slot(Slot(time: start + "–" + plan.end, title: "深研"), tone: tone)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .insetWell(radius: Theme.rowRadius, color: tone.opacity(0.09))
                Hairline().frame(maxWidth: .infinity)
                slot(plan.after)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: !draft.enabled ? "pause" : conflict ? "exclamationmark.triangle" : "checkmark")
                Text(status).fixedSize(horizontal: false, vertical: true)
            }
            .ui(11.5, .medium, tone).controlID("board-schedule-status")
        }
        .padding(13).frame(maxWidth: .infinity, alignment: .leading)
        .insetWell(radius: 10).hairline(radius: 10, color: Theme.lineSoft)
        .controlID("board-schedule-timeline")
    }

    private func slot(_ slot: Slot, tone: Color = Theme.ink2) -> some View {
        VStack(spacing: 3) {
            Text(slot.time).ui(12, .semibold, tone).fixedSize()
            Text(slot.title).ui(11.5, .regular, tone)
        }
    }
}
