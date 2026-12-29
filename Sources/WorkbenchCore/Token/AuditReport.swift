import Foundation
import Instrument

package struct AuditFilter:Equatable,Sendable {
    package var range = 4, grain = 0, client = -1, query = ""
    package var vendor = ""
    package var modelNames = [String]()
    package var modelFiltered: Bool { !query.isEmpty || !vendor.isEmpty || !modelNames.isEmpty }
    package init() {}
}

package struct AuditRow:Sendable {
    package let id:Int
    package var sum = Amount()
    package var first = 0, last = 0, active = 0
    package var label = ""
    mutating func add(_ a:Amount,_ day:Int) {
        if active == 0 { first = day }
        if active == 0 || last != day { active += 1 }
        last = day; sum += a
    }
}

// IDs are dense. Reuse positions across buckets, checking the row ID before reusing a slot.
private struct Positions {
    private var slots = [Int]()

    mutating func add(_ row: AuditRow, to rows: inout [AuditRow]) {
        let id = row.id
        if id >= slots.count { slots.append(contentsOf: repeatElement(0, count: id + 1 - slots.count)) }
        let i = slots[id]
        if i < rows.count && rows[i].id == id {
            rows[i].sum += row.sum
        } else {
            slots[id] = rows.count
            rows.append(row)
        }
    }
}

private struct PeriodIndex {
    var clients = Positions()
    var models = Positions()
}

package struct Period:Sendable {
    package var label:String
    package let day:Int
    package var estimated = false, incompleteCalls = false
    package var endDay: Int { lastDay ?? day }
    fileprivate(set) var lastDay: Int?
    package var sum = Amount(), clients = [AuditRow](), models = [AuditRow]()
    package var leader:Int? { clients.max { $0.sum.tokens < $1.sum.tokens }?.id }
    fileprivate mutating func add(_ amount: Amount, _ client: Int, _ model: Int, using index: inout PeriodIndex) {
        sum += amount
        index.clients.add(AuditRow(id: client, sum: amount), to: &clients)
        index.models.add(AuditRow(id: model, sum: amount), to: &models)
    }
}

package struct AuditReport:Sendable {
    package let days, periods, hourly:[Period], clients, models:[AuditRow], total:Amount
    package let active, longest:Int
    package let milestones:[(value:UInt64,index:Int,span:Int)], next:UInt64
    package let todayForecast: TodayForecast?
    package let grain: Int
    package let catalog: [AuditModel], platforms: [String]
    package let journey: [Period]
    package let hourlyComplete: Bool
    package let prediction: Forecast.Prediction?
    package let remaining:[UInt64]
    package var left:UInt64 { remaining.reduce(0,+) }

    package init(_ book:LedgerAnalytics,_ filter:AuditFilter) {
        grain = filter.grain
        catalog = book.models; platforms = book.clients
        let end = book.today
        let start:Int
        switch filter.range {
        case 0: start = end
        case 1: start = max(book.start,end-6)
        case 2: start = max(book.start,end-29)
        case 3: start = max(book.start,end+1-(Int(book.labels.last?.suffix(2) ?? "") ?? 1))
        default: start = book.start
        }
        let terms = AuditModel.terms(filter.query)
        let allowed = book.models.map { model in
            (filter.client < 0 || model.client == filter.client) &&
            (filter.vendor.isEmpty || model.vendor == filter.vendor) &&
            (filter.modelNames.isEmpty || filter.modelNames.contains(model.name)) &&
            model.matches(terms)
        }
        var history = (book.start...end).map { Period(label:book.labels[$0-book.start],day:$0) }
        var hours = (0..<24).map { Period(label:($0 < 10 ? "0":"")+String($0)+":00",day:end) }
        var byClient = book.clients.indices.map { AuditRow(id:$0) }
        var byModel = book.models.indices.map { AuditRow(id:$0) }
        var weights = [Double](repeating:0,count:24), today = [UInt64](repeating:0,count:24)
        // A model can occupy different positions in different hours of the same day.
        var byHour = Array(repeating: PeriodIndex(), count: hours.count)
        var byDay = Array(repeating: PeriodIndex(), count: history.count)
        for row in book.rows where row.day <= end && allowed[row.model] {
            let distance = end-row.day, m = book.models[row.model].group, c = book.models[row.model].client
            if distance == 0 {
                for i in row.hours.indices {
                    today[i] += row.hours[i]
                    if !row.live.isEmpty && row.live[i].tokens > 0 { hours[i].add(row.live[i], c, m, using: &byHour[i]) }
                }
            } else if distance <= 56 && !book.excludedDays.contains(row.day) {
                let weight = Self.weight(distance)
                for i in row.hours.indices { weights[i] += weight*Double(row.hours[i]) }
            }
            let bucket = row.day - book.start
            history[bucket].add(row.sum, c, m, using: &byDay[bucket])
            if row.day < start { continue }
            byClient[c].add(row.sum,row.day)
            byModel[m].add(row.sum,row.day)
        }
        if !filter.modelFiltered {
            for (client, slots) in book.upstreamHours where filter.client < 0 || filter.client == client {
                for i in slots.indices {
                    hours[i].sum += slots[i]
                    hours[i].clients.append(AuditRow(id: client, sum: slots[i]))
                    today[i] += slots[i].tokens
                }
            }
        }
        for i in history.indices {
            history[i].estimated = book.excludedDays.contains(history[i].day)
            history[i].incompleteCalls = history[i].estimated || history[i].clients.contains { $0.sum.tokens > 0 && $0.sum.calls == 0 }
        }
        journey = history
        let daily = Array(history.suffix(from:start-book.start))
        let training = history.dropLast().suffix(56).filter { !$0.estimated && $0.sum.tokens > 0 }
        hourlyComplete = hours.reduce(UInt64(0)) { $0+$1.sum.tokens } == daily.last?.sum.tokens
        let key = filter.client < 0 ? "all" : book.clients[filter.client]
        prediction = !filter.modelFiltered && book.forecast?.date == LocalDay.string(end)
            ? book.forecast?.prediction(key) : nil
        let local = prediction == nil && hourlyComplete && !filter.modelFiltered && training.count >= 4
            ? Self.forecast(weights, today, seconds: book.stamp % 86400, history: min(56, end - book.start)) : nil
        let cutoff = prediction.flatMap { _ in book.forecast?.observationHour } ?? Double(book.stamp % 86400) / 3600
        todayForecast = TodayForecast(actual: daily.last?.sum.tokens ?? 0, measured: hours.map(\.sum.tokens),
                                      remaining: prediction?.roundedRemaining ?? local, cutoff: cutoff, prediction: prediction)
        remaining = todayForecast?.hourly.map(\.predictedRemaining) ?? Array(repeating: 0, count: 24)
        days = daily; hourly = hours
        periods = Self.group(daily, filter.grain)
        clients = byClient.filter { $0.active > 0 }.sorted { $0.sum.tokens > $1.sum.tokens }
        models = byModel.filter { $0.active > 0 }.sorted { $0.sum.tokens > $1.sum.tokens }
        var sum = Amount(), count = 0, streak = 0, record = 0
        var targets:[UInt64] = [1,10,100,1000,10000].map { UInt64($0)*1_000_000 }
        var points = [(UInt64,Int,Int)]()
        for d in daily {
            sum += d.sum
            if d.sum.tokens > 0 { count += 1; streak += 1 } else { streak = 0 }
            record = max(streak,record)
        }
        var cumulative: UInt64 = 0
        for (i,d) in history.enumerated() {
            cumulative += d.sum.tokens
            while cumulative >= targets[points.count] {
                let previous = points.last?.1 ?? -1
                points.append((targets[points.count],i,i-previous))
                if points.count == targets.count { targets.append(targets.last!+10_000_000_000) }
            }
        }
        milestones = points; next = targets[points.count]
        total = sum; active = count; longest = record
    }

    package var fastestStage:Int? {
        milestones.indices.filter { milestones[$0].value >= 20_000_000_000 }
            .min { milestones[$0].span < milestones[$1].span }
    }

    package static func group(_ days:[Period],_ grain:Int) -> [Period] {
        if grain == 0 { return days }
        var result = [Period](), key = -1, index = PeriodIndex()
        for d in days {
            let group = grain == 1 ? (d.day+3)/7 : d.day-Int(d.label.suffix(2))!
            if group != key {
                key = group
                let label = grain == 1 ? LocalDay.string(d.day - (d.day + 3) % 7) : String(d.label.prefix(7))
                result.append(Period(label: label, day: d.day))
            }
            let i = result.count-1
            result[i].lastDay = d.day
            result[i].sum += d.sum
            result[i].estimated = result[i].estimated || d.estimated
            result[i].incompleteCalls = result[i].incompleteCalls || d.incompleteCalls
            for row in d.clients { index.clients.add(row, to: &result[i].clients) }
            for row in d.models { index.models.add(row, to: &result[i].models) }
        }
        return result
    }
    package func ranking(_ grain:Int) -> [Period] {
        // For monthly rankings DSH compares the same elapsed dates in each month.
        let cutoff = days.last!.label.suffix(2)
        let eligible = grain == 2 ? days.filter { $0.label.suffix(2) <= cutoff } : days
        return Self.group(eligible, grain).filter { $0.sum.tokens > 0 }.sorted {
            $0.sum.tokens == $1.sum.tokens ? $0.day < $1.day : $0.sum.tokens > $1.sum.tokens
        }
    }
    package func matrix(_ mode:Int,_ metric:Int) -> [AuditRow] {
        func byValue(_ a:AuditRow,_ b:AuditRow) -> Bool {
            let left = a.sum.value(metric), right = b.sum.value(metric)
            return left == right ? a.id < b.id : left > right
        }
        if mode == 0 { return models.sorted(by:byValue) }
        var rows = [AuditRow]()
        for p in Self.group(days,mode == 1 ? 2:0).reversed() {
            for var r in p.models.sorted(by:byValue) { r.label = p.label; rows.append(r) }
        }
        return rows
    }
    private static func weight(_ distance:Int) -> Double {
        (distance%7 == 0 ? 4.0:1.0)*exp2(-Double(distance)/21)
    }
    static func forecast(_ weights:[Double],_ today:[UInt64],seconds:Int,history:Int) -> [UInt64] {
        let support = (0..<history).reduce(0.0) { $0+weight($1+1) }
        let hour = seconds/3600, fraction = Double(seconds%3600)/3600
        let past = weights.prefix(hour).reduce(0,+)+weights[hour]*fraction
        let prior = weights.reduce(0,+)*0.2
        guard prior > 0 && support > 0 else { return [UInt64](repeating:0,count:24) }
        let scale = (Double(today.reduce(0,+))*support+prior)/(past+prior)
        return (0..<24).map { i in
            i < hour ? 0 : UInt64((weights[i]*scale/support*(i == hour ? 1-fraction:1)).rounded())
        }
    }

    package func growth(_ metric: Int) -> [GrowthForecast.Day] {
        GrowthForecast.build(journey, metric: metric)
    }
    package func date(after offset:Int) -> String { LocalDay.string(days.last!.day+offset) }
}
