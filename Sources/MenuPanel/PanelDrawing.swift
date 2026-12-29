import AppKit
import Instrument

extension StatusPanel {
    @discardableResult private func text(_ value: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat,
                                        _ size: CGFloat = 12, _ color: NSColor = Daylight.ink,
                                        _ weight: NSFont.Weight = .regular, right: Bool = false) -> CGFloat {
        let label = value as NSString
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        let natural = label.size(withAttributes: [.font: font])
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = right ? .right : .left
        let rect = CGRect(x: x, y: (y - natural.height / 2).rounded(), width: width, height: ceil(natural.height))
        label.draw(in: rect, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
        return min(width, ceil(natural.width))
    }

    private func block(_ rect: CGRect, _ color: NSColor, radius: CGFloat = 12) {
        guard rect.width > 0 else { return }
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }

    private func hairline(at y: CGFloat) {
        Daylight.lineSoft.setFill()
        CGRect(x: 0, y: y, width: bounds.width, height: 0.5).fill()
    }

    private func symbol(_ name: String, at x: CGFloat, y: CGFloat, alpha: CGFloat = 0.65) {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .draw(in: CGRect(x: x, y: y, width: 16, height: 16), from: .zero, operation: .sourceOver,
                  fraction: alpha, respectFlipped: true, hints: nil)
    }

    func paint() {
        Daylight.canvas.setFill()
        bounds.fill()
        let box = layoutInfo
        if let context = NSGraphicsContext.current?.cgContext {
            BrandArt.emblem.draw(in: CGRect(x: 18, y: 13, width: 20, height: 20), context: context)
        }
        let word = text("Meridian", 47, 23, 108, 13.5, Daylight.ink, .semibold)
        let footprint = content.footprint > 0 ? "\(content.footprint) MB" : ""
        text(footprint, 57 + word, 23, 114, 11.5, Daylight.muted)
        if hovered == .refresh { block(.init(x: 359, y: 10, width: 26, height: 26), Daylight.pill, radius: 7) }
        symbol("arrow.up.right", at: 397, y: 15, alpha: hovered == .open(.token) ? 1 : 0.65)
        hairline(at: box.tokens.minY)
        for section in [box.accounts, box.pipeline, box.memory] { hairline(at: section.minY) }
        hairline(at: box.footer.minY)
        tokens(box.tokens.minY)
        text("Codex 账号", 18, box.accounts.minY + 22, 120, 12.5, Daylight.ink, .semibold)
        text("管理", 344, box.accounts.minY + 22, 70, 11.5, hovered == .open(.accounts) ? Daylight.ink : Daylight.muted, right: true)
        for (i, card) in content.accounts.prefix(3).enumerated() { account(card, box.accountRows[i].minY) }
        if content.accounts.isEmpty {
            text("在账号台添加或保存本机登录", 18, box.rosterEnd + 12, 340, 12, Daylight.control)
        }
        alerts(box.pipeline.minY)
        systemMemory(box.memory.minY)
        let foot = box.footer.midY
        text("打开 Meridian  ⌘O", 18, foot, 158, 12, hovered == .open(.token) ? Daylight.graphite : Daylight.ink2)
        text("命令栏  ⌘K", 223, foot, 100, 12, hovered == .commands ? Daylight.graphite : Daylight.ink2)
        text("退出", 362, foot, 52, 12, hovered == .quit ? Daylight.failed : Daylight.ink2, right: true)
    }

    private func tokens(_ y: CGFloat) {
        text("今日 Token", 18, y + 22, 120, 12.5, Daylight.ink, .semibold)
        let cost = content.cost.map { String(format: "$%.2f", $0) } ?? ""
        text([content.cache, cost].filter { !$0.isEmpty }.joined(separator: " · "), 140, y + 22, 274, 12, Daylight.done, .medium, right: true)
        let width = text(content.reading, 18, y + 50, 134, 21, Daylight.ink, .semibold)
        let prediction: String
        if let forecast = content.forecast, forecast.available {
            let left = Display.count(Double(forecast.predictedRemaining), unit: content.unit)
            let total = Display.count(Double(forecast.predictedTotal), unit: content.unit)
            prediction = "预计剩余 +\(left) → 全天 \(total)"
        } else { prediction = content.pulse.isReady ? "暂无预测" : "正在同步" }
        text(prediction, 29 + width, y + 52, 385 - width, 12.5, Daylight.ink2)
        if content.error.isEmpty { content.plot(.init(x: 18, y: y + 76, width: 396, height: 28)) }
        else { text(content.error, 18, y + 90, 396, 12, Daylight.waiting) }
    }

    private func account(_ card: QuickAccount, _ y: CGFloat) {
        let pending = content.pending == card.id
        let active = hovered == .account(card.id) || (pending && hovered == .cancel)
        if let context = NSGraphicsContext.current?.cgContext {
            let frame = NSRect(x: 18, y: y + 8, width: 16, height: 16)
            codexMark.draw(in: frame, context: context)
        }
        let width = text(card.title, 41, y + 16, 267, 12.5, Daylight.ink, .medium)
        text(card.plan, 49 + width, y + 16, 46, 11.5, Daylight.muted)
        if card.current {
            text("使用中", 360, y + 16, 54, 11.5, Daylight.done, .semibold, right: true)
        } else {
            let button = CGRect(x: 372, y: y + 5, width: 42, height: 22)
            block(button, active ? Daylight.ink : Daylight.line, radius: 6)
            if !active { block(button.insetBy(dx: 0.5, dy: 0.5), Daylight.canvas, radius: 5.5) }
            text(pending ? "取消" : "切换", 381, y + 16, 25, 11.5, active ? .white : Daylight.ink, .medium)
        }
        let meters = card.available(at: content.now)
        guard !meters.isEmpty else {
            text("额度待刷新（点右上 ↻ 拉取最新窗口）", 41, y + 35, 356, 11.5, Daylight.muted)
            return
        }
        for (i, meter) in meters.prefix(2).enumerated() {
            quota(meter, x: 18 + CGFloat(i * 204), y: y + 39, single: meters.count == 1)
        }
    }

    private func quota(_ meter: QuickAccount.Meter, x: CGFloat, y: CGFloat, single: Bool) {
        let left = meter.left
        let unit = meter.title.hasSuffix("h") ? 3600 : meter.title.hasSuffix("d") ? 86400 : 60
        let seconds = (Int(meter.title.prefix(while: \.isNumber)) ?? 0) * unit
        let elapsed = Daylight.elapsed(reset: meter.reset, seconds: seconds, now: content.now)
        let ink = left == 100 ? Daylight.done : Daylight.quota(left, elapsed: elapsed)
        text(meter.title + " 剩 " + Display.percent(left), x, y, 86, 11, ink, .medium)
        let rail = CGRect(x: single ? x + 94 : x, y: single ? y - 2 : y + 11, width: 192, height: 4)
        block(rail, Daylight.pill, radius: 2)
        block(.init(x: rail.minX, y: rail.minY, width: rail.width * left / 100, height: 4),
              ink, radius: 2)
        if let elapsed {
            let x = rail.minX + ((rail.width - 0.5) * elapsed * 2).rounded() / 2
            Daylight.muted.setFill()
            CGRect(x: x, y: rail.minY - 2, width: 0.5, height: rail.height + 4).fill()
        }
        if let date = meter.reset {
            let minutes = Int(ceil(date.timeIntervalSince(content.now) / 60))
            let hours = minutes < 60 ? "" : "\(minutes / 60)h"
            let reset = minutes >= 1440 ? Display.date(date, "EEE") + "重置" : "\(hours)\(minutes % 60)m 重置"
            text(reset, x + (single ? 293 : 89), y, 103, 11, Daylight.muted, right: true)
        }
    }

    private func alerts(_ y: CGFloat) {
        text("交付流水线 · \(content.tasks.count) 项待跟进", 18, y + 22, 305, 12.5, Daylight.ink, .semibold)
        text("查看", 344, y + 22, 70, 11.5, Daylight.muted, right: true)
        if content.tasks.isEmpty || !content.activityIssue.isEmpty {
            text(content.activityIssue.isEmpty ? "AI 一开工，进展就会跑来这里～" : content.activityIssue,
                 18, y + 49, 396, 12, Daylight.ink2)
            return
        }
        for (index, row) in layoutInfo.tasks.enumerated() {
            let event = content.tasks[index]
            let center = y + (row.frame.minY + row.barY) / 2 - 1
            let rect = CGRect(x: 42, y: center - row.textHeight / 2, width: PanelLayout.titleWidth, height: row.textHeight)
            if hovered == .task(event.taskID) {
                block(row.frame.offsetBy(dx: 0, dy: y).insetBy(dx: -5, dy: 0), Daylight.inset, radius: 7)
            }
            if event.source.canOpen {
                if hovered == .conversation(event.id) {
                    block(CGRect(x: 12, y: center - 14, width: 28, height: 28), Daylight.pill, radius: 7)
                }
                text("↗", 32, center - 9, 10, 9, Daylight.control, .medium)
            }
            (event.headline as NSString).draw(with: rect, options: PanelLayout.TaskRow.options,
                attributes: [.font: row.font, .foregroundColor: Daylight.ink, .paragraphStyle: row.style])
            if let context = NSGraphicsContext.current?.cgContext {
                let frame = CGRect(x: 18, y: center - 8.5, width: 17, height: 17)
                event.client.brand.artwork.draw(in: frame, context: context)
                let strip = CGRect(x: 42, y: y + row.barY, width: row.frame.width - 24, height: 3.5)
                ProgressStrip.draw(context, bounds: strip, fractions: [Double(event.progress) / 100], gap: 1)
            }
            let tone: NSColor = switch event.state {
            case .needsYou: Daylight.waiting
            case .blocked: Daylight.failed
            case .working: Daylight.graphite
            case .done: Daylight.done
            case .paused: Daylight.muted
            }
            text("\(event.progress)%", 266, center, 36, 12, Daylight.ink, .semibold, right: true)
            text(event.state.label, 305, center, 50, 11.5, tone, .medium, right: true)
            if event.state != .done {
                let confirming = confirmingTask == event.taskID
                let active = hovered == .finish(event.taskID)
                block(CGRect(x: 362, y: center - 11, width: 56, height: 22),
                      confirming ? Daylight.done : active ? Daylight.pill : Daylight.inset, radius: 6)
                text(finishTitle(event.taskID), 367, center, 50, 11.5, confirming ? .white : Daylight.done, .medium)
            }
        }
    }

    private func systemMemory(_ y: CGFloat) {
        text("本机内存", 18, y + 21, 64, 12.5, Daylight.ink, .semibold)
        guard let memory = content.memory, memory.total > 0 else {
            text("正在读取", 248, y + 21, 166, 12, Daylight.muted, right: true)
            return
        }
        let unit = 1_073_741_824.0
        let caption = String(format: "已用 %.1f / %.0f GB", Double(memory.used) / unit, Double(memory.total) / unit)
        let available = String(format: "剩 %.1f GB", Double(memory.remainingBytes) / unit)
        let tone: NSColor = switch memory.pressureLevel {
        case 1: Daylight.done
        case 2: Daylight.waiting
        case 4: Daylight.failed
        default: Daylight.muted
        }
        text(available, 84, y + 21, 105, 13, tone, .semibold)
        text(caption, 216, y + 21, 155, 12, Daylight.muted, right: true)
        text(memory.pressureLevel == 1 ? "正常" : memory.pressure, 376, y + 21, 38, 12, tone, .medium, right: true)
        let track = CGRect(x: 18, y: y + 39, width: 396, height: 4)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2).addClip()
        Daylight.pill.setFill()
        track.fill()
        let used = track.width * CGFloat(memory.used) / CGFloat(memory.total)
        let cached = track.width * CGFloat(memory.cached) / CGFloat(memory.total)
        Daylight.graphite.setFill()
        CGRect(x: track.minX, y: track.minY, width: used, height: track.height).fill()
        Daylight.done.setFill()
        CGRect(x: track.minX + used, y: track.minY, width: cached, height: track.height).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}
