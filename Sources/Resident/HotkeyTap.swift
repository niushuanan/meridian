import AppKit
import Instrument

@MainActor final class HotkeyTap {
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var fallback: DispatchSourceTimer?
    private var hold: Task<Void, Never>?
    private weak var link: WindowLink?
    private let defaults = UserDefaults(suiteName: "app.bigbrother.mac")
    private var gesture = WakeGesture(.standard)
    private var captureKey = WakeKey.captureStandard
    private var recording = false
    private var retryAt = ContinuousClock.now

    private var physical: CGEventFlags { CGEventSource.flagsState(.combinedSessionState) }
    private var activity: WakeGesture.Activity {
        func count(_ type: CGEventType) -> UInt32 {
            CGEventSource.counterForEventType(.combinedSessionState, eventType: type)
        }
        return (count(.keyDown), count(.leftMouseDown) &+ count(.rightMouseDown) &+ count(.otherMouseDown))
    }

    func start(_ link: WindowLink) {
        self.link = link
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(wake),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
        capture(false)
        if port == nil && !gesture.binding.isModifier { _ = CGRequestPostEventAccess() }
    }

    @objc private func wake() {
        synchronize()
        recover()
    }

    private func synchronize() {
        hold?.cancel()
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        if let action = gesture.synchronize(at: now, flags: physical, activity: activity) {
            link?.notify(Message(action))
        }
    }

    private func install() {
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
        port = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        guard CGEvent.tapIsEnabled(tap: tap) else { removeTap(); return }
        fallback?.cancel()
        fallback = nil
        synchronize()
        report()
    }

    private func recover() {
        if let port {
            CGEvent.tapEnable(tap: port, enable: true)
            if CGEvent.tapIsEnabled(tap: port) && CGPreflightPostEventAccess() { return }
            removeTap()
        }
        install()
        if port == nil { startFallback() }
    }

    private func startFallback() {
        fallback?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        retryAt = .now + .seconds(5)
        let interval: DispatchTimeInterval = gesture.binding.isModifier ? .milliseconds(20) : .seconds(5)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.tick() }
        }
        fallback = timer
        timer.resume()
        report()
    }

    private func tick() {
        guard port == nil, !recording else { return }
        if gesture.binding.isModifier {
            if let action = gesture.poll(flags: physical, activity: activity) { deliver(action) }
        }
        if ContinuousClock.now >= retryAt && !gesture.pressed {
            retryAt = .now + .seconds(5)
            install()
        }
    }

    func report() {
        link?.notify(Message(port != nil || gesture.binding.isModifier ? .keyEnabled : .keyDisabled))
    }

    func capture(_ active: Bool) {
        recording = active
        if !active {
            gesture.binding = .load(defaults)
            captureKey = .loadCapture(defaults)
        }
        synchronize()
        if !active { recover() }
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            synchronize()
            recover()
            return false
        }
        guard !recording, event.timestamp > gesture.syncedAt else { return false }
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        if type == .keyDown && gesture.binding.matchesCapture(captureKey, code: code, flags: event.flags, held: gesture.holding) {
            if !gesture.holding {
                hold?.cancel()
                gesture.disarm()
            }
            if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { link?.captureWindow() }
            return true
        }
        let combo = type == .keyDown && code == gesture.binding.code && gesture.binding.flags != 0 &&
            event.flags.intersection(WakeKey.mask).rawValue == gesture.binding.flags
        if type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return combo }
        if let action = gesture.handle(type, code: code, flags: event.flags, timestamp: event.timestamp) {
            deliver(action)
        }
        return combo
    }

    private func deliver(_ action: Message.Action) {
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
                guard let self, gesture.pressed else { return }
                // Include clicks since the last 20 ms sample before starting a hold.
                if port == nil { tick() }
                if let signal = gesture.hold() { link?.open(Message(signal)) }
            }
        } else {
            link?.open(Message(action))
        }
    }

    private func removeTap() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        source = nil
        port = nil
    }

    func stop() {
        hold?.cancel()
        fallback?.cancel()
        fallback = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        removeTap()
    }
}
