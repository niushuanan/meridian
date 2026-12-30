import Foundation
import Instrument

// Rates in USD per million. A missing rate is distinct from a free tier.
package struct Rate: Codable, Sendable {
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
    private var catalog: PriceCatalog?
    private var rates = [String: Rate]()

    init(rows: [Rate] = []) { include(rows) }

    private mutating func include(_ rows: some Sequence<Rate>) {
        for row in rows where row.status != "unmatched" && row.input != nil && row.output != nil {
            if rates[row.model] == nil { rates[row.model] = row }
        }
    }

    // Exact routes precede bare names, even when an exact price is in a fallback file.
    private func candidates(_ name: String) -> [String] {
        var keys = [name]
        let model = name.split(separator: "/").last.map(String.init) ?? name
        if name != model { keys.append(model) }
        if let suffix = model.range(of: "-tiered-") { keys.append(String(model[..<suffix.lowerBound])) }
        return keys
    }

    func prepare(_ names: [String]) {
        guard let catalog else { return }
        var missing = [String]()
        for name in names where rates[name] == nil {
            missing.append(contentsOf: candidates(name).prefix { rates[$0] == nil })
        }
        catalog.resolve(missing)
    }

    func find(_ name: String) -> Rate? {
        if let exact = rates[name] { return exact }
        let keys = candidates(name)
        let unresolved = keys.prefix { rates[$0] == nil }
        if let match = catalog?.resolve(Array(unresolved)) { return match }
        return keys.dropFirst(unresolved.count).first.flatMap { rates[$0] }
    }

    struct Sources {
        let primary, fallback: [URL]
        let primaryStamps: [FileStamp?]
    }

    static func files(_ base: URL, includeDSH: Bool = true) -> Sources {
        let folder = base.appending(path: ".dsh/token-overview")
        let cache = base.appending(path: ".config/tokscale/cache")
        let primary: [URL] = includeDSH ? [base.appending(path: ".codex/tokscale-token-report/official-pricing-cache.json"),
                       folder.appending(path: "active.json"),
                       ActiveSlot.read(folder)?.directory(folder).appending(path: "runtime.json")].compactMap { $0 } : []
        let fallback = [cache.appending(path: "pricing-litellm.json"), cache.appending(path: "pricing-models-dev.json")]
        return Sources(primary: primary, fallback: fallback, primaryStamps: primary.map(FileStamp.init))
    }

    static func read(_ base: URL, sources: Sources? = nil) -> Self {
        let files = sources ?? Self.files(base)
        let folder = base.ledgerCache
        let disk = LedgerCache<[String: Rate]>(folder.appending(path: "primary.json"), inputs: files.primaryStamps)
        var table = Self()
        table.catalog = PriceCatalog(files.fallback, at: folder.appending(path: "rates.json"))
        guard !files.primary.isEmpty else { return table }
        if let saved = disk.read() {
            table.rates = saved
            return table
        }
        var complete = true
        for url in files.primary where url.exists {
            do {
                switch url.lastPathComponent {
                case "official-pricing-cache.json":
                    let cache = try url.decode(Official.self)
                    for name in cache.sources.keys.sorted() {
                        table.include(cache.sources[name]!.rows.values)
                    }
                case "runtime.json":
                    table.include(try url.decode(Runtime.self).pricingRows)
                default: break
                }
            } catch {
                complete = false
                NSLog("Pricing · %@ · %@", url.lastPathComponent, error.localizedDescription)
            }
        }
        if complete && !table.rates.isEmpty { disk.save(table.rates) }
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
