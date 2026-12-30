import SwiftUI

// A non-key window keeps the run above the HUD's clipping rectangle without enlarging its click area.
@MainActor final class CloneRunway: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(hud: AgentHudPanel, flight: AgentFlight) {
        let center = hud.spriteCenter
        let screenPoint = hud.convertPoint(toScreen: CGPoint(x: center.x, y: hud.frame.height - center.y))
        let overhead = (hud.screen?.visibleFrame.maxY ?? hud.frame.maxY + 212) - screenPoint.y
        let rise = min(234, max(40, overhead - 16))
        let frame = CGRect(x: screenPoint.x - 66, y: screenPoint.y - 46, width: 274, height: rise + 62)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        isMovable = false
        isRestorable = false
        animationBehavior = .none
        level = hud.level
        collectionBehavior = hud.collectionBehavior
        let origin = CGPoint(x: screenPoint.x - self.frame.minX, y: self.frame.maxY - screenPoint.y)
        let view = NSHostingView(rootView: RunningClone(flight: flight, origin: origin, rise: rise, floating: true))
        view.sizingOptions = []
        view.safeAreaRegions = []
        view.frame = CGRect(origin: .zero, size: frame.size)
        contentView = view
    }

    func hide() {
        orderOut(nil)
        contentView = nil
    }
}
