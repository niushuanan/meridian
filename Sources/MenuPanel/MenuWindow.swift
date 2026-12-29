import AppKit

// The visible panel and every hit target use the same 432pt coordinate space. Only
// the exterior shadow extends into the transparent margin of this borderless window.
@MainActor package final class MenuWindow: NSPanel {
    private let panel: StatusPanel
    private let surface = NSView()
    private let margin: CGFloat = 34
    private weak var anchor: NSStatusBarButton?

    package init(_ panel: StatusPanel) {
        self.panel = panel
        super.init(contentRect: panel.bounds, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isRestorable = false
        hidesOnDeactivate = false
        hasShadow = false
        isOpaque = false
        backgroundColor = .clear
        appearance = NSAppearance(named: .aqua)
        level = .popUpMenu
        contentView = NSView()
        contentView?.wantsLayer = true
        surface.wantsLayer = true
        surface.layer?.shadowColor = Daylight.ink.cgColor
        surface.layer?.shadowOpacity = 0.08
        surface.layer?.shadowRadius = 22
        surface.layer?.shadowOffset = CGSize(width: 0, height: -8)
        contentView?.addSubview(surface)
        surface.addSubview(panel)
        fit()
    }

    override package var canBecomeKey: Bool { true }
    override package func close() {
        panel.cancelFinish()
        super.close()
    }

    // The shadow can extend behind the menu bar. Keep the visible content anchored.
    override package func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    package func present(at button: NSStatusBarButton) {
        anchor = button
        fit()
        makeKeyAndOrderFront(nil)
        makeFirstResponder(panel)
    }

    package func fit() {
        let size = panel.preferredSize
        let body = CGRect(origin: CGPoint(x: margin, y: margin), size: size)
        if body != surface.frame {
            setContentSize(CGSize(width: size.width + margin * 2, height: size.height + margin * 2))
            surface.frame = body
            panel.frame = surface.bounds
            surface.layer?.shadowPath = CGPath(roundedRect: surface.bounds, cornerWidth: 12, cornerHeight: 12, transform: nil)
        }
        guard let anchor, let window = anchor.window, let screen = window.screen else { return }
        let bar = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let available = screen.visibleFrame
        let left = max(available.minX + 8, min(bar.midX - size.width / 2, available.maxX - size.width - 8))
        let top = min(bar.minY, available.maxY) - 6
        let origin = CGPoint(x: left.rounded() - margin, y: top - size.height - margin)
        if frame.origin != origin { setFrameOrigin(origin) }
    }

    override package func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            if event.keyCode == 53 { close(); return }
            if panel.performKeyEquivalent(with: event) { return }
        }
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            guard surface.frame.contains(event.locationInWindow) else { close(); return }
            if contentView?.hitTest(event.locationInWindow) === panel { panel.cancelFinish() }
        }
        super.sendEvent(event)
    }
}
