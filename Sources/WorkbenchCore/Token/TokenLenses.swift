import Foundation
import Instrument

package enum GrowthMetric: Int, CaseIterable, Sendable { case tokens, cost, calls, output }
package enum HeatMetric: Int, CaseIterable, Sendable { case tokens, cost }
package enum Metric: Int, CaseIterable, Sendable {
    case total, fresh, cache, calls, cost

    fileprivate func additive(_ amount: Amount, fx: Double?) -> Double {
        switch self {
        case .total: Double(amount.tokens)
        case .fresh: Double(amount.fresh)
        case .cache: Double(amount.usage.cache)
        case .calls: Double(amount.calls)
        case .cost: amount.cost * (fx ?? 1)
        }
    }
}

package struct WindowCumulative: Sendable {
    package struct Point: Identifiable, Sendable {
        package let id: Int
        package let label: String
        package let delta, cumulative: Double
        package let prior: Double?
    }
    package let points: [Point]
    package let total, priorTotal, dailyAverage: Double
    package var hasPrior: Bool { priorTotal > 0 }
}

package struct Concentration: Sendable {
    package struct Item: Sendable {
        package let name: String, tokens: UInt64, share, cumulative: Double
    }
    package let items: [Item]
    package var crossing80: Int? { items.firstIndex { $0.cumulative >= 0.8 }.map { $0 + 1 } }
    package var topFifthCount: Int { (items.count + 4) / 5 }
    package var topFifthShare: Double { share(ofTop: topFifthCount) }
    package func share(ofTop n: Int) -> Double { items.prefix(max(n, 0)).last?.cumulative ?? 0 }
}

package struct CostStructure: Sendable {
    package let label: String
    package let input, output, cacheRead, cacheWrite, billed, saved: Double
    package let unallocatedTokens: UInt64
    init(_ label: String, _ amount: Amount, fx: Double?) {
        self.label = label
        let rate = fx ?? 1, parts = amount.costComponents * rate
        input = parts.x; output = parts.y; cacheRead = parts.z; cacheWrite = parts.w
        billed = amount.cost * rate
        saved = amount.savings * rate
        unallocatedTokens = amount.unallocatedTokens
    }
}

package struct GrowthSeries: Sendable {
    package struct Point: Sendable {
        package let day: Int, label: String, value: Double
    }
    package let history: [Point]
    package let forecast: [GrowthForecast.Day]
}

package struct ActivityCell: Identifiable, Sendable {
    package let id: Int, label: String, level: Int
    package let value: Double, tokens, calls: UInt64
}

package struct HeatScale: Sendable {
    private let thresholds: [Double]
    package init(_ values: [Double]) {
        let active = values.filter { $0 > 0 }.sorted()
        thresholds = active.isEmpty ? [] : [30, 65, 95].map { active[active.count * $0 / 100] }
    }
    package func level(_ value: Double) -> Int {
        guard value > 0 else { return 0 }
        return 1 + (thresholds.firstIndex { value < $0 } ?? thresholds.count)
    }
}

package struct ModelEfficiency: Sendable {
    package let name: String, calls: UInt64, tokensPerCall: Double, hitRate: Double?, cost: Double
}

package struct ModelLife: Sendable {
    package let name, first, last, peak: String
    package let peakTokens: UInt64, activeDays: Int
}

package extension AuditReport {
    func windowCumulative(metric: Int, fx: Double?, grain: Int, includePrior: Bool) -> WindowCumulative {
        let lens = Metric(rawValue: metric) ?? .total
        let series = grain == 0 ? days : periods
        let previous = journey.dropLast(days.count).suffix(days.count)
        var prior = [Double]()
        if includePrior && grain == 0 && previous.count == days.count {
            var amount = Amount()
            for day in previous {
                amount += day.sum
                prior.append(lens.additive(amount, fx: fx))
            }
            if prior.last == 0 { prior.removeAll() }
        }
        // Use the KPI settlement for the endpoint, including grouped fractional costs.
        let balance = lens.additive(total, fx: fx)
        var sum = Amount()
        let points = series.enumerated().map { i, period in
            sum += period.sum
            return WindowCumulative.Point(id: i, label: period.label, delta: lens.additive(period.sum, fx: fx),
                cumulative: i == series.count - 1 ? balance : lens.additive(sum, fx: fx),
                prior: prior.isEmpty ? nil : prior[i])
        }
        return WindowCumulative(points: points, total: balance, priorTotal: prior.last ?? 0,
                                dailyAverage: balance / Double(max(1, days.count)))
    }

    var pareto: Concentration {
        guard total.tokens > 0 else { return Concentration(items: []) }
        var sum: UInt64 = 0
        return Concentration(items: models.filter { $0.sum.tokens > 0 }.map { row in
            sum += row.sum.tokens
            return Concentration.Item(name: catalog[row.id].name, tokens: row.sum.tokens,
                                      share: Double(row.sum.tokens) / Double(total.tokens),
                                      cumulative: Double(sum) / Double(total.tokens))
        })
    }

    func costs(fx: Double? = nil) -> (total: CostStructure, periods: [CostStructure]) {
        (CostStructure("合计", total, fx: fx), periods.map { CostStructure($0.label, $0.sum, fx: fx) })
    }

    // Zooming to a shorter range does not reset the lifetime running balance.
    func cumulative(_ metric: GrowthMetric, fx: Double? = nil, allHistory: Bool = false, thirtyDays: Bool = false) -> GrowthSeries {
        let scale = metric == .cost ? fx ?? 1 : 1
        var running = allHistory ? 0.0 : journey.dropLast(days.count).reduce(0.0) { $0 + $1.sum.value(metric.rawValue) }
        let series = allHistory ? journey : periods
        let points = series.map { period in
            running += period.sum.value(metric.rawValue)
            return GrowthSeries.Point(day: period.endDay, label: period.label, value: running * scale)
        }
        let band = GrowthForecast.build(journey, metric: metric.rawValue, days: thirtyDays ? 30 : nil).map {
            GrowthForecast.Day(date: $0.date, value: $0.value * scale, low: $0.low * scale, high: $0.high * scale)
        }
        return GrowthSeries(history: points, forecast: band)
    }

    func heatmap(_ metric: HeatMetric, fx: Double? = nil, recentDays: Int? = nil) -> [ActivityCell] {
        let series = recentDays.map { journey.suffix($0) } ?? days[...]
        let values = series.map { $0.sum.value(metric.rawValue) * (metric == .cost ? fx ?? 1 : 1) }
        let scale = HeatScale(values)
        return zip(series, values).map { day, value in
            ActivityCell(id: day.day, label: day.label, level: scale.level(value),
                         value: value, tokens: day.sum.tokens, calls: day.sum.calls)
        }
    }

    func efficiency(fx: Double? = nil) -> [ModelEfficiency] {
        models.compactMap { row in
            guard row.sum.calls > 0 else { return nil }
            return ModelEfficiency(name: catalog[row.id].name, calls: row.sum.calls,
                                   tokensPerCall: Double(row.sum.tokens) / Double(row.sum.calls),
                                   hitRate: row.sum.hitRate, cost: row.sum.cost * (fx ?? 1))
        }
    }

    var lifecycle: [ModelLife] {
        struct Life {
            var first = "", last = "", peak = ""
            var peakTokens: UInt64 = 0, active = 0
        }
        var values = Array(repeating: Life(), count: catalog.count)
        for day in days {
            for row in day.models where row.sum.tokens > 0 {
                let i = row.id
                if values[i].active == 0 { values[i].first = day.label }
                values[i].last = day.label
                values[i].active += 1
                if row.sum.tokens > values[i].peakTokens {
                    values[i].peak = day.label
                    values[i].peakTokens = row.sum.tokens
                }
            }
        }
        return models.compactMap { row in
            let life = values[row.id]
            guard life.active > 0 else { return nil }
            return ModelLife(name: catalog[row.id].name, first: life.first, last: life.last,
                             peak: life.peak, peakTokens: life.peakTokens, activeDays: life.active)
        }
    }
}
