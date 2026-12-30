import SwiftUI
import WorkbenchCore
import MenuPanel

extension LoginCard {
    func readings(at now: Date) -> [UsageWindow] {
        quota?.windows.filter { ($0.reset ?? .distantFuture) > now } ?? []
    }
}

struct AccountQuota: View {
    let card: LoginCard
    let now: Date
    var flexible = false
    var firstWidth: CGFloat = 132
    var secondWidth: CGFloat = 132
    private var windows: [UsageWindow] { card.readings(at: now) }

    var body: some View {
        HStack(spacing: 0) {
            if windows.isEmpty {
                Text("额度待刷新").ui(11.5, .regular, Theme.control)
                Spacer(minLength: 0)
            } else {
                slot(short: true, width: firstWidth)
                slot(short: false, width: secondWidth)
            }
        }.frame(width: flexible ? nil : firstWidth + secondWidth, alignment: .leading)
            .help(card.quota.map { "更新于 " + Display.date($0.updated, "MM/dd HH:mm") + " · 每 5 分钟自动刷新" } ?? "每 5 分钟自动刷新，也可手动刷新查看剩余用量")
    }

    private func slot(short: Bool, width: CGFloat) -> some View {
        let duration = short ? 18000 : 604800
        let standard = short ? "5h" : "7d"
        let readings = windows.filter { ($0.seconds < 86400) == short }
        let barWidth = min(126, width - 20)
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
                QuotaBar(remaining: window.remaining, elapsed: elapsed, flexible: true)
            }
        }
        .frame(width: flexible ? nil : barWidth, alignment: .leading)
        .padding(.trailing, flexible ? (short ? 14 : 0) : 0)
        .frame(width: flexible ? nil : width, alignment: .leading)
        .frame(maxWidth: flexible ? .infinity : nil, alignment: .leading)
    }

    private func resetLabel(_ date: Date) -> String {
        let minutes = Int(ceil(date.timeIntervalSince(now) / 60))
        if minutes >= 1440 { return Display.date(date, "EEE") }
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60)h\(minutes % 60)m"
    }
}
