import Foundation
import Darwin

public struct LedgerPulse: Sendable {
    public static let root = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/BigBrother")
    package static let native = ["codex", "antigravity-extension"]
    package var sequence: UInt64 = 0
    package var day = "", lastDate = ""
    package var today: UInt64 = 0, cached: UInt64 = 0
    package var hours = [UInt64](repeating: 0, count: 24)
    package var sources = [String]()
    package var todayForecast: TodayForecast?
    package var isReady = false
    package init() {}

    // Live DSH totals can change without a new local journal sequence.
    package struct Totals: Codable, Equatable, Sendable {
        let day: String
        let today, cached: UInt64
        package init(day: String, today: UInt64, cached: UInt64) {
            self.day = day
            self.today = today
            self.cached = cached
        }
    }
    package var totals: Totals { Totals(day: day, today: today, cached: cached) }

    mutating func add(_ item: DayTotal) {
        today += item.tokens
        cached += item.cached
        sources.append(item.client)
        for i in hours.indices { hours[i] += item.hourly(i) }
    }

    package func projected(_ snapshot: TokenSnapshot) -> Self {
        guard snapshot.today == day else { return self }
        let base = snapshot.days.first { $0.date == day }
        var value = LedgerPulse()
        value.day = day
        value.isReady = isReady
        value.lastDate = lastDate
        value.sequence = sequence
        if let base {
            value.sources = snapshot.names
            for line in base.lines {
                value.today += line.usage.processed
                value.cached += line.usage.cache + line.usage.write
            }
            for slots in base.hours.values {
                for i in slots.indices { value.hours[i] += slots[i].tokens }
            }
        }
        let todayIndex = LocalDay.index(day)
        for row in snapshot.increments where row.day == todayIndex {
            if !value.sources.contains(row.client) { value.sources.append(row.client) }
            value.today += row.usage.processed
            value.cached += row.usage.cache + row.usage.write
            value.hours[row.hour] += row.usage.processed
        }
        if let forecast = snapshot.forecast, forecast.date == day, let prediction = forecast.prediction("all") {
            value.todayForecast = TodayForecast(actual: value.today, measured: value.hours,
                                               remaining: prediction.roundedRemaining, cutoff: forecast.observationHour,
                                               prediction: prediction)
        }
        return value
    }
}

package struct ProcessSample: Sendable {
    package let footprint, rss: UInt64
    package let written: UInt64
    package init?(_ pid: pid_t = getpid()) {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            proc_pid_rusage(pid, RUSAGE_INFO_V4, UnsafeMutableRawPointer($0).assumingMemoryBound(to: rusage_info_t?.self))
        }
        guard result == 0 else { return nil }
        footprint = info.ri_phys_footprint
        rss = info.ri_resident_size
        written = info.ri_diskio_byteswritten
    }
}
