import SwiftUI
import Instrument
import WorkbenchCore

struct BoardView: View {
    @Bindable var state: BoardState
    @Environment(Workspace.self) private var workspace
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let entries = state.cards
        let finished = state.selection == nil && entries.first?.status != .unread && !state.scoped.isEmpty
        VStack(spacing: 0) {
            PageHeader(page: .board) { compact in
                InsetSeg(items: ["每日简报", "轮盘审阅"], selected: Binding(
                    get: { finished ? 0 : state.mode.rawValue },
                    set: { choice in
                        if choice == 0 { state.showBrief() }
                        else if let first = entries.first { state.openPin(first.id) }
                        else { state.closePanels(); state.mode = .carousel }
                    }
                ), compact: compact).controlID("board-mode")
                Spacer(minLength: 2)
                if state.snapshot.hasHistory { BoardDateControl(state: state, compact: compact) }
                SelectMenu(value: state.environment, options: [SelectOption("", "全部环境")] +
                           state.snapshot.environments.map { SelectOption($0, $0) }, maxWidth: compact ? 94 : 148,
                           footer: SelectFooter(title: "管理监控环境…", id: "board-env-manage") {
                               state.tool = .environments
                           }) {
                    state.environment = $0
                    state.tool = nil
                }.controlID("board-env-filter")
                ActionButton("已避坑") { state.toggle(.memories) }.controlID("board-memories")
                let time = state.schedule.map { "定时 " + $0.time } ?? (state.pausedSchedule == nil ? "定时未设置" : "定时已暂停")
                ActionButton(time) { state.toggle(.schedule) }
                    .controlID("board-schedule").scrollTargetFrame(time)
                ActionButton("补采", kind: .primary) { state.toggle(.collector) }
                    .controlID("board-collect-trigger")
            }
            .disabled(state.sending)
            GeometryReader { area in
                ZStack(alignment: .topTrailing) {
                    content(entries, finished: finished, width: area.size.width)
                        .frame(width: area.size.width, height: area.size.height)
                        .allowsHitTesting(state.tool == nil)
                        .accessibilityHidden(state.tool != nil)
                    if let tool = state.tool {
                        Theme.canvas.opacity(0.74).contentShape(Rectangle()).onTapGesture { state.tool = nil }
                            .accessibilityHidden(true)
                        HStack(alignment: .top, spacing: 0) {
                            Hairline(axis: .vertical)
                            panel(tool)
                        }
                        .frame(maxHeight: .infinity, alignment: .top)
                        .background(Theme.canvas)
                    }
                }
                .background(BoardPalette.canvas)
                .clipped()
                .overlay(alignment: .bottom) { feedback.padding(.bottom, 18) }
            }
        }
        .background(Theme.canvas)
        .onChange(of: workspace.config.value, initial: true) {
            state.workspace = workspace
            state.configure(workspace.config.value)
            workspace.delivery.configure(workspace.config.value)
        }
    }

    @ViewBuilder private func content(_ entries: [BoardPinEntry], finished: Bool, width: CGFloat) -> some View {
        let run = state.snapshot.inspection(day: state.selectedDay, environment: state.environment)
        let inspecting = run?.status == "running" || run?.status == "failed"
        VStack(spacing: 0) {
            if inspecting {
                HStack(spacing: 10) {
                    Text(run?.status == "failed" ? "巡检失败" : "正在巡检…").ui(13, .medium, Theme.ink2)
                    if run?.status == "failed" {
                        ActionButton("选时段补采", icon: "plus", kind: .outline, height: 26) { state.toggle(.collector) }
                    }
                }
                .frame(height: 38)
                .controlID(run?.status == "failed" ? "board-failed" : "board-inspecting")
            }
            if finished {
                BoardResults(state: state, entries: state.scoped)
            } else if entries.isEmpty {
                if !inspecting { BoardQuietState(state: state, width: width, inspected: run?.status == "done") }
            } else if state.mode == .brief {
                let rows = entries.filter { $0.status == .unread }
                let verified = state.snapshot.verifiedCount(day: state.selectedDay, environment: state.environment)
                BoardBriefHero(state: state, rows: rows, verified: verified,
                               summary: summary(run, count: rows.count))
            } else {
                HStack(spacing: 0) {
                    BoardCarousel(state: state, items: entries)
                    if state.dossierOpen, state.visible, let entry = state.current {
                        BoardDossierDrawer(pin: entry.pin, ledger: state.ledger) { state.dossierOpen = false }
                    }
                }
                .animation(reduced ? nil : .easeInOut(duration: 0.2), value: state.dossierOpen)
            }
        }
    }

    private func summary(_ run: BoardRun?, count: Int) -> String {
        var parts = [state.selectedDay.map { BoardClock.shortLabel($0, today: "") } ?? "近 7 天"]
        if let run, run.status == "done", state.selectedDay != nil {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = state.config.monitor.zone
            let time = calendar.dateComponents([.hour, .minute], from: run.finishedAt ?? run.startedAt)
            parts.append(String(format: "%02d:%02d 巡检完成", time.hour ?? 0, time.minute ?? 0))
        }
        parts.append("\(count) 项待审阅")
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func panel(_ tool: BoardState.Tool) -> some View {
        switch tool {
        case .memories: BoardMemories(state: state)
        case .collector: BoardCollectorPanel(state: state)
        case .environments: BoardEnvManager(state: state)
        case .schedule: BoardSchedulePanel(state: state)
        }
    }

    @ViewBuilder private var feedback: some View {
        if state.visible, let feedback = workspace.delivery.launch {
            LaunchToast(feedback: feedback, state: workspace.delivery).id(feedback.id)
        } else if !state.notice.isEmpty {
            Text(state.notice).ui(12, .medium, state.noticeError ? Theme.failed : Theme.ink)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .floatingPanel(radius: 16).allowsHitTesting(false).controlID("board-notice")
        }
    }
}

private struct BoardDateControl: View {
    let state: BoardState
    let compact: Bool

    var body: some View {
        let snap = state.snapshot
        let day = state.selectedDay ?? snap.today
        let canBack = state.selectedDay == nil ? snap.hasHistory : day > snap.earliestDay
        let canForward = state.selectedDay != nil && day < snap.today
        let options = snap.historyDays.map { date in
            SelectOption(date, BoardClock.shortLabel(date, today: snap.today))
        } + [SelectOption("", "近 7 天")]
        let trigger = state.selectedDay.map {
            compact ? BoardClock.compactLabel($0, today: snap.today) : BoardClock.shortLabel($0, today: snap.today)
        } ?? "近 7 天"
        HStack(spacing: 1) {
            ActionButton("", icon: "chevron.left") {
                state.selectDay(BoardClock.shifted(day, by: -1))
            }.controlLabel("前一天").disabled(!canBack)
            SelectMenu(value: state.selectedDay ?? "", options: options, maxWidth: compact ? 92 : 128,
                       triggerTitle: trigger) { value in
                state.selectDay(value.isEmpty ? nil : value)
            }.controlID("board-date-menu")
            ActionButton("", icon: "chevron.right") {
                state.selectDay(BoardClock.shifted(day, by: 1))
            }.controlLabel("后一天").disabled(!canForward)
        }.controlID("board-dates")
    }
}
