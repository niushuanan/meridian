import SwiftUI
import MenuPanel
import Instrument

private let connectorStroke = StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)

private struct FlowArrow: View {
    var body: some View {
        Canvas { context, size in
            let y = size.height / 2, end = size.width - 1
            var path = Path()
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: end, y: y))
            path.move(to: CGPoint(x: end - 4, y: y - 4))
            path.addLine(to: CGPoint(x: end, y: y))
            path.addLine(to: CGPoint(x: end - 4, y: y + 4))
            context.stroke(path, with: .color(Theme.faint), style: connectorStroke)
        }
        .frame(minWidth: 18, maxWidth: 110).frame(height: 12)
        .accessibilityHidden(true)
    }
}

struct RuntimeBranchDiagram: View {
    let logo: BrandLogos?
    let engine: String
    let agentName: String

    var body: some View {
        VStack(spacing: 6) {
            if let logo { BrandSymbol(brand: logo).frame(width: 32, height: 32) }
            else { Image(systemName: "cpu").ui(26, .regular, Theme.control).frame(height: 32) }
            Text(engine).ui(13, .semibold).lineLimit(1)
            Canvas { context, size in
                let middle = size.width / 2, end = size.height - 1
                var path = Path()
                for x in [size.width / 6, middle, size.width * 5 / 6] {
                    path.move(to: CGPoint(x: middle, y: 0))
                    path.addCurve(to: CGPoint(x: x, y: end - 7),
                                  control1: CGPoint(x: middle, y: end * 0.72),
                                  control2: CGPoint(x: x, y: end * 0.10))
                    path.addLine(to: CGPoint(x: x, y: end))
                    path.move(to: CGPoint(x: x - 3.5, y: end - 3.5))
                    path.addLine(to: CGPoint(x: x, y: end))
                    path.addLine(to: CGPoint(x: x + 3.5, y: end - 3.5))
                }
                context.stroke(path, with: .color(Theme.faint), style: connectorStroke)
            }
            .frame(height: 26).accessibilityHidden(true)
            HStack(spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").accessibilityHidden(true)
                    Text("⌘K 问答")
                }.frame(maxWidth: .infinity)
                HStack(spacing: 6) {
                    SpriteView(size: 16, poster: 0)
                    Text(agentName).lineLimit(1)
                }.frame(maxWidth: .infinity)
                HStack(spacing: 5) {
                    NavIcon(page: .board, selected: false).frame(width: 14, height: 14)
                    Text("监控看板")
                }.frame(maxWidth: .infinity)
            }.ui(13, .medium, Theme.ink2)
        }
        .frame(maxWidth: 520)
        .accessibilityElement(children: .combine)
    }
}

struct AgentLoopDiagram: View {
    struct Node: Identifiable {
        let id, name: String
        let logo: BrandLogos?
        let role: String
    }

    let nodes: [Node]
    let isLoop: Bool
    var returnTo: Int?
    var returnFrom: Int?
    var selectedID: String?
    let onSelect: (String) -> Void
    @State private var hoveredID: String?
    private let nodeWidth: CGFloat = 126

    var body: some View {
        let connected = isLoop && nodes.count > 1
        let height: CGFloat = nodes.contains { !$0.role.isEmpty } ? 94 : 74
        ScrollView(.horizontal) {
            HStack(spacing: connected ? 0 : 12) {
                ForEach(nodes) { node in
                    editorButton(node, height: height)
                    if connected, node.id != nodes.last?.id {
                        FlowArrow().frame(width: 26)
                    }
                }
            }
            .padding(.bottom, connected && returnTo != nil ? 24 : 0)
            .background(alignment: .bottom) {
                if connected, let returnTo, let returnFrom, returnFrom > returnTo {
                    returnPath.padding(.leading, CGFloat(returnTo) * (nodeWidth + 26))
                        .padding(.trailing, CGFloat(nodes.count - 1 - returnFrom) * (nodeWidth + 26))
                }
            }
        }
        .defaultScrollAnchor(.center, for: .alignment)
    }

    private func editorButton(_ node: Node, height: CGFloat) -> some View {
        let selected = selectedID == node.id
        let fill = selected ? Theme.selection : hoveredID == node.id ? Theme.pillHover : .clear
        return Button { onSelect(node.id) } label: {
            VStack(spacing: 5) {
                if let logo = node.logo { BrandSymbol(brand: logo).frame(width: 32, height: 32).accessibilityHidden(true) }
                else { Text(String(node.name.prefix(1))).ui(23, .semibold).frame(height: 32) }
                Text(node.name).ui(13, .semibold)
                if !node.role.isEmpty { Text(node.role).ui(12.5, .regular, Theme.ink2) }
            }
            .lineLimit(1).frame(width: nodeWidth, height: height)
            .insetWell(radius: 10, color: fill)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .controlID("settings-agent-\(node.id)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityHint("编辑节点")
        .help(node.role.isEmpty ? node.name : node.name + " · " + node.role)
        .onHover { hoveredID = $0 ? node.id : nil }
    }

    private var returnPath: some View {
        Canvas { context, size in
            let left = nodeWidth / 2, right = size.width - left, bottom = size.height - 1
            var path = Path()
            path.move(to: CGPoint(x: right, y: 1))
            path.addArc(tangent1End: CGPoint(x: right, y: bottom), tangent2End: CGPoint(x: left, y: bottom), radius: 9)
            path.addArc(tangent1End: CGPoint(x: left, y: bottom), tangent2End: CGPoint(x: left, y: 1), radius: 9)
            path.addLine(to: CGPoint(x: left, y: 1))
            context.stroke(path, with: .color(Theme.faint), style: .init(lineWidth: 1.2, lineCap: .round, dash: [3, 4]))
            var tip = Path()
            tip.move(to: CGPoint(x: left - 4, y: 5))
            tip.addLine(to: CGPoint(x: left, y: 1))
            tip.addLine(to: CGPoint(x: left + 4, y: 5))
            context.stroke(tip, with: .color(Theme.faint), style: connectorStroke)
        }
        .frame(height: 20)
        .accessibilityLabel("打回返工")
    }
}

struct StageMiniPreview: View {
    struct Stage: Identifiable {
        let id, number, name: String
        let progress: Int
        let isApproval, isTerminal: Bool
    }

    let stages: [Stage]
    var onExpand: (() -> Void)?

    var body: some View {
        if let onExpand {
            HStack(spacing: 8) {
                ForEach(stages) { column($0) }
                ActionButton("调整阶段", icon: "slider.horizontal.3", kind: .outline, action: onExpand).controlID("settings-expand")
            }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 8)], spacing: 8) {
                ForEach(stages) { column($0) }
            }
        }
    }

    private func column(_ stage: Stage) -> some View {
        let tone = stage.isTerminal ? Theme.done : stage.isApproval ? Theme.waiting : Theme.ink2
        let fill = stage.isTerminal || stage.isApproval ? tone.opacity(0.08) : Theme.inset
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(stage.number)
                Spacer(minLength: 2)
                Text("\(stage.progress)%")
                    .scrollTargetFrame("preview-\(stage.id)-\(stage.progress)")
            }.ui(12.5, .medium, tone).lineLimit(1)
            Text(stage.name).ui(13, .semibold).lineLimit(2)
                .scrollTargetFrame("preview-\(stage.name)")
            ShareBar(fraction: Double(stage.progress) / 100, color: tone)
        }
        .padding(9).insetWell(radius: Theme.rowRadius, color: fill)
        .accessibilityElement(children: .combine)
        .controlID("settings-stage-\(stage.id)")
    }
}

extension StageMiniPreview {
    init(_ workflow: WorkflowConfig, onExpand: (() -> Void)? = nil) {
        self.init(stages: workflow.stages.enumerated().map { index, stage in
            Stage(id: stage.id, number: String(format: "%02d", index + 1), name: stage.name, progress: stage.progress,
                  isApproval: stage.role == .approval, isTerminal: stage.role == .terminal)
        }, onExpand: onExpand)
    }
}
