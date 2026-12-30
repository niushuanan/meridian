import Foundation

package enum DigestGranularity: String, CaseIterable, Sendable {
    case day, week, month
    var component: Calendar.Component {
        switch self { case .day: .day; case .week: .weekOfYear; case .month: .month }
    }
}

// Half-open calendar intervals keep midnight and daylight-saving changes unambiguous.
package struct DigestWindow: Sendable {
    package static let supportedHours = [1, 3, 6, 12, 24]
    package let rollingHours: Int?
    package let granularity: DigestGranularity
    package let offset: Int
    package let start, end: Date
    package let calendar: Calendar
    private let now: Date

    package init(_ granularity: DigestGranularity, now: Date = Date(), offset: Int = 0, timeZone: TimeZone = .current) {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = timeZone
        cal.firstWeekday = 2
        cal.minimumDaysInFirstWeek = 4
        let unit = granularity.component
        let base = cal.dateInterval(of: unit, for: now)!.start
        let first = cal.date(byAdding: unit, value: offset, to: base)!
        rollingHours = nil
        self.now = now
        self.offset = offset
        self.granularity = granularity
        calendar = cal
        start = first
        end = cal.date(byAdding: unit, value: 1, to: first)!
    }

    private init(hours: Int, now: Date, timeZone: TimeZone) {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = timeZone
        calendar = cal
        self.now = now
        rollingHours = hours
        granularity = .day
        offset = 0
        start = now.addingTimeInterval(-Double(hours * 3600))
        end = now
    }

    package static func rolling(hours: Int, now: Date = Date(), timeZone: TimeZone = .current) -> Self {
        precondition(supportedHours.contains(hours))
        return Self(hours: hours, now: now, timeZone: timeZone)
    }

    package func shifted(by n: Int) -> Self {
        guard rollingHours == nil else { return self }
        return Self(granularity, now: now, offset: min(0, offset + n), timeZone: calendar.timeZone)
    }
    package var canAdvance: Bool { offset < 0 }
    package func canRetreat(earliest: Date?) -> Bool {
        guard rollingHours == nil, let earliest else { return false }
        return earliest < start
    }
    package static func minimumOffset(_ granularity: DigestGranularity, now: Date, earliest: Date?,
                                      timeZone: TimeZone = .current) -> Int {
        guard let earliest, earliest < now else { return 0 }
        let current = Self(granularity, now: now, offset: 0, timeZone: timeZone)
        let origin = Self(granularity, now: earliest, offset: 0, timeZone: timeZone)
        guard origin.start < current.start else { return 0 }
        switch granularity {
        case .day: return current.calendar.dateComponents([.day], from: current.start, to: origin.start).day ?? 0
        case .week: return (current.calendar.dateComponents([.day], from: current.start, to: origin.start).day ?? 0) / 7
        case .month: return current.calendar.dateComponents([.month], from: current.start, to: origin.start).month ?? 0
        }
    }
    package func includes(_ date: Date) -> Bool {
        date >= start && (rollingHours == nil ? date < end : date <= end)
    }

    package var key: String {
        if let rollingHours { return "rolling-\(rollingHours)h" }
        let c = calendar.dateComponents([.year, .month, .day, .yearForWeekOfYear, .weekOfYear], from: start)
        switch granularity {
        case .day: return String(format: "day-%04d-%02d-%02d", c.year!, c.month!, c.day!)
        case .week: return String(format: "week-%04d-W%02d", c.yearForWeekOfYear!, c.weekOfYear!)
        case .month: return String(format: "month-%04d-%02d", c.year!, c.month!)
        }
    }
    package func stamp(_ date: Date, time: Bool = false) -> String {
        let p = calendar.dateComponents([.month, .day, .hour, .minute], from: date)
        return time ? String(format: "%02d:%02d", p.hour!, p.minute!) : String(format: "%02d/%02d", p.month!, p.day!)
    }
    package var name: String {
        if let rollingHours { return "近 \(rollingHours) 小时" }
        let current = offset == 0
        switch granularity {
        case .day: return current ? "今天" : "昨天"
        case .week: return current ? "本周" : "上周"
        case .month: return current ? "本月" : "上月"
        }
    }
    private var dates: String {
        switch granularity {
        case .day: stamp(start)
        case .week: stamp(start) + "–" + stamp(end.addingTimeInterval(-1))
        case .month: "\(calendar.component(.month, from: start)) 月"
        }
    }
    package func title(compact: Bool = false) -> String {
        if rollingHours != nil { return name }
        let prefix = offset >= -1 ? name + (compact ? " " : " · ") : ""
        switch granularity {
        case .day:
            let weekday = ["日", "一", "二", "三", "四", "五", "六"][calendar.component(.weekday, from: start) - 1]
            return prefix + dates + (compact ? "" : " 周" + weekday)
        case .week: return prefix + dates
        case .month:
            let year = calendar.component(.year, from: start), month = calendar.component(.month, from: start)
            return compact ? String(format: "%04d/%02d", year, month) : "\(prefix)\(year)年\(month)月"
        }
    }
}
