import AppKit
import Instrument

package struct PanelContent: Sendable {
    package var pulse = LedgerPulse()
    package var accounts = [QuickAccount]()
    package var tasks = [WorkEvent]()
    package var pending = "", error = "", activityIssue = ""
    package var footprint = 0
    package var memory: PhysicalMemory?
    package var cost: Double?
    package var unit = TokenUnit.million
    package var now = Date()
    package var remaining = [UInt64]()
    package init() {}

    package var reading: String {
        pulse.isReady ? Display.count(Double(pulse.today), unit: unit) : "同步中"
    }

    package var todayActual: UInt64? { pulse.isReady ? pulse.today : nil }
    package var forecast: TodayForecast? {
        guard pulse.isReady else { return nil }
        if let forecast = pulse.todayForecast { return forecast }
        let seconds = (Int(now.timeIntervalSince1970) + 28800) % 86400
        return TodayForecast(actual: pulse.today, measured: pulse.hours, remaining: remaining,
                             cutoff: Double(seconds) / 3600)
    }
    package var predictedRemaining: UInt64? {
        guard let forecast, forecast.available else { return nil }
        return forecast.predictedRemaining
    }
    package var predictedTotal: UInt64? {
        guard let forecast, forecast.available else { return nil }
        return forecast.predictedTotal
    }
    package var segments: [TodayForecast.Bucket] { forecast?.segments ?? [] }
    package var remainingBytes: UInt64? { memory?.remainingBytes }
    package var remainingText: String {
        guard let remainingBytes else { return "正在读取" }
        return String(format: "%.2f GB", Double(remainingBytes) / 1_073_741_824)
    }

    var tokenSummary: String {
        guard let todayActual else { return "正在同步今日用量" }
        let used = "今日已用 \(todayActual.formatted()) Token"
        guard let forecast, forecast.available else { return used + "，暂无预测" }
        return used + "\n预计剩余 \(forecast.predictedRemaining.formatted())，全天预测 \(forecast.predictedTotal.formatted())"
    }

    func quotaSummary(_ card: QuickAccount) -> String {
        let meters = card.available(at: now)
        if meters.isEmpty { return "额度待刷新" }
        return meters.map { $0.title + " 剩余 " + Display.percent($0.left) + " · " + $0.countdown(at: now) }
            .joined(separator: "\n")
    }

    var cache: String {
        guard pulse.isReady, pulse.today > 0 else { return "" }
        return String(format: "缓存占比 %.1f%%", 100 * Double(pulse.cached) / Double(pulse.today))
    }

    func plot(_ rect: CGRect) {
        let bars = segments
        guard let top = bars.map(\.total).max(), top > 0, let context = NSGraphicsContext.current?.cgContext else { return }
        let step = rect.width / CGFloat(bars.count), scale = rect.height / CGFloat(top)
        context.saveGState()
        for (i, item) in bars.enumerated() {
            let x = rect.minX + step * (CGFloat(i) + 0.085)
            let actual = CGFloat(item.actual) * scale, left = CGFloat(item.predictedRemaining) * scale
            let bar = CGRect(x: x, y: rect.maxY - actual - left, width: step * 0.83, height: actual + left)
            guard bar.height > 0 else { continue }
            let corner = min(3, bar.height)
            context.saveGState()
            let top = CGRect(x: x, y: bar.minY, width: bar.width, height: bar.height + corner)
            context.clip(to: rect)
            context.addPath(CGPath(roundedRect: top, cornerWidth: corner, cornerHeight: corner, transform: nil))
            context.clip()
            context.setFillColor(Daylight.graphite.withAlphaComponent(0.10).cgColor)
            if left > 0 { context.fill(CGRect(x: x, y: bar.minY, width: bar.width, height: left)) }
            context.setFillColor(Daylight.graphite.cgColor)
            context.fill(.init(x: x, y: rect.maxY - actual, width: bar.width, height: actual))
            context.restoreGState()
        }
        context.restoreGState()
    }
}

package enum PanelAction: Equatable {
    case open(Page), account(String), task(String), conversation(Int64), finish(String), commands, refresh, cancel, about, quit
    package var message: Message? {
        switch self {
        case .open(let page): Message(.open, page)
        case .commands: Message(.assistant)
        case .account(let id): Message(.account, .accounts, id: id)
        case .task(let id): Message(.open, .pipeline, id: "work:" + id)
        case .conversation(let event): Message(.open, .pipeline, id: "conversation:\(event)")
        default: nil
        }
    }
}

package struct MenuQuota: Sendable {
    package static let interval: TimeInterval = 300
    package static let grace: TimeInterval = 20
    private var lastRequest = Date.distantPast

    package init() {}

    package mutating func shouldRefresh(accounts: [QuickAccount], loaded: Bool, now: Date = Date()) -> Bool {
        let limit = Self.interval - Self.grace
        guard now.timeIntervalSince(lastRequest) >= limit else { return false }
        if !loaded {
            lastRequest = now
            return true
        }
        guard !accounts.isEmpty else { return false }
        let stale = accounts.contains { card in
            if card.available(at: now).isEmpty { return true }
            guard let stamp = card.stamp else { return true }
            return now.timeIntervalSince(stamp) >= limit
        }
        guard stale else { return false }
        lastRequest = now
        return true
    }

    package mutating func noteRequested(_ now: Date = Date()) {
        lastRequest = now
    }
}
