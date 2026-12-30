import SwiftUI
import Instrument

struct NavIcon: View {
    let page: Page
    let selected: Bool

    var hovered = false
    var visible = true

    var body: some View {
        if page == .agent { SidebarSpriteIcon(selected: selected, hovered: hovered, visible: visible) }
        else { artwork }
    }

    private var artwork: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 16
            context.scaleBy(x: scale, y: scale)
            let ink = selected ? Theme.ink : Theme.control
            let weight: CGFloat = selected ? 1.55 : 1.45
            func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
                Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
            }
            func point(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
            }
            func stroke(_ path: Path, width: CGFloat, opacity: Double = 1) {
                context.stroke(path, with: .color(ink.opacity(opacity)),
                               style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            func line(_ x: CGFloat, _ y: CGFloat, _ endX: CGFloat, _ endY: CGFloat,
                      _ width: CGFloat, opacity: Double = 1) {
                var path = Path()
                path.move(to: .init(x: x, y: y))
                path.addLine(to: .init(x: endX, y: endY))
                stroke(path, width: width, opacity: opacity)
            }
            switch page {
            case .agent: break
            case .token:
                let bars: [(CGFloat, CGFloat, Double)] = [(2.5, 5, 0.42), (6.7, 8.2, 0.72), (10.9, 11.2, 1)]
                for (x, height, alpha) in bars {
                    context.fill(rounded(x, 13.5 - height, 2.6, height, 1.3), with: .color(ink.opacity(alpha)))
                }
            case .accounts:
                let pass = rounded(1.8, 3, 12.4, 10, 2.6)
                if selected { context.fill(pass, with: .color(ink.opacity(0.08))) }
                stroke(pass, width: weight)
                context.fill(point(5.8, 6.8, 1.45), with: .color(ink))
                var shoulders = Path()
                shoulders.move(to: .init(x: 3.8, y: 10.6))
                shoulders.addCurve(to: .init(x: 7.8, y: 10.6), control1: .init(x: 4.1, y: 9.3),
                                   control2: .init(x: 7.5, y: 9.3))
                stroke(shoulders, width: 1.3)
                line(9.6, 6.7, 12.2, 6.7, 1.3)
                line(9.6, 9.3, 12.2, 9.3, 1.3)
            case .board:
                stroke(rounded(1.4, 2.0, 13.2, 9.6, 2.2), width: weight)
                var pulse = Path()
                pulse.addLines([CGPoint(x: 3.6, y: 6.6), CGPoint(x: 5.5, y: 6.6), CGPoint(x: 6.8, y: 4.8),
                                CGPoint(x: 8.7, y: 8.6), CGPoint(x: 10, y: 6.6), CGPoint(x: 12.4, y: 6.6)])
                stroke(pulse, width: 1.2)
                line(8, 12, 8, 14, weight)
                line(5.6, 14, 10.4, 14, weight)
            case .pipeline:
                let nodes: [(CGFloat, CGFloat)] = [(10, 5.2), (5.8, 10.8)]
                for (x, y) in nodes {
                    line(2.2, y, x - 2, y, selected ? 1.7 : weight)
                    line(x + 2, y, 13.8, y, 1.3, opacity: 0.35)
                    if selected { context.fill(point(x, y, 2), with: .color(ink)) }
                    else { stroke(point(x, y, 2), width: weight) }
                }
            case .memory:
                stroke(rounded(3.8, 3.8, 8.4, 8.4, 2), width: selected ? 1.5 : 1.4)
                context.fill(rounded(6.3, 6.3, 3.4, 3.4, 0.9), with: .color(ink.opacity(selected ? 1 : 0.28)))
                for p: CGFloat in [6.4, 9.6] {
                    line(2.4, p, 3.8, p, weight)
                    line(12.2, p, 13.6, p, weight)
                    line(p, 2.4, p, 3.8, weight)
                    line(p, 12.2, p, 13.6, weight)
                }
            case .settings:
                stroke(point(8, 8, 3.7), width: weight)
                context.fill(point(8, 8, selected ? 1.7 : 1.3), with: .color(ink.opacity(selected ? 1 : 0.4)))
                for index in 0..<8 {
                    let angle = Double(index) * (.pi / 4)
                    let dx = CGFloat(cos(angle)), dy = CGFloat(sin(angle))
                    line(8 + dx * 4.4, 8 + dy * 4.4, 8 + dx * 6.1, 8 + dy * 6.1, weight)
                }
            }
        }.accessibilityHidden(true)
    }
}
