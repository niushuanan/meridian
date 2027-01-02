import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

struct DecisionDrawer: View {
    let state: DeliveryState
    let item: WorkItem
    var embedded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                ClientLine(sources: item.sources, agents: state.agents, size: 18)
                Text(item.project).ui(13.5, .semibold).lineLimit(1)
                Spacer(minLength: 2)
                StageCaption(stage: item.latest.stage, workflow: state.workflow)
                WorkStamp(state: state, item: item)
                ActionButton("", icon: "xmark") { state.selected = nil }
                    .controlLabel("关闭任务详情")
            }.padding(.horizontal, 18).frame(height: Theme.headerHeight)
                .background { if !embedded { WindowHandle() } }.ruled()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(item.title).ui(17, .semibold).fixedSize(horizontal: false, vertical: true)
                    WorkMeter(event: item.latest)
                    if !item.latest.ask.isEmpty {
                        Text(item.latest.ask).ui(13, .medium, WorkState.needsYou.ink).lineSpacing(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                    }
                    if !item.media.isEmpty {
                        let mediaBox = VStack(alignment: .leading, spacing: 9) {
                            FactoryHeading(title: "验收实拍 · \(item.media.count)")
                            MediaGallery(state: state, item: item)
                        }.padding(10)
                        if embedded { mediaBox.insetWell(radius: 10, color: Theme.inset) }
                        else { mediaBox.surfaceCard(radius: 10) }
                    }
                    FactoryHeading(title: state.tab == .digest ? "时段内播报" : "AI 实时播报")
                    ForEach(item.events.suffix(3).reversed()) { event in
                        HStack(alignment: .top, spacing: 8) {
                            ClientEmblem(agent: state.agents.identity(event.client), size: 15)
                            Text(event.note).ui(12.5, .regular, Theme.ink2).lineSpacing(3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(FactoryStyle.ago(event.date, now: state.now)).ui(11, .regular, Theme.muted).fixedSize()
                        }
                    }
                    if !item.deliverable.isEmpty {
                        Text("成果 · " + item.deliverable).ui(12.5, .medium, Theme.done).textSelection(.enabled)
                    }
                    Hairline()
                    FactoryHeading(title: item.parallel.isEmpty ? "接力过程" : "执行过程 · \(item.parallel.count) 项并行",
                                   count: item.parallel.isEmpty ? item.steps.count : nil)
                    VStack(spacing: 0) {
                        ForEach(item.steps) { step in
                            relay(step)
                        }
                    }
                    let info = [item.latest.branch, item.latest.mr, item.latest.workspace].filter { !$0.isEmpty }
                    if !info.isEmpty {
                        Text(info.joined(separator: "  ·  ")).ui(11.5, .regular, Theme.control).textSelection(.enabled)
                    }
                }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }.scrollBounceBehavior(.basedOnSize).id(item.id)
            Hairline()
            HStack(spacing: 6) {
                ConversationButtons(state: state, sources: item.sources, style: .prominent, key: "drawer")
                Spacer(minLength: 0)
                FinishButton(state: state, item: item).controlID("drawer-finish")
                WorkActions(state: state, item: item)
            }.padding(.horizontal, 16).frame(height: 60)
        }
        .frame(maxHeight: .infinity).background(Theme.canvas)
        .background(alignment: .leading) { if !embedded { Hairline(axis: .vertical, color: Theme.line).offset(x: -0.5) } }
        .controlID("decision-drawer")
    }

    private func relay(_ step: WorkStep) -> some View {
        HStack(alignment: .top, spacing: 11) {
            VStack(spacing: 5) {
                ClientEmblem(agent: state.agents.identity(step.source.client), size: 17, live: step.end == nil)
                if step.id != item.steps.last?.id { Hairline(axis: .vertical, color: Theme.line).padding(.bottom, 5) }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(step.displayName(in: state.workflow)).ui(12.5, .semibold)
                    Text(step.mark).ui(12.5, .bold, step.tone)
                    if step.outcome == .active && !item.parallel.isEmpty {
                        Text("进行中").ui(11.5, .medium, Theme.control)
                    }
                    if step.outcome == .rejected { Text("打回").ui(11.5, .medium, Theme.failed) }
                    Spacer()
                    Text(step.stamp(at: state.elapsedThrough, workflow: state.workflow)).ui(11.5, .regular, Theme.muted)
                }
                Text(step.note).ui(12, .regular, Theme.control).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                if !step.media.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 6) {
                            ForEach(step.media) { file in
                                MediaTile(file: file, width: 70, height: 43) { state.present(item, file: file) }
                            }
                        }
                    }.scrollBounceBehavior(.basedOnSize)
                }
            }.padding(.bottom, 17)
        }.fixedSize(horizontal: false, vertical: true)
    }
}
