import AppKit
import SwiftUI

// A transparent, window-local observer. Hit testing still belongs to the cards.
struct BoardWheelInput: NSViewRepresentable {
    var drawerOpen = false
    var blocked = false
    var pan: (CGFloat) -> Void = { _ in }
    let step: (Int) -> Void

    func makeNSView(context: Context) -> Receiver { Receiver() }

    func updateNSView(_ view: Receiver, context: Context) {
        view.input = self
    }

    static func dismantleNSView(_ view: Receiver, coordinator: ()) {
        view.stop()
        view.input = nil
    }

    final class Receiver: NSView {
        var input: BoardWheelInput? {
            didSet { if input?.blocked == true { reset() } }
        }
        private var monitor: Any?
        private var drift: CGFloat = 0
        private var axis: Axis?
        private var passThrough = false
        private var lastTick: TimeInterval = -.infinity
        private var lastStep: TimeInterval = -.infinity

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .keyDown]) { [weak self] event in
                guard let self, event.window === window else { return event }
                return consume(event, at: convert(event.locationInWindow, from: nil)) ? nil : event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            reset()
        }

        private func reset() {
            axis = nil
            drift = 0
            passThrough = false
        }

        func consume(_ event: NSEvent, at point: CGPoint) -> Bool {
            guard let input, !input.blocked, let window,
                  !isHiddenOrHasHiddenAncestor, window.attachedSheet == nil,
                  SelectSurface.current(in: window) == nil,
                  event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
            if event.type == .keyDown {
                guard window.isKeyWindow, !(window.firstResponder is NSText),
                      !event.modifierFlags.contains(.shift), event.keyCode == 123 || event.keyCode == 124
                else { return false }
                input.step(event.keyCode == 123 ? -1 : 1)
                return true
            }

            guard visibleRect.contains(point),
                  !input.drawerOpen || point.x < bounds.maxX - Theme.inspectorWidth else {
                if axis == .horizontal, !passThrough { input.pan(0) }
                reset()
                return false
            }

            // Keep momentum with the original owner even if the incoming card can scroll.
            if !event.momentumPhase.isEmpty { return axis != nil && !passThrough }
            let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
            let direction: Axis = abs(dx) > abs(dy) ? .horizontal : .vertical
            if event.phase.isEmpty {
                guard !nestedScroll(at: point, along: direction) else { return false }
                return wheel(event, direction, direction == .horizontal ? dx : dy, input)
            }
            // Lock the axis and the owner for the gesture, including at a scroll boundary.
            if event.phase.contains(.began) { reset() }
            if event.phase.contains(.cancelled) || event.phase.contains(.ended) {
                defer { drift = 0 }
                guard axis != nil, !passThrough else { return false }
                if !event.phase.contains(.cancelled), abs(drift) >= 36 { input.step(drift < 0 ? 1 : -1) }
                else if axis == .horizontal { input.pan(0) }
                return true
            }
            if axis == nil {
                guard dx != 0 || dy != 0 else { return false }
                axis = direction
                passThrough = nestedScroll(at: point, along: direction)
            }
            guard !passThrough else { return false }
            drift += axis == .horizontal ? dx : dy
            if axis == .horizontal { input.pan(drift) }
            return true
        }

        // Detented mice have no gesture end. Group nearby ticks without scheduling a timer.
        private func wheel(_ event: NSEvent, _ direction: Axis, _ delta: CGFloat, _ input: BoardWheelInput) -> Bool {
            guard delta != 0 else { return false }
            let now = event.timestamp
            if now - lastTick > 0.16 || axis != direction { reset(); axis = direction }
            lastTick = now
            guard now - lastStep >= 0.2 else { return true }
            drift += delta
            if !event.hasPreciseScrollingDeltas || abs(drift) >= 22 {
                lastStep = now
                input.step(drift < 0 ? 1 : -1)
                drift = 0
            }
            return true
        }

        private func nestedScroll(at point: CGPoint, along axis: Axis) -> Bool {
            guard let root = window?.contentView else { return false }
            var view = root.hitTest(convert(point, to: root.superview))
            while let current = view {
                if let scroll = current as? NSScrollView, let document = scroll.documentView {
                    let size = document.frame.size, viewport = scroll.contentSize
                    if axis == .vertical ? size.height > viewport.height + 1 : size.width > viewport.width + 1 {
                        return true
                    }
                }
                view = current.superview
            }
            return false
        }
    }
}
