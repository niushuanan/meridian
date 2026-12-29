import Foundation
import Instrument
import WorkbenchCore

extension Meridian {
    func stats(_ query: Record) async throws -> Record {
        var input = ["token", "summary"]
        for key in ["model", "client"] where !query.text(key).isEmpty { input += ["--" + key, query.text(key)] }
        let start = query.text("start"), end = query.text("end")
        let range = start.isEmpty && end.isEmpty ? query["range"] as? String ?? "today" : "all"
        let report = try await Meridian(Args(input)).report(range: range)
        let days = report.days.filter {
            let date = LocalDay.string($0.day)
            return (start.isEmpty || date >= start) && (end.isEmpty || date <= end)
        }
        guard !days.isEmpty else { throw Problem("该时段没有账本数据，请核对起止日期。") }
        var aggregate = Amount(), models = [Int: Amount](), clients = [Int: Amount]()
        let daily = days.map { item -> Record in
            aggregate += item.sum
            for row in item.models { models[row.id, default: Amount()] += row.sum }
            for row in item.clients { clients[row.id, default: Amount()] += row.sum }
            var row = metrics(item.sum)
            row["date"] = LocalDay.string(item.day)
            row["estimated"] = item.estimated
            row["incompleteCalls"] = item.incompleteCalls
            let recent = report.journey.filter { $0.day < item.day && $0.day >= item.day - 7 && !$0.estimated }
            if !recent.isEmpty { row["previous7DayMean"] = recent.reduce(0.0) { $0 + Double($1.sum.tokens) } / Double(recent.count) }
            return row
        }
        func distribution(_ table: [Int: Amount], _ name: (Int) -> String) -> [Record] {
            table.sorted { $0.value.tokens > $1.value.tokens }.map { key, amount in
                var row = metrics(amount)
                row["name"] = Output.safe(name(key))
                return row
            }
        }
        var result = metrics(aggregate)
        result["days"] = daily
        result["models"] = distribution(models) { report.catalog[$0].name }
        result["clients"] = distribution(clients) { report.platforms[$0] }
        if let today = report.todayForecast, today.available {
            result["predictedToday"] = today.predictedTotal
            result["remainingToday"] = today.predictedRemaining
        }
        result["forecast"] = report.cumulative(.tokens, allHistory: true, thirtyDays: true).forecast.map {
            ["date": $0.date, "cumulative": $0.value, "low": $0.low, "high": $0.high] as Record
        }
        return result
    }

    func accountStatus(_ query: Record) async throws -> Record {
        var data = try await Meridian(Args(["accounts", "list"])).accounts()
        data["policy"] = try await Meridian(Args(["accounts", "policy"])).accounts()
        if !query.text("thread").isEmpty {
            data["limit"] = try await Meridian(Args(["accounts", "check-limit", "--thread", query.text("thread")])).accounts()
        }
        return data
    }
}
