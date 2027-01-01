import ApplicationServices
import Foundation
import Instrument
import WorkbenchCore

// An unresponsive app must neither delay the PNG nor keep the draft waiting for its UI tree.
struct WindowAccessibility {
    private let deadline: ContinuousClock.Instant
    private var remaining = 240
    private var elements = [WindowContext.Element]()

    static func read(_ target: WindowTarget) async -> WindowContext? {
        guard AXIsProcessTrusted() else { return nil }
        let deadline = ContinuousClock.now + .seconds(3)
        let (stream, reply) = AsyncStream.makeStream(of: WindowContext.self)
        DispatchQueue.global(qos: .utility).async {
            var reader = WindowAccessibility(deadline: deadline)
            if let window = reader.window(target) {
                reader.visit(window, depth: 0)
                if !reader.elements.isEmpty && ContinuousClock.now < deadline {
                    reply.yield(WindowContext(reader.elements))
                }
            }
            reply.finish()
        }
        let timeout = Task {
            try await Task.sleep(until: deadline, clock: .continuous)
            reply.finish()
        }
        defer { timeout.cancel() }
        for await context in stream { return context }
        return nil
    }

    private func value(_ item: AXUIElement, _ key: String) -> CFTypeRef? {
        guard ContinuousClock.now < deadline else { return nil }
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, key as CFString, &result) == .success else { return nil }
        return result
    }

    private func read<T>(_ item: AXUIElement, _ key: String, _ type: AXValueType, into result: inout T) -> Bool {
        guard let raw = value(item, key), CFGetTypeID(raw) == AXValueGetTypeID() else { return false }
        return withUnsafeMutablePointer(to: &result) { AXValueGetValue(raw as! AXValue, type, $0) }
    }

    private func window(_ target: WindowTarget) -> AXUIElement? {
        let app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        guard let windows = value(app, kAXWindowsAttribute) as? [AXUIElement] else { return nil }
        let matches = windows.filter { item in
            var origin = CGPoint.zero, size = CGSize.zero
            return read(item, kAXPositionAttribute, .cgPoint, into: &origin) &&
                read(item, kAXSizeAttribute, .cgSize, into: &size) &&
                CGRect(origin: origin, size: size).integral == target.bounds.integral
        }
        return matches.count == 1 ? matches[0] : nil
    }

    private mutating func visit(_ item: AXUIElement, depth: Int) {
        guard remaining > 0, depth < 20, ContinuousClock.now < deadline else { return }
        remaining -= 1
        AXUIElementSetMessagingTimeout(item, 0.2)
        guard let role = value(item, kAXRoleAttribute) as? String else { return }
        let subrole = value(item, kAXSubroleAttribute) as? String ?? ""
        var size = CGSize.zero
        let known = read(item, kAXSizeAttribute, .cgSize, into: &size)
        guard WindowContext.readable(role: role, subrole: subrole, size: known ? size : nil) else { return }
        for key in [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute] {
            guard let raw = value(item, key) as? String else { continue }
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            elements.append(.init(role: role, text: String(text.prefix(600)), depth: depth))
            break
        }
        var children: CFArray?
        guard remaining > 0, ContinuousClock.now < deadline,
              AXUIElementCopyAttributeValues(item, kAXChildrenAttribute as CFString, 0, remaining, &children) == .success,
              let list = children as? [AXUIElement] else { return }
        for child in list { visit(child, depth: depth + 1) }
    }
}
