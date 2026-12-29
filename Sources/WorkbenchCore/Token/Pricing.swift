import Foundation
import Instrument

// Rates in USD per million. A missing rate is distinct from a free tier.
package struct Rate: Decodable, Sendable {
    package let model:String
    package let input, cacheRead, cacheWrite, output:Double?
    package let source:String
    let status:String?
    var matchedKey: String? = nil
    package var official:Bool { !source.lowercased().contains("tokscale") && !source.lowercased().contains("litellm") }
}

struct Pricing: Sendable {
    private struct Official: Decodable {
        struct Provider: Decodable { let rows: [String: Rate] }
        let sources: [String: Provider]
    }
    private struct Runtime: Decodable { let pricingRows: [Rate] }
    private struct Catalog: Decodable {
        struct Entry: Decodable {
            let input_cost_per_token, output_cost_per_token: Double?
            let cache_read_input_token_cost, cache_creation_input_token_cost: Double?
        }
        let data: [String: Entry]
    }
    private var rates = [String: Rate]()

    init(rows: [Rate] = []) { include(rows) }

    private mutating func include(_ rows: [Rate]) {
        for row in rows where row.status != "unmatched" && row.input != nil && row.output != nil {
            if rates[row.model] == nil { rates[row.model] = row }
        }
    }

    func find(_ name: String) -> Rate? {
        if let match = rates[name] { return match }
        let model = name.split(separator: "/").last.map(String.init) ?? name
        if let match = rates[model] { return match }
        // Antigravity's tier suffix selects a model variant, absent from both local price indexes.
        if let suffix = model.range(of: "-tiered-") { return rates[String(model[..<suffix.lowerBound])] }
        return nil
    }

    private mutating func include(_ catalog: Catalog, source: String) {
        // Prefer a first-party route to a reseller when several providers list the same bare model.
        var aliases = [String: (rank: Int, rate: Rate)]()
        for (key, item) in catalog.data {
            guard let input = item.input_cost_per_token, let output = item.output_cost_per_token else { continue }
            let pieces = key.split(separator: "/")
            guard let name = pieces.last.map(String.init) else { continue }
            let rate = Rate(model: name, input: input * 1e6, cacheRead: item.cache_read_input_token_cost.map { $0 * 1e6 },
                            cacheWrite: item.cache_creation_input_token_cost.map { $0 * 1e6 }, output: output * 1e6,
                            source: source, status: "matched", matchedKey: key)
            if rates[key] == nil { rates[key] = rate }
            guard rates[name] == nil else { continue }
            let rank = ["gemini", "google", "vertex_ai", "openai", "anthropic", "deepseek", "zai", "moonshotai"]
                .firstIndex(of: String(pieces[0])) ?? (10 + pieces.count)
            if let old = aliases[name], (old.rank, old.rate.matchedKey ?? "") <= (rank, key) { continue }
            aliases[name] = (rank, rate)
        }
        for (name, match) in aliases where rates[name] == nil { rates[name] = match.rate }
    }

    static func files(_ base: URL) -> [URL] {
        let folder = base.appending(path: ".dsh/token-overview")
        let cache = base.appending(path: ".config/tokscale/cache")
        return [base.appending(path: ".codex/tokscale-token-report/official-pricing-cache.json"),
                folder.appending(path: "active.json"),
                ActiveSlot.read(folder)?.directory(folder).appending(path: "runtime.json"),
                cache.appending(path: "pricing-litellm.json"),
                cache.appending(path: "pricing-models-dev.json")].compactMap { $0 }
    }

    static func read(_ base: URL) -> Self {
        var table = Self()
        for url in files(base) where url.exists {
            do {
                switch url.lastPathComponent {
                case "official-pricing-cache.json":
                    let cache = try url.decode(Official.self)
                    for name in cache.sources.keys.sorted() {
                        table.include(Array(cache.sources[name]!.rows.values))
                    }
                case "runtime.json":
                    table.include(try url.decode(Runtime.self).pricingRows)
                case "pricing-litellm.json", "pricing-models-dev.json":
                    try table.include(url.decode(Catalog.self), source: "Tokscale · " + url.lastPathComponent)
                default: break
                }
            } catch { NSLog("Pricing · %@ · %@", url.lastPathComponent, error.localizedDescription) }
        }
        return table
    }
}

package struct Amount:Sendable {
    package var usage = Usage()
    package var calls:UInt64 = 0, missing:UInt64 = 0, partial:UInt64 = 0
    // input, output, cache read, cache write
    package var usd = SIMD4<Double>.zero
    private var historical = Decimal.zero
    // Component estimates use the price table. The original settlement remains authoritative.
    private var historicalComponents = SIMD4<Double>.zero
    package var costComponents: SIMD4<Double> { historicalComponents + usd }
    package private(set) var unallocatedTokens: UInt64 = 0
    package var hitRate: Double? {
        let input = usage.input + usage.cache + usage.write
        return input == 0 ? nil : Double(usage.cache) / Double(input)
    }
    package var savings = 0.0
    package var exactCost: Decimal { historical + Decimal(usd.sum()) }
    package var cost: Double { usd.sum() + NSDecimalNumber(decimal: historical).doubleValue }
    package var tokens:UInt64 { usage.processed }
    package var fresh:UInt64 { usage.input+usage.output }
    package var ratio:Double { tokens == 0 ? 0 : Double(usage.cache+usage.write)/Double(tokens) }
    package var average:UInt64 { calls == 0 ? 0 : tokens/calls }
    package func value(_ metric:Int) -> Double {
        switch metric {
        case 1: cost
        case 2: Double(calls)
        case 3: Double(usage.output)
        default: Double(tokens)
        }
    }
    package init() {}
    init(_ u:Usage,_ count:UInt64,_ recorded:Decimal,_ rate:Rate?) {
        usage = u; calls = count
        if recorded > 0 { historical = recorded }
        if let input = rate?.input, let read = rate?.cacheRead {
            savings = Double(u.cache) * (input - read) / 1e6
        }
        guard let r = rate, let input = r.input, let output = r.output,
              u.cache == 0 || r.cacheRead != nil, u.write == 0 || r.cacheWrite != nil else {
            if recorded == 0 { missing = u.processed }
            unallocatedTokens = u.processed
            return
        }
        let components = SIMD4(Double(u.input)*input, Double(u.output)*output,
                               Double(u.cache)*(r.cacheRead ?? 0), Double(u.write)*(r.cacheWrite ?? 0))/1e6
        if recorded > 0 { historicalComponents = components } else { usd = components }
    }
    package static func +=(a:inout Self,b:Self) {
        a.usage.input += b.usage.input; a.usage.output += b.usage.output
        a.usage.cache += b.usage.cache; a.usage.write += b.usage.write
        a.usage.reasoning += b.usage.reasoning
        a.calls += b.calls; a.usd += b.usd; a.savings += b.savings
        a.historicalComponents += b.historicalComponents; a.unallocatedTokens += b.unallocatedTokens
        a.historical += b.historical; a.missing += b.missing; a.partial += b.partial
    }
}
