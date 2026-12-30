import Foundation
import Instrument

private struct HistoryStat {
    let tokens:UInt64, calls, cache, output:UInt64?, cost:Double
    init(_ b:inout Bytes) throws {
        func count(_ u:UInt64) -> UInt64? { u == .max ? nil : u }
        tokens = try b.read()
        calls = count(try b.read()); cache = count(try b.read()); output = count(try b.read())
        cost = Double(bitPattern:try b.read())
    }
}

private struct HistoryLine {
    let day, client: Int
    let name, provider: String
    let usage: Usage
    let calls: UInt64
    let cost: Double
    var partial = false
    var hours = [UInt64]()
}

struct ModelDay:Sendable {
    let day, model:Int
    var sum:Amount
    var hours:[UInt64]
    var live = [Amount]()
}

package struct LedgerAnalytics:Sendable {
    package private(set) var clients = [String](), models = [AuditModel]()
    package internal(set) var locked = 0
    package internal(set) var sequence:UInt64 = 0
    package internal(set) var stamp = 0
    package var today:Int { stamp/86400 }
    package var time:String { String(format:"%02d:%02d",stamp/3600%24,stamp/60%60) }
    let prices: Pricing
    var first = 0
    private var cutoff: UInt64 = 0
    private var tail = ResponseTail()
    package internal(set) var forecast: Forecast?
    var lockedThrough = ""
    var excludedDays = [Int]()
    package var sources = [String: String]()
    package var observedAt: Date?
    package var nativeDate: Date?
    var upstreamHours = [Int: [Amount]]()
    var rows = [ModelDay]()
    var labels = [String]()
    var start:Int { first }
    // In-memory input for previews. It uses the same model grouping, reports and forecast as the live feed.
    package init(at date: Date, days: Int, clients names: [String],
                 samples: [(day: Int, client: String, model: String, hours: [Amount])], forecast: Forecast? = nil) {
        self.forecast = forecast
        prices = Pricing()
        stamp = Int(date.timeIntervalSince1970) + 28800
        first = today - days + 1
        labels = (first...today).map(LocalDay.string)
        clients = names
        observedAt = date
        nativeDate = date
        for name in names { sources[name] = LedgerPulse.native.contains(name) ? "本机增量" : "小时快照" }
        for sample in samples {
            let c = client(sample.client)
            let m = model(c, sample.model, "")
            let day = first + sample.day
            var sum = Amount()
            for slot in sample.hours { sum += slot }
            rows.append(ModelDay(day: day, model: m, sum: sum, hours: sample.hours.map(\.tokens),
                                 live: day == today ? sample.hours : []))
        }
    }

    init(pricing: Pricing, through: String, names: [String]) {
        prices = pricing
        lockedThrough = through
        clients = names
    }

    // Binary bootstrap remains readable if the DSH history is temporarily unavailable.
    init(_ history: History, pricing: Pricing) throws {
        lockedThrough = history.lockedThrough
        prices = pricing
        cutoff = history.cutoff
        var b = Bytes(data:history.image,pos:history.details.lowerBound)
        var last = "", day = 0
        var lines = [HistoryLine]()
        for d in history.days {
            if last != d.date {
                day = try Self.number(d.date)
                if first == 0 { first = day }
                last = d.date
                if d.locked { locked += 1 }
                if d.estimated { excludedDays.append(day) }
            }
            let c = client(d.client)
            let from = lines.count
            for _ in 0..<(try b.count()) {
                let name = try b.string(), provider = try b.string(), u = try Usage(from:&b)
                let calls:UInt64 = try b.read(), cost = Double(bitPattern:try b.read())
                if u.processed == 0 && calls == 0 { continue }
                lines.append(HistoryLine(day: day, client: c, name: name, provider: provider,
                                         usage: u, calls: calls, cost: cost))
            }
            let sum = try HistoryStat(&b)
            let hours = try (0..<(try b.count())).map { _ in try HistoryStat(&b) }
            guard d.tokens > 0 || d.calls > 0 else { continue }
            if from == lines.count {
                let cache = min(d.tokens,sum.cache ?? d.cached)
                let output = min(d.tokens-cache,sum.output ?? hours.reduce(0){ $0+($1.output ?? 0) })
                let u = Usage(d.tokens-cache-output,output,cache)
                let recorded = sum.cost > 0 ? sum.cost : hours.reduce(0){$0+$1.cost}
                lines.append(HistoryLine(day: day, client: c, name: "", provider: "",
                                         usage: u, calls: d.calls, cost: recorded, partial: true))
            }
            let total = lines[from...].reduce(UInt64(0)) { $0+$1.usage.processed }
            try require(total == d.tokens && lines[from...].reduce(UInt64(0)) { $0+$1.calls } == d.calls,
                        "Ledger breakdown · \(d.date) · \(d.client)")
            let weight = hours.reduce(UInt64(0)) { $0+$1.tokens }
            // Model-by-hour history is absent. Distribute only for seasonal weights, never for billing.
            for i in from..<lines.count {
                var previous:UInt64 = 0, accum:UInt64 = 0
                let volume = lines[i].usage.processed
                lines[i].hours = hours.map { slot in
                    accum += slot.tokens
                    let next = weight == 0 ? 0 : UInt64((Double(volume)*Double(accum)/Double(weight)).rounded())
                    defer { previous = next }
                    return next-previous
                }
            }
        }
        try require(b.pos == history.details.upperBound,"Ledger detail length")
        pricing.prepare(lines.map(\.name))
        rows.reserveCapacity(lines.count)
        for line in lines {
            let id = model(line.client, line.name, line.provider)
            var amount = Amount(line.usage, line.calls, Decimal(line.cost), models[id].rate)
            if line.partial { amount.partial = amount.tokens }
            rows.append(ModelDay(day: line.day, model: id, sum: amount, hours: line.hours))
        }
        rows.sort { ($0.day,$0.model) < ($1.day,$1.model) }
    }
    static func number(_ s:String) throws -> Int {
        guard let day = LocalDay.index(s) else { throw Problem("Invalid ledger date · \(s)") }
        return day
    }
    mutating func client(_ name:String) -> Int {
        if let c = clients.firstIndex(of:name) { return c }
        clients.append(name); return clients.count-1
    }
    mutating func model(_ c:Int,_ raw:String,_ provider:String) -> Int {
        if let i = models.firstIndex(where: { $0.client == c && $0.modelID == raw && $0.provider == provider }) { return i }
        let name = AuditModel.normalize(raw, platform: clients[c])
        let synthetic = name.isEmpty || name.hasPrefix("<") || name == "unknown"
        let group = models.firstIndex { $0.name == name && (!synthetic || $0.client == c) } ?? models.count
        models.append(AuditModel(group: group, client: c, platform: clients[c], name: name, modelID: raw,
                                 provider: provider, rate: prices.find(raw) ?? prices.find(name)))
        return models.count-1
    }
    // A batch normally revisits the same few client/model rows thousands of times.
    mutating func add(_ response: ResponseTail.Response, positions: inout [String: Int]) {
        let day = response.day
        let i: Int
        if let pos = positions[response.model], rows[pos].day == day,
           models[rows[pos].model].modelID == response.model, clients[models[rows[pos].model].client] == response.client,
           models[rows[pos].model].provider.isEmpty {
            i = pos
        } else {
            let c = client(response.client)
            let id = model(c, response.model, "")
            i = rows.lower { ($0.day, $0.model) < (day, id) }
            if i == rows.count || (rows[i].day, rows[i].model) != (day, id) {
                rows.insert(ModelDay(day: day, model: id, sum: Amount(), hours: []), at: i)
            }
            positions[response.model] = i
        }
        let id = rows[i].model
        let amount = Amount(response.usage, 1, 0, models[id].rate)
        rows[i].sum += amount
        if rows[i].live.isEmpty { rows[i].live = Array(repeating: Amount(), count: 24) }
        if rows[i].hours.isEmpty { rows[i].hours = Array(repeating: 0, count: 24) }
        rows[i].live[response.hour] += amount
        rows[i].hours[response.hour] += amount.tokens
    }

    mutating func append(_ data: Data, now: Date) throws {
        let boundary = try Self.number(lockedThrough) * 86400 + 57600
        var cursor = tail, positions = [String: Int]()
        stamp = Int(now.timeIntervalSince1970) + 28800
        var latest: UInt64 = 0
        try cursor.consume(data, after: max(cutoff, UInt64(boundary) * 1000 - 1)) { row in
            add(row, positions: &positions)
            if row.day == today { sources[row.client] = "本机增量" }
            latest = max(latest, row.ms)
        }
        if latest > 0 { nativeDate = Date(timeIntervalSince1970: Double(latest) / 1000) }
        tail = cursor
        sequence = cursor.sequence
        if first == 0 { first = min(rows.first?.day ?? today, today) }
        while first + labels.count <= today { labels.append(LocalDay.string(first + labels.count)) }
    }
}
