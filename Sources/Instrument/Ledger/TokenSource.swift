import Foundation

package struct TokenSnapshot: Sendable {
    package let names: [String]
    package let days: [TokenDay]
    package let forecast: Forecast?
    package let lockedThrough: String
    package var log: ResponseTail
    package let today: String

    package var increments: [ResponseTail.Response] {
        let start = LocalDay.index(lockedThrough) ?? -1
        guard let end = LocalDay.index(today) else { return [] }
        var cutoffs = [Int: UInt64]()
        for day in days {
            if let index = LocalDay.index(day.date) { cutoffs[index] = day.observedThrough }
        }
        return log.rows.filter { row in
            let day = row.day
            return day > start && day <= end && row.ms > (cutoffs[day] ?? 0)
        }
    }
}

// Both processes poll the same local, read-only endpoint. A burst of appends only advances
// the log cursor; the disk report is decoded again on file replacement or modification.
package actor TokenSource {
    package static let clients = ["codex", "claude", "opencode", "workbuddy", "zcode", "dsh", "antigravity-cli", "antigravity-extension"]
    private let folder, cache: URL
    private let clientTotalsOnly: Bool
    private let fetch: @Sendable () async -> TokenStatus?
    private var lastFetch = Date.distantPast
    private var status: TokenStatus?
    private var pending: Task<TokenStatus?, Never>?
    private var previous = [FileStamp?]()
    private var cachedDate = "", cachedLock = ""
    private var local = [TokenDay]()
    private var samples = [Hourly.Day]()
    private var localForecast: Forecast?
    private var names = clients
    private var log = ResponseTail()

    package init(base: URL = home, clientTotalsOnly: Bool = false,
                 fetch: @Sendable @escaping () async -> TokenStatus? = TokenStatus.read) {
        self.clientTotalsOnly = clientTotalsOnly
        folder = base.appending(path: ".dsh/token-overview")
        cache = base.ledgerCache
        self.fetch = fetch
    }

    private func refreshDisk(today: String, after lock: String, slot: ActiveSlot?, online: Bool) {
        let report = slot?.directory(folder).appending(path: "dashboard.data.json")
        let hourly = folder.appending(path: "hourly-history.json")
        let forecast = folder.appending(path: "forecast.json")
        let stamps = [FileStamp(hourly), FileStamp(forecast), report.flatMap(FileStamp.init),
                      FileStamp(folder.appending(path: "active.json"))]
        guard stamps != previous || cachedDate != today || cachedLock != lock || (!online && local.isEmpty) else { return }
        previous = stamps
        cachedDate = today
        cachedLock = lock
        localForecast = try? forecast.decode(Forecast.self)
        let history = try? Hourly.recent(hourly, after: lock)
        samples = history?.days.filter { $0.date > lock && $0.date <= today } ?? []
        names = history?.clients ?? Self.clients
        local = []
        if online && samples.allSatisfy({ $0.date == today }) { return }
        let dashboard = report.flatMap {
            try? DailyReport.recent($0, after: lock, clientTotalsOnly: clientTotalsOnly, cache: cache)
        }
        var dates = samples.map(\.date)
        for day in dashboard?.days ?? [] where day > lock && day <= today && !dates.contains(day) { dates.append(day) }
        for date in dates.sorted() {
            let sample = samples.first { $0.date == date }
            let through = sample?.observedThrough ?? history?.updatedAt ?? slot?.generatedAt ?? 0
            if let day = dashboard?.day(date, through: through) { local.append(day) }
            else if let sample {
                let lines = sample.clients.map { TokenDay.Line($0.name, "", "", $0.sum.usage, $0.sum.calls ?? 0, $0.sum.cost) }
                local.append(TokenDay(date: date, observedThrough: through, lines: lines, source: "小时快照"))
            }
        }
    }

    package func snapshot(root: URL, after lock: String, now: Date = Date(), force: Bool = false) async throws -> TokenSnapshot {
        let day = Int(now.timeIntervalSince1970 + 28800) / 86400
        let today = LocalDay.string(day)
        if force || cachedDate != today || now.timeIntervalSince(lastFetch) >= 10 {
            let request = pending ?? Task { await fetch() }
            pending = request
            status = await request.value
            pending = nil
            lastFetch = now
        }
        let online = status?.day(today) != nil
        refreshDisk(today: today, after: lock, slot: ActiveSlot.read(folder), online: online)
        let forecast = [status?.forecast, localForecast].compactMap { $0 }.filter { $0.date == today }
            .max { $0.generatedAt < $1.generatedAt }
        var dates = local.map(\.date)
        for date in (status?.usage?.map(\.date) ?? []) + [today] where !dates.contains(date) { dates.append(date) }
        var days = [TokenDay]()
        for date in dates.sorted() where date > lock && date <= today {
            guard var item = status?.day(date) ?? local.first(where: { $0.date == date }) else { continue }
            item.attach(samples.first { $0.date == date }, forecast: forecast)
            days.append(item)
        }
        let url = root.appending(path: "usage.log")
        let start = UInt64((day * 86400 - 28800) * 1000)
        let earliest = days.map(\.observedThrough).min() ?? start - 1
        try log.update(url, after: earliest, checkpoint: cache.appending(path: "responses.json"))
        return TokenSnapshot(names: names, days: days, forecast: forecast, lockedThrough: lock,
                             log: log, today: today)
    }
}

extension DailyReport {
    private struct Unlocked: Codable {
        let after: String
        let report: DailyReport
    }

    // The offline report is a column store. Closed dates already come from Locked.
    static func recent(_ url: URL, after lock: String, clientTotalsOnly: Bool, cache: URL) throws -> Self {
        if clientTotalsOnly || lock.isEmpty { return try read(url, clientTotalsOnly: clientTotalsOnly) }
        let disk = LedgerCache<Unlocked>(cache.appending(path: "recent.json"), inputs: [FileStamp(url)])
        if let saved = disk.read(), saved.after == lock { return saved.report }
        let source = try read(url, clientTotalsOnly: false)
        let start = source.days.firstIndex { $0 > lock } ?? source.days.count
        guard start > 0 else { return source }
        func suffix(_ series: Series) -> Series { series.mapValues { Array($0.dropFirst(start)) } }
        let report = Self(days: Array(source.days.dropFirst(start)), modelCatalog: source.modelCatalog,
                          dailyModels: source.dailyModels.mapValues(suffix), dailyClients: source.dailyClients.mapValues(suffix))
        disk.save(Unlocked(after: lock, report: report))
        return report
    }

    // The resident needs only per-client totals. DSH emits them before the large model series.
    // A changed key order or pretty-printed report falls back to the ordinary full decoder.
    static func read(_ url: URL, clientTotalsOnly: Bool) throws -> DailyReport {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        let decoder = JSONDecoder()
        if clientTotalsOnly, let models = data.range(of: Data(#""dailyModels":"#.utf8)) {
            var summary = Data(data[..<models.upperBound])
            summary.append(contentsOf: "{}}".utf8)
            if let totals = try? decoder.decode(Self.self, from: summary) { return totals }
        }
        return try decoder.decode(Self.self, from: data)
    }
}

extension Hourly {
    // Compact chronological arrays are large. Retain the preamble and only the unlocked suffix.
    static func recent(_ url: URL, after date: String) throws -> Hourly {
        var bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        let marker = Data("{\"date\":\"\(date)\"".utf8)
        if let days = bytes.range(of: Data(#""days":["#.utf8)),
           let start = bytes.range(of: marker, options: .backwards, in: days.upperBound..<bytes.endIndex) {
            var suffix = Data(bytes[..<days.upperBound])
            suffix.append(bytes[start.lowerBound...])
            bytes = suffix
        }
        let history = try JSONDecoder().decode(Hourly.self, from: bytes)
        try require(history.timeZone == "Asia/Shanghai", "Expected Asia/Shanghai")
        return history
    }
}
