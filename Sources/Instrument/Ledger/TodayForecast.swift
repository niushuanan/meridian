import Foundation

// One series, shared by the resident and the dashboard. Sum before rounding predictions.
package struct TodayForecast: Sendable, Equatable {
    package struct Bucket: Identifiable, Sendable, Equatable {
        package let start, end: Int
        package var id: Int { start }
        package let actual, predictedRemaining: UInt64
        package let yesterday, weekMean: Double?
        package var total: UInt64 { actual + predictedRemaining }
    }
    package struct Point: Identifiable, Sendable, Equatable {
        package let hour: Double
        package var id: Double { hour }
        package let actual, predicted, lower, upper, yesterday, weekMean: Double?
    }

    package let hourly, segments: [Bucket]
    package let cumulative: [Point]
    package let cutoffHour: Double
    package let todayActual, predictedRemaining, predictedTotal: UInt64
    package let lowerTotal, upperTotal, yesterdayTotal, weekMeanTotal: Double?
    package let weekDays: Int
    package let available: Bool
    package let provisional: Bool

    package init?(actual: UInt64, measured: [UInt64], remaining: [UInt64]?,
                  cutoff: Double, prediction: Forecast.Prediction? = nil) {
        let supplied = prediction?.hours.map { $0.actual ?? 0 } ?? []
        let used = supplied.count == 24 && supplied.reduce(0, +) == actual ? supplied : measured
        guard used.count == 24, used.reduce(0, +) == actual else { return nil }
        let last = used.lastIndex { $0 > 0 }
        let now = min(24, max(0, cutoff))
        let cut = max(now, Double(last ?? 0))
        let known = remaining?.count == 24 && prediction?.reliability?.hourlyAvailable != false
        let left: [UInt64] = (0..<24).map { i in known && i >= Int(cut) ? remaining![i] : 0 }
        let comparisons = prediction?.comparisons
        let yesterday = comparisons?.yesterday?.available == true ? comparisons?.yesterday?.hours : nil
        let week = (comparisons?.week?.days ?? 0) > 0 ? comparisons?.week?.hours : nil
        func sum(_ values: [Double?]?, _ range: Range<Int>) -> Double? {
            guard let values, values.count == 24 else { return nil }
            var result = 0.0
            for i in range {
                guard let value = values[i] else { return nil }
                result += value
            }
            return result
        }
        func buckets(_ size: Int) -> [Bucket] {
            stride(from: 0, to: 24, by: size).map { index in
                let range = index..<(index + size)
                return Bucket(start: index, end: range.upperBound, actual: used[range].reduce(0, +),
                              predictedRemaining: left[range].reduce(0, +), yesterday: sum(yesterday, range),
                              weekMean: sum(week, range))
            }
        }
        cutoffHour = cut
        todayActual = actual
        predictedRemaining = left.reduce(0, +)
        predictedTotal = actual + predictedRemaining
        available = known
        provisional = prediction?.reliability?.provisional ?? (prediction == nil)
        weekDays = comparisons?.week?.days ?? 0
        yesterdayTotal = sum(yesterday, 0..<24)
        weekMeanTotal = sum(week, 0..<24)
        hourly = buckets(1)
        segments = buckets(3)

        let base = Double(actual), total = Double(predictedTotal)
        lowerTotal = known ? prediction?.lower.map { min(total, max(base, $0)) } : nil
        upperTotal = known ? prediction?.upper.map { max(total, $0) } : nil
        let low = lowerTotal, high = upperTotal
        // DSH supplies bounds for the day, not per-hour quantiles. Spread that interval in
        // proportion to remaining work, with both bounds starting at the exact observation.
        var points = [Point]()
        var times = (0...24).map(Double.init)
        if cut != cut.rounded(.down) { times.insert(cut, at: Int(cut) + 1) }
        for hour in times {
            let n = Int(hour)
            func reference(_ values: [Double?]?) -> Double? {
                guard let completed = sum(values, 0..<n) else { return nil }
                if hour == Double(n) { return completed }
                guard let next = values?[n] else { return nil }
                return completed + next * (hour - Double(n))
            }
            let projected = known && hour >= cut
            let extra = Double(left.prefix(n).reduce(0, +))
            let fraction = total > base ? extra / (total - base) : (hour - cut) / max(1, 24 - cut)
            points.append(Point(hour: hour,
                                actual: hour == cut ? base : hour < cut ? Double(used.prefix(n).reduce(0, +)) : nil,
                                predicted: projected ? base + extra : nil,
                                lower: projected ? low.map { base + ($0 - base) * fraction } : nil,
                                upper: projected ? high.map { base + ($0 - base) * fraction } : nil,
                                yesterday: reference(yesterday), weekMean: reference(week)))
        }
        cumulative = points
    }
}

package extension Forecast {
    var observationHour: Double { cutoffHour ?? Double((generatedAt / 1000 + 28800) % 86400) / 3600 }

    func today(_ client: String = "all") -> TodayForecast? {
        guard let value = prediction(client) else { return nil }
        let hour = observationHour
        return TodayForecast(actual: value.actual, measured: [], remaining: value.roundedRemaining,
                             cutoff: hour, prediction: value)
    }
}
