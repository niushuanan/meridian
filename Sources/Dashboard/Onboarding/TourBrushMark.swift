import SwiftUI

enum TourBrushMark: String, View {
    case ten = "×10"

    // The letters occupy 80 units. Leave room for the rising baseline and the return stroke.
    private static let paperHeight: CGFloat = 132
    private var span: CGFloat { 176 }

    var body: some View {
        Canvas { context, size in
            let scale = size.height / Self.paperHeight
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: scale, y: scale)
            context.rotate(by: .degrees(-5.5))
            context.translateBy(x: -span / 2, y: -52)

            var brush = context
            brush.scaleBy(x: span / 240, y: 1)
            let cobalt = Color(cgColor: SpriteGlaze.cobalt.ink)
            brush.fill(Self.wash, with: .linearGradient(Gradient(colors: [
                cobalt.opacity(0.09), cobalt.opacity(0.23), Theme.merged.opacity(0.18), HudPalette.soft.opacity(0.09)
            ]), startPoint: .zero, endPoint: CGPoint(x: 240, y: 0)))
            brush.fill(Self.overlap, with: .linearGradient(Gradient(colors: [
                HudPalette.soft.opacity(0.04), HudPalette.accent.opacity(0.15), Theme.merged.opacity(0.04)
            ]), startPoint: CGPoint(x: 0, y: 74), endPoint: CGPoint(x: 238, y: 44)))

            let ink = GraphicsContext.Shading.linearGradient(Gradient(colors: [
                Theme.ink, HudPalette.deep, Theme.merged
            ]), startPoint: CGPoint(x: 0, y: 10), endPoint: CGPoint(x: span, y: 82))
            let dry = GraphicsContext.Shading.color(Theme.canvas.opacity(0.54))
            for stroke in Self.numerals { context.fill(stroke, with: ink) }
            context.fill(Self.zero, with: ink, style: FillStyle(eoFill: true))
            context.fill(Self.grain, with: dry)

            brush.fill(Self.flourish, with: .linearGradient(Gradient(colors: [
                HudPalette.accent, HudPalette.deep, Theme.merged
            ]), startPoint: .zero, endPoint: CGPoint(x: 240, y: 0)))
            brush.fill(Self.streak, with: .color(Theme.canvas.opacity(0.78)))
        }
        .aspectRatio((span + 24) / Self.paperHeight, contentMode: .fit)
        .allowsHitTesting(false)
        .accessibilityElement().accessibilityLabel(rawValue)
        .scrollTargetFrame("tour-mark-" + rawValue)
    }
}

private extension TourBrushMark {
    // Same cubic convention as the sprite. Each row after the start is control, control, end.
    static func contour(_ points: (CGFloat, CGFloat)...) -> Path {
        let outline = CGMutablePath()
        SpriteCurve(points: points.map { CGPoint(x: $0.0, y: $0.1) }).append(to: outline)
        return Path(outline)
    }

    static let wash = contour(
        (-5, 54),
        (27, 40), (155, 40), (238, 24),
        (246, 22), (234, 28), (228, 30),
        (250, 24), (237, 33), (246, 37),
        (238, 49), (249, 53), (239, 60),
        (187, 74), (53, 68), (2, 88),
        (-6, 90), (0, 80), (-7, 77),
        (-2, 68), (-10, 61), (-5, 54))

    static let overlap = contour(
        (-1, 74),
        (67, 52), (151, 59), (248, 39),
        (243, 43), (238, 47), (230, 49),
        (237, 48), (240, 47), (244, 48),
        (216, 66), (63, 68), (6, 85),
        (26, 75), (30, 76), (39, 73),
        (18, 75), (0, 84), (-1, 74))

    static let flourish = contour(
        (2, 95),
        (43, 84), (163, 82), (230, 91),
        (244, 93), (250, 98), (233, 100),
        (211, 100), (177, 103), (149, 109),
        (168, 100), (191, 98), (221, 95),
        (154, 90), (60, 93), (13, 103),
        (5, 105), (-5, 100), (2, 95))

    static let streak = contour(
        (19, 99),
        (54, 89), (114, 88), (176, 90),
        (118, 90), (66, 91), (19, 99))

    static let numerals = [
        // The short diagonal presses down. The long one lifts towards the 1.
        contour((9, 21),
                (12, 16), (17, 17), (21, 21),
                (31, 34), (42, 57), (55, 73),
                (38, 70), (20, 46), (10, 31),
                (8, 27), (7, 24), (9, 21)),
        contour((2, 65),
                (14, 50), (42, 26), (63, 16),
                (60, 25), (35, 47), (15, 71),
                (11, 76), (7, 77), (3, 74),
                (0, 71), (0, 68), (2, 65)),
        contour((67, 26),
                (76, 21), (91, 11), (99, 4),
                (104, 0), (114, 6), (112, 13),
                (104, 36), (94, 66), (94, 80),
                (86, 84), (76, 78), (78, 69),
                (81, 55), (88, 37), (93, 23),
                (82, 30), (69, 36), (67, 26))
    ]

    // The counters stay transparent so both ink washes show through the loops.
    static let zero: Path = {
        var bowl = contour(
            (155, 2),
            (172, 1), (179, 16), (174, 35),
            (169, 55), (151, 83), (130, 82),
            (114, 81), (108, 68), (113, 49),
            (118, 27), (137, 3), (155, 2))
        bowl.addPath(contour(
            (157, 14),
            (149, 13), (132, 39), (128, 55),
            (124, 68), (128, 74), (135, 70),
            (147, 64), (160, 41), (163, 25),
            (164, 19), (163, 12), (157, 14)))
        return bowl
    }()

    // Tapered gaps where the brush separates along a downstroke.
    static let grain: Path = {
        var gaps = contour((106, 19),
                           (102, 31), (94, 54), (91, 69),
                           (91, 58), (100, 31), (106, 19))
        gaps.addPath(contour((119, 42),
                             (125, 26), (140, 9), (151, 6),
                             (138, 13), (129, 28), (119, 42)))
        return gaps
    }()
}
