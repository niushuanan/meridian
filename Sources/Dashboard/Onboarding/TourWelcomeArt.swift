import SwiftUI
import MenuPanel

struct TourWelcomeArt: View {
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    var body: some View {
        GeometryReader { layout in
            let spread = min(layout.size.width * 0.24, 150)
            let rise = layout.size.height * 0.22
            ZStack {
                ribbons
                window(.antigravity).rotationEffect(.degrees(-3)).offset(x: -spread, y: -rise)
                window(.claudeCode).rotationEffect(.degrees(2)).offset(x: spread, y: -rise)
                window(.codex).rotationEffect(.degrees(-5)).offset(x: -spread * 1.12, y: rise)
                window(.openCode).rotationEffect(.degrees(5)).offset(x: spread * 1.12, y: rise)
                SpriteView(size: 88, poster: reducedMotion ? 0 : nil)
            }
        }
        .frame(minHeight: 172, idealHeight: 216, maxHeight: 248)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func window(_ brand: BrandLogos) -> some View {
        VStack(spacing: 0) {
            Hairline(color: Theme.lineSoft).padding(.top, 10)
            BrandSymbol(brand: brand).frame(width: 29, height: 29)
                .frame(maxHeight: .infinity)
        }
        .frame(width: 70, height: 56)
        .insetWell(radius: 10, color: Theme.canvas.opacity(0.82))
        .hairline(radius: 10, color: Theme.line.opacity(0.85))
    }

    private var ribbons: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width, y: size.height)
            let mist = Color(cgColor: SpriteGlaze.cobalt.ink)
            let lilac = Theme.merged
            let wash = Gradient(colors: [lilac.opacity(0), lilac.opacity(0.12), mist.opacity(0.13),
                                         mist.opacity(0.10), mist.opacity(0)])
            var silk = Path()
            silk.move(to: CGPoint(x: 0, y: 0.24))
            silk.addCurve(to: CGPoint(x: 0.5, y: 0.46), control1: CGPoint(x: 0.21, y: 0.15),
                          control2: CGPoint(x: 0.17, y: 0.89))
            silk.addCurve(to: CGPoint(x: 1, y: 0.36), control1: CGPoint(x: 0.78, y: 0.02),
                          control2: CGPoint(x: 0.81, y: 0.62))
            silk.addCurve(to: CGPoint(x: 0.5, y: 0.62), control1: CGPoint(x: 0.80, y: 0.94),
                          control2: CGPoint(x: 0.82, y: 0.11))
            silk.addCurve(to: CGPoint(x: 0, y: 0.70), control1: CGPoint(x: 0.22, y: 1.06),
                          control2: CGPoint(x: 0.20, y: 0.38))
            silk.closeSubpath()
            context.fill(silk, with: .linearGradient(wash, startPoint: .zero, endPoint: CGPoint(x: 1, y: 0)))

            let fold = Gradient(colors: [mist.opacity(0), mist.opacity(0.15), Theme.canvas.opacity(0.54),
                                         lilac.opacity(0.12), lilac.opacity(0)])
            var twist = Path()
            twist.move(to: CGPoint(x: 0, y: 0.46))
            twist.addCurve(to: CGPoint(x: 0.5, y: 0.56), control1: CGPoint(x: 0.24, y: 0.32),
                           control2: CGPoint(x: 0.25, y: 0.86))
            twist.addCurve(to: CGPoint(x: 1, y: 0.64), control1: CGPoint(x: 0.75, y: 0.14),
                           control2: CGPoint(x: 0.85, y: 0.58))
            twist.addCurve(to: CGPoint(x: 0.5, y: 0.49), control1: CGPoint(x: 0.78, y: 0.64),
                           control2: CGPoint(x: 0.83, y: 0.02))
            twist.addCurve(to: CGPoint(x: 0, y: 0.59), control1: CGPoint(x: 0.23, y: 0.90),
                           control2: CGPoint(x: 0.24, y: 0.43))
            twist.closeSubpath()
            context.fill(twist, with: .linearGradient(fold, startPoint: .zero, endPoint: CGPoint(x: 1, y: 0)))
        }
    }
}
