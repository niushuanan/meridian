import SwiftUI
import MenuPanel

private let connectorStroke = StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)

struct AutoSetupFlowDiagram: View {
    var body: some View {
        HStack(spacing: 12) {
            Label("复制配置手册", systemImage: "doc.on.doc")
            FlowArrow().layoutPriority(-1)
            Label("发给任意 Agent", systemImage: "paperplane")
            FlowArrow().layoutPriority(-1)
            Label("CLI 同步工作台", systemImage: "terminal")
        }
        .labelStyle(.titleAndIcon).ui(13, .medium)
        .accessibilityElement(children: .combine)
    }
}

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
    let logo: BrandLogos

    var body: some View {
        VStack(spacing: 6) {
            BrandSymbol(brand: logo).frame(width: 32, height: 32)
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
                Text("⌘K 问答").frame(maxWidth: .infinity)
                Text("Super Agent").frame(maxWidth: .infinity)
                Text("监控画板").frame(maxWidth: .infinity)
            }.ui(13, .medium)
        }
        .frame(maxWidth: 520)
        .accessibilityElement(children: .combine)
    }
}

struct AgentLoopDiagram: View {
    struct Node: Identifiable {
        let id, name: String
        let logo: BrandLogos
        let role: String
    }

    let nodes: [Node]
    let isLoop: Bool
    var selectedID: String?
    let onSelect: (String) -> Void
    @State private var hoveredID: String?
    private let nodeWidth: CGFloat = 116

    var body: some View {
        let connected = isLoop && nodes.count > 1
        ScrollView(.horizontal) {
            HStack(spacing: connected ? 0 : 12) {
                ForEach(nodes) { node in
                    editorButton(node)
                    if connected, node.id != nodes.last?.id {
                        FlowArrow().frame(width: 26)
                    }
                }
            }
            .padding(.bottom, connected ? 24 : 0)
            .background(alignment: .bottom) {
                if connected {
                    returnPath
                }
            }
        }
        .defaultScrollAnchor(.center, for: .alignment)
    }

    private func editorButton(_ node: Node) -> some View {
        let selected = selectedID == node.id
        let fill = selected ? Theme.selection : hoveredID == node.id ? Theme.pillHover : .clear
        return Button { onSelect(node.id) } label: {
            VStack(spacing: 5) {
                BrandSymbol(brand: node.logo).frame(width: 32, height: 32).accessibilityHidden(true)
                Text(node.name).ui(13, .semibold)
                if !node.role.isEmpty { Text(node.role).ui(12.5, .regular, Theme.ink2) }
            }
            .lineLimit(1).padding(.horizontal, 6)
            .frame(width: nodeWidth, height: 94)
            .insetWell(radius: Theme.popRadius, color: fill)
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
        .accessibilityLabel("返工时回到第一个节点")
    }
}

struct StageMiniPreview: View {
    struct Stage: Identifiable {
        let id, number, name: String
        let progress: Int
        let isApproval, isTerminal: Bool
    }

    let stages: [Stage]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(stages) { stage in
                    column(stage)
                }
                Text("+ 无限扩展").ui(13, .medium, Theme.ink2).padding(.horizontal, 6)
            }
        }
    }

    private func column(_ stage: Stage) -> some View {
        let tone = stage.isTerminal ? Theme.done : stage.isApproval ? Theme.waiting : Theme.ink2
        let fill = stage.isTerminal || stage.isApproval ? tone.opacity(0.10) : Theme.inset
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(stage.number)
                Spacer(minLength: 8)
                Text("\(stage.progress)%")
            }.ui(12.5, .medium, tone)
            Text(stage.name).ui(13, .semibold)
            ShareBar(fraction: Double(stage.progress) / 100, color: tone)
        }
        .frame(minWidth: 66, alignment: .leading)
        .padding(10).insetWell(radius: Theme.rowRadius, color: fill)
        .accessibilityElement(children: .combine)
        .controlID("settings-stage-\(stage.id)")
    }
}
