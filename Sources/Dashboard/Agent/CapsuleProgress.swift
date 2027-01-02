import SwiftUI

struct CapsuleProgress: View {
    let state: AgentState
    var recording = false

    var body: some View {
        HStack(spacing: 9) {
            if recording { VoiceBars(state: state, listening: false) }
            else { MatchingArc(state: state) }
            Text(recording ? "正在转写整理" : "正在匹配对话").ui(13, .medium, HudPalette.secondary)
            Spacer(minLength: 6)
            if recording {
                Text(String(format: "%.1fs", state.recordingSeconds)).ui(11.5, .medium, HudPalette.secondary)
                Text("·").ui(11.5, .regular, HudPalette.faint)
                Text("直接打字可接管").ui(11.5, .regular, HudPalette.muted)
            } else {
                Image(systemName: "folder").ui(11, .medium, HudPalette.muted)
                Text(state.routing.count > 0 ? "\(state.routing.count) 个目录" : "路由范围")
                    .ui(11.5, .regular, HudPalette.muted)
            }
        }
        .lineLimit(1)
    }
}

struct MatchingArc: View {
    let state: AgentState
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduced || state.poster != nil)) { tick in
            let time = state.poster ?? (reduced ? 0 : tick.date.timeIntervalSinceReferenceDate)
            Canvas { ctx, size in
                var arc = Path()
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                arc.addArc(center: center, radius: size.width / 2 - 1, startAngle: .zero, endAngle: .degrees(258), clockwise: false)
                let glow = Gradient(colors: [HudPalette.accent.opacity(0.08), HudPalette.soft, HudPalette.accent])
                ctx.stroke(arc, with: .conicGradient(glow, center: center), style: .init(lineWidth: 1.5, lineCap: .round))
            }
            .rotationEffect(.degrees(time.truncatingRemainder(dividingBy: 0.9) * 400))
        }
        .frame(width: compact ? 12 : 15, height: compact ? 12 : 15)
        .accessibilityHidden(true)
    }
}

struct VoiceBars: View {
    let state: AgentState
    let listening: Bool
    var light = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduced || state.poster != nil)) { tick in
            let time = state.poster ?? (reduced ? 0 : tick.date.timeIntervalSinceReferenceDate)
            let energy = listening ? state.rms : 0.56
            Canvas { ctx, size in
                let gradient = Gradient(colors: light ? [Theme.ink, Theme.merged] : [HudPalette.soft, HudPalette.accent])
                let paint = GraphicsContext.Shading.linearGradient(gradient, startPoint: .zero,
                                                                  endPoint: CGPoint(x: 0, y: size.height))
                for i in 0..<5 {
                    let weight = [0.34, 0.78, 1.0, 0.73, 0.43][i]
                    let wave = 0.5 + 0.5 * sin(time * (3 + energy * 8) + Double(i) * 1.3)
                    let h = 4 + min(12, 2.4 * wave + weight * energy * (11 + 5 * wave))
                    let x = (size.width - 2.4) * CGFloat(i) / 4
                    let rect = CGRect(x: x, y: (size.height - h) / 2, width: 2.4, height: h)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 1.2), with: paint)
                }
            }
        }
        .frame(width: listening ? 26 : 21, height: 18)
        .accessibilityHidden(true)
    }
}

struct CapsuleSheen: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    let poster: Double?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: reduced || poster != nil)) { tick in
            let time = poster ?? (reduced ? 0 : tick.date.timeIntervalSinceReferenceDate)
            let position = 0.5 + 0.36 * sin(time * 1.8)
            let light = HudPalette.accent
            ZStack(alignment: .top) {
                RadialGradient(colors: [light.opacity(0.13), .clear],
                               center: UnitPoint(x: position, y: -0.6), startRadius: 0, endRadius: 185)
                LinearGradient(colors: [.clear, light.opacity(0.9), .clear],
                               startPoint: UnitPoint(x: position - 0.38, y: 0),
                               endPoint: UnitPoint(x: position + 0.38, y: 0))
                    .frame(height: Theme.pixel)
            }
        }
        .allowsHitTesting(false)
    }
}
