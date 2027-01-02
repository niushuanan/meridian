import CoreGraphics
import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testWindowCapture(_ image: RouterAttachment) throws {
        let frame = CGRect(x: 10, y: 20, width: 1920, height: 1200)
        func entry(_ pid: pid_t, _ id: CGWindowID, bounds: CGRect, alpha: Double = 1) -> [String: Any] {
            [kCGWindowNumber as String: id, kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: 0,
             kCGWindowAlpha as String: alpha,
             kCGWindowBounds as String: bounds.dictionaryRepresentation, kCGWindowName as String: "PRIVATE-TITLE"]
        }
        let windows = [entry(11, 12, bounds: frame), entry(22, 23, bounds: CGRect(x: 0, y: 0, width: 40, height: 400)),
                       entry(22, 25, bounds: frame, alpha: 0), entry(22, 24, bounds: frame)]
        let chosen = WindowTarget.select(windows, active: 11, excluding: [11])
        equal(chosen?.id, 24)
        equal(chosen?.pixelSize(scale: 2), CGSize(width: 2560, height: 1600))
        equal(WindowTarget.select(windows, active: 33, excluding: [11]), nil)
        var message = Message(.snapShot)
        message.window = chosen
        let bytes = try JSONEncoder().encode(message)
        equal(String(decoding: bytes, as: UTF8.self).contains("PRIVATE-TITLE"), false)
        equal(try JSONDecoder().decode(Message.self, from: bytes).window, chosen)
        let chord: CGEventFlags = [.maskCommand, .maskAlternate]
        equal(WakeKey.standard.matchesCapture(.captureStandard, code: 1, flags: [chord, .maskShift], held: true), true)
        let custom = WakeKey(code: 1, flags: chord.rawValue, label: "⌥ ⌘ S")
        equal(custom.matchesCapture(.captureStandard, code: 1, flags: chord, held: false), false)
        let altWake = WakeKey(code: 61, flags: 0, label: "Right ⌥")
        let ctrlChord: CGEventFlags = [.maskControl, .maskCommand]
        let customCapture = WakeKey(code: 7, flags: ctrlChord.rawValue, label: "⌃ ⌘ X")
        equal(altWake.matchesCapture(customCapture, code: 7, flags: [ctrlChord, .maskAlternate], held: true), true)
        let f6 = WakeKey(code: 97, flags: 0, label: "F6")
        equal(WakeKey.standard.matchesCapture(f6, code: 97, flags: [.maskSecondaryFn], held: false), true)
        equal(WakeKey.standard.matchesCapture(f6, code: 97, flags: [.maskSecondaryFn, .maskShift], held: true), true)
        let suiteName = "meridian.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)
        defer { defaults?.removePersistentDomain(forName: suiteName) }
        equal(WakeKey.loadCapture(defaults), .captureStandard)
        customCapture.saveCapture(defaults)
        equal(WakeKey.loadCapture(defaults), customCapture)
        equal(image.isImage, true)
        print("PASS Snap-Shot · pre-focus identity, custom capture shortcuts, F-key support, persistence and clean image attachment")
    }
}
