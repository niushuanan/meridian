import SwiftUI

enum SpriteGlaze: Int, CaseIterable {
    case cobalt = 0x647BEE, amber = 0xE89B2D, coral = 0xDF5E5E, mist = 0x8E99AD, sage = 0x3FA06F
    case mint = 0x18B9A4, orange = 0xF27D3B

    var ink: CGColor {
        CGColor(srgbRed: Double(rawValue >> 16) / 255, green: Double((rawValue >> 8) & 255) / 255,
                blue: Double(rawValue & 255) / 255, alpha: 1)
    }
}

@MainActor enum SpriteRenderer {
    static let extent = 3.05
    static let bodyWidth = 2.16
    // The hero and miniatures share the same outline, highlights and eye projection.
    private static let tile = CGRect(x: -1.18, y: -1.18, width: 2.36, height: 2.36)
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let hero = bake(mini: false)
    private static let icon = bake(mini: true)
    private static let amber = bake(mini: true, glaze: .amber)
    private static let coral = bake(mini: true, glaze: .coral)
    private static let mist = bake(mini: true, glaze: .mist)
    private static let sage = bake(mini: true, glaze: .sage)
    private static let mint = bake(mini: true, glaze: .mint)
    private static let orange = bake(mini: true, glaze: .orange)
    static let restIcon = still(saturation: 1)
    static let mutedIcon = still(saturation: 0.88)
    private static let highlight = gradient([0, 0.58, 1], [white(0.98), white(0.651), white(0)])
    private static let sheen = Gradient(stops: [
        .init(color: .white.opacity(0.98), location: 0),
        .init(color: .white.opacity(0.651), location: 0.58),
        .init(color: .white.opacity(0), location: 1)
    ])
    private static let bounce = Gradient(colors: [Color(red: 0.8314, green: 0.8941, blue: 1).opacity(0.22), .clear])

    private static func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double) -> CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    private static func white(_ alpha: Double) -> CGColor { color(1, 1, 1, alpha) }

    private static func gradient(_ stops: [CGFloat], _ colors: [CGColor]) -> CGGradient {
        CGGradient(colorsSpace: space, colors: colors as CFArray, locations: stops)!
    }

    // Use the same tile, eye projection and colour treatment as the animated frames.
    private static func still(saturation: Double) -> Image {
        let renderer = ImageRenderer(content: SpriteDrawing(size: 16, pose: SpritePose(), time: 0)
            .frame(width: 16, height: 16).saturation(saturation))
        let image = NSImage(size: CGSize(width: 16, height: 16))
        for scale: CGFloat in [2, 4] {
            renderer.scale = scale
            let frame = NSBitmapImageRep(cgImage: renderer.cgImage!)
            frame.size = image.size
            image.addRepresentation(frame)
        }
        return Image(nsImage: image)
    }

    private static func bake(mini: Bool, glaze: SpriteGlaze = .cobalt) -> Image {
        let side = mini ? 64 : 384
        let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let unit = CGFloat(side) / tile.width
        c.translateBy(x: CGFloat(side) / 2, y: CGFloat(side) / 2)
        c.scaleBy(x: unit, y: unit)
        c.addPath(CloudGeometry.outline)
        c.setFillColor(glaze.ink)
        c.fillPath()
        c.setLineJoin(.round)
        c.addPath(CloudGeometry.outline)
        c.setLineWidth(mini ? 0.055 : 0.04)
        c.setStrokeColor(white(0.439))
        c.strokePath()
        c.addPath(CloudGeometry.outline)
        c.clip()
        let dome = gradient([0, 0.52, 0.87, 1], [
            white(0.565), white(0), color(0.0510, 0.0471, 0.2392, mini ? 0.31 : 0.251),
            color(0.7804, 0.9294, 1, 0.376)
        ])
        let r = CloudGeometry.profile[334].outer
        c.drawRadialGradient(dome, startCenter: CGPoint(x: -0.45 * r, y: -0.65 * r), startRadius: 0,
                             endCenter: .zero, endRadius: 1.16, options: [])
        c.addPath(CloudGeometry.outline)
        c.setStrokeColor(color(0.9373, 1, 1, 0.333))
        c.setLineWidth(0.14)
        c.strokePath()
        c.translateBy(x: -0.44 * r, y: -0.60 * r)
        c.rotate(by: -0.56)
        c.scaleBy(x: 1, y: 0.48)
        c.setAlpha(mini ? 1 : 0.75)
        c.drawRadialGradient(highlight, startCenter: .zero, startRadius: 0.02, endCenter: .zero,
                             endRadius: mini ? 0.39 : 0.34 * r, options: .drawsBeforeStartLocation)
        return Image(decorative: c.makeImage()!, scale: 1, orientation: .downMirrored).interpolation(.medium)
    }

    static func draw(_ c: inout GraphicsContext, in bounds: CGRect, size: Double, pose: SpritePose, time: Double) {
        guard pose.alpha > 0 else { return }
        let mini = size <= 18
        let unit = min(bounds.width, bounds.height) / (mini ? 2.44 : extent)
        c.translateBy(x: bounds.midX, y: bounds.midY)
        c.scaleBy(x: unit, y: unit)
        c.concatenate(CloudGeometry.placement(pose))
        c.opacity = pose.alpha
        c.draw(mini ? icon : hero, in: tile)
        if !mini {
            let turn = pose.turn * .pi / 180
            let x = -0.4463 + 0.024 * sin(1.1 * time) - 0.055 * sin(turn)
            let y = -0.6086 + 0.014 * cos(0.9 * time) + 0.020 * (1 - cos(turn))
            var glint = c
            glint.translateBy(x: x, y: y)
            glint.rotate(by: .radians(-0.56 - 0.35 * turn))
            glint.scaleBy(x: 1, y: 0.48)
            glint.opacity *= min(0.72, 0.28 + 0.18 * pose.energy + 0.22 * pose.glow)
            glint.fill(Path(ellipseIn: CGRect(x: -0.345, y: -0.345, width: 0.69, height: 0.69)),
                       with: .radialGradient(sheen, center: .zero, startRadius: 0.02, endRadius: 0.345))
            if pose.energy > 0.04 {
                var light = c
                light.opacity *= pose.energy
                let center = CGPoint(x: 0.36, y: 0.42)
                light.fill(Path(CloudGeometry.outline),
                           with: .radialGradient(bounce, center: center, startRadius: 0, endRadius: 0.85))
            }
        }
        eyes(&c, pose, size)
    }

    private static func miniature(_ glaze: SpriteGlaze) -> Image {
        switch glaze {
        case .cobalt: icon
        case .amber: amber
        case .coral: coral
        case .mist: mist
        case .sage: sage
        case .mint: mint
        case .orange: orange
        }
    }

    // A miniature has its own margin for motion. A planted foot needs just the vertical scale.
    static func mini(_ context: GraphicsContext, pose: SpritePose, glaze: SpriteGlaze, size: Double,
                     from: SpriteGlaze? = nil, mix: Double = 1) {
        var c = context
        let width = pose.scale * (1 + pose.squash), height = pose.scale / (1 + pose.squash)
        c.translateBy(x: pose.x, y: pose.y + 0.926 * (1 - height) * pose.ground)
        c.rotate(by: .degrees(pose.turn))
        c.scaleBy(x: width, y: height)
        if let from, mix < 1 {
            c.draw(miniature(from), in: tile)
            var cover = c
            cover.opacity *= mix
            cover.draw(miniature(glaze), in: tile)
        } else {
            c.draw(miniature(glaze), in: tile)
        }
        eyes(&c, pose, size)
    }

    private static func eyes(_ c: inout GraphicsContext, _ pose: SpritePose, _ size: Double) {
        let eyes = SpriteFace.eyes(pose, size: size)
        let path = CGMutablePath()
        eyes.left.append(to: path)
        eyes.right.append(to: path)
        c.fill(Path(path), with: .color(.white))
    }
}
