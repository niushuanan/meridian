import SwiftUI
import Instrument

// Resolve local SwiftUI frames through AppKit, then exercise ordinary mouse events.
// No global Accessibility grant, pointer movement or synthetic action invocation.
extension Capture {
    #if !RELEASE_BUNDLE
    // Only click tests and captures need native locators. Other runs use the ordinary view tree.
    nonisolated static let needsControlFrames = CommandLine.arguments.contains("--capture-qa")
    // Suppresses decorative transition delays during static QA checks; live animation suites turn it off explicitly.
    nonisolated(unsafe) static var instantMotion = needsControlFrames

    static func withLiveMotion(_ body: @MainActor () async throws -> Void) async throws {
        let previous = instantMotion
        instantMotion = false
        defer { instantMotion = previous }
        try await body()
    }

    // SwiftUI also reads the pointer when laying out a new hover region. Keep the
    // window on a display for native drawing, with all controls beyond its edge.
    static func isolatePointer(in window: NSWindow) {
        window.ignoresMouseEvents = true
        if let edge = NSScreen.screens.map(\.frame.maxX).max() {
            window.setFrameOrigin(.init(x: edge - 8, y: window.frame.minY))
        }
    }

    // AppKit may consume the first drag for activation and move the window back on screen.
    static func focusForGesture(_ window: NSWindow) async throws {
        if window.isKeyWindow || window.styleMask.contains(.nonactivatingPanel) { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        let deadline = ContinuousClock.now + .seconds(1)
        while !window.isKeyWindow && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try require(window.isKeyWindow, "Test window could not receive gestures")
        isolatePointer(in: window)
    }

    static func target(_ window: NSWindow, _ key: String) -> NSView? {
        @MainActor func visible(_ root: NSView) -> NSView? {
            guard root.alphaValue > 0, !root.isHidden else { return nil }
            if root is TargetView, root.identifier?.rawValue == key, !root.visibleRect.isEmpty { return root }
            for child in root.subviews {
                if let found = visible(child) { return found }
            }
            return nil
        }
        return window.contentView.flatMap(visible)
    }

    static func frame(_ window: NSWindow, _ key: String) -> CGRect? {
        guard let view = target(window, key) else { return nil }
        let frame = view.convert(view.bounds, to: nil)
        return CGRect(x: frame.minX, y: window.frame.height - frame.maxY, width: frame.width, height: frame.height)
    }

    static func scroll(_ window: NSWindow, at key: String, dx: CGFloat = 0, dy: CGFloat = 0) async throws {
        guard let scroll = target(window, key)?.enclosingScrollView,
              let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                  wheel1: -Int32(dy), wheel2: -Int32(dx), wheel3: 0),
              let event = NSEvent(cgEvent: wheel) else {
            throw Problem("无法滚动「\(key)」所在区域")
        }
        scroll.scrollWheel(with: event)
        if instantMotion { try await Task.sleep(for: .milliseconds(220)) }
        try await settle(window)
    }

    static func center(_ window: NSWindow, _ key: String) throws -> CGPoint {
        if let f = frame(window, key) { return CGPoint(x: f.midX, y: f.midY) }
        // The window also exposes system accessibility nodes for controls outside scroll areas.
        @MainActor func accessibleFrame(_ value: Any) -> CGPoint? {
            let node = value as AnyObject
            if node.accessibilityIdentifier?() == key || node.accessibilityLabel?() == key,
               let frame = node.accessibilityFrame?(), !frame.isEmpty, window.frame.contains(frame) {
                return CGPoint(x: frame.midX - window.frame.minX, y: window.frame.maxY - frame.midY)
            }
            for child in node.accessibilityChildren?() ?? [] {
                if let point = accessibleFrame(child) { return point }
            }
            return nil
        }
        for root in window.contentView?.subviews ?? [] {
            if let point = accessibleFrame(root) { return point }
        }
        throw Problem("没有找到可见控件「\(key)」")
    }

    static func click(_ window: NSWindow, _ keys: [String]) async throws {
        for key in keys { try await click(window, key) }
    }

    // Move the blinking insertion point out of the leading inset sampled by the 2× check.
    static func enterSampleRate(_ window: NSWindow) async throws {
        guard let field = window.firstResponder as? NSTextView else { throw Problem("汇率输入框未取得焦点") }
        field.insertText("7.2", replacementRange: field.selectedRange())
        try await settle(window)
        try require(field.string == "7.2" && window.firstResponder === field, "汇率录入或焦点异常")
    }

    static func click(_ window: NSWindow, _ key: String) async throws {
        if let point = try? center(window, key) {
            return try await click(window, x: point.x, y: point.y)
        }
        let deadline = ContinuousClock.now + .milliseconds(450)
        while ContinuousClock.now < deadline {
            window.contentView?.superview?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
            if let point = try? center(window, key) {
                return try await click(window, x: point.x, y: point.y)
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        let point = try center(window, key)
        try await click(window, x: point.x, y: point.y)
    }

    static func click(_ window: NSWindow, x: CGFloat, y: CGFloat, count: Int = 1) async throws {
        func mouse(_ type: NSEvent.EventType) -> NSEvent {
            let location = NSPoint(x: x, y: window.frame.height - y)
            return NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                                     timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                     context: nil, eventNumber: 1, clickCount: count, pressure: 1)!
        }
        NSApp.postEvent(mouse(.leftMouseUp), atStart: true)
        NSApp.sendEvent(mouse(.leftMouseDown))
        try await settle(window)
    }

    static func drag(_ window: NSWindow, chart: String, to fraction: CGFloat) async throws {
        guard let rect = frame(window, "scrub-" + chart) else { throw Problem("未找到图表 \(chart)") }
        func point(_ x: CGFloat) -> CGPoint { CGPoint(x: rect.minX + rect.width * x, y: rect.midY) }
        try await drag(window, from: point(0.25), to: point(fraction))
    }

    static func drag(_ window: NSWindow, from start: CGPoint, to end: CGPoint) async throws {
        func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            let location = CGPoint(x: point.x, y: window.frame.height - point.y)
            return NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                                     timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                     context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        try await focusForGesture(window)
        let middle = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        NSApp.postEvent(event(.leftMouseUp, end), atStart: true)
        NSApp.postEvent(event(.leftMouseDragged, end), atStart: true)
        NSApp.postEvent(event(.leftMouseDragged, middle), atStart: true)
        NSApp.sendEvent(event(.leftMouseDown, start))
        try await settle(window)
    }

    static func settle(_ window: NSWindow) async throws {
        window.contentView?.superview?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        try await Task.sleep(for: .milliseconds(instantMotion ? 45 : 310))
        window.contentView?.superview?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
    }
    #else
    nonisolated static let needsControlFrames = false
    nonisolated static let instantMotion = false
    #endif
}

#if !RELEASE_BUNDLE
// SwiftUI may expose a scroll area without its visible descendants to a local
// accessibility client. Measure only their frames during native QA, never their actions.
private final class TargetView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct TargetFrame: NSViewRepresentable {
    let name: String
    func makeNSView(context: Context) -> TargetView { TargetView() }
    func updateNSView(_ view: TargetView, context: Context) { view.identifier = .init(name) }
}

struct ControlTag: ViewModifier {
    enum Kind { case id, label, frame }
    let kind: Kind
    let name: String

    func body(content: Content) -> some View {
        tagged(content).background {
            if Capture.needsControlFrames && !name.isEmpty { TargetFrame(name: name).allowsHitTesting(false) }
        }
    }

    @ViewBuilder private func tagged(_ content: Content) -> some View {
        switch kind {
        case .id: content.accessibilityIdentifier(name)
        case .label: content.accessibilityLabel(name, isEnabled: !name.isEmpty)
        case .frame: content
        }
    }
}

extension View {
    func controlID(_ name: String) -> ModifiedContent<Self, ControlTag> {
        modifier(ControlTag(kind: .id, name: name))
    }

    func controlLabel(_ name: String) -> ModifiedContent<Self, ControlTag> {
        modifier(ControlTag(kind: .label, name: name))
    }

    func scrollTargetFrame(_ name: String) -> ModifiedContent<Self, ControlTag> {
        modifier(ControlTag(kind: .frame, name: name))
    }
}
#else
extension View {
    func controlID(_ name: String) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        accessibilityIdentifier(name)
    }

    func controlLabel(_ name: String) -> ModifiedContent<Self, AccessibilityAttachmentModifier> {
        accessibilityLabel(name, isEnabled: !name.isEmpty)
    }

    func scrollTargetFrame(_ name: String) -> Self { self }
}
#endif
