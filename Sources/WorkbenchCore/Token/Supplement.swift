import Foundation
import Instrument

extension LedgerAnalytics {
    // Rebuild the complete closed interval from the current lock, including previously
    // native clients. Absent cells are zero, not an invitation to replay a local counter.
    init(locked data: Locked, hourly: Hourly?, pricing: Pricing) throws {
        self.init(pricing: pricing, through: data.lockedThrough, names: hourly?.clients ?? TokenSource.clients)
        let samples = hourly?.timeZone == "Asia/Shanghai" ? hourly?.days ?? [] : []
        for sample in samples where sample.date <= lockedThrough {
            hourlyHistory[sample.date] = Dictionary(uniqueKeysWithValues: sample.clients.map { ($0.name, $0.hours) })
            if sample.estimated { excludedDays.append(try Self.number(sample.date)) }
        }
        for date in data.builtinRecoveries?.flatMap({ $0.estimatedDates ?? [] }) ?? [] {
            excludedDays.append(try Self.number(date))
        }
        for record in data.contributions.sorted(by: { $0.date < $1.date }) where record.date <= lockedThrough {
            let day = try Self.number(record.date)
            if first == 0 { first = day }
            try require(record.clients.reduce(0) { $0 + $1.tokens.usage.processed } == record.totals.processedTokens,
                        "锁定用量明细与总量不符 · \(record.date)")
            locked += 1
            insert(record.clients.map(TokenDay.Line.init), day: day, slots: hourlyHistory[record.date] ?? [:], settled: true)
        }
    }

    private mutating func insert(_ lines: [TokenDay.Line], day: Int, slots: [String: [Hourly.Stat]], settled: Bool) {
        let groups = Dictionary(grouping: lines, by: \.client)
        for name in groups.keys.sorted() {
            let c = client(name)
            let entries = groups[name]!
            let hours = slots[name] ?? []
            let isToday = day == today
            let bins = isToday ? hours.map { Amount($0.usage, $0.calls ?? 0, Decimal($0.cost ?? 0), nil) } : []
            if isToday && entries.count > 1 { upstreamHours[c] = bins }
            for (index, line) in entries.enumerated() {
                let id = model(c, line.model, line.provider)
                // A zero in the immutable history is a recorded result. A missing cost,
                // an unpriced live row or a new response can use the current price table.
                let rate = settled && line.cost == 0 ? nil : models[id].rate
                var amount = Amount(line.usage, line.calls, line.cost ?? 0, rate)
                if line.model.isEmpty { amount.partial = amount.tokens }
                // Client-hour measurements must only enter the seasonal calculation once.
                let single = entries.count == 1
                let include = single || (!isToday && index == 0)
                rows.append(ModelDay(day: day, model: id, sum: amount, hours: include ? hours.map(\.tokens) : [],
                                     live: single ? bins : []))
            }
        }
    }

    mutating func apply(_ snapshot: TokenSnapshot, now: Date, includeTail: Bool) throws {
        stamp = Int(now.timeIntervalSince1970) + 28800
        forecast = snapshot.forecast
        sequence = snapshot.log.sequence
        nativeDate = nil
        let replaced = try snapshot.days.map { try Self.number($0.date) }
        rows.removeAll { replaced.contains($0.day) }
        for day in snapshot.days {
            let index = try Self.number(day.date)
            if first == 0 || index < first { first = index }
            if index == today {
                observedAt = Date(timeIntervalSince1970: Double(day.observedThrough) / 1000)
                for name in snapshot.names { sources[name] = day.source }
            }
            hourlyHistory[day.date] = day.hours
            insert(day.lines, day: index, slots: day.hours, settled: false)
        }
        rows.sort { ($0.day, $0.model) < ($1.day, $1.model) }
        if includeTail {
            for row in snapshot.increments {
                add(row)
                if row.day == today {
                    let stamp = Date(timeIntervalSince1970: Double(row.ms) / 1000)
                    nativeDate = max(nativeDate ?? stamp, stamp)
                    if sources[row.client]?.hasSuffix("本机增量") == true { continue }
                    sources[row.client] = (sources[row.client].map { $0 + " + " } ?? "") + "本机增量"
                }
            }
        }
        if first == 0 { first = today }
        first = min(rows.first?.day ?? today, first, today)
        labels = (first...today).map(LocalDay.string)
    }
}

package actor LedgerFeed {
    private let base: URL
    private let source: TokenSource
    private var history: LedgerAnalytics?
    private var stamps = [FileStamp?]()
    private var previousRoot: URL?

    package init(base: URL = home, source: TokenSource? = nil) {
        self.base = base
        self.source = source ?? TokenSource(base: base)
    }

    package func load(root: URL = LedgerPulse.root, force: Bool = false, now: Date = Date(),
                      includeTail: Bool = true, captured: TokenSnapshot? = nil) async throws -> LedgerAnalytics {
        let lockedURL = base.appending(path: ".codex/tokscale-token-report/locked-history.json")
        let hoursURL = base.appending(path: ".dsh/token-overview/hourly-history.json")
        let current = ([lockedURL, hoursURL] + Pricing.files(base)).map(FileStamp.init)
        if force || current != stamps || root != previousRoot || history == nil {
            let prices = Pricing.read(base)
            if lockedURL.exists {
                history = try LedgerAnalytics(locked: lockedURL.decode(Locked.self),
                                              hourly: try? hoursURL.decode(Hourly.self), pricing: prices)
            } else {
                let bytes = try Data(contentsOf: root.appending(path: "history.bin"), options: .alwaysMapped)
                history = try LedgerAnalytics(History(bytes), pricing: prices)
            }
            previousRoot = root
            stamps = current
        }
        guard var book = history else { throw Problem("账本尚未准备好") }
        let snapshot: TokenSnapshot
        if let captured {
            try require(captured.lockedThrough == book.lockedThrough, "锁定日期已更新，请重新对账。")
            snapshot = captured
        } else {
            snapshot = try await source.snapshot(root: root, after: book.lockedThrough, now: now, force: force)
        }
        if snapshot.days.isEmpty && !lockedURL.exists {
            try book.append(Data(contentsOf: root.appending(path: "usage.log"), options: .alwaysMapped), now: now)
        } else {
            try book.apply(snapshot, now: now, includeTail: includeTail)
        }
        return book
    }
}
