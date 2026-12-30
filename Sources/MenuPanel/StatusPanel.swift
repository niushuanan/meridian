import AppKit
import Instrument

@MainActor package final class StatusPanel: NSView {
    let codexMark = BrandLogos.codex.artwork
    private(set) var layoutInfo: PanelLayout
    package var preferredSize: CGSize { layoutInfo.size }
    package lazy var openMain: () -> Void = { [unowned self] in self.activate(.open(.token)) }
    package var activate: (PanelAction) -> Void = { _ in }
    package var content: PanelContent {
        didSet {
            if confirmingTask != nil, content.tasks != oldValue.tasks || content.activityIssue != oldValue.activityIssue {
                confirmingTask = nil
            }
            let unchanged = oldValue.tasks.prefix(2).elementsEqual(content.tasks.prefix(2))
            let expired = content.accounts.prefix(3).contains {
                $0.available(at: oldValue.now).count != $0.available(at: content.now).count
            }
            if expired || !unchanged || content.accounts != oldValue.accounts || content.pending != oldValue.pending ||
                content.activityIssue != oldValue.activityIssue {
                layoutInfo = PanelLayout(content)
                setFrameSize(preferredSize)
                rebuild()
            }
            else { updateLabels() }
        }
    }
    private var actions = [(rect: NSRect, action: PanelAction?, label: (PanelContent) -> String)]()
    private(set) var hovered: PanelAction?
    private(set) var confirmingTask: String?
    private let refreshImage = NSImageView(frame: NSRect(x: 364, y: 15, width: 16, height: 16))

    package init(_ content: PanelContent) {
        self.content = content
        layoutInfo = PanelLayout(content)
        super.init(frame: NSRect(origin: .zero, size: layoutInfo.size))
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderColor = Daylight.line.cgColor
        layer?.borderWidth = 0.5
        refreshImage.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        refreshImage.contentTintColor = .black
        refreshImage.imageScaling = .scaleAxesIndependently
        refreshImage.imageAlignment = .alignCenter
        refreshImage.alphaValue = 0.65
        refreshImage.wantsLayer = true
        refreshImage.setAccessibilityElement(false)
        addSubview(refreshImage)
        rebuild()
    }
    required init?(coder: NSCoder) { nil }
    override package var isFlipped: Bool { true }
    override package var acceptsFirstResponder: Bool { true }

    private func target(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat,
                        _ action: PanelAction?, label: @escaping (PanelContent) -> String) {
        let rect = NSRect(x: x, y: y, width: width, height: height)
        let button = NSButton(frame: rect)
        button.title = ""
        button.isTransparent = true
        button.isBordered = false
        button.focusRingType = .none
        button.target = self
        button.action = #selector(pressed(_:))
        button.tag = actions.count
        actions.append((rect, action, label))
        addSubview(button)
    }

    private func rebuild() {
        for case let button as NSButton in subviews { button.removeFromSuperview() }
        actions.removeAll(keepingCapacity: true)
        let box = layoutInfo
        target(14, 0, 150, 46, .about) { _ in "关于 Meridian" }
        target(356, 6, 32, 34, .refresh) { _ in "刷新本机数据和 Codex 额度" }
        target(389, 6, 32, 34, nil) { _ in "打开 Meridian" }
        target(14, box.tokens.minY, 404, box.tokens.height, .open(.token)) {
            $0.tokenSummary + "\n每 3 小时一柱，浅色表示预计剩余"
        }
        target(14, box.accounts.minY, 404, 36, .open(.accounts)) { _ in "管理 Codex 账号" }
        for (i, card) in content.accounts.prefix(3).enumerated() {
            let pending = card.id == content.pending
            let action: PanelAction = card.current ? .open(.accounts) : pending ? .cancel : .account(card.id)
            let label = card.current ? "当前账号" : pending ? "取消预约" : "切换至"
            let row = box.accountRows[i]
            target(row.minX, row.minY, row.width, row.height, action) {
                label + " " + card.title + "\n" + $0.quotaSummary(card)
            }
        }
        if content.accounts.isEmpty {
            let start = box.rosterEnd
            target(14, start, 404, box.accounts.maxY - start, .open(.accounts)) { _ in "前往账号台" }
        }
        target(14, box.pipeline.minY, 404, 36, .open(.pipeline)) { _ in "查看交付流水线" }
        for (i, item) in box.tasks.enumerated() where content.activityIssue.isEmpty {
            let event = content.tasks[i]
            let top = box.pipeline.minY + item.frame.minY, height = item.frame.height
            let start: CGFloat = event.source.canOpen ? 42 : 14
            let end: CGFloat = event.state == .done ? 418 : 359
            if event.source.canOpen {
                target(8, top, 34, height, .conversation(event.id)) { _ in
                    "打开 \(event.client.name) · \(event.source.searchText)"
                }
            }
            target(start, top, end - start, height, .task(event.taskID)) {
                let event = $0.tasks[i]
                return "\(event.client.name) · \(event.title)\n\(event.headline) · \(event.state.label) · \(event.progress)%"
            }
            if event.state != .done {
                let rect = box.finishRect(for: item)
                target(rect.minX, rect.minY, rect.width, rect.height, .finish(event.taskID)) { [unowned self] _ in
                    finishTitle(event.taskID) + " · " + event.title
                }
            }
        }
        target(14, box.memory.minY, 404, box.memory.height, .open(.memory)) { "打开内存看板 · 剩余可用 " + $0.remainingText }
        target(0, box.footer.minY, 189, box.footer.height, nil) { _ in "打开 Meridian" }
        target(189, box.footer.minY, 140, box.footer.height, .commands) { _ in "打开命令栏" }
        target(352, box.footer.minY, 80, box.footer.height, .quit) { _ in "退出 Meridian" }
        updateLabels()
    }

    private func updateLabels() {
        for case let button as NSButton in subviews {
            let label = actions[button.tag].label(content)
            if button.toolTip == label { continue }
            button.toolTip = label
            button.setAccessibilityLabel(label)
        }
        needsDisplay = true
    }

    func finishTitle(_ id: String) -> String {
        confirmingTask == id ? "确认收工" : "标记收工"
    }

    func cancelFinish() {
        guard confirmingTask != nil else { return }
        confirmingTask = nil
        updateLabels()
    }

    @objc private func pressed(_ sender: NSButton) {
        guard let action = actions[sender.tag].action else { openMain(); return }
        if case .finish(let id) = action, confirmingTask != id {
            confirmingTask = id
            updateLabels()
            return
        }
        cancelFinish()
        if action == .refresh, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
           let layer = refreshImage.layer {
            let frame = refreshImage.frame
            layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            layer.position = CGPoint(x: frame.midX, y: frame.midY)
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = Double.pi * 2
            spin.duration = 0.50
            spin.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            spin.isRemovedOnCompletion = true
            layer.add(spin, forKey: "refresh")
        }
        activate(action)
    }

    override package func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
    }
    override package func mouseMoved(with event: NSEvent) { highlight(convert(event.locationInWindow, from: nil)) }
    override package func mouseExited(with event: NSEvent) { highlight(.init(x: -1, y: -1)) }
    package func highlight(_ point: NSPoint) {
        let action = actions.first { $0.rect.contains(point) }?.action
        if action != hovered {
            hovered = action
            refreshImage.alphaValue = action == .refresh ? 1 : 0.65
            needsDisplay = true
        }
    }

    override package func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command) {
            switch event.charactersIgnoringModifiers {
            case "o": openMain(); return true
            case "k": activate(.commands); return true
            case "q": activate(.quit); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override package var wantsUpdateLayer: Bool { true }

    // Keep the menu's drawing in a single sRGB backing image. The WindowServer can
    // composite it without building a GPU rendering pipeline in the resident.
    override package func updateLayer() {
        guard let layer else { return }
        let scale = window?.backingScaleFactor ?? 2
        let width = Int(bounds.width * scale), height = Int(bounds.height * scale)
        guard let color = CGColorSpace(name: CGColorSpace.sRGB),
              let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: color, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        bitmap.translateBy(x: 0, y: CGFloat(height))
        bitmap.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
        paint()
        NSGraphicsContext.restoreGraphicsState()
        layer.contentsScale = scale
        layer.contents = bitmap.makeImage()
    }
}
