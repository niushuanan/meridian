import SwiftUI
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

struct HotkeyKeycap: View {
    let recorder: WakeRecorder
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var hovered = false
    @State private var pulse = false

    var body: some View {
        let active = recorder.recording
        let color = active ? HudPalette.accent.opacity(pulse ? 0.68 : 0.35) : recorder.saved ? Theme.done.opacity(0.55) : Theme.line
        Button { recorder.begin() } label: {
            Text(active ? "按下新键" : recorder.binding.label)
                .ui(12, .medium, active ? HudPalette.deep : hovered ? Theme.ink : Theme.ink2)
                .padding(.horizontal, 10).frame(minWidth: 64, minHeight: 26)
                .insetWell(radius: Theme.rowRadius, color: active ? HudPalette.accent.opacity(0.09) : hovered ? Theme.pill : Theme.inset)
                .overlay {
                    RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
                        .strokeBorder(color, lineWidth: active ? 1 : Theme.pixel)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().onHover { hovered = $0 }
        .accessibilityLabel("修改全局唤醒快捷键").controlID("agent-key")
        .animation(reduced ? nil : .spring(duration: 0.22, bounce: 0.3), value: recorder.binding.label)
        .animation(reduced ? nil : .easeOut(duration: 0.22), value: recorder.saved)
        .onChange(of: active) {
            if active && !reduced { withAnimation(.easeInOut(duration: 0.6).repeatForever()) { pulse = true } }
            else { pulse = false }
        }
    }
}
