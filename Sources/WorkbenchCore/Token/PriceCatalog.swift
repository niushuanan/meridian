import Foundation
import Instrument
import Synchronization

// Sent with a snapshot, but stores only the keys actually requested, including known misses.
final class PriceCatalog: Sendable {
    private let files: [URL]
    private let location: URL
    private let results = Mutex<[String: Rate?]>([:])

    init(_ files: [URL], at location: URL) {
        self.files = files
        self.location = location
    }

    @discardableResult
    func resolve(_ names: [String]) -> Rate? {
        guard !names.isEmpty else { return nil }
        return results.withLock { cache in
            var wanted = [String: Bool]()
            for name in names where !name.isEmpty && cache[name] == nil { wanted[name] = true }
            if !wanted.isEmpty { resolve(wanted, into: &cache) }
            for name in names {
                if let match = cache[name] ?? nil { return match }
            }
            return nil
        }
    }

    private func resolve(_ names: [String: Bool], into cache: inout [String: Rate?]) {
        let disk = LedgerCache<[String: Rate?]>(location, inputs: files.map(FileStamp.init))
        var saved = disk.read() ?? [:]
        var wanted = names
        for name in names.keys {
            if let match = saved[name] {
                cache.updateValue(match, forKey: name)
                wanted.removeValue(forKey: name)
            }
        }
        guard !wanted.isEmpty else { return }
        var complete = true
        for file in files where !wanted.isEmpty && file.exists {
            do {
                let data = try Data(contentsOf: file, options: .alwaysMapped)
                let matches = try JSONDecoder().decode(Selection.self, from: data,
                    configuration: (wanted, "Tokscale · " + file.lastPathComponent)).matches
                for (key, entry) in matches {
                    cache[key] = entry.rate
                    wanted.removeValue(forKey: key)
                }
            } catch {
                complete = false
                NSLog("Pricing · %@ · %@", file.lastPathComponent, error.localizedDescription)
            }
        }
        for name in wanted.keys { cache.updateValue(nil, forKey: name) }
        if complete {
            // Older snapshots may still hold rates from before a catalog replacement.
            for name in names.keys { saved[name] = cache[name] }
            disk.save(saved)
        }
    }

    private struct Entry: Decodable {
        let input_cost_per_token, output_cost_per_token: Double?
        let cache_read_input_token_cost, cache_creation_input_token_cost: Double?
    }

    private struct Selection: DecodableWithConfiguration {
        typealias DecodingConfiguration = (names: [String: Bool], source: String)
        private enum Keys: CodingKey { case data }
        private static let providers = ["gemini", "google", "vertex_ai", "openai", "anthropic", "deepseek", "zai", "moonshotai"]
        var matches = [String: (rank: Int, rate: Rate)]()

        init(from decoder: Decoder, configuration: DecodingConfiguration) throws {
            let root = try decoder.container(keyedBy: Keys.self)
            let rows = try root.nestedContainer(keyedBy: HourKey.self, forKey: .data)
            for field in rows.allKeys {
                let key = field.stringValue
                let parts = key.split(separator: "/")
                guard let last = parts.last else { continue }
                let name = String(last)
                let exact = configuration.names[key] != nil
                let alias = configuration.names[name] != nil
                guard exact || alias else { continue }
                let row = try rows.decode(Entry.self, forKey: field)
                guard let input = row.input_cost_per_token, let output = row.output_cost_per_token else { continue }
                let rate = Rate(model: name, input: input * 1e6, cacheRead: row.cache_read_input_token_cost.map { $0 * 1e6 },
                                cacheWrite: row.cache_creation_input_token_cost.map { $0 * 1e6 }, output: output * 1e6,
                                source: configuration.source, status: "matched", matchedKey: key)
                if exact { matches[key] = (-1, rate) }
                guard alias && key != name else { continue }
                let rank = Self.providers.firstIndex(of: String(parts[0])) ?? (10 + parts.count)
                if let old = matches[name], (old.rank, old.rate.matchedKey ?? "") <= (rank, key) { continue }
                matches[name] = (rank, rate)
            }
        }
    }
}
