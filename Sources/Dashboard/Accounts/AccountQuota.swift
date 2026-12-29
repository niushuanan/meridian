import SwiftUI
import WorkbenchCore
import MenuPanel

// Average each window over its own respondents. Zero remaining is still a reading.
struct AccountPool {
    let members: Int
    let windows: [(title: String, count: Int, remaining: Double)]

    init(cards: [LoginCard], now: Date) {
        let rows = cards.map { $0.readings(at: now) }.filter { !$0.isEmpty }
        members = rows.count
        let readings = rows.flatMap { $0 }
        var periods = [Int]()
        for window in readings where !periods.contains(window.seconds) { periods.append(window.seconds) }
        windows = periods.sorted().map { duration in
            let values = readings.filter { $0.seconds == duration }
            let sum = values.reduce(0.0) { $0 + $1.remaining }
            return (values[0].label, values.count, sum / Double(values.count))
        }
    }
}

extension LoginCard {
    func readings(at now: Date) -> [UsageWindow] {
        quota?.windows.filter { ($0.reset ?? .distantFuture) > now } ?? []
    }
}

struct AccountPoolStrip: View {
    let pool: AccountPool
    var body: some View {
        HStack(spacing: 16) {
            Text("账号池均值（\(pool.members) 个官方账号）").ui(12, .medium, Theme.ink2)
            Spacer(minLength: 0)
            ForEach(pool.windows.indices, id: \.self) { i in
                let item = pool.windows[i]
                HStack(spacing: 8) {
                    Text(item.title + " 均剩 " + Display.percent(item.remaining)).ui(11.5, .regular, Theme.control)
                    ShareBar(fraction: item.remaining / 100, color: Theme.graphite).frame(width: 68)
                }.help("\(item.count) 个账号提供了 \(item.title) 读数")
            }
        }.padding(.horizontal, 14).frame(minHeight: 32).insetWell(radius: 8, color: Theme.grouped)
    }
}

struct AccountQuota: View {
    let card: LoginCard
    let now: Date
    var flexible = false
    static let width: CGFloat = 132
    private var windows: [UsageWindow] { card.readings(at: now) }

    var body: some View {
        HStack(spacing: 0) {
            if windows.isEmpty {
                Text("额度待刷新").ui(11.5, .regular, Theme.control)
                Spacer(minLength: 0)
            } else {
                slot(short: true)
                slot(short: false)
            }
        }.frame(width: flexible ? nil : Self.width * 2, alignment: .leading)
            .help(card.quota.map { "更新于 " + Display.date($0.updated, "MM/dd HH:mm") } ?? "刷新额度后可查看剩余用量")
    }

    private func slot(short: Bool) -> some View {
        let duration = short ? 18000 : 604800
        let standard = short ? "5h" : "7d"
        let readings = windows.filter { ($0.seconds < 86400) == short }
        return VStack(alignment: .leading, spacing: 5) {
            if readings.isEmpty {
                Text("无 \(standard) 读数").ui(11.5, .regular, Theme.control)
            }
            ForEach(readings, id: \.seconds) { window in
                let elapsed = Daylight.elapsed(reset: window.reset, seconds: window.seconds, now: now)
                let tone = Color(nsColor: Daylight.quota(window.remaining, elapsed: elapsed))
                HStack(spacing: 4) {
                    if flexible || window.seconds != duration {
                        Text(window.label).ui(11, .regular, Theme.control)
                    }
                    Text(Display.percent(window.remaining)).ui(12, .semibold, tone)
                    Spacer(minLength: 0)
                    if let reset = window.reset {
                        Text(resetLabel(reset)).ui(11, .regular, Theme.control)
                            .help(Display.reset(reset, now: now))
                    } else if window.remaining == 100 {
                        Text("满额").ui(11, .regular, Theme.control)
                    }
                }
                QuotaBar(remaining: window.remaining, elapsed: elapsed, flexible: flexible)
            }
        }.padding(.trailing, flexible ? (short ? 14 : 0) : 14)
            .frame(width: flexible ? nil : Self.width, alignment: .leading)
            .frame(maxWidth: flexible ? .infinity : nil, alignment: .leading)
    }

    private func resetLabel(_ date: Date) -> String {
        let minutes = Int(ceil(date.timeIntervalSince(now) / 60))
        if minutes >= 1440 { return Display.date(date, "EEE") }
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60)h\(minutes % 60)m"
    }
}
