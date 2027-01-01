import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

extension WorkStep {
    func displayName(in workflow: WorkflowConfig) -> String {
        guard let definition = workflow.definition(stage), definition.role == .terminal else { return name }
        return definition.name
    }

    func stamp(at now: Date, workflow: WorkflowConfig) -> String {
        workflow.definition(stage)?.role == .terminal ? Display.date(start, "HH:mm") : FactoryStyle.elapsed(seconds(at: now))
    }

    var mark: String {
        switch outcome {
        case .done: rework ? "↺" : "✓"
        case .rejected: "↺"
        case .waiting: "!"
        case .active: rework ? "↺" : "→"
        }
    }
    var tone: Color {
        switch outcome {
        case .done: Theme.done
        case .waiting: WorkState.needsYou.ink
        case .active: Theme.graphite
        case .rejected: Theme.failed
        }
    }
}

struct ParallelSteps: View {
    let item: WorkItem

    var body: some View {
        let active = item.parallel
        if !active.isEmpty {
            let names = active.map(\.name).joined(separator: "、")
            Text("\(active.count) 项并行 · \(names)").ui(11.5, .medium, Theme.ink2)
                .lineLimit(1).help(names).controlID("parallel-" + item.id)
        }
    }
}

struct RelayTrack: View {
    let state: DeliveryState
    let item: WorkItem
    let now: Date
    @State private var choice: Int64?
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var selected: WorkStep? {
        if let choice { return item.steps.first { $0.id == choice } }
        return item.steps.last { $0.outcome == .done || $0.outcome == .rejected } ?? item.steps.last
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(item.steps) { step in
                        if step.id != item.steps.first?.id {
                            Hairline(color: Theme.line).frame(width: 12).padding(.bottom, 16)
                        }
                        Button { choice = step.id } label: {
                            VStack(spacing: 4) {
                                HStack(spacing: 5) {
                                    Text(step.displayName(in: state.workflow)).ui(11.5, .medium)
                                    ClientEmblem(agent: state.agents.identity(step.source.client), size: 14, live: step.end == nil)
                                    Text(step.mark).ui(12, .bold, step.tone)
                                }
                                .padding(.horizontal, 8).frame(height: 25)
                                .background(step.outcome == .waiting ? WorkState.needsYou.wash : Theme.canvas, in: Capsule())
                                .overlay {
                                    Capsule().strokeBorder(step.outcome == .waiting ? FactoryStyle.amberEdge :
                                        choice == step.id ? Theme.muted : Theme.line, lineWidth: Theme.pixel)
                                }
                                Text(step.stamp(at: now, workflow: state.workflow)).ui(10.5, .regular, Theme.muted)
                            }.fixedSize()
                        }.buttonStyle(.plain).focusEffectDisabled().help(step.note)
                        if let file = step.media.first {
                            MediaTile(file: file, width: 46, height: 31) {
                                state.present(item, file: file)
                            }.id(file.path).padding(.leading, 4).padding(.bottom, 13)
                        }
                    }
                }.padding(.vertical, 1)
            }
            .scrollBounceBehavior(.basedOnSize)
            .defaultScrollAnchor(.trailing, for: .initialOffset)
            if let selected {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(selected.mark + " " + selected.displayName(in: state.workflow)).ui(12, .medium, selected.tone).lineLimit(1)
                    Text(selected.note).ui(12, .regular, Theme.ink2).lineLimit(2).help(selected.note)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: item.latest.id) { choice = nil }
        .animation(reduced ? nil : FactoryStyle.motion, value: choice)
    }
}
