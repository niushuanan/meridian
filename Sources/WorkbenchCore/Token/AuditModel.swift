import Foundation

package struct AuditModel: Sendable {
    let group: Int
    package let client: Int
    package let name, modelID, vendor, provider: String
    package let rate: Rate?
    private let searchable: String

    init(group: Int, client: Int, platform: String, name: String, modelID: String, provider: String, rate: Rate?) {
        self.group = group
        self.client = client
        self.name = name
        self.modelID = modelID
        self.provider = provider
        self.rate = rate
        vendor = Self.vendor(name, provider: provider.lowercased())
        searchable = [name, modelID, vendor, provider, platform].joined(separator: " ").lowercased()
    }

    static func normalize(_ raw: String, platform: String) -> String {
        if platform == "antigravity-extension" {
            if raw == "1535" || raw == "1532" { return "gemini-4-neon" }
            if raw == "1530" { return "gemini-4-hydrogen-tiered-high" }
        }
        var model = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let slash = model.firstIndex(of: "/"),
           ["openai", "anthropic", "deepseek", "moonshotai", "moonshotai_cn", "zai", "zhipu", "google",
            "xai", "qwen", "minimax", "nvidia", "tencent", "hunyuan", "stepfun", "xiaomi", "meta",
            "mistral", "mistralai", "bytedance", "baidu", "microsoft", "amazon", "cohere",
            "arcee", "arcee-ai"].contains(String(model[..<slash])) {
            model = String(model[model.index(after: slash)...])
        }
        return model.replacingOccurrences(of: #"[\s_]+"#, with: "-", options: .regularExpression)
    }

    static func terms(_ query: String) -> [String] {
        guard !query.isEmpty else { return [] }
        let key = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^astra-?(\d+(?:\.\d+)?)$"#, with: "$1-astra", options: .regularExpression)
        return key.split { $0.isWhitespace || $0 == "/" || $0 == "-" || $0 == "_" }.map(String.init)
    }

    func matches(_ terms: [String]) -> Bool { terms.allSatisfy(searchable.contains) }
    package func matches(_ query: String) -> Bool { matches(Self.terms(query)) }

    // Same precedence as token-overview. A reseller does not override a known model family.
    private static let vendors = [
        ("DeepSeek", "deepseek", "deepseek"),
        ("月之暗面 Moonshot", #"kimi|^k[23](?:$|[-.\[])|moonshot"#, "moonshot|kimi"),
        ("智谱 AI", #"(?:^|[/.-])glm(?:$|[/.-]|\d)|chatglm|zhipu|qingyan|清言"#, "zhipu|zai|qingyan|智谱"),
        ("阿里巴巴 Qwen", #"qwen|(?:^|[/.-])qwq(?:$|[/.-]|\d)"#, "qwen|bailian|dashscope|alibaba"),
        ("MiniMax", #"minimax|(?:^|[/.-])abab(?:$|[/.-]|\d)"#, "minimax"),
        ("阶跃星辰", #"(?:^|[/.-])step(?:$|[/.-]|\d)|stepfun"#, "stepfun"),
        ("xAI", "grok|^xai(?:$|[/.-])", "xai"),
        ("Anthropic", "claude", "anthropic"),
        ("Google", "gemini|gemma", "google|gemini"),
        ("小米 MiMo", #"(?:^|[/.-])mimo(?:$|[/.-]|\d)"#, "xiaomi|mimo"),
        ("NVIDIA", "nemotron|nvidia", "nvidia"),
        ("Meta", "llama", "meta"),
        ("Mistral AI", "mistral|codestral|ministral|pixtral|devstral", "mistral"),
        ("Arcee AI", #"(?:^|[/.-])trinity(?:$|[/.-]|\d)|arcee"#, "arcee"),
        ("OpenAI", #"(?:^|[/.-])gpt(?:$|[/.-]|\d)|^(?:codex|o[134])(?:$|[/.-]|\d)"#, "openai"),
        ("腾讯混元", #"hunyuan|(?:^|[/.-])hy\d(?:$|[/.-]|\d)"#, "tencent|hunyuan"),
        ("字节跳动", "doubao", "bytedance|volcengine|doubao"),
        ("百度", "ernie|wenxin", "baidu|qianfan|ernie|wenxin"),
        ("Microsoft", #"(?:^|[/.-])phi(?:$|[/.-]|\d)"#, "azure|microsoft"),
        ("Amazon", #"(?:^|[/.-])nova(?:$|[/.-]|\d)"#, "amazon|bedrock|aws"),
        ("Cohere", "(?:^|[/.-])command(?:$|[/.-])", "cohere")
    ]
    private static func vendor(_ model: String, provider: String) -> String {
        if ["", "other", "unknown", "<synthetic>", "auto"].contains(model) { return "其他厂商" }
        if let family = vendors.first(where: { model.matchesPattern($0.1) }) { return family.0 }
        if provider.contains("openai") { return "OpenAI" }
        return vendors.first { !$0.2.isEmpty && provider.matchesPattern($0.2) }?.0 ?? "其他厂商"
    }
}
