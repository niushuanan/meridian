import CoreGraphics
import Foundation
import Instrument

package extension WorkClient {
    var brand: BrandLogos {
        BrandLogos.resolve(profile?.logoKey ?? "") ?? BrandLogos.resolve(rawValue) ?? .openCode
    }
}

package enum BrandLogos: String, CaseIterable, Sendable {
    case openAI = "OpenAI", codex = "Codex", claude = "Claude", claudeCode = "Claude Code", anthropic = "Anthropic"
    case gemini = "Gemini", google = "Google", deepSeek = "DeepSeek", fish = "DeepSeek Harness", zhipu = "智谱 GLM"
    case zai = "Z.ai", kimi = "Kimi", moonshot = "Moonshot", limix = "Limix", antigravity = "Antigravity"
    case workBuddy = "WorkBuddy", zCode = "Z Code", openCode = "OpenCode", qwen = "Qwen", grok = "Grok"

    package static func client(_ key: String) -> Self? {
        switch key.lowercased() {
        case "codex": .codex
        case "claude", "claude-code": .claudeCode
        case "opencode": .openCode
        case "workbuddy": .workBuddy
        case "zcode": .zCode
        case "dsh", "deepseek-harness": .fish
        case "antigravity-cli", "antigravity-extension", "antigravity": .antigravity
        default: nil
        }
    }

    package static func resolve(_ key: String) -> Self? {
        allCases.first { $0.rawValue.caseInsensitiveCompare(key) == .orderedSame }
            ?? client(key) ?? provider(key) ?? model(key)
    }

    private static let providers: [(Self, [String])] = [
        (.anthropic, ["anthropic"]), (.claudeCode, ["claudecode"]), (.claude, ["claude"]),
        (.google, ["google", "谷歌", "vertex"]), (.gemini, ["gemini"]), (.fish, ["dsh", "fish", "deepseekharness"]),
        (.deepSeek, ["deepseek", "深度求索"]), (.openAI, ["openai"]), (.grok, ["xai", "grok"]),
        (.zai, ["zai"]), (.zhipu, ["zhipu", "智谱", "glm"]), (.moonshot, ["moonshot", "月之暗面"]),
        (.kimi, ["kimi"]), (.qwen, ["qwen", "通义", "阿里", "alibaba", "dashscope"]), (.limix, ["limix"]),
        (.codex, ["codex"]), (.antigravity, ["antigravity"]), (.openCode, ["opencode"]),
        (.workBuddy, ["workbuddy"]), (.zCode, ["zcode"])
    ]

    package static func provider(_ name: String) -> Self? {
        let key = name.lowercased().filter { $0.isLetter || $0.isNumber }
        return providers.first { $0.1.contains(where: key.contains) }?.0
    }

    package static func model(_ key: String) -> Self? {
        let name = key.lowercased().split(separator: "/").last.map(String.init) ?? ""
        if name.hasPrefix("codex") { return .codex }
        if name.hasPrefix("gpt-") || name.hasPrefix("openai") || ["o1","o3","o4"].contains(where: name.hasPrefix) {
            return .openAI
        }
        if name.hasPrefix("claude") { return .claude }
        if name.hasPrefix("gemini") || ["1530","1532","1535"].contains(name) { return .gemini }
        if name.hasPrefix("glm") || name.hasPrefix("chatglm") || name.hasPrefix("zhipu") { return .zhipu }
        if name.hasPrefix("deepseek") { return .deepSeek }
        if name.hasPrefix("kimi") { return .kimi }
        if name.hasPrefix("qwen") { return .qwen }
        if name.hasPrefix("grok") { return .grok }
        return allCases.first { $0.rawValue.lowercased() == name }
    }

    @MainActor private static var cache = [(brand: Self, art: BrandArtwork)]()

    @MainActor package var artwork: BrandArtwork {
        if let loaded = Self.cache.first(where: { $0.brand == self }) { return loaded.art }
        let graphic = build()
        Self.cache.append((self, graphic))
        return graphic
    }

    private func build() -> BrandArtwork {
        // All path literals are compiled into this package and exhaustively parsed by the interface checks.
        func path(_ d: String) -> CGPath { try! SVGPath.parse(d) }
        func paint(_ d: String, _ rgb: UInt32, evenOdd: Bool = false, blur: CGFloat = 0) -> BrandLayer {
            BrandLayer(path(d), .solid(BrandColor(rgb)), evenOdd: evenOdd, blur: blur)
        }
        func gradient(_ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ stops: [BrandColor]) -> BrandLayer.Paint {
            .linear(CGPoint(x: x, y: y), CGPoint(x: x2, y: y2), stops)
        }
        func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPath {
            CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2), transform: nil)
        }
        let ink: UInt32 = 0x18181B
        typealias P = BrandPaths
        switch self {
        case .openAI: return BrandArtwork(layers: [paint(P.openai, ink, evenOdd: true)])
        case .claude: return BrandArtwork(layers: [paint(P.claude, 0xD97757)])
        case .claudeCode: return BrandArtwork(layers: [paint(P.claudecode, 0xD97757, evenOdd: true)])
        case .anthropic: return BrandArtwork(layers: [paint(P.anthropic, 0xD97757, evenOdd: true)])
        case .deepSeek: return BrandArtwork(layers: [paint(P.deepseek, 0x4D6BFE)])
        case .fish: return BrandArtwork(width: 23.16, height: 17.04, layers: [paint(P.fish, ink)])
        case .zhipu, .zai: return BrandArtwork(layers: [paint(P.zai, ink, evenOdd: true)])
        case .moonshot: return BrandArtwork(layers: [paint(P.moonshot, ink, evenOdd: true)])
        case .openCode: return BrandArtwork(layers: [paint(P.opencode, ink, evenOdd: true)])
        case .qwen: return BrandArtwork(layers: [paint(P.qwen, 0x082DFF)])
        case .grok: return BrandArtwork(layers: [paint(P.grok, ink, evenOdd: true)])
        case .zCode: return BrandArtwork(width: 256, height: 218, layers: [paint(P.zcode, ink)])
        case .kimi: return BrandArtwork(layers: [paint(P.kimi0, 0x1783FF), paint(P.kimi1, ink)])
        case .google:
            return BrandArtwork(layers: [paint(P.google0, 0x4285F4), paint(P.google1, 0x34A853),
                                         paint(P.google2, 0xFBBC05), paint(P.google3, 0xEB4335)])
        case .codex:
            let cloud = gradient(12, 3, 12, 21, [.init(0xB1A7FF), .init(0x7A9DFF, at: 0.5), .init(0x3941FF, at: 1)])
            return BrandArtwork(layers: [BrandLayer(path(P.codex1), cloud)])
        case .gemini:
            let star = path(P.gemini)
            return BrandArtwork(layers: [
                BrandLayer(star, .solid(.init(0x3186FF))),
                BrandLayer(star, gradient(7, 15.5, 11, 12, [.init(0x08B962), .init(0x08B962, at: 1, alpha: 0)])),
                BrandLayer(star, gradient(8, 5.5, 11.5, 11, [.init(0xF94543), .init(0xF94543, at: 1, alpha: 0)])),
                BrandLayer(star, gradient(3.5, 13.5, 17.5, 12, [.init(0xFABC12), .init(0xFABC12, at: 0.46, alpha: 0)]))
            ])
        case .limix:
            let pulse = path(P.limix).copy(strokingWithWidth: 2.1, lineCap: .round, lineJoin: .round, miterLimit: 10)
            let blue = gradient(2, 12, 22, 12, [.init(0x0EA5E9), .init(0x2563EB, at: 0.5), .init(0x1D4ED8, at: 1)])
            return BrandArtwork(layers: [BrandLayer(pulse, blue), BrandLayer(circle(2.6, 13.2, 1.35), .solid(.init(0x0EA5E9))),
                                         BrandLayer(circle(21.4, 13.8, 1.35), .solid(.init(0x1D4ED8)))])
        case .antigravity:
            return BrandArtwork(mask: path(P.antigravity0), layers: [
                paint(P.antigravity1, 0xFFE432, blur: 1.117), paint(P.antigravity2, 0xFC413D, blur: 5.4),
                paint(P.antigravity3, 0x00B95C, blur: 4.591), paint(P.antigravity3, 0x00B95C, blur: 4.591),
                paint(P.antigravity5, 0x00B95C, blur: 4.591), paint(P.antigravity6, 0x3186FF, blur: 4.363),
                paint(P.antigravity7, 0xFBBC04, blur: 3.954), paint(P.antigravity8, 0x3186FF, blur: 3.531),
                paint(P.antigravity9, 0x749BFF, blur: 3.159), paint(P.antigravity10, 0xFC413D, blur: 2.669),
                paint(P.antigravity11, 0xFFEE48, blur: 3.303)
            ])
        case .workBuddy:
            let base = circle(20, 20, 20)
            let green = gradient(20, 0, 20, 40, [.init(0x0EC8A9, p3: true), .init(0x01C886, at: 1, p3: true)])
            let white = gradient(14.6642, 11.0783, 33.3762, 43.4885,
                                 [.init(0xFFFFFF, alpha: 0.8), .init(0xFFFFFF, at: 0.437689)])
            func detail(_ x: CGFloat, _ y: CGFloat) -> BrandLayer {
                var matrix = CGAffineTransform(translationX: x, y: y).rotated(by: -.pi / 6)
                let rect = CGRect(x: 0, y: 0, width: 4.00904, height: 8.32646)
                let shape = CGPath(roundedRect: rect, cornerWidth: 2.00452, cornerHeight: 2.00452, transform: &matrix)
                return BrandLayer(shape, .solid(.init(0xFFFFFF)))
            }
            let glow = BrandLayer(circle(31.3411, 43.6183, 12.8704), .solid(.init(0xFFE355, alpha: 0.49, p3: true)), blur: 5.50019)
            return BrandArtwork(width: 40, height: 40, mask: base, layers: [
                BrandLayer(base, green), glow, BrandLayer(path(P.workbuddy), white),
                detail(16.4961, 31.3344), detail(27.3125, 25.0894)
            ])
        }
    }
}
