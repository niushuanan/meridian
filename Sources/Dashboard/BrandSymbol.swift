import Instrument
import MenuPanel
import SwiftUI

struct BrandSymbol: View {
    let brand: BrandLogos

    var body: some View {
        BrandCanvas(artwork: brand.artwork).accessibilityLabel(brand.rawValue)
    }
}

struct MeridianMark: View {
    let size: CGFloat

    var body: some View {
        BrandCanvas(artwork: BrandArt.emblem)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

// The same source coordinates, fills and mask used by the flipped AppKit panel.
private struct BrandCanvas: View {
    let artwork: BrandArtwork

    var body: some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            let transform = artwork.transform(in: bounds)
            context.clip(to: Path(bounds))
            if let mask = artwork.mask { context.clip(to: Path(mask).applying(transform)) }
            for layer in artwork.layers {
                let path = Path(layer.path).applying(transform)
                let style = FillStyle(eoFill: layer.evenOdd)
                switch layer.paint {
                case .solid(let ink):
                    let fill = GraphicsContext.Shading.color(Color(cgColor: ink.cgColor))
                    if layer.blur > 0 {
                        context.drawLayer { part in
                            part.addFilter(.blur(radius: layer.blur * transform.a))
                            part.fill(path, with: fill, style: style)
                        }
                    } else { context.fill(path, with: fill, style: style) }
                case .linear(let from, let to, let colors):
                    let gradient = Gradient(stops: colors.map {
                        .init(color: Color(cgColor: $0.cgColor), location: $0.location)
                    })
                    context.fill(path, with: .linearGradient(gradient, startPoint: from.applying(transform),
                                                            endPoint: to.applying(transform)), style: style)
                }
            }
        }
    }
}
