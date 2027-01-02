import CoreGraphics
import Foundation

// Only window identity and geometry cross the resident pipe. Never include titles or content.
package struct WindowTarget: Codable, Equatable, Sendable {
    package let id: CGWindowID
    package let pid: pid_t
    package let bounds: CGRect

    package static func frontmost(_ active: pid_t?, excluding own: [pid_t]) -> WindowTarget? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        return select(windows, active: active, excluding: own)
    }

    static func select(_ windows: [[String: Any]], active: pid_t?, excluding own: [pid_t]) -> WindowTarget? {
        guard let active else { return nil }
        // Clicking Commander puts it first. The next regular window is the one directly behind it.
        for window in windows {
            guard window[kCGWindowLayer as String] as? Int == 0,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let owner = window[kCGWindowOwnerPID as String] as? pid_t, !own.contains(owner),
                  active == owner || own.contains(active),
                  let id = window[kCGWindowNumber as String] as? CGWindowID,
                  let data = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: data), rect.width >= 60, rect.height >= 60 else { continue }
            return WindowTarget(id: id, pid: owner, bounds: rect)
        }
        return nil
    }

    package func pixelSize(scale: CGFloat) -> CGSize {
        Self.pixelSize(for: bounds, scale: scale)
    }

    package static func pixelSize(for bounds: CGRect, scale: CGFloat) -> CGSize {
        let factor = min(scale, 2560 / bounds.width, 1600 / bounds.height)
        return CGSize(width: floor(bounds.width * factor), height: floor(bounds.height * factor))
    }
}
