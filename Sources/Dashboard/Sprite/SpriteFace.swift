import Foundation
import CoreGraphics

private struct SpriteEye {
    var width = 0.216, height = 0.453
    var bend = 0.0, dy = 0.0, oval = 0.0, tilt = 0.0

    init(_ pose: SpritePose, side: Double, gain: Double) {
        func blend(_ fraction: Double, _ w: Double, _ h: Double, _ rise: Double, _ shift: Double, _ round: Double) {
            width += fraction * (w - width)
            height += fraction * (h - height)
            bend += fraction * (rise - bend)
            dy += fraction * (shift - dy)
            oval += fraction * (round - oval)
        }
        if side < 0 { blend(pose.curious, 0.366, 0.510, 0, 0, 0.66) }
        else { blend(pose.curious, 0.195, 0.245, 0, -0.055, 0.78) }
        blend(pose.surprise, 0.422, 0.422, 0, 0.04, 1)
        blend(pose.focus, 0.245, 0.218, 0, 0.005, 0.84)
        if side < 0 {
            blend(pose.unsure, 0.397, 0.142, 0, -0.109, 0)
            tilt = -18 * pose.unsure
        } else { blend(pose.unsure, 0.244, 0.382, 0, 0.058, 0.25) }
        blend(pose.drowsy, 0.420, 0.144, -0.050, 0.115, 0)
        // Keep the eyes upright through a small smile, then curl them as the lids close.
        let arch = min(1, 0.4 * pose.smile + 0.65 * SpriteClips.ease(pose.smile, 0.43, 0.70))
        blend(arch, 0.478, 0.134, 0.108, -0.072, 0)
        let thin = min(1, max(0, (0.40 - min(width, height)) / (0.40 - 0.185)))
        let stroke = gain * thin
        let tall = width < height
        width *= 1 + (tall ? stroke : gain)
        height *= (1 + (tall ? gain : stroke)) * (1 + pose.lift * 0.22)
    }

    // Four cubics form the right half of an arched capsule; the left is its reflection.
    func curve() -> SpriteCurve {
        if abs(width - height) < 0.00001 || oval > 0.999 {
            var points = [CGPoint(x: width / 2, y: 0)]
            let step = 4 / 3.0 * tan(.pi / 16)
            func arc(_ i: Int, _ offset: Double) -> CGPoint {
                let a = Double(i) * .pi / 4
                return CGPoint(x: (cos(a) - offset * sin(a)) * width / 2,
                               y: (sin(a) + offset * cos(a)) * height / 2)
            }
            for i in 0..<8 {
                points.append(arc(i, step))
                points.append(arc(i + 1, -step))
                points.append(arc(i + 1, 0))
            }
            return SpriteCurve(points: points)
        }
        let vertical = height > width
        let length = max(width, height), radius = min(width, height) / 2
        let half = max(1e-6, (length / 2 - radius) * (1 - oval))
        let stretch = length / (2 * (half + radius))
        let limit = vertical ? 0 : min(half * 0.91, half * half / (2.15 * radius))
        let rise = min(limit, max(-limit, bend))
        let angle = 2 * atan(rise / half), handle = 4 / 3.0 * tan(angle / 4)
        let mid = abs(rise) < 1e-8 ? half / 3 : handle * (half * half + rise * rise) / (2 * rise)
        let outer = mid + handle * radius, inner = mid - handle * radius
        let cap = radius * 0.5522847498307936, c = cos(angle), s = sin(angle)
        func end(_ t: Double, _ n: Double) -> CGPoint {
            CGPoint(x: half + t * c + n * s, y: rise / 2 + t * s - n * c)
        }
        let top = -rise / 2 - radius, bottom = -rise / 2 + radius
        var points = [
            CGPoint(x: 0, y: top), CGPoint(x: outer, y: top), end(-outer, radius), end(0, radius),
            end(cap, radius), end(radius, cap), end(radius, 0),
            end(radius, -cap), end(cap, -radius), end(0, -radius),
            end(-inner, -radius), CGPoint(x: inner, y: bottom), CGPoint(x: 0, y: bottom)
        ]
        points.reserveCapacity(25)
        for i in (0..<12).reversed() {
            let p = points[i]
            points.append(CGPoint(x: -p.x, y: p.y))
        }
        for i in points.indices {
            let p = points[i]
            points[i] = vertical ? CGPoint(x: -p.y, y: p.x * stretch) : CGPoint(x: p.x * stretch, y: p.y)
        }
        return SpriteCurve(points: points)
    }
}

enum SpriteFace {
    static func eyes(_ pose: SpritePose, size: Double) -> (left: SpriteCurve, right: SpriteCurve) {
        let gain = 0.24 / (1 + pow(size / 80, 2.2))
        var gap = 0.535 + 0.07 * pose.curious + 0.227 * pose.surprise + 0.109 * pose.drowsy
        gap += -0.085 * pose.focus + 0.049 * pose.unsure
        gap += (0.674 - gap) * pose.smile + 0.035 * pose.lift
        gap *= 1 + 0.6 * gain
        let yaw = pose.yaw * .pi / 180, pitch = pose.pitch * .pi / 180, roll = pose.roll * .pi / 180
        let sy = sin(yaw), cy = cos(yaw), sp = sin(pitch), cp = cos(pitch), sr = sin(roll), cr = cos(roll)
        let rightX = cy * cr + sy * sp * sr, rightY = cp * sr
        let downX = 0.68 * (sy * sp * cr - cy * sr), downY = 0.68 * cp * cr + 0.32

        // Each eye lies on its own tangent plane; 32% of a frontal view keeps both legible at an angle.
        func projected(_ side: Double) -> SpriteCurve {
            let eye = SpriteEye(pose, side: side, gain: gain)
            let open = 1 - 0.88 * (side < 0 ? max(pose.blink, pose.wink) : pose.blink)
            let acrossX = 0.68 * (rightX * 0.964 - side * sy * cp * 0.265) + 0.32 * 0.964
            let acrossY = 0.68 * (rightY * 0.964 + side * sp * 0.265)
            let transform = CGAffineTransform(a: acrossX, b: acrossY, c: downX * open, d: downY * open,
                                              tx: downX * eye.dy, ty: downY * eye.dy + side * rightY * gap / 2)
            var curve = eye.curve()
            curve.transform(transform.rotated(by: eye.tilt * .pi / 180))
            return curve
        }
        var left = projected(-1), right = projected(1)
        var innerLeft = 0.0, innerRight = 0.0
        left.sample(4) { innerLeft = max(innerLeft, $0.x) }
        right.sample(4) { innerRight = max(innerRight, -$0.x) }
        let half = max(rightX * gap, innerLeft + innerRight + 0.18) / 2
        let x = sy * cp * 0.67, y = -sp * 0.61
        left.transform(CGAffineTransform(translationX: x - half, y: y))
        right.transform(CGAffineTransform(translationX: x + half, y: y))

        var fit = 1.0
        func constrain(_ p: CGPoint) {
            let distance = hypot(p.x, p.y)
            let limit = CloudGeometry.eyeLimit(p)
            if distance > limit { fit = min(fit, limit / distance) }
        }
        left.sample(4, constrain)
        right.sample(4, constrain)
        if fit < 1 {
            let scale = CGAffineTransform(scaleX: fit, y: fit)
            left.transform(scale)
            right.transform(scale)
        }
        return (left, right)
    }
}

private extension SpriteCurve {
    mutating func transform(_ matrix: CGAffineTransform) {
        for i in points.indices { points[i] = points[i].applying(matrix) }
    }
}
