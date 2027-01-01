import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

struct DecisionCard: View {
    let state: DeliveryState
    let item: WorkItem
    let showQuestion: Bool
    @State private var expanded = true
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let event = item.latest
        VStack(alignment: .leading, spacing: 0) {
            Button { state.selected = item.id } label: {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 10) {
                        ClientLine(sources: item.sources, agents: state.agents, aligned: true)
                        WorkListTitle(item: item)
                        Spacer(minLength: 0)
                        StageCaption(stage: event.stage, workflow: state.workflow)
                        Text("\(event.progress)%").ui(13, .semibold, item.state.ink).fixedSize()
                            .contentTransition(reduced ? .identity : .numericText())
                            .animation(reduced ? nil : FactoryStyle.motion, value: event.progress)
                        WorkTime(state: state, item: item)
                    }.padding(.trailing, 30).frame(minHeight: 24)
                    Text(event.note).ui(12.5, .regular, Theme.ink2).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    if showQuestion && !event.ask.isEmpty && event.ask != event.note {
                        Text(event.ask).ui(13, .medium, item.state.ink).lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).focusEffectDisabled().controlID("queue-" + item.id)
            .overlay(alignment: .topTrailing) { WorkStateSprite(state: state, item: item) }
            .padding(.horizontal, 14).padding(.top, 14)
            if !item.media.isEmpty {
                MediaStrip(state: state, item: item).padding(.horizontal, 14).padding(.top, 10)
            }
            if expanded {
                RelayTrack(state: state, item: item, now: state.now).padding(.horizontal, 14).padding(.top, 13)
                    .transition(reduced ? .identity : .opacity.combined(with: .offset(y: -5)))
            }
            Hairline(color: Theme.line).padding(.top, 13)
            HStack(spacing: 6) {
                ActionButton(expanded ? "收起" : "展开", icon: expanded ? "chevron.up" : "chevron.down") {
                    expanded.toggle()
                }.controlID("expand-" + item.id)
                Spacer(minLength: 0)
                FinishButton(state: state, item: item)
                ConversationButtons(state: state, sources: item.sources, key: "queue-" + item.id)
            }.padding(.leading, 6).padding(.trailing, 12).padding(.vertical, 9)
        }
        .background(LinearGradient(colors: [FactoryStyle.warmTop, Theme.canvas], startPoint: .top, endPoint: .bottom))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .hairline(radius: 12, color: FactoryStyle.amberEdge)
        .animation(reduced ? nil : FactoryStyle.motion, value: expanded)
    }
}

struct WorkRow: View {
    let state: DeliveryState
    let item: WorkItem
    @State private var hovered = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            row
            if !item.media.isEmpty { MediaStrip(state: state, item: item).padding(.leading, 46) }
        }.padding(.vertical, 13).padding(.horizontal, 4)
            .insetWell(radius: 9, color: hovered ? Theme.inset : .clear).onHover { hovered = $0 }
    }

    private var row: some View {
        let event = item.latest
        let done = item.state == .done
        return HStack(spacing: 13) {
            Button { state.selected = item.id } label: {
                HStack(alignment: .top, spacing: 10) {
                    ClientLine(sources: item.sources, agents: state.agents, live: item.state == .working, aligned: true)
                    VStack(alignment: .leading, spacing: 6) {
                        WorkListTitle(item: item).frame(minHeight: 20)
                        ParallelSteps(item: item)
                        Text(event.note).ui(12, .regular, Theme.control).lineLimit(2).lineSpacing(2).help(event.note)
                            .fixedSize(horizontal: false, vertical: true)
                        WorkMeter(event: event).frame(maxWidth: 320).padding(.top, 1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).focusEffectDisabled().controlID("queue-" + item.id)
            VStack(alignment: .trailing, spacing: 4) {
                WorkStamp(state: state, item: item)
                ConversationButtons(state: state, sources: item.sources,
                                    style: item.sources.count > 1 ? .compact : .standard, key: "queue-" + item.id)
                HStack(spacing: 7) {
                    StageCaption(stage: event.stage, workflow: state.workflow)
                    if done { Text(FactoryStyle.ago(event.date, now: state.now)).ui(11, .regular, Theme.muted) }
                    else { FinishButton(state: state, item: item) }
                }
            }
        }
    }
}
