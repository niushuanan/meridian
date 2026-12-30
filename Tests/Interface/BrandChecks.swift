import AppKit
import SwiftUI
@testable import Dashboard
@testable import Instrument
@testable import MenuPanel
@testable import WorkbenchCore

@MainActor enum BrandChecks {
    private static func geometry() throws {
        let compact = try SVGPath.parse("m1e1 10 5-5h3v7H12V11l-1.5-.5z")
        try require(compact.boundingBoxOfPath == CGRect(x: 10, y: 5, width: 8, height: 7), "Relative path or exponent")
        let curve = try SVGPath.parse("M0 0 C1 2 2 3 4 5s1 2 4 5Q8 12 9 14t2 3")
        var reflected = [CGPoint]()
        curve.applyWithBlock { pointer in
            let node = pointer.pointee
            if [.addCurveToPoint, .addQuadCurveToPoint].contains(node.type) { reflected.append(node.points[0]) }
        }
        try require(reflected == [CGPoint(x: 1, y: 2), CGPoint(x: 6, y: 7), CGPoint(x: 8, y: 12), CGPoint(x: 10, y: 16)],
                    "Smooth Bézier controls")
        let arc = try SVGPath.parse("M2 7A5 5 0 0112 7a5 5 0 01-10 0Z")
        let bounds = arc.boundingBoxOfPath
        try require(arc.contains(CGPoint(x: 7, y: 7)) && abs(bounds.width - 10) < 0.001 &&
                    abs(bounds.height - 10) < 0.001, "Elliptical arc direction or adjacent flags")
        let rotated = try SVGPath.parse("M1 2a6 2 45 1 0 12 8")
        try require(rotated.currentPoint == CGPoint(x: 13, y: 10) && rotated.boundingBoxOfPath.height > 8,
                    "Rotated large arc")
        let complete = try SVGPath.parse("M0 0c1 2 3 4 5 6S7 8 9 10q3 5 4 8T18 24L2 5Z")
        try require(complete.currentPoint == .zero, "Close path")
    }

    private static func theme() throws {
        let neutrals: [(NSColor, Int)] = [
            (Daylight.canvas, 0xFFFFFF), (Daylight.grouped, 0xF4F4F6), (Daylight.inset, 0xF9F9FB),
            (Daylight.pill, 0xF1F1F4), (Daylight.pillHover, 0xE9E9EE), (Daylight.segTrack, 0xE6E6EB),
            (Daylight.selection, 0xECECEF), (Daylight.line, 0xE3E3E8), (Daylight.lineSoft, 0xECECF0),
            (Daylight.ink, 0x1C1C21), (Daylight.ink2, 0x4B4B53), (Daylight.control, 0x63636B),
            (Daylight.muted, 0x68686F), (Daylight.faint, 0xB4B4BC), (Daylight.graphite, 0x45474E),
            (Daylight.switchOff, 0xD8D8DF)
        ]
        for (color, value) in neutrals {
            try require(color.redComponent <= color.greenComponent && color.greenComponent <= color.blueComponent && color == NSColor(rgb: value),
                        "Warm or incorrect neutral \(String(value, radix: 16))")
        }
        let semantic = [Daylight.done, Daylight.waiting, Daylight.failed, Daylight.destructive, Daylight.merged]
        try require(semantic == [0x5B8A74, 0xAE7D53, 0xA9605A, 0xD64545, 0x786BA3].map(NSColor.init(rgb:)),
                    "Semantic palette")
        try require(ProgressStrip.colors == [Daylight.done, Daylight.graphite, Daylight.failed, Daylight.line],
                    "Timeline and menu segment order")
        try require(Daylight.heat == [0xEBEDF0, 0xB2D3B7, 0x89AF8E, 0x729476, 0x48664E].map(NSColor.init(rgb:)),
                    "Heatmap scale")
        try require(Theme.maxPageWidth == 1160 && Theme.sidebarWidth == 212 && Theme.inspectorWidth == 400 &&
                    Theme.cardRadius == 12 && Theme.popRadius == 11 && Theme.rowRadius == 7 &&
                    Theme.segRadius == 6 && Theme.barRadius == 3 && Theme.rowHeight == 30 &&
                    Theme.pixel == 0.5 && NSColor(Theme.shade).alphaComponent == 0, "Desktop geometry and shade")
        print("PASS Theme · 16 cool neutrals, editorial colors, four segments, five heat levels, no card shadow")
    }

    private static func appKitImage(_ art: BrandArtwork, side: Int) throws -> CGImage {
        let context = try bitmap(side, side)
        context.translateBy(x: 0, y: CGFloat(side))
        context.scaleBy(x: 1, y: -1)
        art.draw(in: CGRect(x: 0, y: 0, width: side, height: side), context: context)
        guard let image = context.makeImage() else { throw Problem("Missing AppKit image") }
        return image
    }

    private static func emblem() throws {
        let mark = BrandArt.menuMark
        guard mark.size == CGSize(width: 18, height: 18), mark.isTemplate,
              let template = mark.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw Problem("Missing 18pt menu template")
        }
        let mask = try pixels(template)
        let ink = mask.filter { $0.a > 0 }
        try require(ink.count > 30 && ink.allSatisfy { $0.r == $0.g && $0.g == $0.b },
                    "Empty or colored menu template")
        let art = BrandArt.emblem
        let reference = try pixels(appKitImage(art, side: template.width))
        try require(mask.map(\.a) == reference.map(\.a), "Menu template differs from Meridian Fold")

        for points in [20, 22, 28] {
            let side = points * 2
            let size = CGFloat(points)
            let renderer = ImageRenderer(content: MeridianMark(size: size))
            // Match AppKit's 8-bit sRGB target to avoid a second rounding step at antialiased edges.
            let target = try bitmap(side, side)
            target.scaleBy(x: 2, y: 2)
            var rendered: CGImage?
            renderer.render(rasterizationScale: 2) { measured, draw in
                guard measured == CGSize(width: size, height: size) else { return }
                draw(target)
                rendered = target.makeImage()
            }
            guard let image = rendered else {
                throw Problem("Incorrect MeridianMark size at \(points) pt")
            }
            let native = try pixels(appKitImage(art, side: side))
            let canvas = try pixels(image)
            try require(native == canvas, "Meridian Fold AppKit / SwiftUI pixels differ at \(points) pt")
            let corners = [0, side - 1, side * (side - 1), side * side - 1]
            try require(corners.allSatisfy { native[$0].a == 0 }, "Opaque Meridian corner at \(points) pt")
            // Sample the full columns midway through the two 68-unit gaps.
            for x in [424, 600] {
                let column = x * side / 1024
                try require((0..<side).allSatisfy { native[$0 * side + column].a == 0 },
                            "Blocked Meridian gap at x=\(x), \(points) pt")
            }
            let middle = side / 2 * side
            let wing = Pixel(r: 28, g: 28, b: 33, a: 255)
            try require(native[middle + side / 6] == wing && native[middle + side * 5 / 6] == wing &&
                        native[middle + side / 2] == Pixel(r: 112, g: 137, b: 176, a: 255), "Meridian palette")
            // The optical bounds are 832 × 784 within a 1024 × 1024 canvas.
            let area = Double(native.reduce(0) { $0 + Int($1.a) }) / 255
            let coverage = area / (832 * 784 * pow(Double(side) / 1024, 2))
            try require((0.47...0.49).contains(coverage), "Meridian coverage \(coverage) at \(points) pt")
        }
        print("PASS Meridian Fold · 18pt template, 20/22/28pt AppKit and SwiftUI RGBA, transparent corners and gaps")
    }

    static func run(proof: URL?) throws {
        try theme()
        try geometry()
        try emblem()
        try require(BrandLogos.allCases.count == 32, "Expected all 32 brand marks")
        try require(Page.allCases.count == 7, "Missing navigation artwork")
        let mappings: [(String, BrandLogos)] = [("OpenCode", .openCode), ("DeepSeek", .deepSeek),
                                                ("Claude Code", .claudeCode), ("DSH", .fish)]
        for (key, expected) in mappings {
            try require(BrandLogos.resolve(key) == expected, "Missing official logo for \(key)")
        }
        for page in Page.allCases {
            func navigation(_ selected: Bool) throws -> [Pixel] {
                let icon = NavIcon(page: page, selected: selected).frame(width: 16, height: 16)
                let renderer = ImageRenderer(content: icon)
                renderer.scale = 2
                guard let image = renderer.cgImage, image.width == 32, image.height == 32 else {
                    throw Problem("Invalid 2× navigation glyph \(page)")
                }
                let data = try pixels(image)
                let solid = data.filter { $0.a > 245 }
                try require(solid.count > 16 && data[0].a == 0 && data[1023].a == 0,
                            "Empty or clipped navigation glyph \(page)")
                return data
            }
            let plain = try navigation(false), active = try navigation(true)
            try require(zip(plain, active).filter { $0 != $1 }.count > 50, "No selected state for \(page)")
        }
        print("PASS NavIcon · \(Page.allCases.count) vector glyphs × two states at 32×32 pixels")
        let orb = BrandArt.image("ai-orb").representations.first
        try require(orb?.pixelsWide == 128 && orb?.pixelsHigh == 128, "Missing ai-orb")
        try require(TokenSource.clients.compactMap(BrandLogos.client).count == 8 &&
                    BrandLogos.client("codex") == .codex, "Client logo coverage")
        let gpt = ["openai/gpt-6.3-astra", "gpt-5-codex", "o1", "o3-mini", "o4-mini"]
        try require(gpt.allSatisfy { BrandLogos.model($0) == .openAI }, "GPT and reasoning models must use OpenAI")
        let kimi = ["kimi-k2.5", "kimi-k3", "k3", "k3.1-pro", "k3[1m]", "k3-256k", "moonshot-v1"]
        try require(kimi.allSatisfy { BrandLogos.model($0) == .kimi }, "All Kimi and Moonshot models must share one mark")
        try require(BrandLogos.model("glm-5.4") == .zhipu && BrandLogos.model("zai/chatglm-4") == .zhipu &&
                    BrandLogos.model("qingyan-v1") == .zhipu && BrandLogos.model("1535") == .gemini, "Model lookup")
        try require(BrandLogos.model("minimax-m2.5-free") == .miniMax && BrandLogos.model("hy4-flash-free") == .hunyuan &&
                    BrandLogos.model("hy3") == .hunyuan && BrandLogos.model("nemotron-3-super-free") == .nvidia &&
                    BrandLogos.model("step-5-preview") == .stepFun && BrandLogos.model("mimo-v2-flash-free") == .mimo &&
                    BrandLogos.model("trinity-large-preview-free") == .arcee, "Extended model brand coverage")
        try require(BrandLogos.model("big-pickle") == nil &&
                    BrandLogos.modelMark("big-pickle", vendor: "其他厂商") == .genericModel &&
                    BrandLogos.modelMark("unknown", vendor: "其他厂商") == .genericModel &&
                    BrandLogos.vendorMark("其他厂商") == .genericModel, "Unrecognized models must use generic model mark")
        try require(["OpenAI", "智谱 AI", "智谱清言", "Z.ai", "月之暗面 Moonshot", "阿里巴巴 Qwen", "xAI",
                     "MiniMax", "腾讯混元", "NVIDIA", "阶跃星辰", "小米 MiMo", "Arcee AI"].map(BrandLogos.vendor)
                    == [.openAI, .zhipu, .zhipu, .zhipu, .kimi, .qwen, .grok,
                        .miniMax, .hunyuan, .nvidia, .stepFun, .mimo, .arcee],
                    "Vendor names must use unified marks")
        try require(BrandLogos.provider("智谱 · glm-5.3") == .zhipu && BrandLogos.provider("Kimi · k3.2-flash") == .kimi &&
                    BrandLogos.resolve("Moonshot") == .kimi && BrandLogos.resolve("Z.ai") == .zhipu,
                    "Provider and legacy alias resolution")
        try require(BrandLogos.resolve("DeepSeek Harness") == .fish && BrandLogos.resolve("DSH") == .fish &&
                    BrandLogos.modelMark("deepseek-v4-pro", vendor: "DeepSeek") == .deepSeek, "Harness 和模型厂商标识混淆")
        guard case .solid(let blue) = BrandLogos.deepSeek.artwork.layers.first?.paint, blue.rgb == 0x4D6BFE else {
            throw Problem("DeepSeek 模型厂商应保留蓝鲸")
        }
        for brand in [BrandLogos.openAI, .zhipu, .fish] {
            guard case .solid(let ink) = brand.artwork.layers.first?.paint, ink.rgb == 0x18181B else {
                throw Problem("\(brand) logo must use black brand ink")
            }
        }
        let brands = BrandLogos.allCases
        let cols = 6, rows = (brands.count + cols - 1) / cols
        let sheetWidth = cols * 216, sheetHeight = rows * 130
        let sheet = try bitmap(sheetWidth, sheetHeight)
        sheet.setFillColor(gray: 1, alpha: 1)
        sheet.fill(CGRect(x: 0, y: 0, width: sheetWidth, height: sheetHeight))
        let native = NSGraphicsContext(cgContext: sheet, flipped: false)
        for (i, brand) in brands.enumerated() {
            try autoreleasepool {
                let art = brand.artwork
                let frame = CGRect(x: 0, y: 0, width: 72, height: 72)
                let appKit = try appKitImage(art, side: 72)
                let swift = ImageRenderer(content: BrandSymbol(brand: brand).frame(width: 36, height: 36))
                swift.scale = 2
                guard let swiftUI = swift.cgImage else { throw Problem(brand.rawValue) }
                let paths = art.paths(in: frame)
                try require(paths.count == art.layers.count && !paths.contains(where: \.isEmpty), "Empty path for \(brand)")
                let left = try pixels(appKit), right = try pixels(swiftUI)
                if brand == .codex {
                    try require(left[36].a == 0 && right[36].a == 0, "Codex cloud must have a transparent background")
                }
                let coverage = left.reduce(0) { $0 + Int($1.a) }
                let delta = zip(left, right).reduce(0) { $0 + abs(Int($1.0.a) - Int($1.1.a)) }
                try require(coverage > 100 * 255 && delta < coverage / 5, "\(brand) AppKit / SwiftUI coverage \(coverage), Δ \(delta)")
                var color = 0
                for (a, b) in zip(left, right) {
                    color += abs(Int(a.r) - Int(b.r)) + abs(Int(a.g) - Int(b.g)) + abs(Int(a.b) - Int(b.b))
                }
                try require(color < coverage / 4, "\(brand) AppKit / SwiftUI RGB Δ \(color), area \(coverage)")
                let x = (i % cols) * 216, y = sheetHeight - (i / cols + 1) * 130
                sheet.draw(appKit, in: CGRect(x: x + 25, y: y + 40, width: 72, height: 72))
                sheet.draw(swiftUI, in: CGRect(x: x + 119, y: y + 40, width: 72, height: 72))
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = native
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .medium),
                                                             .foregroundColor: NSColor(white: 0.17, alpha: 1)]
                let name = brand.rawValue as NSString
                let w = name.size(withAttributes: attrs).width
                name.draw(at: NSPoint(x: CGFloat(x + 108) - w / 2, y: CGFloat(y + 10)), withAttributes: attrs)
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        if let proof, let image = sheet.makeImage() {
            let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            try data?.write(to: proof)
        }
        print("PASS Logos · \(brands.count) marks, arc flags, reflected controls, CGPath and SwiftUI Path renders")
    }

    static func bitmap(_ width: Int, _ height: Int) throws -> CGContext {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 4 * width,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Problem("Missing context") }
        return ctx
    }

    struct Pixel: Equatable { let r, g, b, a: UInt8 }
    static func pixels(_ image: CGImage) throws -> [Pixel] {
        let width = image.width, height = image.height
        let context = try bitmap(width, height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: Pixel.self), count: width * height))
    }
}
