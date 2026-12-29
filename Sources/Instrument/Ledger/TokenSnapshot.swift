import Foundation

package struct Forecast: Decodable, Sendable {
    package struct Prediction: Decodable, Sendable {
        package struct Hour: Decodable, Sendable {
            package let hour: Int
            package let actual: UInt64?
            package let remaining: Double
        }
        package struct Metric: Decodable, Sendable {
            package let actual, total: Double?
        }
        package struct Comparisons: Decodable, Sendable {
            package struct Yesterday: Decodable, Sendable {
                package let date: String
                package let available: Bool
                package let hours: [Double?]?
            }
            package struct Week: Decodable, Sendable {
                package let start, end: String?
                package let days: Int
                package let hours: [Double?]?
            }
            package let yesterday: Yesterday?
            package let week: Week?
        }
        package struct Reliability: Decodable, Sendable {
            package let hourlyAvailable, provisional: Bool?
        }
        package let reliability: Reliability?
        package let actual: UInt64
        package let remaining, total: Double
        package let lower, upper: Double?
        package let calls, cost: Metric?
        package let comparisons: Comparisons?
        package let hours: [Hour]

        // Preserve fractional predictions in the source. Round only the cumulative display series.
        package var roundedRemaining: [UInt64] {
            var sum = 0.0
            return hours.map {
                let before = sum.rounded()
                sum += max(0, $0.remaining)
                return UInt64(sum.rounded() - before)
            }
        }
    }
    package let cutoffHour: Double?
    package let date, model: String
    package let generatedAt: UInt64
    package let forecasts: [String: Prediction]

    package func prediction(_ key: String) -> Prediction? {
        guard let prediction = forecasts[key], prediction.hours.map(\.hour) == Array(0..<24) else { return nil }
        return prediction
    }
}

package struct TokenDay: Sendable {
    package struct Line: Sendable {
        package let client, model, provider: String
        package let usage: Usage
        package let calls: UInt64
        package let cost: Decimal?
        package init(_ line: Locked.Day.Line) {
            client = line.client
            model = line.modelId
            provider = line.providerId ?? ""
            usage = line.tokens.usage
            calls = line.messages
            cost = line.cost
        }
        init(_ client: String, _ model: String, _ provider: String, _ usage: Usage, _ calls: UInt64, _ cost: Double?) {
            self.client = client
            self.model = model
            self.provider = provider
            self.usage = usage
            self.calls = calls
            self.cost = cost.map { Decimal($0) }
        }
    }
    package let date: String
    package let observedThrough: UInt64
    package let lines: [Line]
    package let source: String
    package var hours = [String: [Hourly.Stat]]()

    mutating func attach(_ sample: Hourly.Day?, forecast: Forecast?) {
        for client in sample?.clients ?? [] where client.hours.count == 24 {
            hours[client.name] = client.hours
        }
        let hour = observedThrough / 3_600_000
        let currentHour = Int((hour + 8) % 24)
        let sameHour = sample?.observedThrough.map { $0 / 3_600_000 } == hour
        var clients = [String]()
        for line in lines where !clients.contains(line.client) { clients.append(line.client) }
        for name in clients {
            let rows = lines.filter { $0.client == name }
            let total: UInt64 = rows.reduce(0) { $0 + $1.usage.processed }
            let previous = hours[name] ?? []
            let actual: [UInt64]
            if let forecast, forecast.date == date, let f = forecast.prediction(name), f.actual == total {
                actual = f.hours.map { $0.actual ?? 0 }
            } else {
                // DSH refreshes the daily total and hourly file separately. Across two samples
                // in one hour only the open bucket moves. Never shift earlier hours into it.
                guard previous.count == 24,
                      sameHour || sample?.clients.first(where: { $0.name == name })?.sum.tokens == total,
                      previous.dropFirst(currentHour + 1).allSatisfy({ $0.tokens == 0 }) else { continue }
                let closed = previous.prefix(currentHour).reduce(UInt64(0)) { $0 + $1.tokens }
                guard closed <= total else { continue }
                var aligned = previous.map(\.tokens)
                aligned[currentHour] = total - closed
                actual = aligned
            }
            guard actual.reduce(0, +) == total else { continue }
            let changed = actual.indices.filter { previous.isEmpty || previous[$0].tokens != actual[$0] }
            hours[name] = actual.indices.map { i in
                if !changed.contains(i) { return previous[i] }
                // Only a single changed bucket can be recovered exactly from the new client totals.
                guard changed.count == 1 else {
                    return Hourly.Stat(tokens: actual[i], calls: nil, cacheTokens: nil, outputTokens: nil, cost: nil)
                }
                let rest = previous.indices.filter { $0 != i }.map { previous[$0] }
                func delta(_ total: UInt64, _ field: KeyPath<Hourly.Stat, UInt64?>) -> UInt64 {
                    total - min(total, rest.reduce(0) { $0 + ($1[keyPath: field] ?? 0) })
                }
                return Hourly.Stat(tokens: actual[i], calls: delta(rows.reduce(0) { $0 + $1.calls }, \.calls),
                    cacheTokens: delta(rows.reduce(0) { $0 + $1.usage.cache + $1.usage.write }, \.cacheTokens),
                    outputTokens: delta(rows.reduce(0) { $0 + $1.usage.output }, \.outputTokens),
                    cost: max(0, NSDecimalNumber(decimal: rows.reduce(0) { $0 + ($1.cost ?? 0) }).doubleValue - rest.reduce(0) { $0 + ($1.cost ?? 0) }))
            }
        }
    }
}

package struct TokenStatus: Decodable, Sendable {
    package struct Observation: Decodable, Sendable {
        package let date: String
        package let clients: [Locked.Day.Line]
        package let observedAt, observedThrough: UInt64?
    }
    struct Overview: Decodable {
        struct Ranges: Decodable {
            struct Today: Decodable {
                struct Range: Decodable { let start: String }
                struct Row: Decodable {
                    let id: String
                    let client, label: String?
                    let inputTokens, outputTokens, cacheReadTokens, cacheWriteTokens, reasoningTokens, calls: UInt64?
                    let cost: Double?
                    var usage: Usage {
                        Usage(inputTokens ?? 0, outputTokens ?? 0, cacheReadTokens ?? 0, cacheWriteTokens ?? 0, reasoningTokens ?? 0)
                    }
                }
                let range: Range
                let generatedAt: UInt64?
                let clients: [Row]
                let models: [Row]?
            }
            let today: Today
        }
        let ranges: Ranges
    }
    let overview: Overview?
    package let usage: [Observation]?
    package let forecast: Forecast?
    let updatedAt: UInt64?

    package func day(_ date: String) -> TokenDay? {
        let today = overview?.ranges.today
        if let sample = usage?.first(where: { $0.date == date }),
           let ms = sample.observedThrough ?? sample.observedAt ?? today?.generatedAt ?? updatedAt {
            return TokenDay(date: date, observedThrough: ms, lines: sample.clients.map(TokenDay.Line.init), source: "DSH 实时")
        }
        guard let today, today.range.start == date, let ms = today.generatedAt ?? updatedAt else { return nil }
        let lines = today.clients.flatMap { row -> [TokenDay.Line] in
            let models = (today.models ?? []).filter { $0.client == row.id }
            if models.reduce(0, { $0 + $1.usage.processed }) == row.usage.processed,
               models.reduce(0, { $0 + ($1.calls ?? 0) }) == row.calls {
                return models.map { TokenDay.Line(row.id, $0.label ?? $0.id, "", $0.usage, $0.calls ?? 0, $0.cost) }
            }
            return [TokenDay.Line(row.id, "", "", row.usage, row.calls ?? 0, row.cost)]
        }
        return TokenDay(date: date, observedThrough: ms, lines: lines, source: "DSH 实时")
    }

    package static func read() async -> Self? {
        let url = URL(string: "http://127.0.0.1:3080/plugins/token-overview/api/status")!
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 0.65)
        guard let (data, code) = try? await directRequest(request), code == 200 else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

package struct ActiveSlot: Decodable, Sendable {
    let slot: String
    package let generatedAt: UInt64?
    package static func read(_ folder: URL) -> Self? {
        guard let slot = try? folder.appending(path: "active.json").decode(Self.self), ["a", "b"].contains(slot.slot) else { return nil }
        return slot
    }
    package func directory(_ folder: URL) -> URL { folder.appending(path: slot) }
}

package struct DailyReport: Decodable, Sendable {
    struct Model: Decodable { let model, provider, client, label: String }
    typealias Series = [String: [Double?]]
    package let days: [String]
    let modelCatalog: [Model]
    let dailyModels: [String: Series]
    let dailyClients: [String: Series]

    func day(_ date: String, through: UInt64) -> TokenDay? {
        guard let index = days.firstIndex(of: date) else { return nil }
        func line(_ series: Series, client: String, model: String = "", provider: String = "") -> TokenDay.Line {
            func value(_ name: String) -> Double? {
                guard let values = series[name], values.indices.contains(index) else { return nil }
                return values[index]
            }
            func n(_ name: String) -> UInt64 { UInt64(max(0, value(name) ?? 0)) }
            let usage = Usage(n("inputTokens"), n("outputTokens"), n("cacheReadTokens"), n("cacheWriteTokens"), n("reasoningTokens"))
            return TokenDay.Line(client, model, provider, usage, n("calls"), value("cost"))
        }
        var lines = [TokenDay.Line]()
        for name in dailyClients.keys.sorted() {
            let total = line(dailyClients[name]!, client: name)
            guard total.usage.processed > 0 || total.calls > 0 else { continue }
            let rows = modelCatalog.filter { $0.client == name }.compactMap { model -> TokenDay.Line? in
                guard let series = dailyModels[model.label] else { return nil }
                let item = line(series, client: name, model: model.model, provider: model.provider)
                return item.usage.processed == 0 && item.calls == 0 ? nil : item
            }
            let same = rows.reduce(0) { $0 + $1.usage.processed } == total.usage.processed
                && rows.reduce(0) { $0 + $1.calls } == total.calls
            lines += same ? rows : [total]
        }
        return TokenDay(date: date, observedThrough: through, lines: lines, source: "DSH 本地快照")
    }
}
