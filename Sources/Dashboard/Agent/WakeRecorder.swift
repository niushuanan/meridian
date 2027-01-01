import AppKit
import Observation
import Instrument

@MainActor @Observable final class WakeRecorder {
    enum Target { case wake, capture }
    private let defaults: UserDefaults?
    private var single: Int?
    private var feedback: Task<Void, Never>?
    var notify: (Message) -> Void = { _ in }
    var binding: WakeKey
    var captureBinding: WakeKey
    var available = true
    private(set) var target: Target?
    private(set) var savedTarget: Target?
    var recording: Bool { target != nil }
    var recordingWake: Bool { target == .wake }
    var recordingCapture: Bool { target == .capture }
    var saved: Bool { savedTarget == .wake }
    var savedCapture: Bool { savedTarget == .capture }

    init(_ defaults: UserDefaults?) {
        self.defaults = defaults
        binding = .load(defaults)
        captureBinding = .loadCapture(defaults)
    }

    func begin(_ next: Target = .wake) {
        feedback?.cancel()
        savedTarget = nil
        let already = target != nil
        target = next
        single = nil
        if !already { notify(Message(.keyCapture)) }
    }

    func cancel() {
        guard target != nil else { return }
        target = nil
        single = nil
        notify(Message(.keyResume))
    }

    func consume(_ event: NSEvent) -> Bool {
        guard let active = target else { return false }
        if event.type == .leftMouseDown { cancel(); return false }
        let code = Int(event.keyCode)
        var flags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue)).intersection(WakeKey.mask)
        if active == .wake, event.type == .flagsChanged, let flag = WakeKey.modifier(code) {
            if flags == flag {
                single = code
            } else if flags.isEmpty, single == code {
                let side = [60, 61, 54, 62].contains(code) ? "Right " : "Left "
                let label = code == 63 ? "Fn" : side + symbols(flag)
                save(WakeKey(code: code, flags: 0, label: label), for: .wake)
            } else { single = nil }
        } else if event.type == .keyDown {
            single = nil
            if code == 53 { cancel(); return true }
            if event.isARepeat { return true }
            let fnKey = WakeKey.functionKeys[code]
            if fnKey != nil { flags.remove(.maskSecondaryFn) }
            if flags.isEmpty && (active == .wake || fnKey == nil) { return true }
            let names = [49: "Space", 36: "↩", 48: "Tab", 51: "⌫", 123: "←", 124: "→", 125: "↓", 126: "↑"]
            let key = fnKey ?? names[code] ?? event.charactersIgnoringModifiers?.uppercased() ?? ""
            guard !key.isEmpty else { return true }
            let prefix = symbols(flags)
            let label = prefix.isEmpty ? key : prefix + " " + key
            save(WakeKey(code: code, flags: flags.rawValue, label: label), for: active)
        }
        return true
    }

    private func symbols(_ flags: CGEventFlags) -> String {
        let names: [(CGEventFlags, String)] = [(.maskSecondaryFn, "Fn"), (.maskControl, "⌃"),
            (.maskAlternate, "⌥"), (.maskShift, "⇧"), (.maskCommand, "⌘")]
        return names.compactMap { flags.contains($0.0) ? $0.1 : nil }.joined(separator: " ")
    }

    private func save(_ value: WakeKey, for active: Target) {
        let other = active == .wake ? captureBinding : binding
        guard value.code != other.code || value.flags != other.flags else { return }
        if active == .wake {
            binding = value
            value.save(defaults)
        } else {
            captureBinding = value
            value.saveCapture(defaults)
        }
        defaults?.synchronize()
        cancel()
        savedTarget = active
        feedback = Task {
            do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
            savedTarget = nil
        }
    }
}
