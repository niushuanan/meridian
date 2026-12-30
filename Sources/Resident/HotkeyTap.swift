import AppKit
import Instrument

@MainActor final class HotkeyTap {
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var hold: Task<Void, Never>?
    private weak var link: WindowLink?
    private let defaults = UserDefaults(suiteName: "app.bigbrother.mac")
    private var gesture = WakeGesture(.standard)
    private var recording = false

    func start(_ link: WindowLink) {
        self.link = link
        capture(false)
        if port == nil {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(install),
                                                              name: NSWorkspace.didActivateApplicationNotification, object: nil)
            _ = CGRequestPostEventAccess()
        }
    }

    @objc private func install() {
        guard port == nil, CGPreflightPostEventAccess() else { return }
        let types: [CGEventType] = [.flagsChanged, .keyDown, .keyUp, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                    options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, info in
            let consume = MainActor.assumeIsolated {
                Unmanaged<HotkeyTap>.fromOpaque(info!).takeUnretainedValue().receive(type, event)
            }
            return consume ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else { return }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        port = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        report()
    }

    func report() {
        link?.notify(Message(port == nil ? .keyDisabled : .keyEnabled))
    }

    func capture(_ active: Bool) {
        recording = active
        hold?.cancel()
        if let signal = gesture.interrupt() { link?.notify(Message(signal)) }
        if !active {
            gesture.binding = .load(defaults)
            install()
        }
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let action = gesture.interrupt() { link?.notify(Message(action)) }
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return false
        }
        guard !recording else { return false }
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let combo = type == .keyDown && code == gesture.binding.code && gesture.binding.flags != 0 &&
            event.flags.intersection(WakeKey.mask).rawValue == gesture.binding.flags
        if type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return combo }
        guard let action = gesture.handle(type, code: code, flags: event.flags) else { return combo }
        hold?.cancel()
        if action == .voicePrepare {
            let deadline = ContinuousClock.now + .milliseconds(220)
            hold = Task { [weak self] in
                do {
                    // Skip quick typing chords. Start a cold helper during the rest of the hold.
                    if self?.link?.running == false { try await Task.sleep(for: .milliseconds(50)) }
                    guard !Task.isCancelled, self?.gesture.pressed == true else { return }
                    self?.link?.open(Message(.voicePrepare))
                    try await Task.sleep(until: deadline, tolerance: .milliseconds(4))
                } catch { return }
                if let signal = self?.gesture.hold() { self?.link?.open(Message(signal)) }
            }
        } else {
            link?.open(Message(action))
        }
        return combo
    }

    func stop() {
        hold?.cancel()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        source = nil
        port = nil
    }
}
