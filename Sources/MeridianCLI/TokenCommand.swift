import Foundation
import Instrument
import WorkbenchCore

extension Meridian {
    func report(range: String) async throws -> AuditReport {
        guard let value = ["today": 0, "7d": 1, "30d": 2, "all": 4][range] else { throw Failure.usage }
        let source = isolated ? TokenSource(base: profile, fetch: { nil }) : TokenSource(base: profile)
        let book = try await LedgerFeed(base: profile, source: source).load(root: root)
        var filter = AuditFilter()
        filter.range = value
        if let client = args["client"] {
            guard let index = book.clients.firstIndex(where: { $0.caseInsensitiveCompare(client) == .orderedSame })
                else { throw Failure.missing }
            filter.client = index
        }
        if let model = args["model"] { filter.query = model }
        return AuditReport(book, filter)
    }

    func metrics(_ a: Amount, rate: Double = 1) -> Record {
        var result: Record = ["totalTokens": a.tokens, "freshTokens": a.fresh, "calls": a.calls,
                              "costUSD": a.cost, "cost": a.cost * rate, "cacheSaved": a.savings * rate,
                              "unpricedTokens": a.missing]
        result["cacheHitRate"] = a.hitRate.map { $0 as Any } ?? NSNull()
        return result
    }

    func token() async throws -> Record {
        let range = args["range"] ?? (args.action == "summary" ? "today" : "all")
        let top = try args.positive("top", fallback: 10)
        let rate = Double(args["cny"] ?? "1")
        guard let rate, rate.isFinite, rate > 0 else { throw Failure.usage }
        let report = try await report(range: range)
        var output = metrics(report.total, rate: rate)
        output["range"] = range
        output["currency"] = args.has("cny") ? "CNY" : "USD"
        output["days"] = report.days.count
        if args.action == "forecast" {
            let growth = report.cumulative(.tokens, allHistory: true, thirtyDays: true)
            output["scope"] = "all"
            output["currentTotal"] = growth.history.last?.value ?? 0
            output["forecast"] = growth.forecast.map { day -> Record in
                ["date": day.date, "value": day.value, "low": day.low, "high": day.high]
            }
            if let today = report.todayForecast, today.available {
                output["predictedToday"] = today.predictedTotal
                output["remainingToday"] = today.predictedRemaining
            }
        } else {
            let models = report.models.sorted { $0.sum.tokens > $1.sum.tokens }.prefix(top).map { row -> Record in
                var result = metrics(row.sum, rate: rate)
                result["model"] = Output.safe(report.catalog[row.id].name)
                return result
            }
            output[args.action == "models" ? "models" : "topModels"] = models
        }
        return output
    }
}
