import Foundation
import Instrument

package enum RhythmMode: Int, CaseIterable, Sendable { case usage, platforms, cache, calls }
package enum CompositionMode: Int, CaseIterable, Sendable { case platforms, vendors, tokenTypes }
package enum DetailMode: Int, CaseIterable, Sendable { case summary, monthly, daily }
package enum DetailMetric: Int, CaseIterable, Sendable { case tokens = 0, calls = 2, cost = 1 }
package enum RankMode: Int, CaseIterable, Sendable { case day, week, month }

package struct Portion: Sendable {
    package let label: String, tokens: UInt64, share: Double
    init(_ name: String, _ value: UInt64, _ total: UInt64) {
        label = name
        tokens = value
        share = total > 0 ? Double(value) / Double(total) : 0
    }
}

package struct PlatformPeriod: Sendable {
    package let label: String
    package let parts: [Portion]
}

package struct RhythmPoint: Sendable {
    package let label: String
    package let tokens: UInt64
    package var mean7, meanChange: Double?
    package var platforms: [Portion] = []
    package var read, write, calls: UInt64?
    package var hitRate, tokensPerCall: Double?
}

package struct ModelDetail: Sendable {
    package let period, name, vendor: String
    package let amount: Amount
    package let cost, value: Double
}

package struct UsageRanking: Sendable {
    package struct Entry: Sendable, Identifiable {
        package let rank: Int
        package let period: Period
        package let monthTotal: UInt64?
        package var id: String { period.label }
        package var start: String { LocalDay.string(period.day) }
        package var end: String { LocalDay.string(period.endDay) }
    }
    package let podium, rows: [Entry]
    package let page, pages, count: Int
    package let rankedTokens: UInt64
    package let selected: Entry?
    package let selectedDays: [Period]

    init(_ report: AuditReport, _ mode: RankMode, page: Int, size: Int, selectedID: String?) {
        let ranked = report.ranking(mode.rawValue)
        let months = mode == .month ? AuditReport.group(report.days, 2) : []
        let size = max(1, size)
        let pages = (max(0, ranked.count - 3) + size - 1) / size
        let current = max(0, min(page, pages - 1))
        func entry(_ i: Int) -> Entry {
            let period = ranked[i]
            let total = months.first { $0.label == period.label }?.sum.tokens
            return Entry(rank: i + 1, period: period, monthTotal: total)
        }
        self.page = current
        self.pages = pages
        count = ranked.count
        // Monthly comparisons exclude days beyond the current day of the month.
        rankedTokens = ranked.reduce(0) { $0 + $1.sum.tokens }
        podium = ranked.indices.prefix(3).map(entry)
        rows = ranked.indices.dropFirst(3 + current * size).prefix(size).map(entry)
        let drill = ranked.firstIndex { $0.label == selectedID }.map(entry)
        selected = drill
        if let drill {
            selectedDays = report.days.filter { (drill.period.day...drill.period.endDay).contains($0.day) }
        } else { selectedDays = [] }
    }
}

package extension AuditReport {
    func leaderboard(_ mode: RankMode, page: Int = 0, size: Int = 7, selectedID: String? = nil) -> UsageRanking {
        UsageRanking(self, mode, page: page, size: size, selectedID: selectedID)
    }

    private func platformParts(_ period: Period) -> [Portion] {
        clients.map { client in
            let tokens = period.clients.first { $0.id == client.id }?.sum.tokens ?? 0
            return Portion(platforms[client.id], tokens, period.sum.tokens)
        }
    }

    var migration: [PlatformPeriod] {
        periods.map { PlatformPeriod(label: $0.label, parts: platformParts($0)) }
    }

    func rhythm(_ mode: RhythmMode) -> [RhythmPoint] {
        var running = 0.0, previous: Double?
        return periods.enumerated().map { index, period in
            let amount = period.sum
            var point = RhythmPoint(label: period.label, tokens: amount.tokens)
            switch mode {
            case .usage:
                running += Double(amount.tokens)
                if index >= 7 { running -= Double(periods[index - 7].sum.tokens) }
                if index >= 6 {
                    point.mean7 = running / 7
                    if let previous, previous > 0 { point.meanChange = running / 7 / previous - 1 }
                    previous = point.mean7
                }
            case .platforms: point.platforms = platformParts(period)
            case .cache:
                point.read = amount.usage.cache
                point.write = amount.usage.write
                point.hitRate = amount.hitRate
            case .calls:
                point.calls = amount.calls
                if !period.incompleteCalls && amount.calls > 0 {
                    point.tokensPerCall = Double(amount.tokens) / Double(amount.calls)
                }
            }
            return point
        }
    }

    func details(_ mode: DetailMode, metric: DetailMetric, fx: Double? = nil) -> [ModelDetail] {
        matrix(mode.rawValue, metric.rawValue).map { row in
            let model = catalog[row.id], cost = row.sum.cost * (fx ?? 1)
            return ModelDetail(period: row.label, name: model.name, vendor: model.vendor,
                               amount: row.sum, cost: cost, value: metric == .cost ? cost : row.sum.value(metric.rawValue))
        }
    }

    func composition(_ mode: CompositionMode) -> [Portion] {
        var parts: [(String, UInt64)] = []
        switch mode {
        case .platforms: parts = clients.map { (platforms[$0.id], $0.sum.tokens) }
        case .vendors:
            for row in models {
                let label = catalog[row.id].vendor
                if let i = parts.firstIndex(where: { $0.0 == label }) { parts[i].1 += row.sum.tokens }
                else { parts.append((label, row.sum.tokens)) }
            }
        case .tokenTypes:
            let u = total.usage
            parts = [("input", u.input), ("output", u.output), ("cacheRead", u.cache), ("cacheWrite", u.write)]
        }
        return parts.filter { $0.1 > 0 }.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
            .map { Portion($0.0, $0.1, total.tokens) }
    }
}
