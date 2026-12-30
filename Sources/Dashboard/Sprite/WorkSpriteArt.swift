import SwiftUI
import Instrument

extension WorkState {
    var glaze: SpriteGlaze {
        switch self {
        case .working: .cobalt
        case .needsYou: .amber
        case .blocked: .coral
        case .paused: .mist
        case .done: .sage
        }
    }
}

// The cloud sits a little left of centre, leaving room for the tool at 24 pt.
struct WorkSpriteArt: View {
    let state: WorkState
    let time: Double
    var previous: WorkState?
    var mix = 1.0
    var nod: Double?

    var pose: SpritePose {
        let next = SpriteClips.workPose(state, at: time, nod: nod)
        guard let previous, mix < 1 else { return next }
        return SpriteClips.workPose(previous, at: time).toward(next, by: mix)
    }

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 24
            context.scaleBy(x: scale, y: scale)
            let pose = pose
            var cloud = context
            cloud.translateBy(x: 10.6, y: 12.75)
            cloud.scaleBy(x: 8.95, y: 8.95)
            SpriteRenderer.mini(cloud, pose: pose, glaze: state.glaze, size: 24, from: previous?.glaze, mix: mix)
            if let previous, mix < 1 {
                prop(context, previous, pose, 1 - mix)
            }
            prop(context, state, pose, mix)
        }
    }

    private func prop(_ context: GraphicsContext, _ kind: WorkState, _ pose: SpritePose, _ amount: Double) {
        guard amount > 0 else { return }
        var c = context
        c.opacity *= amount
        let scale = 0.48 + 0.52 * amount
        if kind == .working {
            c.translateBy(x: 16.6 + 4 * pose.x, y: 19.5 + 3 * pose.y)
            c.rotate(by: .degrees(41 + 12 * sin(2 * .pi * time / 0.8) + pose.turn))
            c.scaleBy(x: scale, y: scale)
            Self.wrench(&c)
            return
        }

        let z = (time / 2.2).truncatingRemainder(dividingBy: 1)
        let floating = kind == .paused ? 1.4 - 3 * z : kind == .needsYou ? -0.85 * sin(4 * time) : 0
        c.translateBy(x: 19.55 + (kind == .paused ? z : 0), y: 5.45 + floating + 3 * pose.y)
        c.scaleBy(x: scale, y: scale)
        if kind == .blocked { c.rotate(by: .degrees(pose.turn * 2.2)) }
        var path = Path()
        switch kind {
        case .needsYou:
            path.move(to: CGPoint(x: -2.15, y: -1.85))
            path.addCurve(to: CGPoint(x: 2.15, y: -1.9), control1: CGPoint(x: -1.95, y: -4.6),
                          control2: CGPoint(x: 2.15, y: -4.15))
            path.addCurve(to: CGPoint(x: 0, y: 1.05), control1: CGPoint(x: 2.15, y: -0.3),
                          control2: CGPoint(x: 0, y: -0.38))
            path.move(to: CGPoint(x: 0, y: 3.4))
            path.addLine(to: CGPoint(x: 0, y: 3.47))
        case .blocked:
            path.move(to: CGPoint(x: 0, y: -3.4))
            path.addLine(to: CGPoint(x: 0, y: 0.95))
            path.move(to: CGPoint(x: 0, y: 3.4))
            path.addLine(to: CGPoint(x: 0, y: 3.47))
        case .paused:
            c.opacity *= 0.35 + 0.65 * SpriteClips.pulse(z, 0, 0.22, 0.57, 1)
            c.rotate(by: .degrees(-11))
            path.move(to: CGPoint(x: -1.9, y: -1.95))
            path.addLine(to: CGPoint(x: 1.9, y: -1.95))
            path.addLine(to: CGPoint(x: -1.9, y: 1.95))
            path.addLine(to: CGPoint(x: 2.05, y: 1.95))
        case .done:
            path.move(to: CGPoint(x: -3.6, y: -0.1))
            path.addLine(to: CGPoint(x: -1.25, y: 2.05))
            path.addLine(to: CGPoint(x: 2.8, y: -2.65))
        case .working: return
        }
        let ink = Color(cgColor: kind.glaze.ink)
        let shape = path.strokedPath(StrokeStyle(lineWidth: kind == .paused ? 1.35 : 1.8, lineCap: .round, lineJoin: .round))
        c.stroke(shape, with: .color(.white), lineWidth: 1.65)
        c.fill(shape, with: .color(ink))
    }

    private static func wrench(_ c: inout GraphicsContext) {
        var path = Path()
        path.move(to: CGPoint(x: -1.25, y: -7.3))
        path.addCurve(to: CGPoint(x: -1.1, y: -2.25), control1: CGPoint(x: -3.6, y: -6.3),
                      control2: CGPoint(x: -3.3, y: -3.1))
        path.addLine(to: CGPoint(x: -1.42, y: 2.3))
        path.addCurve(to: CGPoint(x: 1.42, y: 2.3), control1: CGPoint(x: -1.6, y: 4.45),
                      control2: CGPoint(x: 1.6, y: 4.45))
        path.addLine(to: CGPoint(x: 1.1, y: -2.25))
        path.addCurve(to: CGPoint(x: 1.25, y: -7.3), control1: CGPoint(x: 3.3, y: -3.1),
                      control2: CGPoint(x: 3.6, y: -6.3))
        path.addLine(to: CGPoint(x: 1.25, y: -5.15))
        path.addLine(to: CGPoint(x: 0, y: -4.39))
        path.addLine(to: CGPoint(x: -1.25, y: -5.15))
        path.closeSubpath()
        path.addEllipse(in: CGRect(x: -0.51, y: 1.9, width: 1.02, height: 1.02))
        let silver = Gradient(colors: [.white, Color(.sRGB, white: 0.84), .white, Color(.sRGB, white: 0.73)])
        c.stroke(path, with: .color(Color(.sRGB, white: 0.43)), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
        c.fill(path, with: .linearGradient(silver, startPoint: CGPoint(x: -2, y: -3),
                                          endPoint: CGPoint(x: 2, y: -1)), style: FillStyle(eoFill: true))
    }
}
