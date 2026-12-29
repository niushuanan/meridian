import AppKit

// A single drawing path keeps the resident and all dashboard meters in sync.
package enum ProgressStrip {
    package static let colors = [Daylight.done, Daylight.graphite, Daylight.failed, Daylight.line]

    package static func draw(_ context: CGContext, bounds: CGRect, fractions: [Double], gap: CGFloat) {
        let radius = min(2, bounds.height / 2)
        func capsule(_ rect: CGRect) -> CGPath {
            CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        context.saveGState()
        defer { context.restoreGState() }
        context.addPath(capsule(bounds))
        context.clip()
        context.setFillColor(Daylight.pill.cgColor)
        context.fill(bounds)
        if fractions.count == 1, let progress = fractions.first {
            guard progress > 0 else { return }
            var fill = bounds
            fill.size.width *= progress
            context.setFillColor((progress == 1 ? Daylight.done : Daylight.graphite).cgColor)
            context.addPath(capsule(fill))
            context.fillPath()
            return
        }
        let indices = fractions.indices.filter { fractions[$0] > 0 }
        guard !indices.isEmpty else { return }
        let width = max(0, bounds.width - CGFloat(indices.count - 1) * gap)
        var x = bounds.minX
        for i in indices {
            let length = fractions[i] * width
            context.setFillColor(colors[i].cgColor)
            context.fill(CGRect(x: x, y: bounds.minY, width: length, height: bounds.height))
            x += length + gap
        }
    }
}
