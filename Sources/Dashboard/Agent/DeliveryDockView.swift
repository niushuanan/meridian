import SwiftUI
import Instrument
import MenuPanel
import WorkbenchCore

struct DeliveryDockView: View {
    enum Filter: Equatable { case active, needsYou, today }

    let state: DeliveryState
    let approvals: ApprovalCenter
    let compact: Bool
    let onQuoteTask: (WorkItem) -> Void
    let onOpenFull, onOpenHistory, onOpenDigest: () -> Void

    @State private var filter = Filter.active
    @State private var todayExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var activeApprovals: [ApprovalItem] { approvals.items.filter { $0.status.active } }
    private var needsYouItems: [WorkItem] { state.items.filter { $0.state == .needsYou } }
    private var runningItems: [WorkItem] { state.items.filter { $0.state != .done && $0.state != .needsYou } }
    private var activeCount: Int { needsYouItems.count + runningItems.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            filterRow
            taskStream
            footer
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.canvas).controlID("delivery-dock")
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("交付").ui(13, .semibold, Theme.ink)
            Text("\(activeCount)").ui(12, .medium, Theme.muted)
                .contentTransition(reduced ? .identity : .numericText())
                .animation(reduced ? nil : FactoryStyle.motion, value: activeCount)
            Spacer(minLength: 4)
            if state.data.projects.count > 1 {
                SelectMenu(value: state.project,
                           options: [SelectOption("", "全部项目")] + state.data.projects.map { SelectOption($0, $0) },
                           maxWidth: compact ? 74 : 94) { state.project = $0 }.controlID("dock-project")
            }
            ActionButton("", icon: "arrow.up.left.and.arrow.down.right", kind: .icon, height: 26, action: onOpenFull)
                .controlID("dock-open-full").accessibilityLabel("展开完整交付看板").help("展开完整交付看板")
        }.padding(.leading, 18).padding(.trailing, 12).frame(height: 40)
    }

    private var filterRow: some View {
        HStack(spacing: 4) {
            filterButton(.active, title: "进行中", count: activeCount, accent: nil, id: "dock-filter-active")
            filterButton(.needsYou, title: "待拍板", count: needsYouItems.count,
                         accent: needsYouItems.isEmpty ? nil : WorkState.needsYou.ink, id: "dock-filter-needs")
            filterButton(.today, title: "今日", count: state.completedToday.count, accent: nil, id: "dock-filter-today")
            Spacer(minLength: 0)
        }.padding(.horizontal, 10).padding(.bottom, 8)
    }

    private func filterButton(_ target: Filter, title: String, count: Int, accent: Color?, id: String) -> some View {
        let selected = filter == target
        return Button { filter = target } label: {
            HStack(spacing: 4) { Text(title); Text("\(count)").contentTransition(reduced ? .identity : .numericText()) }
                .ui(11.5, selected ? .semibold : .medium, accent ?? (selected ? Theme.ink : Theme.control)).fixedSize()
                .padding(.horizontal, compact ? 7 : 8).frame(height: 24)
                .insetWell(radius: 7, color: selected ? Theme.pill : .clear).contentShape(Rectangle())
        }.buttonStyle(.plain).focusEffectDisabled().controlID(id).accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var taskStream: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                if filter != .today {
                    ForEach(activeApprovals) { item in
                        let title = [item.source, item.project, item.call.title].filter { !$0.isEmpty }.joined(separator: " · ")
                        BorderlessApprovalBox(
                            id: item.id, title: title, statusText: "", command: item.text.preview,
                            brand: BrandLogos.provider(item.source), compact: true, approveTitle: "批准",
                            approveID: "dock-approve-" + item.id, rejectID: "dock-reject-" + item.id,
                            controlKey: "dock-approval-" + item.id, enabled: item.status == .pending,
                            fill: Theme.inset,
                            onApprove: { approvals.decide(item.id, .once) }, onReject: { approvals.decide(item.id, .reject) }
                        )
                    }
                }
                if filter == .active || filter == .needsYou {
                    ForEach(needsYouItems) { item in
                        DockTaskRow(state: state, item: item, selected: state.selected == item.id) { onQuoteTask(item) }
                    }
                }
                if filter == .active {
                    ForEach(runningItems) { item in
                        DockTaskRow(state: state, item: item, selected: state.selected == item.id) { onQuoteTask(item) }
                    }
                    if !state.completedToday.isEmpty {
                        FoldHeader(title: "今日已搞定", count: state.completedToday.count,
                                   expanded: todayExpanded, fullWidth: true) { todayExpanded.toggle() }
                            .padding(.horizontal, 10).padding(.top, 4).controlID("dock-today-fold")
                        SectionFold(expanded: todayExpanded) {
                            VStack(spacing: 4) {
                                ForEach(state.completedToday) { item in
                                    DockTaskRow(state: state, item: item, selected: state.selected == item.id) { onQuoteTask(item) }
                                }
                            }
                        }
                    }
                } else if filter == .today {
                    ForEach(state.completedToday) { item in
                        DockTaskRow(state: state, item: item, selected: state.selected == item.id) { onQuoteTask(item) }
                    }
                }
                if isEmpty {
                    let copy = filter == .active ? "暂无进行中的交付" : filter == .needsYou ? "暂无待拍板事项" : "今日暂无已收工任务"
                    Text(copy).ui(12, .regular, Theme.muted).frame(maxWidth: .infinity).padding(.vertical, 36)
                }
            }.padding(.horizontal, 8).padding(.bottom, 8)
        }.scrollBounceBehavior(.basedOnSize).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var isEmpty: Bool {
        switch filter {
        case .active: activeApprovals.isEmpty && needsYouItems.isEmpty && runningItems.isEmpty && state.completedToday.isEmpty
        case .needsYou: activeApprovals.isEmpty && needsYouItems.isEmpty
        case .today: state.completedToday.isEmpty
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            ActionButton("历史交付", kind: .ghost, height: 24, action: onOpenHistory).controlID("dock-history")
            Spacer(minLength: 4)
            ActionButton("工作总结", kind: .ghost, height: 24, action: onOpenDigest).controlID("dock-digest")
        }.padding(.horizontal, 11).frame(height: 46)
    }
}

private struct DockTaskRow: View {
    let state: DeliveryState
    let item: WorkItem
    let selected: Bool
    let onQuote: () -> Void
    @State private var hovered = false

    var body: some View {
        let event = item.latest
        let needsYou = item.state == .needsYou
        let fill: Color = needsYou
            ? (selected ? WorkState.needsYou.wash : FactoryStyle.warmTop)
            : (selected ? Theme.pill : hovered ? Theme.inset : .clear)
        let copy = needsYou ? event.ask : event.note
        let copyTone = needsYou ? WorkState.needsYou.ink : (item.state == .blocked ? Theme.failed : Theme.control)
        VStack(alignment: .leading, spacing: needsYou ? 7 : 6) {
            Button { state.selected = item.id } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        ClientLine(sources: item.sources, agents: state.agents, size: 15, live: item.state == .working)
                        Text(item.project).ui(11, .medium, Theme.control).lineLimit(1)
                        StageCaption(stage: event.stage, workflow: state.workflow)
                        Spacer(minLength: 2)
                        Text(FactoryStyle.ago(event.date, now: state.now)).ui(11, .regular, Theme.muted).fixedSize()
                    }
                    Text(item.title).ui(12.5, .semibold, Theme.ink).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    if !copy.isEmpty {
                        Text(copy).ui(needsYou ? 12 : 11.5, needsYou ? .medium : .regular, copyTone)
                            .lineLimit(2).lineSpacing(needsYou ? 2 : 1.5).fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).focusEffectDisabled().controlID("dock-task-" + item.id)
            if needsYou && !item.media.isEmpty {
                MediaStrip(state: state, item: item, compact: true, borderless: true)
            }
            HStack(spacing: 4) {
                WorkMeter(event: event)
                if needsYou || hovered || selected {
                    ActionButton("", icon: "text.bubble", kind: .icon, height: 24, action: onQuote)
                        .controlID("dock-quote-" + item.id).accessibilityLabel("引用到对话").help("引用到对话")
                }
                if hovered || selected {
                    ConversationButtons(state: state, sources: item.sources, style: .compact, key: "dock-" + item.id)
                    FinishButton(state: state, item: item, compact: true)
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, needsYou ? 11 : 9)
        .insetWell(radius: needsYou ? 12 : 10, color: fill).onHover($hovered)
    }
}
