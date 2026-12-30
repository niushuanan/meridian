import SwiftUI
import Instrument
import WorkbenchCore

struct StageKanban: View {
    let state: DeliveryState
    let tasks: [WorkItem]
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    private let gap: CGFloat = 10

    var body: some View {
        let workflow = state.workflow
        let stages = workflow.columns(for: tasks)
        let groups = StageSummary.group(stages: stages.map(\.stage), tasks: tasks, visits: state.items.flatMap(\.visits))
        let ids = stages.map(\.id)
        let terminal = workflow.terminal.rawValue
        GeometryReader { bounds in
            let width = compact ? floor((bounds.size.width - gap * 2) / 3)
                                : min(264, max(254, floor((bounds.size.width - gap * 3) / 4)))
            let focus = state.stageFocusID
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: gap) {
                        ForEach(Array(stages.enumerated()), id: \.element.id) { index, stage in
                            let number = index < workflow.stages.count ? String(format: "%02d", index + 1) : ""
                            StageColumn(state: state, stage: stage, number: number, items: groups[index].items,
                                        average: groups[index].average, focused: focus == stage.id)
                                .frame(width: width, height: bounds.size.height)
                                .id(stage.id).scrollTargetFrame("column-" + stage.id)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .onScrollGeometryChange(for: String?.self) { geometry in
                    let index = max(0, Int((geometry.contentOffset.x / (width + gap)).rounded()))
                    return ids.indices.contains(index) ? ids[index] : nil
                } action: { _, id in state.firstVisibleStageID = id }
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting { state.stageFocusID = nil }
                }
                .onChange(of: ids, initial: true) {
                    if let focus, ids.contains(focus) {
                        reader.scrollTo(focus, anchor: focus == terminal ? .trailing : .center)
                    }
                }
                .onChange(of: focus) {
                    guard let focus, ids.contains(focus) else { return }
                    withAnimation(reduced ? nil : FactoryStyle.motion) {
                        reader.scrollTo(focus, anchor: focus == terminal ? .trailing : .center)
                    }
                }
            }
        }.padding(.bottom, 10)
    }
}

private struct StageColumn: View {
    let state: DeliveryState
    let stage: StageDefinition
    let number: String
    let items: [WorkItem]
    let average: TimeInterval?
    let focused: Bool
    @Environment(\.tourShowcasing) private var demo
    @Environment(\.factoryAnimating) private var animate
    @State private var onScreen = true
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let delivered = stage.role == .terminal
        let ink = delivered ? WorkState.done.ink : Theme.ink
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 5) {
                HStack(spacing: 6) {
                    if !number.isEmpty { Text(number).ui(12.5, .medium, delivered ? ink : Theme.control) }
                    Text(stage.name).ui(13.5, .semibold, stage.role == .approval ? WorkState.needsYou.ink : ink)
                        .help(stage.hint.isEmpty ? stage.name : stage.hint)
                    Spacer(minLength: 0)
                    alert(.needsYou, "待定")
                    alert(.blocked, "卡住")
                    Text("\(items.count)").ui(12.5, .semibold, delivered ? ink : Theme.ink2)
                        .contentTransition(reduced ? .identity : .numericText())
                }
                if let average {
                    Text("平均停留 " + FactoryStyle.elapsed(average)).ui(12, .regular, delivered ? ink : Theme.control)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }.lineLimit(1).padding(.horizontal, 4).padding(.top, 5)
            if items.isEmpty {
                Text("暂无任务").ui(12, .regular, Theme.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 9) {
                        ForEach(items) { item in StageCard(state: state, item: item) }
                    }.padding(.top, 1).padding(.bottom, 6)
                }.scrollBounceBehavior(.basedOnSize)
            }
        }.padding(8)
            .environment(\.factoryAnimating, animate && onScreen)
            .onScrollVisibilityChange(threshold: 0.01) { onScreen = $0 }
            .insetWell(radius: 12, color: demo ? .clear : delivered ? WorkState.done.wash.opacity(0.65) : items.isEmpty ? Theme.inset : Theme.grouped)
            .hairline(radius: 12, color: demo ? .clear : delivered ? ink.opacity(focused ? 0.48 : 0.2) : focused ? Theme.control.opacity(0.55) : .clear)
            .animation(reduced ? nil : FactoryStyle.motion, value: focused)
    }

    @ViewBuilder private func alert(_ kind: WorkState, _ label: String) -> some View {
        let count = items.count { $0.state == kind }
        if count > 0 { Text("\(count) \(label)").ui(11, .medium, kind.ink) }
    }
}

struct StageCard: View {
    @Environment(\.tourShowcasing) private var demo
    let state: DeliveryState
    let item: WorkItem
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let event = item.latest
        let question = item.state == .needsYou
        let key = "stage-" + item.id
        VStack(spacing: 0) {
            Button { state.selected = item.id } label: {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 5) {
                        Text(item.project).ui(11.5, .semibold, Theme.ink2).lineLimit(1).help(item.project)
                            .layoutPriority(1)
                        if !event.mr.isEmpty || !event.branch.isEmpty {
                            Text(event.mr.isEmpty ? event.branch : event.mr)
                                .ui(11, .regular, Theme.control).lineLimit(1).truncationMode(.middle)
                                .help([event.branch, event.mr].filter { !$0.isEmpty }.joined(separator: "  "))
                        }
                        Spacer(minLength: 0)
                        WorkTime(state: state, item: item)
                    }.padding(.trailing, 30).frame(minHeight: 24)
                    Text(item.title).ui(13, .semibold).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true).help(item.title)
                    Text(event.headline).ui(12, question ? .medium : .regular, question ? item.state.ink : Theme.control)
                        .lineLimit(2).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(question ? 7 : 0)
                        .insetWell(radius: 7, color: question ? item.state.wash : .clear).help(event.headline)
                }.padding(10).contentShape(Rectangle())
            }.buttonStyle(.plain).focusEffectDisabled().controlID(key).tourCue(question ? .review : nil)
                .overlay(alignment: .topTrailing) { WorkStateSprite(state: state, item: item).padding(10) }
            if !item.media.isEmpty {
                MediaStrip(state: state, item: item, compact: true).padding(.horizontal, 10).padding(.bottom, 8)
            }
            if item.sources.count > 3 { WorkMeter(event: event).padding(.horizontal, 10).padding(.bottom, 5) }
            HStack(spacing: 5) {
                if item.sources.count <= 3 { WorkMeter(event: event) }
                else { Spacer(minLength: 0) }
                ConversationButtons(state: state, sources: item.sources, style: .compact, key: key)
                FinishButton(state: state, item: item, compact: true)
            }.frame(minHeight: 27).padding([.horizontal, .bottom], 10)
        }
        .surfaceCard(radius: 10, edge: demo ? .clear : border)
        .overlay(alignment: .top) { if demo { Hairline() } }
        .onHover($hover)
        .offset(y: hover && !reduced ? -0.5 : 0)
        .animation(reduced ? nil : .easeOut(duration: 0.16), value: hover)
    }

    private var border: Color {
        switch item.state {
        case .needsYou: hover ? item.state.ink : FactoryStyle.amberEdge
        case .blocked: Theme.failed.opacity(hover ? 1 : 0.6)
        default: hover ? Theme.faint : Theme.lineSoft
        }
    }
}
