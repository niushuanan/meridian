import AppKit
import Instrument

extension WindowLink {
    // Resolve the target before launching the helper or presenting a panel.
    func captureWindow() {
        let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var message = Message(.snapShot)
        message.window = WindowTarget.frontmost(foreground, excluding: [getpid(), pid ?? 0])
        open(message)
    }
}
