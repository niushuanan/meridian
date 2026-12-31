import SwiftUI

enum TourBrushMark: String, View {
    case maximum = "MAX", ten = "×10", hundred = "×100"

    // The letters occupy 80 units. Leave room for the rising baseline and the return stroke.
    private static let paperHeight: CGFloat = 132

    private var span: CGFloat {
        switch self {
        case .maximum: 246
        case .ten: 176
        case .hundred: 240
        }
    }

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
            if self == .maximum {
                for stroke in Self.capitals { context.fill(stroke, with: ink) }
                context.fill(Self.capitalGrain, with: dry)
            } else {
                for stroke in Self.numerals { context.fill(stroke, with: ink) }
                context.fill(Self.zero, with: ink, style: FillStyle(eoFill: true))
                context.fill(Self.grain, with: dry)
                if self == .hundred {
                    context.fill(Self.lastZero, with: ink, style: FillStyle(eoFill: true))
                    context.fill(Self.lastGrain, with: dry)
                }
            }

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

    static var progression: some View {
        HStack(spacing: 4) {
            ten.frame(height: 88).padding(.top, 8)
            Canvas { context, _ in
                for stroke in arrow { context.fill(stroke, with: .color(HudPalette.accent)) }
            }.frame(width: 62, height: 48)
            hundred.frame(height: 106)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("从十倍到一百倍")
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

    static let arrow = [
        contour((1, 40),
                (13, 39), (36, 23), (55, 5),
                (58, 3), (61, 5), (58, 9),
                (44, 25), (14, 46), (6, 45),
                (3, 45), (1, 43), (1, 40)),
        contour((26, 13),
                (32, 8), (48, 4), (56, 2),
                (61, 1), (62, 5), (60, 9),
                (56, 18), (52, 28), (51, 35),
                (47, 32), (49, 22), (53, 9),
                (44, 10), (34, 15), (26, 13))
    ]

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
    static let lastZero = zero.applying(CGAffineTransform(a: 1, b: 0, c: -0.04, d: 1.02, tx: 66, ty: -1))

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
    static let lastGrain = contour(
        (235, 34),
        (232, 52), (212, 75), (201, 77),
        (214, 70), (229, 51), (235, 34))
    static let capitalGrain = contour(
        (73, 55),
        (77, 38), (85, 18), (89, 13),
        (84, 25), (79, 43), (73, 55))

    static let capitals = [
        contour((0, 76),
                (7, 53), (19, 25), (29, 6),
                (32, 0), (45, 2), (45, 10),
                (45, 22), (43, 38), (44, 48),
                (55, 34), (72, 12), (83, 3),
                (88, -1), (99, 3), (97, 11),
                (91, 30), (79, 66), (78, 82),
                (62, 82), (62, 74), (66, 58),
                (68, 50), (71, 42), (75, 30),
                (64, 43), (52, 59), (45, 70),
                (40, 78), (31, 71), (30, 64),
                (29, 56), (30, 40), (31, 31),
                (23, 47), (16, 70), (11, 82),
                (7, 84), (2, 81), (0, 76)),
        contour((84, 78),
                (95, 54), (119, 20), (136, 4),
                (141, -1), (153, 2), (153, 10),
                (151, 37), (151, 61), (158, 82),
                (140, 83), (138, 74), (138, 61),
                (137, 49), (138, 36), (139, 24),
                (123, 42), (108, 65), (97, 81),
                (94, 85), (87, 83), (84, 78)),
        contour((94, 55),
                (109, 49), (142, 45), (166, 47),
                (151, 53), (119, 57), (101, 64),
                (96, 65), (92, 59), (94, 55)),
        contour((177, 7),
                (182, 2), (191, 3), (194, 9),
                (205, 34), (215, 61), (234, 82),
                (214, 82), (202, 64), (194, 49),
                (185, 33), (176, 16), (177, 7)),
        contour((163, 73),
                (179, 53), (211, 21), (236, 4),
                (242, 0), (246, 6), (246, 10),
                (220, 32), (193, 59), (174, 81),
                (169, 85), (160, 80), (163, 73))
    ]
}
