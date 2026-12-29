import AppKit
import SwiftUI
@testable import Dashboard
@testable import Instrument
@testable import MenuPanel

extension InterfaceChecks {
    func testRotations() async throws {
        let spin = GlyphRotation()
        defer { spin.cancel() }
        // The animation and its observer can resume on different main-loop passes.
        func waitForRest(turns: Int = 1) async throws {
            let deadline = ContinuousClock.now + .milliseconds(500 * (turns + 1))
            while spin.loop != nil && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(16))
            }
        }
        // The entire operation can finish before SwiftUI observes a true value.
        spin.update(false, clicks: 1, reduced: false)
        try await Task.sleep(for: .milliseconds(80))
        try require(spin.angle == 360 && spin.loop != nil, "A same-frame refresh did not start a full turn")
        try await waitForRest()
        try require(spin.angle == 360 && spin.loop == nil, "Short refresh did not stop at one turn")

        spin.update(true, reduced: false)
        try await Task.sleep(for: .milliseconds(620))
        try require(spin.angle == 1080 && spin.loop != nil, "A mounted, active request did not continue")
        spin.update(false, reduced: false)
        try require(spin.loop != nil, "Finishing interrupted the current turn")
        try await waitForRest()
        try require(spin.loop == nil && spin.angle == 1080, "A completed request kept spinning")

        spin.update(true, clicks: 1, reduced: true)
        try require(spin.loop == nil, "Reduce Motion started a task")
        spin.update(true, clicks: 1, reduced: false)
        let pending = spin.loop
        spin.cancel()
        try require(pending?.isCancelled == true && spin.loop == nil, "Disappearing left a running task")
        spin.update(false, clicks: 2, reduced: false)
        try await waitForRest(turns: 2)
        try require(spin.angle == 1800 && spin.loop == nil, "Fast consecutive clicks lost a turn")
        print("PASS Rotation · same-frame 360°, active 720°, two fast clicks 720°, reduced motion and cancellation · idle task count 0")
        try await testPanelRotation()
    }

    func testPanelRotation(measureIdle: Bool = false) async throws {
        let panel = StatusPanel(Scenes.panel(Scenes.make()))
        let window = MenuWindow(panel)
        window.center()
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await Capture.settle(window)
        guard let image = panel.subviews.compactMap({ $0 as? NSImageView }).first,
              let layer = image.layer,
              let button = panel.subviews.compactMap({ $0 as? NSButton }).first(where: { $0.frame.contains(CGPoint(x: 372, y: 23)) })
        else { throw Problem("Missing menu refresh image or button") }
        let rect = CGRect(x: 364, y: 15, width: 16, height: 16)
        var taps = 0
        panel.activate = { if $0 == .refresh { taps += 1 } }
        button.performClick(nil)
        CATransaction.flush()
        try require(panel.isFlipped && image.frame == rect && taps == 1, "Menu refresh target or position changed")
        try await Task.sleep(for: .milliseconds(135))
        let animation = layer.animation(forKey: "refresh") as? CABasicAnimation
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            try require(animation == nil, "Reduce Motion started a panel animation")
        } else {
            try require(animation?.keyPath == "transform.rotation.z" && animation?.duration == 0.5 &&
                        (animation?.fromValue as? NSNumber)?.doubleValue == 0 &&
                        (animation?.toValue as? NSNumber)?.doubleValue == Double.pi * 2 &&
                        animation?.isRemovedOnCompletion == true && layer.anchorPoint == CGPoint(x: 0.5, y: 0.5),
                        "Panel refresh is not a single clockwise turn around the centre")
            guard let frame = layer.presentation() else { throw Problem("No visible panel refresh") }
            try require(frame.position == CGPoint(x: 372, y: 23) && abs(frame.transform.m12) > 0.001,
                        "The menu glyph did not rotate around its centre")
            panel.content.accounts = []
            window.fit()
            try require(layer.animation(forKey: "refresh") != nil, "Refreshing the roster interrupted the panel turn")
        }
        // Sample the displayed layer as Core Animation commits the last frame.
        let deadline = ContinuousClock.now + .seconds(1)
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(60))
            CATransaction.flush()
            if let visible = layer.presentation(), CATransform3DIsIdentity(visible.transform),
               layer.animationKeys()?.contains("refresh") != true { break }
        }
        try require(image.frame == rect && layer.animation(forKey: "refresh") == nil && CATransform3DIsIdentity(layer.transform)
                    && layer.presentation().map { CATransform3DIsIdentity($0.transform) } == true,
                    "Panel refresh kept a transformation or animation at rest")
        print("PASS AppKit refresh · one click, 364×15 origin, static after 500 ms, no retained animation")
        if measureIdle { try await measureRestingControls(layer) }
    }

    // Leave both real views mounted. Process CPU includes AppKit's own main run loop.
    private func measureRestingControls(_ menuGlyph: CALayer) async throws {
        let glyph = NSHostingView(rootView: SpinningGlyph(name: "arrow.clockwise", active: false, trigger: 0))
        let window = NSWindow(contentRect: NSRect(x: 50, y: 90, width: 48, height: 48),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = glyph
        window.orderFront(nil)
        defer { window.close() }
        try await Capture.settle(window)
        glyph.rootView = SpinningGlyph(name: "arrow.clockwise", active: false, trigger: 1)
        try await Task.sleep(for: .seconds(3))
        var start = try IdleSample(getpid(), label: "Mounted controls")
        for i in 1...2 {
            try await Task.sleep(for: .seconds(8))
            let end = try IdleSample(getpid(), label: "Idle sample \(i)")
            let percent = end.cpuPercent(since: start)
            print(String(format: "Mounted controls · 8 s · test process %.4f%% of one core (%.1f%%)", percent, percent))
            try require(menuGlyph.animation(forKey: "refresh") == nil, "AppKit refresh resumed at rest")
            start = end
        }
    }
}
