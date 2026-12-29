import Foundation
import Instrument
import WorkbenchCore

// Oracle: read DSH totals independently of the model-level projection. Pin one API response
// so that a live refresh during the audit cannot move the cutoff between the two sides.
enum Reconciliation {
    typealias Row = [String: Any]
    struct Sum {
        var tokens: UInt64 = 0, calls: UInt64 = 0
        var cost = Decimal.zero
        var billed: Decimal {
            var value = cost, rounded = Decimal.zero
            NSDecimalRound(&rounded, &value, 9, .plain)
            return rounded
        }
        init() {}
        init(_ amount: Amount) {
            tokens = amount.tokens
            calls = amount.calls
            cost = amount.exactCost
        }
        mutating func add(_ other: Sum) {
            tokens += other.tokens
            calls += other.calls
            cost += other.cost
        }
        var text: String { "\(tokens) \(calls) " + String(format: "%.9f", NSDecimalNumber(decimal: billed).doubleValue) }
        func check(_ expected: Sum, _ label: String) throws {
            // DSH uses binary floating point. Normalize to one billionth of a dollar.
            try require(tokens == expected.tokens && calls == expected.calls &&
                        billed == expected.billed,
                        "\(label) · Meridian \(text) / DSH \(expected.text)")
        }
    }

    static func json(_ data: Data) throws -> Row {
        guard let object = try JSONSerialization.jsonObject(with: data) as? Row else { throw Problem("Invalid DSH report") }
        return object
    }
    static func totals(_ row: Row, index: Int? = nil) -> Sum {
        func field(_ key: String) -> NSNumber? {
            if let index, let values = row[key] as? [Any], values.indices.contains(index) { return values[index] as? NSNumber }
            return row[key] as? NSNumber
        }
        var sum = Sum()
        if let tokens = row["tokens"] as? Row {
            for key in ["input", "output", "cacheRead", "cacheWrite"] {
                sum.tokens += (tokens[key] as? NSNumber)?.uint64Value ?? 0
            }
        } else { sum.tokens = field("processedTokens")?.uint64Value ?? 0 }
        sum.calls = (field("messages") ?? field("calls"))?.uint64Value ?? 0
        sum.cost = field("cost")?.decimalValue ?? 0
        return sum
    }

    static func run(root: URL, offline: Bool) async throws {
        let now = Date(), today = LocalDay.string(Int(now.timeIntervalSince1970 + 28800) / 86400)
        let folder = home.appending(path: ".dsh/token-overview")
        let raw = try Data(contentsOf: home.appending(path: ".codex/tokscale-token-report/locked-history.json"))
        let locked = try json(raw)
        struct Money: Decodable {
            struct Day: Decodable {
                struct Fee: Decodable { let cost: Decimal? }
                let clients: [Fee]
            }
            let contributions: [Day]
        }
        let money = try JSONDecoder().decode(Money.self, from: raw).contributions
        guard let lock = locked["lockedThrough"] as? String, let closed = locked["contributions"] as? [Row],
              let slot = ActiveSlot.read(folder) else { throw Problem("缺少本机 DSH 历史或活动槽。") }
        let file = slot.directory(folder).appending(path: "dashboard.data.json")
        let disk = try json(Data(contentsOf: file))
        guard let series = disk["dailyClients"] as? [String: Row], let dates = disk["days"] as? [String] else {
            throw Problem("缺少客户端日报。")
        }
        var reference = [String: [String: Sum]]()
        for (i, day) in closed.enumerated() {
            guard let date = day["date"] as? String, date <= lock, let rows = day["clients"] as? [Row] else { continue }
            for (j, row) in rows.enumerated() {
                guard let name = row["client"] as? String else { throw Problem("缺少锁定客户端。") }
                var sum = totals(row)
                sum.cost = money[i].clients[j].cost ?? 0
                reference[date, default: [:]][name, default: Sum()].add(sum)
            }
        }
        for (i, date) in dates.enumerated() where date > lock && date <= today {
            reference[date] = series.mapValues { totals($0, index: i) }
        }
        var captured: TokenStatus?
        if !offline {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:3080/plugins/token-overview/api/status")!)
            request.timeoutInterval = 1
            if let (bytes, code) = try? await directRequest(request), code == 200 {
                let response = try json(bytes)
                captured = try JSONDecoder().decode(TokenStatus.self, from: bytes)
                for day in response["usage"] as? [Row] ?? [] {
                    guard let date = day["date"] as? String, date > lock, let rows = day["clients"] as? [Row] else { continue }
                    reference[date] = [:]
                    for row in rows {
                        if let name = row["client"] as? String { reference[date]![name, default: Sum()].add(totals(row)) }
                    }
                }
                if let overview = response["overview"] as? Row, let ranges = overview["ranges"] as? Row,
                   let current = ranges["today"] as? Row, (current["range"] as? Row)?["start"] as? String == today,
                   let rows = current["clients"] as? [Row] {
                    reference[today] = [:]
                    for row in rows {
                        if let name = row["id"] as? String { reference[today]![name] = totals(row) }
                    }
                }
            }
        }
        if !offline {
            try require(captured?.day(today) != nil, "本机 DSH 未返回今日实时数据，不能计入在线对账。")
        }
        let pinned = captured
        let source = TokenSource(fetch: { pinned })
        let feed = LedgerFeed(source: source)
        let snapshot = try await source.snapshot(root: root, after: lock, now: now)
        let book = try await feed.load(root: root, now: now, includeTail: false, captured: snapshot)
        let names = series.keys.sorted()
        try require(names == book.clients.sorted() && names.count == 8, "客户端范围不符")
        try require(closed.count == book.locked && reference[today] != nil, "历史或今日基线缺失")
        let all = AuditReport(book, AuditFilter())
        let datesInBook = all.days.map(\.label)
        try require(reference.keys.allSatisfy { datesInBook.contains($0) }, "缺少自然日")
        for day in all.days {
            for name in names {
                let id = book.clients.firstIndex(of: name)
                let amount = day.clients.first { $0.id == id }?.sum ?? Amount()
                try Sum(amount).check(reference[day.label]?[name] ?? Sum(), "\(day.label) \(name)")
            }
        }
        let stamp = book.observedAt.map { $0.formatted(.iso8601) } ?? "—"
        print("DSH", pinned?.day(today) == nil ? "disk" : "online", "asOf", stamp, "locked", book.locked, "through", lock)
        print("Range Client | Meridian tokens calls USD | DSH tokens calls USD")
        for (label, range) in [("Today", 0), ("7D", 1), ("30D", 2), ("All", 4)] {
            var filter = AuditFilter()
            filter.range = range
            let report = AuditReport(book, filter)
            let start = range == 4 ? "" : LocalDay.string(book.today - [0, 6, 29][range])
            var expected = [String: Sum]()
            for date in reference.keys.sorted() where date >= start && date <= today {
                for name in names {
                    let sum = reference[date]?[name] ?? Sum()
                    expected[name, default: Sum()].add(sum)
                    expected["*", default: Sum()].add(sum)
                }
            }
            for name in ["*"] + names {
                filter.client = book.clients.firstIndex(of: name) ?? -1
                let actual = Sum(name == "*" ? report.total : AuditReport(book, filter).total)
                let target = expected[name] ?? Sum()
                try actual.check(target, label + " " + name)
                print(label, name, "|", actual.text, "|", target.text)
            }
        }
        let live = try await feed.load(root: root, now: now, captured: snapshot)
        let ignored = try Check.responses(root, snapshot: snapshot, day: live.today)
        print("LOG offset", snapshot.log.offset, "excluded-total/", ignored)
        for name in ["gpt-6.3-astra", "gemini-4-neon", "gemini-4-hydrogen-tiered-high"] {
            if let model = live.models.first(where: { $0.name == name }), let rate = model.rate {
                print("PRICE", name, rate.input ?? 0, rate.cacheRead ?? 0, rate.output ?? 0, rate.source)
            }
        }
        var pulse = LedgerPulse()
        pulse.day = today
        let menuSource = TokenSource(clientTotalsOnly: true, fetch: { pinned })
        var menuSnapshot = try await menuSource.snapshot(root: root, after: lock, now: now)
        // Compare against exactly the byte offset captured by the dashboard, even during a live append.
        menuSnapshot.log = snapshot.log
        let menu = pulse.projected(menuSnapshot)
        var daily = AuditFilter()
        daily.range = 0
        let report = AuditReport(live, daily)
        try require(menu.today == report.total.tokens && menu.cached == report.total.tokens - report.total.fresh,
                    "菜单与主窗的用量或缓存读写之和不一致")
        try require(menu.hours == report.hourly.map(\.sum.tokens), "菜单与主窗分时不一致")
        let base = AuditReport(book, daily)
        print("INCREMENTS", report.total.tokens - base.total.tokens, report.total.calls - base.total.calls,
              String(format: "%.9f", report.total.cost - base.total.cost), "LIVE", Sum(report.total).text)
        let changes = snapshot.increments.filter { $0.day == live.today }
        for (id, name) in live.clients.enumerated() {
            daily.client = id
            let before = AuditReport(book, daily).total
            let after = AuditReport(live, daily).total
            let rows = changes.filter { $0.client == name }
            try require(after.tokens == before.tokens + rows.reduce(0) { $0 + $1.usage.processed } &&
                        after.calls == before.calls + UInt64(rows.count), "客户端增量不一致 · " + name)
            if !rows.isEmpty {
                print("LIVECLIENT", name, Sum(after).text, "added", after.tokens - before.tokens, after.calls - before.calls,
                      String(format: "%.9f", after.cost - before.cost))
            }
        }
        if let forecast = snapshot.forecast, let prediction = forecast.prediction("all") {
            guard let view = forecast.today(), let last = view.cumulative.last else {
                throw Problem("DSH 小时数据与预估用量不符。")
            }
            try require(view.hourly.count == 24 && view.segments.count == 8 &&
                        view.todayActual == prediction.actual && view.predictedRemaining == UInt64(prediction.remaining.rounded()) &&
                        view.predictedTotal == UInt64(prediction.total.rounded()) && last.predicted == Double(view.predictedTotal),
                        "今日预测三个视图与 DSH 汇总不一致")
            try require(report.todayForecast?.segments == menu.todayForecast?.segments && menu.todayForecast != nil,
                        "菜单和主窗预测分桶不一致")
            print("FORECAST CHECK", view.segments.count, "× 3h ·", view.hourly.count, "hours ·",
                  view.cumulative.count, "cumulative ·", view.predictedTotal, "weekDays", view.weekDays)
            print("FORECAST", live.forecast?.model ?? "", prediction.hours.count, "actual", prediction.actual,
                  "remaining", prediction.remaining, "lower", prediction.lower ?? 0, "upper", prediction.upper ?? 0,
                  "yesterday", prediction.comparisons?.yesterday?.hours?.count ?? 0,
                  "calls", prediction.calls?.total ?? 0, "USD", prediction.cost?.total ?? 0)
        }
        print("PASS ·", all.days.count, "calendar days ×", names.count, "clients · 36 range checks · menu")
    }
}
