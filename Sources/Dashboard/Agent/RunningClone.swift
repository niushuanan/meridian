import SwiftUI
import Instrument

struct CloneMotion {
    static let duration = 0.9
    let point: CGPoint
    let scale, opacity, stride, squash, lean: Double

    init(seconds: Double, rise: CGFloat, floating: Bool) {
        let p = min(1, max(0, seconds / Self.duration))
        let phase = seconds * .pi * 8.5
        let lift = sin(phase) * sin(phase)
        let departing = SpriteClips.ease(p, 0, 0.18)
        stride = cos(phase)
        scale = 1 - 0.84 * p
        opacity = SpriteClips.ease(p, 0, 0.068) * (1 - SpriteClips.ease(p, 0.63, 1))
        let arc = 1 - pow(1 - p, 1.55)
        let reach = min(158, 0.64 * rise)
        let lateral = (floating ? -56.0 : 26.0) * sin(.pi * p)
        let split = (floating ? 18.0 : 37.0) * (1 - arc)
        point = CGPoint(x: reach * p * p + lateral + (floating ? -0.44 * split : 40 * departing + 0.44 * split),
                        y: -rise * arc - split - scale * (floating ? 4 : 7) * lift * opacity)
        squash = 0.09 - 0.14 * lift
        lean = 9 + 4 * stride
    }
}

struct RunningClone: View {
    let flight: AgentFlight
    let origin: CGPoint
    let rise: CGFloat
    var floating = false
    var poster: Double?
    var destination: CGPoint?
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        if let start = flight.start, let receipt = flight.receipt, !reduced {
            let palette: [SpriteGlaze] = [.mint, .orange, .cobalt, .sage, .coral, .amber]
            let order = flight.routing?.agents.firstIndex { $0.client == receipt.client }
            let glaze = order.map { palette[$0 % palette.count] } ?? .mist
            Group {
                if let poster {
                    frame(at: poster, glaze: glaze)
                } else {
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
                        frame(at: tick.date.timeIntervalSince(start), glaze: glaze)
                    }
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private func frame(at time: Double, glaze: SpriteGlaze) -> some View {
        Canvas { context, _ in
            context.translateBy(x: origin.x, y: origin.y)
            draw(context, time, glaze)
        }
    }

    private func draw(_ context: GraphicsContext, _ t: Double, _ glaze: SpriteGlaze) {
        let run = CloneMotion(seconds: t, rise: rise, floating: floating)
        guard run.opacity > 0 else { return }
        let color = Color(cgColor: glaze.ink)
        let radius = (floating ? 18.0 : 34.0) * run.scale
        let dust = SpriteClips.pulse(t, 0.045, 0.15, 0.22, 0.45)
        if dust > 0 {
            var puff = context
            puff.opacity *= dust
            puff.translateBy(x: floating ? -5 : 18, y: -(floating ? 29 : 57) - 8 * t)
            let size = (floating ? 5.8 : 8.4) * (0.56 + 0.56 * dust)
            puff.scaleBy(x: size, y: size)
            puff.rotate(by: .degrees(30 * t))
            puff.fill(Path(CloudGeometry.outline), with: .color(color.opacity(0.15)))
            puff.stroke(Path(CloudGeometry.outline), with: .color(color.opacity(0.32)), lineWidth: 0.1)
        }
        var moving = context
        moving.opacity *= run.opacity
        if let destination {
            let p = SpriteClips.ease(t, 0, CloneMotion.duration)
            moving.translateBy(x: (destination.x - origin.x) * p,
                               y: (destination.y - origin.y) * p - 82 * sin(.pi * p))
            moving.scaleBy(x: -1, y: 1)
        } else { moving.translateBy(x: run.point.x, y: run.point.y) }
        moving.scaleBy(x: radius, y: radius)
        moving.rotate(by: .degrees(run.lean))
        if t > 0.09 {
            var lines = Path()
            lines.move(to: CGPoint(x: -1.7, y: 1.48))
            lines.addQuadCurve(to: CGPoint(x: -0.92, y: 0.33), control: CGPoint(x: -1.56, y: 0.76))
            lines.move(to: CGPoint(x: -1.31, y: 1.37))
            lines.addQuadCurve(to: CGPoint(x: -0.80, y: 0.69), control: CGPoint(x: -1.09, y: 0.89))
            moving.stroke(lines, with: .linearGradient(Gradient(colors: [color.opacity(0.48), color.opacity(0)]),
                          startPoint: CGPoint(x: -0.92, y: 0.33), endPoint: CGPoint(x: -1.7, y: 1.48)),
                          style: StrokeStyle(lineWidth: 0.075, lineCap: .round))
        }
        for side in [-1.0, 1.0] {
            var leg = moving
            let step = side * run.stride
            leg.translateBy(x: 0.39 * side, y: 0.70 - run.squash)
            leg.rotate(by: .degrees(36 * step - 16 * side))
            let length = 0.64 + 0.10 * step
            let path = Path(roundedRect: CGRect(x: -0.153, y: -0.07, width: 0.306, height: length + 0.07),
                            cornerRadius: 0.153)
            leg.fill(path, with: .color(color))
            leg.fill(path, with: .linearGradient(Gradient(colors: [.black.opacity(0.21), .clear, .white.opacity(0.38)]),
                     startPoint: CGPoint(x: -0.16, y: 0), endPoint: CGPoint(x: 0.16, y: length)))
        }
        let pose = SpritePose(squash: run.squash, yaw: 17, pitch: 13, roll: -6,
                              blink: SpriteClips.blink(t, 0.39, 0.1), lift: 0.24)
        SpriteRenderer.mini(moving, pose: pose, glaze: glaze, size: radius * 2)
    }
}
