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
    case kimi = "Kimi", limix = "Limix", antigravity = "Antigravity", workBuddy = "WorkBuddy", zCode = "Z Code"
    case openCode = "OpenCode", qwen = "Qwen", grok = "Grok", miniMax = "MiniMax", hunyuan = "腾讯混元"
    case nvidia = "NVIDIA", stepFun = "阶跃星辰", mimo = "小米 MiMo", meta = "Meta", mistral = "Mistral AI"
    case doubao = "豆包", wenxin = "百度文心", microsoft = "Microsoft", amazon = "Amazon", cohere = "Cohere"
    case arcee = "Arcee", genericModel = "通用模型"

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
        (.zhipu, ["zhipu", "智谱", "glm", "zai", "qingyan", "清言"]), (.kimi, ["kimi", "moonshot", "月之暗面"]),
        (.qwen, ["qwen", "通义", "阿里", "alibaba", "dashscope"]), (.miniMax, ["minimax", "abab"]),
        (.hunyuan, ["hunyuan", "混元", "tencent", "腾讯"]), (.nvidia, ["nvidia", "英伟达", "nemotron"]),
        (.stepFun, ["stepfun", "阶跃"]), (.mimo, ["mimo", "xiaomi", "小米"]), (.meta, ["meta"]),
        (.mistral, ["mistral"]), (.doubao, ["doubao", "豆包", "bytedance", "字节", "volcengine"]),
        (.wenxin, ["wenxin", "文心", "baidu", "百度", "ernie", "qianfan"]),
        (.microsoft, ["microsoft", "微软", "azure"]), (.amazon, ["amazon", "bedrock", "aws"]),
        (.cohere, ["cohere"]), (.arcee, ["arcee", "trinity"]), (.limix, ["limix"]), (.codex, ["codex"]),
        (.antigravity, ["antigravity"]), (.openCode, ["opencode"]), (.workBuddy, ["workbuddy"]), (.zCode, ["zcode"])
    ]

    package static func provider(_ name: String) -> Self? {
        let key = name.lowercased().filter { $0.isLetter || $0.isNumber }
        return providers.first { $0.1.contains(where: key.contains) }?.0
    }

    package static func vendor(_ name: String) -> Self? {
        switch name.lowercased() {
        case "智谱", "智谱 ai", "智谱清言", "zhipu", "zhipu ai", "z.ai", "zai": .zhipu
        case "月之暗面", "月之暗面 moonshot", "moonshot", "moonshot ai", "kimi": .kimi
        case "阿里", "阿里巴巴 qwen", "alibaba", "通义千问", "qwen": .qwen
        case "xai", "grok": .grok
        case "minimax": .miniMax
        case "腾讯混元", "混元", "hunyuan", "tencent": .hunyuan
        case "nvidia", "英伟达": .nvidia
        case "阶跃星辰", "阶跃星辰 stepfun", "stepfun": .stepFun
        case "小米 mimo", "小米", "xiaomi", "mimo": .mimo
        case "meta": .meta
        case "mistral", "mistral ai": .mistral
        case "字节跳动", "字节", "豆包", "doubao", "bytedance": .doubao
        case "百度", "百度文心", "baidu", "wenxin": .wenxin
        case "microsoft", "微软": .microsoft
        case "amazon", "aws", "bedrock": .amazon
        case "cohere": .cohere
        case "arcee", "arcee ai": .arcee
        default: model(name)
        }
    }

    package static func model(_ key: String) -> Self? {
        let name = key.lowercased().split(separator: "/").last.map(String.init) ?? ""
        if name.isEmpty { return nil }
        if name.hasPrefix("codex") { return .codex }
        if name.hasPrefix("gpt-") || name.hasPrefix("openai") || matches(name, #"^o[134](?:$|[-.\d])"#) {
            return .openAI
        }
        if name.hasPrefix("claude") { return .claude }
        if name.hasPrefix("gemini") || name.hasPrefix("gemma") || ["1530", "1532", "1535"].contains(name) {
            return .gemini
        }
        if name.hasPrefix("glm") || name.hasPrefix("chatglm") || name.hasPrefix("zhipu") || name.hasPrefix("qingyan")
            || name.hasPrefix("智谱") || name.hasPrefix("清言") {
            return .zhipu
        }
        if name.hasPrefix("deepseek") { return .deepSeek }
        if name.hasPrefix("kimi") || name.hasPrefix("moonshot") || matches(name, #"^k[23](?:$|[-.\[])"#) {
            return .kimi
        }
        if name.hasPrefix("qwen") || matches(name, #"^qwq(?:$|[-.\d])"#) { return .qwen }
        if name.hasPrefix("grok") { return .grok }
        if name.hasPrefix("minimax") || matches(name, #"^abab(?:$|[-.\d])"#) { return .miniMax }
        if name.hasPrefix("hunyuan") || matches(name, #"^hy\d(?:$|[-.\d])"#) { return .hunyuan }
        if name.hasPrefix("nemotron") || name.hasPrefix("nvidia") { return .nvidia }
        if name.hasPrefix("stepfun") || matches(name, #"^step(?:$|[-.\d])"#) { return .stepFun }
        if matches(name, #"^mimo(?:$|[-.\d])"#) || name.hasPrefix("xiaomi") { return .mimo }
        if name.hasPrefix("llama") { return .meta }
        if ["mistral", "codestral", "ministral", "pixtral", "devstral"].contains(where: name.hasPrefix) {
            return .mistral
        }
        if name.hasPrefix("doubao") { return .doubao }
        if name.hasPrefix("ernie") || name.hasPrefix("wenxin") { return .wenxin }
        if matches(name, #"^phi(?:$|[-.\d])"#) { return .microsoft }
        if matches(name, #"^nova(?:$|[-.\d])"#) { return .amazon }
        if matches(name, #"^command(?:$|[-.])"#) { return .cohere }
        if name.hasPrefix("trinity") || name.hasPrefix("arcee") { return .arcee }
        return allCases.first { $0 != .genericModel && $0.rawValue.lowercased() == name }
    }

    package static func modelMark(_ name: String, vendor: String = "") -> Self {
        model(name) ?? (vendor.isEmpty ? nil : Self.vendor(vendor)) ?? .genericModel
    }

    package static func vendorMark(_ name: String) -> Self {
        vendor(name) ?? .genericModel
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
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
        case .zhipu: return BrandArtwork(layers: [paint(P.zai, ink, evenOdd: true)])
        case .openCode: return BrandArtwork(layers: [paint(P.opencode, ink, evenOdd: true)])
        case .qwen: return BrandArtwork(layers: [paint(P.qwen, 0x082DFF)])
        case .grok: return BrandArtwork(layers: [paint(P.grok, ink, evenOdd: true)])
        case .zCode: return BrandArtwork(width: 256, height: 218, layers: [paint(P.zcode, ink)])
        case .kimi: return BrandArtwork(layers: [paint(P.kimi0, 0x1783FF), paint(P.kimi1, ink)])
        case .nvidia: return BrandArtwork(layers: [paint(P.nvidia, 0x74B71B)])
        case .mimo: return BrandArtwork(layers: [paint(P.mimo, ink, evenOdd: true)])
        case .meta: return BrandArtwork(layers: [paint(P.meta, 0x0081FB, evenOdd: true)])
        case .arcee: return BrandArtwork(layers: [paint(P.arcee, 0x008C8C)])
        case .miniMax:
            return BrandArtwork(layers: [BrandLayer(path(P.minimax), gradient(0, 12, 24, 12, [.init(0xE2167E), .init(0xFE603C, at: 1)]))])
        case .hunyuan:
            return BrandArtwork(layers: [BrandLayer(circle(12, 12, 12), .solid(.init(0x0055E9))), paint(P.hunyuan0, 0xA8DFF5),
                                         paint(P.hunyuan1, 0x0055E9), paint(P.hunyuan2, 0x00BCFF), paint(P.hunyuan3, 0xECECEE)])
        case .stepFun:
            let blue = gradient(1.646, 1.916, 18.342, 22.091, [.init(0x01A9FF), .init(0x0160FF, at: 1)])
            return BrandArtwork(layers: [BrandLayer(path(P.stepfun), blue, evenOdd: true)])
        case .mistral:
            return BrandArtwork(layers: [paint(P.mistral0, 0xFFD700), paint(P.mistral1, 0xFFAF00), paint(P.mistral2, 0xFF8205),
                                         paint(P.mistral3, 0xFA500F), paint(P.mistral4, 0xE10500)])
        case .doubao:
            return BrandArtwork(layers: [paint(P.doubao0, 0x1E37FC), paint(P.doubao1, 0x37E1BE),
                                         paint(P.doubao2, 0xA569FF), paint(P.doubao3, 0x1E37FC)])
        case .wenxin:
            let blue = gradient(3.83, 17.54, 20.11, 6.51, [.init(0x0A51C3), .init(0x23A4FB, at: 1)])
            return BrandArtwork(layers: [BrandLayer(path(P.wenxin0), blue), paint(P.wenxin1, 0x012F8D)])
        case .microsoft:
            return BrandArtwork(layers: [paint(P.microsoft0, 0xF25022), paint(P.microsoft1, 0x7FBA00),
                                         paint(P.microsoft2, 0x00A4EF), paint(P.microsoft3, 0xFFB900)])
        case .amazon:
            let tint = gradient(18.8, 5.4, 6.2, 18.6, [.init(0x6350FB), .init(0x3D8FFF, at: 0.5), .init(0x9AD8F8, at: 1)])
            return BrandArtwork(layers: [BrandLayer(path(P.bedrock), tint)])
        case .cohere:
            return BrandArtwork(layers: [paint(P.cohere0, 0x39594D, evenOdd: true), paint(P.cohere1, 0xD18EE2, evenOdd: true),
                                         paint(P.cohere2, 0xFF7759)])
        case .genericModel:
            return BrandArtwork(layers: [
                BrandLayer(path(P.model0), gradient(4, 2, 20, 8, [.init(0x8BA3CA), .init(0x6781AC, at: 1)])),
                BrandLayer(path(P.model1), gradient(3, 8, 11, 22, [.init(0x525765), .init(0x3A3E4A, at: 1)])),
                BrandLayer(path(P.model2), gradient(21, 8, 13, 22, [.init(0x2B2E38), .init(0x1C1C21, at: 1)])),
                BrandLayer(path(P.model3), gradient(9, 8, 15, 16, [.init(0x7A96C4), .init(0x4E6A99, at: 1)]))
            ])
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
