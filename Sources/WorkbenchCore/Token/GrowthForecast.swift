import Foundation
import Instrument

// DSH's calendar-month forecast fits six candidates to completed Shanghai days.
// A fold only contributes once its entire observation window has closed.
package enum GrowthForecast {
    package struct Day: Sendable {
        package let date: String
        package let value, low, high: Double
    }

    private struct Sample {
        let day: Int
        let value: Double?
    }
    private struct Fold {
        let end: Int
        let scale: Double
        let truth, prediction, loss: [Double]
    }

    private static func mean(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }
    private static func quantile(_ values: [Double], _ p: Double) -> Double {
        values.isEmpty ? 0 : values.sorted()[Int(Double(values.count - 1) * p)]
    }
    private static func cumulative(_ values: [Double]) -> [Double] {
        var amount = 0.0
        return values.map { amount += $0; return amount }
    }

    // Only the closing balance and the unused part of today's estimate move during the day.
    package struct Fit: Sendable {
        fileprivate struct Step: Sendable {
            let date: String
            let increment, down, up: Double
        }
        fileprivate let closed, estimate: Double
        fileprivate let steps: [Step]

        package func project(today: Double) -> [Day] {
            let observed = closed + today
            var low = observed, high = observed, future = max(0, estimate - today)
            return steps.map { step in
                future += step.increment
                let center = observed + future
                low = min(center, max(low, center + step.down))
                high = max(high, center + step.up)
                return Day(date: step.date, value: center, low: low, high: high)
            }
        }
    }

    static func build(_ history: [Period], metric: Int, days: Int? = nil) -> [Day] {
        guard let today = history.last else { return [] }
        return fit(history.dropLast(), through: today.day, metric: metric, days: days)?
            .project(today: today.sum.value(metric)) ?? []
    }

    package static func fit(_ completed: ArraySlice<Period>, through day: Int, metric: Int, days: Int? = nil) -> Fit? {
        guard let first = completed.firstIndex(where: { $0.sum.value(metric) > 0 }) else { return nil }
        let rows = completed[first...].map { Sample(day: $0.day, value: $0.estimated ? nil : $0.sum.value(metric)) }
        guard rows.contains(where: { ($0.value ?? 0) > 0 }) else { return nil }
        let n = rows.count
        var folds = [Fold]()
        for cut in stride(from: max(21, n - 147), through: n - 7, by: 7) {
            let length = min(31, n - cut)
            let actual = rows[cut..<(cut + length)].compactMap(\.value)
            guard actual.count == length else { continue }
            let train = Array(rows.prefix(cut))
            let scale = mean(train.suffix(28).compactMap(\.value))
            guard scale > 0 else { continue }
            let forecasts = candidates(train, length)
            let truth = cumulative(actual)
            let estimate = cumulative(blend(forecasts, weights(folds, cut)))
            var checkpoints = [7]
            if length >= 14 { checkpoints.append(14) }
            if checkpoints.last != length { checkpoints.append(length) }
            let loss = forecasts.map { series in
                let totals = cumulative(series)
                return mean(checkpoints.map { i in
                    abs(totals[i-1] - truth[i-1]) / max(scale * Double(i), truth[i-1])
                })
            }
            folds.append(Fold(end: cut + length, scale: scale, truth: truth, prediction: estimate, loss: loss))
        }
        let length = days ?? LocalDay.monthSpan(day)
        let forecast = blend(candidates(rows, length + 1), weights(folds, n))
        let closed = completed.reduce(0.0) { $0 + $1.sum.value(metric) }
        let scale = max(mean(rows.suffix(28).compactMap(\.value)), mean(rows.suffix(84).compactMap(\.value)))
        let steps = (0..<length).map { i -> Fit.Step in
            let errors = folds.compactMap { fold -> Double? in
                guard fold.truth.count > i else { return nil }
                return (fold.truth[i] - fold.prediction[i]) / fold.scale * scale
            }
            let days = Double(i + 1)
            let fallback = scale * (0.8 * sqrt(days) + 0.2 * days)
            let down = errors.count >= 5 ? min(0, quantile(errors, 0.1)) : -fallback
            let up = errors.count >= 5 ? max(0, quantile(errors, 0.9)) : fallback
            return Fit.Step(date: LocalDay.string(day + i + 1), increment: forecast[i + 1], down: down, up: up)
        }
        return Fit(closed: closed, estimate: forecast[0], steps: steps)
    }

    private static func weights(_ folds: [Fold], _ origin: Int) -> [Double] {
        let settled = folds.filter { $0.end <= origin }
        guard !settled.isEmpty else { return Array(repeating: 1.0 / 6.0, count: 6) }
        let scores = (0..<6).map { model -> Double in
            var error = 0.0, mass = 0.0
            for fold in settled {
                let weight = exp2(-Double(origin - fold.end) / 42)
                error += weight * fold.loss[model]
                mass += weight
            }
            let scale = 0.04 + error / mass
            return 1 / (scale * scale)
        }
        let sum = scores.reduce(0, +)
        return scores.map { $0 / sum }
    }

    private static func blend(_ series: [[Double]], _ weights: [Double]) -> [Double] {
        series[0].indices.map { i in series.indices.reduce(0.0) { $0 + series[$1][i] * weights[$1] } }
    }

    private static func candidates(_ rows: [Sample], _ length: Int) -> [[Double]] {
        let future = (1...length).map { (rows.last!.day + $0) % 7 }
        func seasonal(_ window: Int, adjust: Bool = false) -> [Double] {
            let recent = rows.suffix(window)
            let level = mean(recent.compactMap(\.value))
            let profile = (0..<7).map { d -> Double in
                let days = recent.filter { $0.day % 7 == d }.compactMap(\.value)
                let value = days.isEmpty ? level : mean(days)
                guard adjust else { return value }
                let support = Double(days.count) / (Double(days.count) + 0.5)
                return level > 0 ? max(0.05, 1 + (value / level - 1) * support) : 1
            }
            return adjust ? profile : future.map { profile[$0] }
        }
        let factors = seasonal(56, adjust: true)
        func trend(_ fit: (Double, Double), damping: Double) -> [Double] {
            var distance = 0.0
            return future.enumerated().map { index, day in
                distance += pow(damping, Double(index + 1))
                return max(0, fit.0 + fit.1 * distance) * factors[day]
            }
        }
        let valid = rows.suffix(84).filter { $0.value != nil }
        var level = mean(valid.prefix(7).compactMap(\.value)), slope = 0.0
        for row in valid {
            let previous = level
            level = 0.3 * row.value! / factors[row.day % 7] + 0.7 * (level + 0.94 * slope)
            slope = 0.08 * (level - previous) + 0.92 * 0.94 * slope
        }
        let weekly = seasonal(14)
        return [weekly, seasonal(42), trend(line(rows, factors, 28), damping: 0.985),
                trend(line(rows, factors, 56), damping: 0.96), trend((level, slope), damping: 0.94),
                neighbors(rows, length) ?? weekly]
    }

    private static func line(_ rows: [Sample], _ factors: [Double], _ window: Int) -> (Double, Double) {
        let points = rows.suffix(window).compactMap { row -> (x: Double, y: Double)? in
            guard let value = row.value else { return nil }
            return (Double(row.day - rows.last!.day), value / factors[row.day % 7])
        }
        var level = mean(points.map(\.y)), slope = 0.0
        for pass in 0..<3 {
            let errors = points.map { abs($0.y - level - slope * $0.x) }
            let scale = max(1e-9, quantile(errors, 0.5) * 1.4826)
            let weights = points.indices.map { i in
                exp2(points[i].x * 2 / Double(window)) * (pass == 0 ? 1 : min(1, 2.5 * scale / max(1e-9, errors[i])))
            }
            let mass = weights.reduce(0, +)
            guard mass > 0 else { return (0, 0) }
            let x = points.indices.reduce(0.0) { $0 + weights[$1] * points[$1].x } / mass
            let y = points.indices.reduce(0.0) { $0 + weights[$1] * points[$1].y } / mass
            var variance = 0.0, covariance = 0.0
            for (i, point) in points.enumerated() {
                let wx = weights[i] * (point.x - x)
                variance += wx * (point.x - x)
                covariance += wx * (point.y - y)
            }
            slope = variance > 0 ? covariance / variance : 0
            level = y - slope * x
        }
        return (max(0, level), slope)
    }

    private static func neighbors(_ rows: [Sample], _ length: Int) -> [Double]? {
        let recent = rows.suffix(21)
        let level = mean(recent.compactMap(\.value))
        guard level > 0 else { return nil }
        let shape = recent.map { ($0.value ?? 0) / level }
        let lastWeek = mean(Array(shape.suffix(7)))
        var matches = [(distance: Double, end: Int, scale: Double)]()
        for end in stride(from: rows.count - 7 * ((length + 6) / 7), through: 21, by: -7) {
            let window = rows[(end - 21)..<end].compactMap(\.value)
            let past = mean(window)
            guard window.count == 21, past > 0, !rows[end..<(end + length)].contains(where: { $0.value == nil }) else { continue }
            let gap = mean(zip(window, shape).map { abs($0 / past - $1) })
            let distance = gap + abs(lastWeek - mean(Array(window.suffix(7))) / past)
            matches.append((distance, end, level / past))
        }
        guard !matches.isEmpty else { return nil }
        var values = Array(repeating: 0.0, count: length), mass = 0.0
        for match in matches.sorted(by: { $0.distance < $1.distance }).prefix(5) {
            let weight = exp(-match.distance) * exp2(-Double(rows.count - match.end) / 112)
            for i in values.indices { values[i] += weight * rows[match.end + i].value! * match.scale }
            mass += weight
        }
        return mass > 0 ? values.map { $0 / mass } : nil
    }
}
