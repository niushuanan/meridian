import SwiftUI
import Instrument
import MenuPanel

struct TourConcept: View {
    let tour: TourState
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("工作原理")
                    .ui(11.5, .semibold, Theme.merged)
                    .padding(.horizontal, 9).frame(height: 22)
                    .insetWell(radius: 11, color: Theme.merged.opacity(0.10))
                Text("智能路由 · 主动汇报 · 清晰节奏")
                    .ui(12, .regular, Theme.control)
                Spacer(minLength: 0)
                TourClose(tour: tour)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("智能路由分发任务，AI 边开发边主动汇报")
                    .ui(20, .semibold)
                    .scrollTargetFrame("tour-concept-title")
                Text("不替换你正在用的开发工具，只加一层轻盈的调度与进度闭环，让整个研发过程清晰透明、节奏分明。")
                    .ui(13, .regular, Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ConceptDiagram(reduced: reduced)
                .scrollTargetFrame("tour-concept-art")
            HStack(alignment: .top, spacing: 10) {
                pillar("arrow.triangle.branch", "智能路由", "说话或打字，自动匹配对应项目与 Agent 对话，不改动原有工具配置。")
                pillar("bell.badge", "主动汇报", "Agent 在开发、复审、验收节点主动回传进度与验收图，过程全程可见。")
                pillar("flag.checkered", "遵循节奏", "任务按清晰阶段排进流水线，过程不必盯屏，只在关键节点拍板确认。")
            }
            HStack(spacing: 8) {
                ActionButton("上一步", icon: "chevron.left", kind: .outline, height: 32, action: tour.back)
                    .controlID("tour-back")
                ActionButton("暂时跳过", height: 32) { tour.dismiss() }
                    .controlID("tour-skip")
                Spacer()
                ActionButton("开始 \(tour.stations.count) 步快速配置", trailingIcon: "arrow.right",
                             kind: .primary, height: 34, radius: 9, action: tour.next)
                    .controlID("tour-concept-next")
            }
            .padding(.top, 2)
        }
        .padding(22)
        .frame(width: 656)
        .floatingPanel(radius: 18)
        .controlID("tour-concept")
    }

    private func pillar(_ icon: String, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: icon).ui(12, .semibold, Theme.ink)
                Text(title).ui(13, .semibold)
            }
            Text(detail).ui(11.5, .regular, Theme.control).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .insetWell(radius: 10, color: Theme.inset)
        .hairline(radius: 10, color: Theme.lineSoft)
    }
}

private struct ConceptDiagram: View {
    let reduced: Bool
    private static let stages = ["01 设计开发", "02 自检复审", "04 实测验收", "05 确认拍板"]
    private static let brands: [(BrandLogos, String)] = [
        (.antigravity, "Antigravity"), (.codex, "Codex"), (.claudeCode, "Claude Code")
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduced)) { timeline in
            let phase = reduced ? 0.35 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4.8) / 4.8
            let activeStage = min(Self.stages.count - 1, Int(phase * Double(Self.stages.count)))
            VStack(spacing: 12) {
                ZStack {
                    flowCanvas(phase: phase)
                    HStack(spacing: 0) {
                        intentNode
                        Spacer(minLength: 12)
                        routerNode
                        Spacer(minLength: 12)
                        agentsColumn
                    }
                    .padding(.horizontal, 16)
                }
                .frame(height: 128)
                Hairline()
                HStack(spacing: 6) {
                    Text("主动汇报节奏").ui(11, .medium, Theme.control).fixedSize()
                    Spacer(minLength: 4)
                    ForEach(Array(Self.stages.enumerated()), id: \.offset) { index, label in
                        let lit = index == activeStage
                        let approve = index == Self.stages.count - 1
                        Text(label)
                            .ui(11, lit ? .semibold : .medium, approve ? Theme.waiting : lit ? Theme.ink : Theme.ink2)
                            .padding(.horizontal, 9).frame(height: 24)
                            .insetWell(radius: 7, color: approve ? Theme.waiting.opacity(lit ? 0.22 : 0.12)
                                       : lit ? Theme.canvas : Theme.pill)
                            .hairline(radius: 7, color: lit ? Theme.line : Theme.lineSoft)
                        if index + 1 < Self.stages.count {
                            Image(systemName: "arrow.right").ui(9, .medium, Theme.faint)
                        }
                    }
                }
                .padding(.horizontal, 14)
            }
            .padding(.vertical, 14)
            .insetWell(radius: 13, color: Theme.inset)
            .hairline(radius: 13, color: Theme.lineSoft)
        }
    }

    private var intentNode: some View {
        VStack(spacing: 6) {
            SpriteView(size: 48, poster: reduced ? 0 : nil)
            Text("你的意图").ui(12, .semibold)
            Text("语音或文字").ui(10.5, .regular, Theme.control)
        }
        .frame(width: 96, height: 102)
        .surfaceCard(radius: 12, edge: Theme.lineSoft)
    }

    private var routerNode: some View {
        VStack(spacing: 5) {
            MeridianMark(size: 24)
            Text("智能路由").ui(12.5, .semibold)
            Text("不改原工具配置").ui(10.5, .regular, Theme.done)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(width: 126, height: 84)
        .surfaceCard(radius: 12, edge: Theme.line)
    }

    private var agentsColumn: some View {
        VStack(spacing: 7) {
            ForEach(Self.brands, id: \.1) { brand, name in
                HStack(spacing: 7) {
                    BrandSymbol(brand: brand).frame(width: 16, height: 16)
                    Text(name).ui(11.5, .medium).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "checkmark.circle.fill").ui(11, .medium, Theme.done)
                }
                .padding(.horizontal, 10).frame(width: 152, height: 28)
                .surfaceCard(radius: 8, edge: Theme.lineSoft)
            }
        }
    }

    private func flowCanvas(phase: Double) -> some View {
        Canvas { context, size in
            let leftStart = CGPoint(x: 112, y: size.height * 0.5)
            let midLeft = CGPoint(x: size.width * 0.5 - 63, y: size.height * 0.5)
            let midRight = CGPoint(x: size.width * 0.5 + 63, y: size.height * 0.5)
            let rightX = size.width - 168
            let targets = [size.height * 0.22, size.height * 0.5, size.height * 0.78]
            let cobalt = Color(cgColor: SpriteGlaze.cobalt.ink)

            var trunk = Path()
            trunk.move(to: leftStart)
            trunk.addLine(to: midLeft)
            context.stroke(trunk, with: .color(Theme.line), lineWidth: 1)
            strokePulse(in: context, along: trunk, progress: (phase * 1.4).truncatingRemainder(dividingBy: 1), color: cobalt)

            for (index, y) in targets.enumerated() {
                var branch = Path()
                branch.move(to: midRight)
                let c1 = CGPoint(x: midRight.x + (rightX - midRight.x) * 0.45, y: midRight.y)
                let c2 = CGPoint(x: midRight.x + (rightX - midRight.x) * 0.55, y: y)
                branch.addCurve(to: CGPoint(x: rightX, y: y), control1: c1, control2: c2)
                context.stroke(branch, with: .color(Theme.line), lineWidth: 1)
                let offset = (phase * 1.2 + Double(index) * 0.28).truncatingRemainder(dividingBy: 1)
                strokePulse(in: context, along: branch, progress: offset, color: index == 1 ? Theme.done : Theme.merged)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func strokePulse(in context: GraphicsContext, along path: Path, progress: Double, color: Color) {
        let from = max(0, progress - 0.16)
        let to = min(1, progress + 0.08)
        guard to > from else { return }
        let segment = path.trimmedPath(from: from, to: to)
        context.stroke(segment, with: .color(color.opacity(0.85)),
                       style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
    }
}
