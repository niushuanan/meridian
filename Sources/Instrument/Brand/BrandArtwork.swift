import CoreGraphics
import Foundation

package struct BrandColor {
    package let rgb: UInt32, alpha: CGFloat, location: CGFloat
    let p3: Bool
    package init(_ rgb: UInt32, at location: CGFloat = 0, alpha: CGFloat = 1, p3: Bool = false) {
        self.rgb = rgb
        self.location = location
        self.alpha = alpha
        self.p3 = p3
    }
    package var cgColor: CGColor {
        let colorSpace = CGColorSpace(name: p3 ? CGColorSpace.displayP3 : CGColorSpace.sRGB)!
        let values = [CGFloat(rgb >> 16), CGFloat((rgb >> 8) & 255), CGFloat(rgb & 255)]
        return CGColor(colorSpace: colorSpace, components: values.map { $0 / 255 } + [alpha])!
    }
}

package struct BrandLayer {
    package enum Paint {
        case solid(BrandColor)
        case linear(CGPoint, CGPoint, [BrandColor])
    }
    package let path: CGPath
    package let paint: Paint
    package let evenOdd: Bool, blur: CGFloat

    package init(_ path: CGPath, _ paint: Paint, evenOdd: Bool = false, blur: CGFloat = 0) {
        self.path = path
        self.paint = paint
        self.evenOdd = evenOdd
        self.blur = blur
    }
}

package struct BrandArtwork {
    package let size: CGSize, mask: CGPath?, layers: [BrandLayer]
    package init(width: CGFloat = 24, height: CGFloat = 24, mask: CGPath? = nil, layers: [BrandLayer]) {
        size = CGSize(width: width, height: height)
        self.mask = mask
        self.layers = layers
    }

    package func transform(in bounds: CGRect) -> CGAffineTransform {
        let factor = min(bounds.width / size.width, bounds.height / size.height)
        return CGAffineTransform(translationX: bounds.midX - size.width * factor / 2,
                                 y: bounds.midY - size.height * factor / 2).scaledBy(x: factor, y: factor)
    }

    package func paths(in bounds: CGRect) -> [CGPath] {
        var transform = transform(in: bounds)
        return layers.compactMap { $0.path.copy(using: &transform) }
    }

    // StatusPanel uses a flipped AppKit coordinate system. Each layer keeps its source fill rule.
    package func draw(in bounds: CGRect, context: CGContext) {
        guard !bounds.isEmpty else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: bounds)
        context.concatenate(transform(in: bounds))
        if let mask {
            context.addPath(mask)
            context.clip()
        }
        for layer in layers {
            context.saveGState()
            defer { context.restoreGState() }
            let rule: CGPathFillRule = layer.evenOdd ? .evenOdd : .winding
            switch layer.paint {
            case .solid(let color):
                if layer.blur > 0 {
                    // Render only the public Quartz soft shadow. Its source is entirely outside the clip.
                    let dx = size.width * 4
                    let scale = hypot(context.ctm.a, context.ctm.b)
                    context.setShadow(offset: CGSize(width: dx * scale, height: 0),
                                      blur: layer.blur * scale * 2, color: color.cgColor)
                    context.translateBy(x: -dx, y: 0)
                    context.setFillColor(gray: 0, alpha: 1)
                } else { context.setFillColor(color.cgColor) }
                context.addPath(layer.path)
                context.fillPath(using: rule)
            case .linear(let start, let end, let stops):
                context.addPath(layer.path)
                context.clip(using: rule)
                let colors = stops.map(\.cgColor) as CFArray
                if let gradient = CGGradient(colorsSpace: stops.first?.cgColor.colorSpace,
                                             colors: colors, locations: stops.map(\.location)) {
                    context.drawLinearGradient(gradient, start: start, end: end,
                                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                }
            }
        }
    }
}
