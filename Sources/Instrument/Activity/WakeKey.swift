import CoreGraphics
import Foundation

package struct WakeKey: Sendable, Equatable {
    package let code: Int
    package let flags: UInt64
    package let label: String
    package static let standard = WakeKey(code: 60, flags: 0, label: "Right ⇧")
    package static let captureStandard = WakeKey(
        code: 1,
        flags: CGEventFlags([.maskCommand, .maskAlternate]).rawValue,
        label: "⌥ ⌘ S"
    )
    package static let functionKeys: [Int: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
    ]
    package static let mask: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand, .maskSecondaryFn]
    private static let key = "agentWakeKey"
    private static let captureKey = "agentCaptureKey"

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

    package var isModifier: Bool { flags == 0 && Self.modifier(code) != nil }

    // Device bits from IOLLEvent.h distinguish the two sides of a modifier.
    func matches(_ state: CGEventFlags) -> Bool {
        let sides: (UInt64, UInt64)
        switch code {
        case 56, 60: sides = (0x02, 0x04)
        case 55, 54: sides = (0x08, 0x10)
        case 58, 61: sides = (0x20, 0x40)
        case 59, 62: sides = (0x01, 0x2000)
        case 63: return state.contains(.maskSecondaryFn)
        default: return false
        }
        let expected = [60, 54, 61, 62].contains(code) ? sides.1 : sides.0
        return state.rawValue & (sides.0 | sides.1) == expected
    }

    package var isCaptureShortcut: Bool { flags != 0 || Self.functionKeys[code] != nil }

    package func matchesCapture(_ capture: WakeKey, code: Int, flags: CGEventFlags, held: Bool) -> Bool {
        guard capture.isCaptureShortcut, code == capture.code else { return false }
        if self.code == capture.code && self.flags == capture.flags { return false }
        var modifiers = flags.intersection(Self.mask)
        if Self.functionKeys[capture.code] != nil { modifiers.remove(.maskSecondaryFn) }
        if held, let heldFlag = Self.modifier(self.code), !CGEventFlags(rawValue: capture.flags).contains(heldFlag) {
            modifiers.remove(heldFlag)
        }
        return modifiers.rawValue == capture.flags
    }

    package static func load(_ defaults: UserDefaults?) -> WakeKey { load(defaults, forKey: key, fallback: .standard) }
    package static func loadCapture(_ defaults: UserDefaults?) -> WakeKey { load(defaults, forKey: captureKey, fallback: .captureStandard) }
    package func save(_ defaults: UserDefaults?) { save(defaults, forKey: Self.key) }
    package func saveCapture(_ defaults: UserDefaults?) { save(defaults, forKey: Self.captureKey) }

    private static func load(_ defaults: UserDefaults?, forKey key: String, fallback: WakeKey) -> WakeKey {
        guard let value = defaults?.dictionary(forKey: key), let code = value["code"] as? Int,
              let flags = value["flags"] as? NSNumber, let label = value["label"] as? String else { return fallback }
        return WakeKey(code: code, flags: flags.uint64Value, label: label)
    }

    private func save(_ defaults: UserDefaults?, forKey key: String) {
        defaults?.set(["code": code, "flags": flags, "label": label], forKey: key)
    }
}

// A click disarms a pending press. Once recording, the mouse is available for attachments.
package struct WakeGesture {
    package typealias Activity = (keys: UInt32, clicks: UInt32)
    package var binding: WakeKey
    package private(set) var pressed = false
    package private(set) var holding = false
    package private(set) var syncedAt: UInt64 = 0
    private var waitingForRelease = false
    private var activity: Activity = (0, 0)
    package init(_ binding: WakeKey) { self.binding = binding }

    package mutating func synchronize(at timestamp: UInt64, flags: CGEventFlags, activity: Activity) -> Message.Action? {
        syncedAt = timestamp
        self.activity = activity
        waitingForRelease = !flags.intersection(WakeKey.mask).isEmpty
        return interrupt()
    }

    package mutating func poll(flags: CGEventFlags, activity: Activity) -> Message.Action? {
        guard binding.isModifier else { return nil }
        let changed = self.activity.keys != activity.keys || (!holding && self.activity.clicks != activity.clicks)
        self.activity = activity
        let modifiers = flags.intersection(WakeKey.mask)
        if modifiers.isEmpty {
            waitingForRelease = false
            return changed && !holding ? interrupt() : release()
        }
        guard !waitingForRelease else { return nil }
        if holding && binding.matches(flags) && !modifiers.intersection([.maskCommand, .maskAlternate, .maskControl]).isEmpty {
            return nil
        }
        guard !changed, modifiers == WakeKey.modifier(binding.code), binding.matches(flags) else {
            waitingForRelease = true
            return interrupt()
        }
        return pressed ? nil : arm()
    }

    package mutating func handle(_ type: CGEventType, code: Int, flags: CGEventFlags,
                                 timestamp: UInt64 = .max) -> Message.Action? {
        guard timestamp > syncedAt else { return nil }
        if waitingForRelease {
            if flags.intersection(WakeKey.mask).isEmpty { waitingForRelease = false }
            return nil
        }
        if holding {
            if type == .leftMouseDown || (type == .keyDown && code == 9 && flags.contains(.maskCommand)) { return nil }
            if type == .flagsChanged && code != binding.code && flags.rawValue & binding.flags == binding.flags { return nil }
        }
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

    package mutating func disarm() {
        pressed = false
        waitingForRelease = true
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
