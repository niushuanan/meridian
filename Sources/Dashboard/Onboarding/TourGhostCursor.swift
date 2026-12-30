import SwiftUI

struct TourGhostCursor: View {
    let demo: TourShowcase

    var body: some View {
        GeometryReader { area in
            let point = position(in: area.size)
            let age = demo.beat.clicks ? demo.elapsed - demo.beat.time : 1
            Canvas { context, _ in
                context.translateBy(x: 36, y: 36)
                for delay in [0.0, 0.1] {
                    let t = (age - delay) / 0.42
                    if t >= 0 && t < 1 {
                        let r = 5 + 24 * (1 - pow(1 - t, 2))
                        let circle = Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
                        context.stroke(circle, with: .color(HudPalette.accent.opacity(0.78 * (1 - t))), lineWidth: 1.25)
                    }
                }
                let press = 1 - 0.17 * SpriteClips.pulse(age, 0, 0.08, 0.1, 0.23)
                context.scaleBy(x: press, y: press)
                var cursor = Path()
                cursor.move(to: .zero)
                cursor.addLine(to: CGPoint(x: 0.6, y: 21.3))
                cursor.addLine(to: CGPoint(x: 6.1, y: 16.2))
                cursor.addLine(to: CGPoint(x: 10.5, y: 25.2))
                cursor.addLine(to: CGPoint(x: 14.5, y: 23.3))
                cursor.addLine(to: CGPoint(x: 10, y: 14.3))
                cursor.addLine(to: CGPoint(x: 18.7, y: 13.5))
                cursor.closeSubpath()
                context.fill(cursor, with: .color(Theme.ink))
                context.stroke(cursor, with: .color(.white), style: .init(lineWidth: 1.25, lineJoin: .round))
            }
            .frame(width: 72, height: 72).scrollTargetFrame("tour-cursor")
            .position(point)
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }

    private func position(in size: CGSize) -> CGPoint {
        let beats = demo.director.beats
        let time = demo.elapsed
        let previous = beats[...demo.index].last { $0.cue != nil }
        let next = beats.dropFirst(demo.index + 1).first { $0.cue != nil }
        let start = previous.flatMap { point(for: $0) } ?? CGPoint(x: size.width * 0.68, y: size.height * 0.46)
        guard let next, let end = point(for: next) else { return start }
        let begin = max(demo.beat.time + 0.1, next.time - 0.8)
        let t = SpriteClips.ease(time, begin, next.time)
        let dx = end.x - start.x, dy = end.y - start.y
        let rise = min(65, hypot(dx, dy) * 0.17)
        // The tangents turn toward the destination, with a shorter arc for nearby controls.
        let c1 = CGPoint(x: start.x + dx * 0.24, y: start.y + dy * 0.12 - rise)
        let c2 = CGPoint(x: start.x + dx * 0.76, y: end.y - dy * 0.18 - rise * 0.45)
        let u = 1 - t
        func curve(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat {
            a * u * u * u + 3 * b * u * u * t + 3 * c * u * t * t + d * t * t * t
        }
        return CGPoint(x: curve(start.x, c1.x, c2.x, end.x), y: curve(start.y, c1.y, c2.y, end.y))
    }

    private func point(for beat: TourBeat) -> CGPoint? {
        guard let cue = beat.cue else { return nil }
        // Settings controls stay mounted as the tour scrolls to the expanded bindings.
        let saved = beat.time <= demo.elapsed && demo.target != .settings ? demo.lastClick : nil
        guard let frame = saved ?? demo.cues[cue] else { return nil }
        if cue == .chart {
            let fraction = demo.elapsed < beat.time ? 0.44 : demo.beat.event == .hover ? demo.chartFraction : 0.71
            return CGPoint(x: frame.minX + frame.width * fraction, y: frame.maxY - 9)
        }
        if cue == .overrides { return CGPoint(x: frame.minX + 100, y: frame.midY) }
        return CGPoint(x: frame.midX, y: frame.midY)
    }
}
