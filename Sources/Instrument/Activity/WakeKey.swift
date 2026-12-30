import CoreGraphics
import Foundation

package struct WakeKey: Sendable, Equatable {
    package let code: Int
    package let flags: UInt64
    package let label: String
    package static let standard = WakeKey(code: 60, flags: 0, label: "Right ⇧")
    package static let mask: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand, .maskSecondaryFn]
    private static let key = "agentWakeKey"

    package init(code: Int, flags: UInt64, label: String) {
        self.code = code
        self.flags = flags
        self.label = label
    }

    package static func modifier(_ code: Int) -> CGEventFlags? {
        switch code {
        case 56, 60: .maskShift
        case 58, 61: .maskAlternate
        case 55, 54: .maskCommand
        case 59, 62: .maskControl
        case 63: .maskSecondaryFn
        default: nil
        }
    }

    package static func load(_ defaults: UserDefaults?) -> WakeKey {
        guard let value = defaults?.dictionary(forKey: key), let code = value["code"] as? Int,
              let flags = value["flags"] as? NSNumber, let label = value["label"] as? String else { return .standard }
        return WakeKey(code: code, flags: flags.uint64Value, label: label)
    }

    package func save(_ defaults: UserDefaults?) {
        defaults?.set(["code": code, "flags": flags, "label": label], forKey: Self.key)
    }
}

// Only the bound key is tracked. A second key or mouse button invalidates the whole press.
package struct WakeGesture {
    package var binding: WakeKey
    package private(set) var pressed = false
    private var holding = false
    package init(_ binding: WakeKey) { self.binding = binding }

    package mutating func handle(_ type: CGEventType, code: Int, flags: CGEventFlags) -> Message.Action? {
        if type == .keyUp && code != binding.code { return nil }
        let modifiers = flags.intersection(WakeKey.mask)
        if type == .flagsChanged, pressed, binding.flags != 0,
           modifiers.rawValue & binding.flags == modifiers.rawValue { return release() }
        if code == binding.code {
            if type == .flagsChanged, let flag = WakeKey.modifier(code) {
                if !modifiers.contains(flag) { return release() }
                if modifiers == flag && !pressed { return arm() }
            } else if type == .keyDown && binding.flags == modifiers.rawValue && binding.flags != 0 {
                if !pressed { return arm() }
                return nil
            } else if type == .keyUp { return release() }
        }
        return interrupt()
    }

    package mutating func hold() -> Message.Action? {
        guard pressed && !holding else { return nil }
        holding = true
        return .voiceStart
    }

    package mutating func interrupt() -> Message.Action? {
        pressed = false
        defer { holding = false }
        return holding ? .voiceCancel : nil
    }

    private mutating func arm() -> Message.Action {
        pressed = true
        return .voicePrepare
    }

    private mutating func release() -> Message.Action? {
        guard pressed else { return nil }
        pressed = false
        defer { holding = false }
        return holding ? .voiceStop : .voiceToggle
    }
}
