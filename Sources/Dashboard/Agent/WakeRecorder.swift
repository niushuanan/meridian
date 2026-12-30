import AppKit
import Observation
import Instrument

@MainActor @Observable final class WakeRecorder {
    private let defaults: UserDefaults?
    private var single: Int?
    private var feedback: Task<Void, Never>?
    var notify: (Message) -> Void = { _ in }
    var binding: WakeKey
    var available = true
    var recording = false
    var saved = false

    init(_ defaults: UserDefaults?) {
        self.defaults = defaults
        binding = .load(defaults)
    }

    func begin() {
        feedback?.cancel()
        saved = false
        recording = true
        single = nil
        notify(Message(.keyCapture))
    }

    func cancel() {
        guard recording else { return }
        recording = false
        single = nil
        notify(Message(.keyResume))
    }

    func consume(_ event: NSEvent) -> Bool {
        guard recording else { return false }
        if event.type == .leftMouseDown { cancel(); return false }
        let code = Int(event.keyCode)
        let flags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue)).intersection(WakeKey.mask)
        if event.type == .flagsChanged, let flag = WakeKey.modifier(code) {
            if flags == flag {
                single = code
            } else if flags.isEmpty, single == code {
                let side = [60, 61, 54, 62].contains(code) ? "Right " : "Left "
                let label = code == 63 ? "Fn" : side + symbols(flag)
                save(WakeKey(code: code, flags: 0, label: label))
            } else { single = nil }
        } else if event.type == .keyDown {
            single = nil
            if code == 53 { cancel(); return true }
            if flags.isEmpty || event.isARepeat { return true }
            let names = [49: "Space", 36: "↩", 48: "Tab", 51: "⌫", 123: "←", 124: "→", 125: "↓", 126: "↑"]
            let key = names[code] ?? event.charactersIgnoringModifiers?.uppercased() ?? ""
            if !key.isEmpty {
                save(WakeKey(code: code, flags: flags.rawValue, label: symbols(flags) + " " + key))
            }
        }
        return true
    }

    private func symbols(_ flags: CGEventFlags) -> String {
        let names: [(CGEventFlags, String)] = [(.maskSecondaryFn, "Fn"), (.maskControl, "⌃"),
            (.maskAlternate, "⌥"), (.maskShift, "⇧"), (.maskCommand, "⌘")]
        return names.compactMap { flags.contains($0.0) ? $0.1 : nil }.joined(separator: " ")
    }

    private func save(_ value: WakeKey) {
        binding = value
        value.save(defaults)
        defaults?.synchronize()
        cancel()
        saved = true
        feedback = Task {
            do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
            saved = false
        }
    }
}
