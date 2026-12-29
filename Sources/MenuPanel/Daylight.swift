import AppKit

package extension NSColor {
    convenience init(rgb value: Int) {
        self.init(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 255) / 255,
                  blue: CGFloat(value & 255) / 255, alpha: 1)
    }
}

package enum Daylight {
    package static let canvas = NSColor(rgb: 0xFFFFFF)
    package static let grouped = NSColor(rgb: 0xF4F4F6)
    package static let inset = NSColor(rgb: 0xF9F9FB)
    package static let pill = NSColor(rgb: 0xF1F1F4)
    package static let pillHover = NSColor(rgb: 0xE9E9EE)
    package static let segTrack = NSColor(rgb: 0xE6E6EB)
    package static let selection = NSColor(rgb: 0xECECEF)
    package static let line = NSColor(rgb: 0xE3E3E8)
    package static let lineSoft = NSColor(rgb: 0xECECF0)
    package static let ink = NSColor(rgb: 0x1C1C21)
    package static let ink2 = NSColor(rgb: 0x4B4B53)
    package static let control = NSColor(rgb: 0x63636B)
    package static let muted = NSColor(rgb: 0x68686F)
    package static let faint = NSColor(rgb: 0xB4B4BC)
    package static let graphite = NSColor(rgb: 0x45474E)
    package static let done = NSColor(rgb: 0x5B8A74)
    package static let waiting = NSColor(rgb: 0xAE7D53)
    package static let failed = NSColor(rgb: 0xA9605A)
    package static let destructive = NSColor(rgb: 0xD64545)
    package static let merged = NSColor(rgb: 0x786BA3)
    package static let switchOff = NSColor(rgb: 0xD8D8DF)

    package static let series = [0x45474E, 0x7089B0, 0x7CABB9, 0x5B8A74, 0x747BA8, 0x857BA9, 0xA986AE, 0x85858D].map(NSColor.init(rgb:))
    package static let heat = [0xEBEDF0, 0xB2D3B7, 0x89AF8E, 0x729476, 0x48664E].map(NSColor.init(rgb:))

    package static func quota(_ remaining: Double, elapsed: Double? = nil) -> NSColor {
        if remaining < 20 { return failed }
        if remaining <= 35 || (elapsed.map { 100 - remaining > 100 * $0 } ?? false) { return waiting }
        return graphite
    }

    // The reset belongs to this window. A missing reset supplies no clock tick.
    package static func elapsed(reset: Date?, seconds: Int, now: Date) -> Double? {
        guard let reset, seconds > 0 else { return nil }
        return min(1, max(0, 1 - reset.timeIntervalSince(now) / Double(seconds)))
    }
}

package enum TokenUnit: String, Sendable, CaseIterable, Equatable {
    case million, chinese
    package var label: String { self == .million ? "M" : "万/亿" }
}

package enum Display {
    package static let unitKey = "token-unit"
    package static func savedUnit(_ store: UserDefaults? = UserDefaults(suiteName: "app.bigbrother.mac")) -> TokenUnit {
        store?.string(forKey: unitKey).flatMap(TokenUnit.init(rawValue:)) ?? .million
    }
    package static func count(_ n: Double, unit: TokenUnit = .million, compact: Bool = false) -> String {
        guard n.isFinite && n != 0 else { return "0" }
        let sign = n < 0 ? "-" : ""
        let value = abs(n)
        if value < 10_000 {
            let whole = value.rounded()
            if whole < 10_000 { return sign + grouped(String(format: "%.0f", whole)) }
        }
        switch unit {
        case .million:
            if value < 1_000_000 {
                let k = (value / 1e3 * 10).rounded() / 10
                if k < 1000 {
                    let text = String(format: "%.1f", k)
                    return sign + (compact ? trimZeros(text) : text) + "K"
                }
            }
            let m = value / 1e6
            let text: String
            if compact {
                text = m >= 100 ? String(format: "%.0f", m.rounded()) :
                    trimZeros(String(format: m >= 10 ? "%.1f" : "%.2f", m))
            } else {
                let small = m < 10 && (m * 100).rounded() < 1000
                text = String(format: small ? "%.2f" : "%.1f", m)
            }
            return sign + grouped(text) + "M"
        case .chinese:
            if value < 100_000_000 {
                let w = (value / 1e4 * 100).rounded() / 100
                if w < 10_000 {
                    let text = String(format: "%.2f", w)
                    return sign + grouped(compact ? trimZeros(text) : text) + "万"
                }
            }
            let text = String(format: "%.2f", value / 1e8)
            return sign + grouped(compact ? trimZeros(text) : text) + "亿"
        }
    }
    private static func trimZeros(_ text: String) -> String {
        guard text.contains(".") else { return text }
        var out = text
        while out.last == "0" { out.removeLast() }
        if out.last == "." { out.removeLast() }
        return out
    }
    private static func grouped(_ text: String) -> String {
        let dot = text.firstIndex(of: ".")
        let head = dot.map { text[..<$0] } ?? text[...]
        guard head.count > 3 else { return text }
        var out = ""
        out.reserveCapacity(text.count + head.count / 3)
        var left = head.count
        for ch in head {
            out.append(ch)
            left -= 1
            if left > 0 && left % 3 == 0 { out.append(",") }
        }
        if let dot { out.append(contentsOf: text[dot...]) }
        return out
    }
    package static func percent(_ n: Double) -> String {
        n > 0 && n < 1 ? "<1%" : String(format: "%.0f%%", n)
    }
    package static func date(_ date: Date, _ pattern: String = "HH:mm") -> String {
        let style = DateFormatter()
        style.locale = Locale(identifier: "zh_CN")
        style.timeZone = TimeZone(identifier: "Asia/Shanghai")
        style.dateFormat = pattern
        return style.string(from: date)
    }
    package static func reset(_ date: Date?, now: Date) -> String {
        guard let date else { return "—" }
        let minutes = Int(ceil(date.timeIntervalSince(now) / 60))
        if minutes <= 0 { return "待刷新" }
        if minutes < 60 { return "\(minutes)m 后重置" }
        if minutes < 24 * 60 { return "\(minutes / 60)h \(minutes % 60)m 后重置" }
        return Self.date(date, "EEE HH:mm") + " 重置"
    }
    package static func elapsed(_ seconds: Int?) -> String {
        guard let n = seconds, n >= 0 else { return "—" }
        if n >= 3600 { return "\(n / 3600)h \(n / 60 % 60)m" }
        return String(format: "%02d:%02d", n / 60, n % 60)
    }
}
