import CoreGraphics
@testable import Instrument

extension Core {
    func testWakeRecovery() {
        let right = CGEventFlags(rawValue: CGEventFlags.maskShift.rawValue | 0x04)
        let left = CGEventFlags(rawValue: CGEventFlags.maskShift.rawValue | 0x02)
        var key = WakeGesture(.standard)
        equal(key.poll(flags: right, activity: 0), .voicePrepare)
        equal(key.hold(), .voiceStart)
        equal(key.synchronize(at: 100, flags: right, activity: 1), .voiceCancel)
        equal(key.handle(.flagsChanged, code: 60, flags: [], timestamp: 99), nil)
        equal(key.handle(.flagsChanged, code: 60, flags: right, timestamp: 101), nil)
        equal(key.handle(.flagsChanged, code: 60, flags: [], timestamp: 102), nil)
        equal(key.handle(.flagsChanged, code: 60, flags: right, timestamp: 100), nil)
        equal(key.handle(.flagsChanged, code: 60, flags: right, timestamp: 103), .voicePrepare)
        equal(key.handle(.flagsChanged, code: 60, flags: [], timestamp: 104), .voiceToggle)

        equal(key.poll(flags: left, activity: 1), nil)
        equal(key.poll(flags: [], activity: 1), nil)
        equal(key.poll(flags: right, activity: 1), .voicePrepare)
        equal(key.poll(flags: right, activity: 2), nil)
        equal(key.hold(), nil)
        equal(key.poll(flags: [], activity: 2), nil)
        equal(key.poll(flags: right, activity: 2), .voicePrepare)
        equal(key.poll(flags: [], activity: 2), .voiceToggle)
        equal(key.poll(flags: right, activity: 2), .voicePrepare)
        equal(key.hold(), .voiceStart)
        equal(key.handle(.leftMouseDown, code: 0, flags: right), nil)
        equal(key.handle(.flagsChanged, code: 55, flags: [right, .maskCommand]), nil)
        equal(key.handle(.keyDown, code: 9, flags: [right, .maskCommand]), nil)
        equal(key.poll(flags: [], activity: 3), .voiceStop)

        key.binding = WakeKey(code: 49, flags: CGEventFlags.maskAlternate.rawValue, label: "⌥ Space")
        equal(key.poll(flags: .maskAlternate, activity: 4), nil)
        equal(key.handle(.keyDown, code: 49, flags: .maskAlternate), .voicePrepare)
        equal(key.handle(.keyUp, code: 49, flags: .maskAlternate), .voiceToggle)
        print("PASS Hotkey · stale events, held recovery, physical sides, typing and custom chords")
    }
}
