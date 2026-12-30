import Foundation
import Instrument
import WorkbenchCore

// A fixed illustration, independent of the user's price feeds, ingest directories and ledger.
@MainActor enum TourLedger {
    private struct Model {
        let name, client: String
        let tokens, cached, generated: UInt64
        let rates: SIMD3<Double>

        init(_ name: String, _ client: String, _ tokens: UInt64, _ cached: UInt64, _ generated: UInt64,
             _ input: Double, _ read: Double, _ output: Double) {
            self.name = name
            self.client = client
            self.tokens = tokens
            self.cached = cached
            self.generated = generated
            rates = SIMD3(input, read, output)
        }

        func amount(_ from: Double, _ to: Double) -> Amount {
            func span(_ count: UInt64) -> UInt64 {
                UInt64((to * Double(count)).rounded()) - UInt64((from * Double(count)).rounded())
            }
            let cache = span(cached), output = span(generated), input = span(tokens) - cache - output
            var value = Amount()
            value.usage = Usage(input, output, cache, 0)
            let usd = SIMD3(Double(input), Double(cache), Double(output)) * rates / 1e6
            value.usd = SIMD4(usd.x, usd.z, usd.y, 0)
            value.savings = Double(cache) * (rates.x - rates.y) / 1e6
            return value
        }
    }

    // Processed, cached and output tokens. Illustrative USD per million for input, cache reads and output.
    private static let models = [
        Model("gpt-6.3-astra", "codex", 148_440_000_000, 143_795_000_000, 3_000_000_000, 8, 0.4, 40),
        Model("gemini-4-neon", "antigravity-extension", 101_060_000_000, 87_050_000_000, 3_773_000_000, 3, 0.3, 15),
        Model("claude-opus-4.8", "claude", 74_550_000_000, 66_700_000_000, 2_010_000_000, 5, 0.5, 25),
        Model("deepseek-v4-pro", "dsh", 62_550_000_000, 50_901_000_000, 2_040_000_000, 0.66, 0.022, 1.98),
        Model("kimi-k3.1-pro", "opencode", 39_540_000_000, 31_720_000_000, 1_190_000_000, 0.95, 0.19, 4),
        Model("claude-sonnet-4.6", "claude", 21_120_000_000, 18_440_000_000, 540_000_000, 3, 0.3, 15),
        Model("gpt-6.2-sol", "codex", 10_370_000_000, 8_730_000_000, 330_000_000, 2, 0.1, 10),
        Model("gemini-4-hydrogen", "antigravity-cli", 6_570_000_000, 5_300_000_000, 205_000_000, 1.5, 0.15, 9),
        Model("deepseek-v4-flash", "dsh", 4_183_693_306, 3_300_291_000, 165_426_000, 0.22, 0.007, 0.66)
    ]

    static func sample() -> LedgerAnalytics {
        let total = models.reduce(UInt64(0)) { $0 + $1.tokens }
        let daily = dayShares(total)
        let rhythm = [23, 17, 15, 14, 12, 14, 23, 42, 74, 85, 88, 84, 86, 93, 102, 108, 103, 91, 79, 70, 58, 46, 33, 23]
        var rows = [(day: Int, client: String, model: String, hours: [Amount])]()
        var history = [[UInt64]]()
        var accumulated = 0.0
        var tokens: UInt64 = 0
        func calls(_ n: UInt64) -> UInt64 { n * 3_495_386 / total }
        for day in daily.indices {
            let hours = day == daily.count - 1 ? 12 : 24
            let scale = daily[day] / Double(rhythm.prefix(hours).reduce(0, +))
            var counts = [UInt64](repeating: 0, count: 24)
            for model in models {
                var amounts = [Amount](repeating: Amount(), count: 24)
                var start = accumulated
                for h in 0..<hours {
                    let end = start + Double(rhythm[h]) * scale
                    var amount = model.amount(start, end)
                    amount.calls = calls(tokens + amount.tokens) - calls(tokens)
                    tokens += amount.tokens
                    counts[h] += amount.tokens
                    amounts[h] = amount
                    start = end
                }
                rows.append((day, model.client, model.name, amounts))
            }
            accumulated += daily[day]
            history.append(counts)
        }
        let current = history.removeLast()
        let prediction = Scenes.sampleForecast(current, Array(history.suffix(7).reversed()), remainingMillions: 1754)
        let clients = ["codex", "antigravity-extension", "claude", "dsh", "opencode", "antigravity-cli"]
        return LedgerAnalytics(at: Scenes.now, days: daily.count, clients: clients, samples: rows, forecast: prediction)
    }

    // Normalize each period separately so selecting a shorter range uses the same daily history.
    private static func dayShares(_ total: UInt64) -> [Double] {
        let month = 60_462_000_000.0, week = 13_649_000_000.0, today = 1_036_000_000.0
        func distribute(_ days: Range<Int>, _ amount: Double) -> [Double] {
            let profile = days.map { day in
                let d = Double(day)
                let weekday = [0.92, 1.08, 1.0, 0.97, 0.86, 0.55, 0.46][day % 7]
                let season = 1 + 0.17 * sin(d / 12) + 0.11 * cos(d / 3.8)
                return weekday * season * (0.35 + d / 350) * (day % 23 == 8 ? 1.48 : 1)
            }
            let scale = amount / (Double(total) * profile.reduce(0, +))
            return profile.map { $0 * scale }
        }
        return distribute(0..<320, Double(total) - month) + distribute(320..<343, month - week)
            + distribute(343..<349, week - today) + [today / Double(total)]
    }
}
