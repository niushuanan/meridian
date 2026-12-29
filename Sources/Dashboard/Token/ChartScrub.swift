import SwiftUI
import Charts

enum ChartScrub {
    static func column(_ point: CGPoint?, width: CGFloat, count: Int) -> Int? {
        guard let point, width > 0, count > 0 else { return nil }
        return min(count - 1, max(0, Int(point.x / width * CGFloat(count))))
    }

    static func nearest(_ value: Double?, count: Int) -> Int? {
        guard let value, count > 0 else { return nil }
        return min(count - 1, max(0, Int(value.rounded())))
    }

    static func callout(_ x: CGFloat, width: CGFloat, span: CGFloat) -> CGFloat {
        let half = min(width, span) / 2
        let center = x + (x < width / 2 ? half + 10 : -half - 10)
        return min(width - half, max(half, center))
    }
}

extension View {
    func scrub(_ name: String, size: CGSize, click: ((CGPoint) -> Void)? = nil,
               move: @escaping (CGPoint?) -> Void) -> some View {
        let bounds = CGRect(origin: .zero, size: size)
        return contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase { move(point) }
                else { move(nil) }
            }
            .simultaneousGesture(DragGesture(minimumDistance: 0)
                .onChanged { move($0.location) }
                .onEnded { value in
                    guard bounds.contains(value.location) else { move(nil); return }
                    move(value.location)
                    if hypot(value.translation.width, value.translation.height) < 3 { click?(value.location) }
                }).controlID("scrub-" + name)
    }
}

struct ScrubOverlay: View {
    let proxy: ChartProxy
    let name: String
    let anchor: (x: Double, y: Double)?
    var ruleX: Double?
    let move: (Double?) -> Void

    var body: some View {
        GeometryReader { geo in
            if let frame = proxy.plotFrame {
                let rect = geo[frame]
                Color.clear.frame(width: rect.width, height: rect.height)
                    .scrub(name, size: rect.size) { point in
                        move(point.flatMap { proxy.value(atX: min(rect.width, max(0, $0.x)), as: Double.self) })
                    }.position(x: rect.midX, y: rect.midY)
                if let ruleX, let x = proxy.position(forX: ruleX) {
                    Hairline(axis: .vertical, color: Theme.line).frame(height: rect.height)
                        .position(x: rect.minX + x, y: rect.midY).allowsHitTesting(false)
                }
                if let anchor, let p = proxy.position(for: anchor) {
                    Ellipse().fill(Theme.graphite).frame(width: 5, height: 5)
                        .background(Ellipse().fill(Theme.canvas).padding(-1.5))
                        .controlID("anchor-" + name)
                        .position(x: rect.minX + p.x, y: rect.minY + p.y).allowsHitTesting(false)
                }
            }
        }
    }
}
