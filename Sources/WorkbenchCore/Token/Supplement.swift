import Foundation
import Instrument

// Closed hours only supply seasonal weights. Settlement amounts come from Locked.
struct SeasonalHistory: Codable, DecodableWithConfiguration {
    private enum Field: CodingKey { case clients, timeZone, days, date, estimated, hours }
    private struct Bin: Decodable { let tokens: UInt64 }
    let clients: [String]
    var estimated = [String]()
    var hours = [String: [String: [UInt64]]]()

    static func read(_ url: URL, locked: Locked, cache: LedgerCache<Self>) -> Self? {
        if let saved = cache.read() { return saved }
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped),
              let result = try? JSONDecoder().decode(Self.self, from: data, configuration: locked) else { return nil }
        cache.save(result)
        return result
    }

    // Only clients with a closed model row need their hourly distribution.
    init(from decoder: Decoder, configuration locked: Locked) throws {
        let source = try decoder.container(keyedBy: Field.self)
        clients = try source.decode([String].self, forKey: .clients)
        guard try source.decode(String.self, forKey: .timeZone) == "Asia/Shanghai" else { return }
        var names = [String: [String]]()
        for record in locked.contributions { names[record.date] = record.clients.map(\.client) }
        var days = try source.nestedUnkeyedContainer(forKey: .days)
        while !days.isAtEnd {
            let day = try days.nestedContainer(keyedBy: Field.self)
            let date = try day.decode(String.self, forKey: .date)
            guard date <= locked.lockedThrough else { continue }
            if try day.decodeIfPresent(Bool.self, forKey: .estimated) == true { estimated.append(date) }
            guard let clients = names[date] else { continue }
            let bins = try day.nestedContainer(keyedBy: HourKey.self, forKey: .hours)
            var weights = [String: [UInt64]]()
            for client in clients where weights[client] == nil {
                let key = HourKey(stringValue: client)
                weights[client] = try bins.decodeIfPresent([Bin].self, forKey: key)?.map(\.tokens)
            }
            hours[date] = weights
        }
    }
}

extension LedgerAnalytics {
    // Rebuild the complete closed interval from the current lock, including previously
    // native clients. Absent cells are zero, not an invitation to replay a local counter.
    init(locked data: Locked, hourly: SeasonalHistory?, pricing: Pricing) throws {
        self.init(pricing: pricing, through: data.lockedThrough, names: hourly?.clients ?? TokenSource.clients)
        let closed = data.contributions.filter { $0.date <= data.lockedThrough }.sorted { $0.date < $1.date }
        pricing.prepare(closed.flatMap { $0.clients.map(\.modelId) })
        excludedDays = try (hourly?.estimated ?? []).map(Self.number)
        for date in data.builtinRecoveries?.flatMap({ $0.estimatedDates ?? [] }) ?? [] {
            excludedDays.append(try Self.number(date))
        }
        for record in closed {
            let day = try Self.number(record.date)
            if first == 0 { first = day }
            try require(record.clients.reduce(0) { $0 + $1.tokens.usage.processed } == record.totals.processedTokens,
                        "锁定用量明细与总量不符 · \(record.date)")
            locked += 1
            let bins = hourly?.hours[record.date] ?? [:]
            insert(record.clients.map(TokenDay.Line.init), day: day, settled: true) { name in
                (bins[name] ?? [], [])
            }
        }
    }

    private mutating func insert(_ lines: [TokenDay.Line], day: Int, settled: Bool,
                                 slots: (String) -> ([UInt64], [Amount])) {
        let groups = Dictionary(grouping: lines, by: \.client)
        for name in groups.keys.sorted() {
            let c = client(name)
            let entries = groups[name]!
            let (weights, bins) = slots(name)
            let isToday = day == today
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
                rows.append(ModelDay(day: day, model: id, sum: amount, hours: include ? weights : [],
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
        for (day, index) in zip(snapshot.days, replaced) {
            if first == 0 || index < first { first = index }
            if index == today {
                observedAt = Date(timeIntervalSince1970: Double(day.observedThrough) / 1000)
                for name in snapshot.names { sources[name] = day.source }
            }
            let live = index == today
            insert(day.lines, day: index, settled: false) { name in
                let hours = day.hours[name] ?? []
                let bins = live ? hours.map { Amount($0.usage, $0.calls ?? 0, Decimal($0.cost ?? 0), nil) } : []
                return (hours.map(\.tokens), bins)
            }
        }
        rows.sort { ($0.day, $0.model) < ($1.day, $1.model) }
        if includeTail {
            var positions = [String: Int](), latest: UInt64 = 0
            for row in snapshot.increments {
                add(row, positions: &positions)
                if row.day == today {
                    latest = max(latest, row.ms)
                    if sources[row.client]?.hasSuffix("本机增量") == true { continue }
                    sources[row.client] = (sources[row.client].map { $0 + " + " } ?? "") + "本机增量"
                }
            }
            if latest > 0 { nativeDate = Date(timeIntervalSince1970: Double(latest) / 1000) }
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
    private var previousSources: [String]?

    package init(base: URL = home, source: TokenSource? = nil) {
        self.base = base
        self.source = source ?? TokenSource(base: base)
    }

    package func load(root: URL = LedgerPulse.root, force: Bool = false, now: Date = Date(),
                      includeTail: Bool = true, captured: TokenSnapshot? = nil) async throws -> LedgerAnalytics {
        let sources = try ConfigFile(root: root).read()?.usage.sources ?? UsageConfig.available(in: base)
        let useDSH = sources.contains("dsh")
        let force = force || previousSources != sources || root != previousRoot
        let binary = root.appending(path: "history.bin")
        let lockedURL = base.appending(path: ".codex/tokscale-token-report/locked-history.json")
        let hoursURL = base.appending(path: ".dsh/token-overview/hourly-history.json")
        let catalogs = Pricing.files(base, includeDSH: useDSH)
        let inputs = useDSH ? [FileStamp(lockedURL), FileStamp(hoursURL)] : [FileStamp(binary)]
        let current = inputs + catalogs.primaryStamps + catalogs.fallback.map(FileStamp.init)
        let refresh = force || current != stamps || history == nil
        let locked = refresh && useDSH && lockedURL.exists ? try lockedURL.decode(Locked.self) : nil
        if refresh && locked == nil {
            let bytes = try binary.exists ? Data(contentsOf: binary, options: .alwaysMapped) : History.empty()
            history = try LedgerAnalytics(History(bytes), pricing: Pricing.read(base, sources: catalogs))
        }
        let through = locked?.lockedThrough ?? history?.lockedThrough ?? ""
        // Never start a loopback request or open an external report for a local-only ledger.
        async let live = useDSH && captured == nil ? source.snapshot(root: root, after: through, now: now, force: force) : nil
        if let locked {
            let cache = LedgerCache<SeasonalHistory>(base.ledgerCache.appending(path: "weights.json"),
                                                    inputs: inputs)
            let hours = SeasonalHistory.read(hoursURL, locked: locked, cache: cache)
            history = try LedgerAnalytics(locked: locked, hourly: hours, pricing: Pricing.read(base, sources: catalogs))
        }
        if refresh {
            previousRoot = root
            previousSources = sources
            stamps = current
        }
        guard var book = history else { throw Problem("账本尚未准备好") }
        if useDSH, let snapshot = try await live ?? captured, !snapshot.days.isEmpty || lockedURL.exists {
            try require(snapshot.lockedThrough == through, "锁定日期已更新，请重新对账。")
            try book.apply(snapshot, now: now, includeTail: includeTail)
        } else {
            let log = root.appending(path: "usage.log")
            try book.append(log.exists ? Data(contentsOf: log, options: .alwaysMapped) : Data(), now: now)
        }
        return book
    }
}
