import SwiftUI
import Instrument
import WorkbenchCore

struct BoardQuietState: View {
    let state: BoardState
    let width: CGFloat
    let inspected: Bool
    @Environment(Workspace.self) private var workspace
    @State private var pointer: CGPoint?
    @State private var spriteCenter: CGPoint?
    @State private var hovered = false
    @GestureState private var pressed = false

    var body: some View {
        let day = state.selectedDay.map { BoardClock.shortLabel($0, today: "") } ?? "近 7 天"
        let collecting = state.tool == .collector
        let period = state.selectedDay == nil ? "近 7 天" : "当日"
        let message = inspected ? "\(workspace.agentName) \(period)未发现明显异常或长时间等待。"
            : (state.selectedDay == nil ? "近 7 天尚未执行巡检。" : "尚未对当日执行巡检。")
        let visible = workspace.page == .board && workspace.delivery.windowVisible
        ZStack {
            VStack(alignment: .leading, spacing: 15) {
                SpriteView(size: 112, phase: .idle, pointer: pointer, hovered: hovered, pressed: pressed,
                           visible: visible, poster: workspace.agent.poster)
                    .background {
                        RadialGradient(colors: [BoardPalette.glow.opacity(0.24), .clear],
                                       center: .center, startRadius: 36, endRadius: 114)
                            .frame(width: 232, height: 232)
                            .allowsHitTesting(false)
                    }
                    .onGeometryChange(for: CGPoint.self) { proxy in
                        let rect = proxy.frame(in: .named("board-quiet-area"))
                        return CGPoint(x: rect.midX, y: rect.midY)
                    } action: { spriteCenter = $0 }
                    .onHover { hovered = $0 }
                    .gesture(DragGesture(minimumDistance: 0).updating($pressed) { _, value, _ in value = true })
                    .controlID("board-quiet-sprite")
                    .padding(.bottom, 26)
                Text(inspected ? day + " 风平浪静" : "暂无巡检结果").ui(20, .semibold)
                Text(message).ui(13.5, .regular, Theme.control).fixedSize(horizontal: false, vertical: true)
                    .scrollTargetFrame(message)
                Text(state.schedule.map { "每天 \($0.time) 自动巡检" } ?? state.scheduleIssue).ui(12, .medium, Theme.ink2)
                    .padding(.horizontal, 10).padding(.vertical, 5).background(Theme.pill, in: Capsule())
                ActionButton("选时段补采", icon: "plus", kind: .outline, height: 30) {
                    state.toggle(.collector)
                }.controlID("board-quiet-collect").padding(.top, 5)
            }
            .frame(width: min(370, width - 410), alignment: .leading)
            .padding(.trailing, collecting ? min(368, width - 396) : 0)
            .padding(.bottom, 16).controlID(inspected ? "board-quiet" : "board-uninspected")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .coordinateSpace(name: "board-quiet-area")
        .onContinuousHover { phase in
            if case .active(let location) = phase, let center = spriteCenter, state.tool == nil {
                pointer = CGPoint(x: location.x - center.x, y: location.y - center.y)
            } else { pointer = nil }
        }
        .onChange(of: state.tool) { _, tool in
            if tool != nil { pointer = nil; hovered = false }
        }
    }
}
