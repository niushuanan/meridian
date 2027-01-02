import SwiftUI
import Instrument
import MenuPanel

struct TourWelcomeArt: View {
    let reducedMotion: Bool

    var body: some View {
        VStack(spacing: 0) {
            illustration
                .background(LinearGradient(colors: [Theme.merged.opacity(0.07), Theme.canvas],
                                           startPoint: .top, endPoint: .bottom))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .scrollTargetFrame("tour-art")
            Text("超轻量的本机 AI 工作台")
                .ui(24, .semibold)
                .scrollTargetFrame("tour-headline")
                .padding(.top, 14)
            HStack(spacing: 6) {
                Text("不改变现有配置，让开发效率和质量").ui(16, .medium, Theme.ink2)
                TourBrushMark.ten.frame(height: 46)
            }
            .accessibilityElement(children: .combine)
            .scrollTargetFrame("tour-subheadline")
            .padding(.top, 4)
        }
    }

    private var illustration: some View {
        GeometryReader { layout in
            let spread = min(layout.size.width * 0.25, 142)
            let rise = layout.size.height * 0.24
            ZStack {
                ribbons
                mark(.antigravity).rotationEffect(.degrees(-3)).offset(x: -spread, y: -rise)
                mark(.claudeCode).rotationEffect(.degrees(2.5)).offset(x: spread, y: -rise)
                mark(.codex).rotationEffect(.degrees(-4.5)).offset(x: -spread * 1.08, y: rise)
                mark(.fish).rotationEffect(.degrees(4.5)).offset(x: spread * 1.08, y: rise)
                SpriteView(size: 86, poster: reducedMotion ? 0 : nil)
            }
        }
        .frame(height: 178)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func mark(_ brand: BrandLogos) -> some View {
        VStack(spacing: 0) {
            Hairline().padding(.top, 9)
            BrandSymbol(brand: brand).frame(width: 26, height: 26).frame(maxHeight: .infinity)
        }
        .frame(width: 64, height: 52)
        .insetWell(radius: 10, color: Theme.canvas.opacity(0.88))
        .hairline(radius: 10, color: Theme.line.opacity(0.85))
    }

    private var ribbons: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width, y: size.height)
            let mist = Color(cgColor: SpriteGlaze.cobalt.ink)
            let lilac = Theme.merged
            let wash = Gradient(colors: [lilac.opacity(0), lilac.opacity(0.11), mist.opacity(0.12),
                                         mist.opacity(0.09), mist.opacity(0)])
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

            let fold = Gradient(colors: [mist.opacity(0), mist.opacity(0.14), Theme.canvas.opacity(0.54),
                                         lilac.opacity(0.11), lilac.opacity(0)])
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
