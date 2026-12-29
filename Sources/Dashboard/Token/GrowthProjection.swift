import WorkbenchCore

// Growth is always daily and covers the full ledger. Only completed days enter the fit.
struct GrowthProjection: Sendable {
    struct Key: Equatable, Sendable {
        let revision: Int
        let metric: GrowthMetric
    }
    struct Point: Sendable {
        let day: Int
        let value: Double
    }
    struct Bound: Sendable {
        let day: Int
        let value, low, high: Double
    }

    struct Baseline: Sendable {
        let key: Key
        let closed: [Point]
        let day: Int
        let fit: GrowthForecast.Fit?

        init(_ history: [Period], key: Key) {
            self.key = key
            day = history.last!.day
            let metric = key.metric.rawValue
            var total = 0.0
            closed = history.dropLast().map { day in
                total += day.sum.value(metric)
                return Point(day: day.day, value: total)
            }
            fit = GrowthForecast.fit(history.dropLast(), through: day, metric: metric, days: 30)
        }

        func project(today amount: Double) -> GrowthProjection {
            let current = Point(day: day, value: (closed.last?.value ?? 0) + amount)
            let forecast = fit?.project(today: amount) ?? []
            let join = Bound(day: day, value: current.value, low: current.value, high: current.value)
            let band = [join] + forecast.enumerated().map { index, item in
                Bound(day: day + index + 1, value: item.value, low: item.low, high: item.high)
            }
            return GrowthProjection(baseline: self, observed: amount, current: current, forecast: forecast, band: band)
        }
    }

    let baseline: Baseline
    let observed: Double
    let current: Point
    let forecast: [GrowthForecast.Day]
    let band: [Bound]

    // A live point at the end must not copy the entire historical buffer.
    var history: LazyMapCollection<Range<Int>, Point> {
        let closed = baseline.closed
        return (0..<(closed.count + 1)).lazy.map { $0 == closed.count ? current : closed[$0] }
    }
}
