import SwiftUI

// Keep native dragging over the sidebar brand and traffic lights clear of toolbar buttons.
struct WindowHandle: NSViewRepresentable {
    final class Handle: NSView {
        private var grabPoint: NSPoint?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2 {
                grabPoint = nil
                window.performZoom(nil)
                return
            }
            grabPoint = event.locationInWindow
            window.isMovable = true
            defer { window.isMovable = false }
            window.performDrag(with: event)
        }

        // The Window Server normally takes over. If AppKit keeps delivering the drag,
        // keep the original point in the window under the pointer.
        override func mouseDragged(with event: NSEvent) {
            guard let window, let grabPoint else { return }
            let pointer = window.convertPoint(toScreen: event.locationInWindow)
            window.setFrameOrigin(NSPoint(x: pointer.x - grabPoint.x, y: pointer.y - grabPoint.y))
        }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}
