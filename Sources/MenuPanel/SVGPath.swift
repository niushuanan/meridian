import CoreGraphics
import Foundation

// The source and result both use SVG coordinates (y grows down). The renderer fits the viewBox.
package struct SVGPath {
    package enum Invalid: Error, Equatable { case command(Int), number(Int), flag(Int) }
    private let bytes: [UInt8]
    private var index = 0
    private var point = CGPoint.zero
    private var start = CGPoint.zero
    private var cubic: CGPoint?, quadratic: CGPoint?
    private let path = CGMutablePath()

    private init(_ source: String) { bytes = Array(source.utf8) }

    package static func parse(_ source: String) throws -> CGPath {
        var parser = SVGPath(source)
        return try parser.read()
    }

    private var byte: UInt8 { index < bytes.count ? bytes[index] : 0 }
    private var digit: Bool { (48...57).contains(byte) }
    private mutating func separators() {
        while byte == 32 || byte == 44 || (9...13).contains(byte) { index += 1 }
    }

    private mutating func number() throws -> CGFloat {
        separators()
        let begin = index
        if byte == 43 || byte == 45 { index += 1 }
        while digit { index += 1 }
        if byte == 46 {
            index += 1
            while digit { index += 1 }
        }
        if byte == 69 || byte == 101 {
            index += 1
            if byte == 43 || byte == 45 { index += 1 }
            while digit { index += 1 }
        }
        guard let value = Double(String(decoding: bytes[begin..<index], as: UTF8.self)), value.isFinite else {
            throw Invalid.number(begin)
        }
        return CGFloat(value)
    }

    private mutating func flag() throws -> Bool {
        separators()
        guard byte == 48 || byte == 49 else { throw Invalid.flag(index) }
        defer { index += 1 }
        return byte == 49
    }

    private mutating func pair(_ offset: CGPoint) throws -> CGPoint {
        let x = try number()
        return CGPoint(x: x + offset.x, y: try number() + offset.y)
    }

    private func reflected(_ control: CGPoint?) -> CGPoint {
        guard let control else { return point }
        return CGPoint(x: point.x * 2 - control.x, y: point.y * 2 - control.y)
    }

    private mutating func read() throws -> CGPath {
        var operation: UInt8 = 0
        while true {
            separators()
            if index == bytes.count { return path.copy()! }
            if (65...90).contains(byte) || (97...122).contains(byte) {
                operation = byte
                index += 1
            }
            let relative = operation >= 97
            let origin = relative ? point : .zero
            let upper = relative ? operation - 32 : operation
            guard !path.isEmpty || upper == 77 else { throw Invalid.command(index) }
            var nextCubic: CGPoint?, nextQuadratic: CGPoint?
            switch UnicodeScalar(upper) {
            case "M":
                point = try pair(origin)
                path.move(to: point)
                start = point
                // Additional coordinate pairs after a moveto are implicit lineto commands.
                operation = relative ? 108 : 76
            case "L":
                point = try pair(origin)
                path.addLine(to: point)
            case "H":
                let x = try number()
                point.x = origin.x + x
                path.addLine(to: point)
            case "V":
                let y = try number()
                point.y = origin.y + y
                path.addLine(to: point)
            case "C", "S":
                let control1 = upper == 67 ? try pair(origin) : reflected(cubic)
                let control2 = try pair(origin)
                point = try pair(origin)
                path.addCurve(to: point, control1: control1, control2: control2)
                nextCubic = control2
            case "Q", "T":
                let control = upper == 81 ? try pair(origin) : reflected(quadratic)
                point = try pair(origin)
                path.addQuadCurve(to: point, control: control)
                nextQuadratic = control
            case "A":
                let rx = try number(), ry = try number(), angle = try number()
                let large = try flag(), sweep = try flag()
                let end = try pair(origin)
                arc(to: end, rx: abs(rx), ry: abs(ry), rotation: angle, large: large, sweep: sweep)
                point = end
            case "Z":
                path.closeSubpath()
                point = start
                operation = 0
            default: throw Invalid.command(index)
            }
            cubic = nextCubic
            quadratic = nextQuadratic
        }
    }

    // SVG endpoint-to-center conversion in the ellipse's local coordinate system.
    // Split into at most quarter turns, each represented by a tangent-matched cubic.
    private func arc(to end: CGPoint, rx: CGFloat, ry: CGFloat, rotation: CGFloat, large: Bool, sweep: Bool) {
        if point == end { return }
        guard rx > 0 && ry > 0 else { path.addLine(to: end); return }
        let radians = rotation.truncatingRemainder(dividingBy: 360) * .pi / 180
        let c = cos(radians), s = sin(radians)
        let dx = (point.x - end.x) / 2, dy = (point.y - end.y) / 2
        let x = c * dx + s * dy, y = c * dy - s * dx
        let multiplier = max(1, hypot(x / rx, y / ry))
        let a = rx * multiplier, b = ry * multiplier
        let u = x / a, v = y / b
        let factor = (large == sweep ? -1.0 : 1.0) * sqrt(max(0, 1 / (u * u + v * v) - 1))
        let cx = factor * v, cy = -factor * u
        let center = CGPoint(x: (point.x + end.x) / 2 + c * a * cx - s * b * cy,
                             y: (point.y + end.y) / 2 + s * a * cx + c * b * cy)
        var angle = atan2(v - cy, u - cx)
        var span = atan2(-v - cy, -u - cx) - angle
        if sweep && span < 0 { span += 2 * .pi }
        if !sweep && span > 0 { span -= 2 * .pi }
        let count = max(1, Int(ceil(abs(span) / (.pi / 2))))
        let step = span / CGFloat(count)
        let tangent = 4 / CGFloat(3) * tan(step / 4)
        func vertex(_ t: CGFloat, _ k: CGFloat) -> CGPoint {
            let ex = a * (cos(t) - k * sin(t))
            let ey = b * (sin(t) + k * cos(t))
            return CGPoint(x: center.x + c * ex - s * ey, y: center.y + s * ex + c * ey)
        }
        for i in 1...count {
            let next = angle + step
            path.addCurve(to: i == count ? end : vertex(next, 0),
                          control1: vertex(angle, tangent), control2: vertex(next, -tangent))
            angle = next
        }
    }
}
