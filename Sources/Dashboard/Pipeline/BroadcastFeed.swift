import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

struct BroadcastFeed: View {
    @Bindable var state: DeliveryState
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let events = state.data.recent(state.feedWindow, project: state.project)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                FactoryHeading(title: "实时播报流").frame(height: 24)
                if let item = state.decision {
                    priority(item).padding(.top, 18)
                }
                HStack {
                    FactoryHeading(title: "近期播报")
                    Spacer()
                    InsetSeg(items: ["1h", "3h", "今日"], selected: $state.feedRange, compact: true, itemWidth: 39)
                }.padding(.top, 19).padding(.bottom, 14)
                if events.isEmpty {
                    Notice(title: "这段时间很安静", detail: "下一条进展会出现在这里。")
                }
                ForEach(events) { event in
                    broadcast(event, last: event.id == events.last?.id)
                }
            }
            .padding(.horizontal, 20).padding(.top, 19).padding(.bottom, 20)
            .animation(reduced ? nil : FactoryStyle.motion, value: events.first?.id)
        }.scrollBounceBehavior(.basedOnSize).controlID("broadcast-feed")
    }

    private func priority(_ item: WorkItem) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            Button { state.selected = item.id } label: {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text("最急需你拍板").ui(11.5, .medium, WorkState.needsYou.ink)
                            .padding(.horizontal, 8).frame(height: 22).insetWell(radius: 6, color: WorkState.needsYou.wash)
                        Spacer()
                        Text(item.project).ui(11.5, .medium, Theme.muted).lineLimit(1)
                    }
                    Text(item.latest.headline).ui(13.5, .medium).lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).focusEffectDisabled().controlID("decision-focus")
            ConversationButtons(state: state, sources: item.sources, style: .prominent, key: "decision")
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .insetWell(radius: 12, color: Theme.inset).hairline(radius: 12)
    }

    private func broadcast(_ event: WorkEvent, last: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 6) {
                ClientEmblem(agent: state.agents.identity(event.client), size: 16)
                if !last { Hairline(axis: .vertical, color: Theme.line).padding(.bottom, 6) }
            }.frame(width: 17)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Button { state.selected = event.taskID } label: {
                        Text(event.project).ui(12.5, .semibold).lineLimit(1)
                    }.buttonStyle(.plain).focusEffectDisabled().help(event.title)
                    Spacer()
                    Text(FactoryStyle.ago(event.date, now: state.now)).ui(11.5, .regular, Theme.muted)
                        .fixedSize().help(Display.date(event.date, "MM/dd HH:mm"))
                }
                HStack(alignment: .top, spacing: 4) {
                    Button { state.selected = event.taskID } label: {
                        Text(event.note).ui(12.5, .regular, Theme.ink2)
                            .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 3).contentShape(Rectangle())
                    }.buttonStyle(.plain).focusEffectDisabled().controlID("feed-\(event.id)")
                    ConversationButtons(state: state, sources: [event.source], style: .inline, key: "feed-\(event.id)")
                }
            }.padding(.bottom, 21)
        }.fixedSize(horizontal: false, vertical: true)
    }
}
