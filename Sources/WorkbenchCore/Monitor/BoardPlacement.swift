import Foundation
import Instrument

// Coordinates are relative to the visible canvas, even when its document scrolls.
package struct BoardPlacement {
    package static let gap: CGFloat = 20
    package static let top: CGFloat = 68
    package static let bottom: CGFloat = 78
    private static let margin: CGFloat = 20
    package let viewport: CGSize
    private let columns: Int
    private let pitch: CGFloat

    package init(viewport: CGSize, count: Int) {
        self.viewport = viewport
        let span = viewport.width - 2 * Self.margin + Self.gap
        columns = max(1, min(count, Int(span / (252 + Self.gap))))
        pitch = min(352, span / CGFloat(columns))
    }

    package func width(for pin: BoardPin) -> CGFloat {
        let length = pin.title.reduce(0) { $0 + ($1.isASCII ? 1 : 2) }
        return max(1, min(304, pitch - Self.gap, CGFloat(max(252, 208 + length * 2))))
    }

    // SwiftUI supplies the actual heights after text and labels have wrapped.
    package func frames(pins: [BoardPin], sizes: [CGSize]) -> [CGRect] {
        var seeds = [CGRect]()
        var y: CGFloat = 0
        for start in stride(from: 0, to: pins.count, by: columns) {
            let count = min(columns, pins.count - start)
            let left = (viewport.width - pitch * CGFloat(count)) / 2
            var rowHeight: CGFloat = 0
            for column in 0..<count {
                let i = start + column
                let size = sizes[i]
                let slack = max(0, (pitch - size.width - Self.gap) / 2)
                let dx = min(10, slack) * sin(CGFloat(i) * 2.5 - 1)
                let dy = count == 1 ? 0 : 23 * sin(CGFloat(column) * 2.3 + CGFloat(start) * 0.18)
                let center = left + pitch * (CGFloat(column) + 0.5)
                seeds.append(CGRect(x: center - size.width / 2 + dx, y: y + dy, width: size.width, height: size.height))
                rowHeight = max(rowHeight, size.height)
            }
            y += rowHeight + 38
        }
        let spare = viewport.height - Self.top - Self.bottom - (y - 38)
        let top = Self.top + max(23, spare / 2)
        var occupied = [CGRect]()
        var frames = Array(repeating: CGRect.null, count: pins.count)
        func place(_ rect: CGRect, at i: Int) {
            frames[i] = rect
            let index = occupied.firstIndex { $0.minY > rect.minY } ?? occupied.count
            occupied.insert(rect, at: index)
        }
        // Preserve valid saved centers. Old ledgers reused the same handful of
        // coordinates, so let their collisions rejoin the flow across the full width.
        for (i, pin) in pins.enumerated() where pin.posX > 0 || pin.posY > 0 {
            var rect = seeds[i].offsetBy(dx: 0, dy: top)
            if pin.posX > 0 { rect.origin.x = pin.posX * viewport.width - rect.width / 2 }
            if pin.posY > 0 { rect.origin.y = pin.posY * viewport.height - rect.height / 2 }
            rect = bounded(rect)
            let padded = rect.insetBy(dx: -Self.gap, dy: -Self.gap)
            if !occupied.contains(where: { $0.intersects(padded) }) { place(rect, at: i) }
        }
        for i in pins.indices where frames[i].isNull {
            place(available(seeds[i].offsetBy(dx: 0, dy: top), among: occupied), at: i)
        }
        return frames
    }

    package func drop(_ original: CGRect, translation: CGSize, among others: [CGRect]) -> CGPoint {
        let end = max(original.maxY, others.map(\.maxY).max() ?? 0)
        let bottom = max(viewport.height - Self.bottom, end)
        var target = original.offsetBy(dx: translation.width, dy: translation.height)
        target.origin.y = min(target.minY, bottom - target.height)
        let free = available(target, among: others.sorted { $0.minY < $1.minY })
        return CGPoint(x: free.midX / viewport.width, y: free.midY / viewport.height)
    }

    private func bounded(_ proposed: CGRect) -> CGRect {
        let margin = Self.margin
        let right = viewport.width - margin - proposed.width
        var target = proposed
        target.origin.x = min(right, max(margin, proposed.minX.rounded()))
        target.origin.y = max(Self.top, proposed.minY.rounded())
        return target
    }

    // Sweep the free vertical intervals at the desired x and on either side of
    // the obstruction. One scan per candidate. The final interval has no ceiling.
    private func available(_ proposed: CGRect, among ordered: [CGRect]) -> CGRect {
        let gap = Self.gap
        let margin = Self.margin
        let right = viewport.width - margin - proposed.width
        let target = bounded(proposed)
        let padded = target.insetBy(dx: -gap, dy: -gap)
        guard let hit = ordered.first(where: { $0.intersects(padded) }) else { return target }
        var best = target
        var score = CGFloat.infinity
        for x in [target.minX, hit.minX - gap - target.width, hit.maxX + gap, margin, right]
            where x >= margin && x <= right {
            func consider(_ y: CGFloat) {
                let dx = x - target.minX, dy = y - target.minY
                let distance = dx * dx + dy * dy
                if distance < score {
                    score = distance
                    best.origin = CGPoint(x: x, y: y)
                }
            }
            var lower = Self.top
            for other in ordered where x < other.maxX + gap && x + target.width + gap > other.minX {
                let upper = other.minY - gap - target.height
                if upper >= lower { consider(min(upper, max(lower, target.minY))) }
                lower = max(lower, other.maxY + gap)
            }
            consider(max(lower, target.minY))
        }
        return best
    }
}
