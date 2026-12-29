import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

struct WorkTimeline: View {
    @Bindable var state: DeliveryState
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        if compact {
            VStack(spacing: 0) {
                InsetSeg(items: ["注意力队列", "实时播报流"], selected: $state.compactPage)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.top, 12)
                if state.compactPage == 0 { AttentionQueue(state: state, compact: true) }
                else { BroadcastFeed(state: state) }
            }.animation(reduced ? nil : FactoryStyle.motion, value: state.compactPage)
        } else {
            GeometryReader { bounds in
                HStack(spacing: 0) {
                    AttentionQueue(state: state).frame(width: floor(bounds.size.width * 0.58))
                    Hairline(axis: .vertical, color: Theme.line)
                    BroadcastFeed(state: state)
                }
            }
        }
    }
}

private struct AttentionQueue: View {
    let state: DeliveryState
    var compact = false
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let tasks = state.queue
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack {
                    FactoryHeading(title: "注意力队列 · AI 主动播报")
                    Spacer()
                    if state.filter != nil {
                        ActionButton("取消筛选") { state.filter = nil }
                    }
                }.frame(height: 24).padding(.bottom, 20)
                if tasks.isEmpty {
                    Notice(title: state.filter == nil ? "眼下没有进行中的任务" :
                           state.filter == .done ? "今天还没有收工的任务" : "这里暂时清空啦")
                        .padding(.vertical, 12).controlID("queue-idle")
                }
                group(.needsYou, items: tasks)
                group(.working, items: tasks)
                if state.filter == .done {
                    group(.done, items: tasks)
                } else if state.filter == nil {
                    let done = state.completedToday
                    if !done.isEmpty {
                        FoldHeader(title: "今日已搞定 \(done.count) 项 · " + (expanded ? "收起" : "展开"),
                                   expanded: expanded, fullWidth: true) {
                            withAnimation(reduced ? nil : FoldMotion.move) { expanded.toggle() }
                        }.padding(.horizontal, 12).insetWell(radius: 9, color: Theme.inset)
                            .controlID("today-fold")
                        if expanded { group(.done, items: done) }
                    }
                }
            }.padding(.horizontal, 20).padding(.top, 19).padding(.bottom, 28)
                .animation(reduced ? nil : FactoryStyle.motion, value: tasks.map(\.id))
        }.scrollBounceBehavior(.basedOnSize).controlID("attention-queue")
            .id(state.filter?.rawValue)
            .onChange(of: state.filter) { expanded = false }
            .onChange(of: state.project) { expanded = false }
    }

    @ViewBuilder private func group(_ kind: WorkState, items: [WorkItem]) -> some View {
        let rows = items.filter { kind == .working ? ![.needsYou, .done].contains($0.state) : $0.state == kind }
        if !rows.isEmpty {
            if kind != .done || state.filter == .done { heading(kind, rows) }
            ForEach(rows) { item in
                if kind == .needsYou {
                    DecisionCard(state: state, item: item, showQuestion: compact || item.id != rows.first?.id)
                        .padding(.bottom, 10)
                } else {
                    WorkRow(state: state, item: item)
                    if item.id != rows.last?.id { Hairline() }
                }
            }
            Spacer().frame(height: kind == .needsYou ? 14 : 12)
        }
    }

    private func heading(_ kind: WorkState, _ rows: [WorkItem]) -> some View {
        let working = rows.count { $0.state == .working }
        let waiting = rows.count - working
        return HStack(spacing: 10) {
            FactoryHeading(title: kind.label, count: kind == .working ? working : rows.count,
                           color: kind == .working ? Theme.control : kind.ink)
            if kind == .working && waiting > 0 {
                Text("另有 \(waiting) 项停下了").ui(11.5, .regular, Theme.muted)
            }
        }.padding(.bottom, kind == .needsYou ? 10 : 3)
    }
}
