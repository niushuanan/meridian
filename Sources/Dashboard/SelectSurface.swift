import SwiftUI

enum SelectMetrics {
    static let inset: CGFloat = 6
    static let row = Theme.rowHeight
    static let search: CGFloat = 34
    static let height: CGFloat = 28
    static func width(_ count: Int, triggerLimit: CGFloat = 0) -> CGFloat {
        count > 8 || triggerLimit > 236 ? 320 : 248
    }
}

// Host the list in the same window as its trigger. No system popover chrome, separate
// screenshot composition or screen coordinates. The panel can extend outside a scroller.
@MainActor final class SelectSurface: NSView {
    private(set) var optionsRect = CGRect.zero
    private var didClose: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        optionsRect.contains(convert(point, from: superview)) ? super.hitTest(point) : self
    }
    private func dismissOutside(_ event: NSEvent) {
        if !optionsRect.contains(convert(event.locationInWindow, from: nil)) { dismiss() }
    }
    override func mouseDown(with event: NSEvent) { dismissOutside(event) }
    override func rightMouseDown(with event: NSEvent) { dismissOutside(event) }
    override func scrollWheel(with event: NSEvent) { dismissOutside(event) }

    static func current(in window: NSWindow) -> SelectSurface? {
        window.contentView?.subviews.last as? SelectSurface
    }

    static func leftEdge(anchor: CGRect, width: CGFloat, windowWidth: CGFloat,
                         sidebarWidth: CGFloat = Theme.sidebarWidth, alignRight: Bool = false) -> CGFloat {
        let trailing = windowWidth - 12
        let rightHalf = anchor.midX >= (sidebarWidth + windowWidth) / 2
        let edge = alignRight || rightHalf || anchor.minX + width > trailing ? anchor.maxX - width : anchor.minX
        return max(sidebarWidth + 8, min(edge, trailing - width))
    }

    func present(_ options: some View, in parent: NSView, at anchor: CGRect, width: CGFloat,
                 panelHeight: CGFloat?, sidebarWidth: CGFloat, aboveTrailing: Bool, close: @escaping () -> Void) {
        didClose = close
        let top = parent.isFlipped ? anchor.minY : parent.bounds.height - anchor.maxY
        let below = max(Theme.headerHeight + 4, top + anchor.height + 6)
        let roomBelow = parent.bounds.height - below
        // The project and conversation panel loads asynchronously. Give it the roomier side.
        let above = aboveTrailing || ((panelHeight ?? .infinity) > roomBelow && top - 6 > roomBelow)
        let left = Self.leftEdge(anchor: anchor, width: width, windowWidth: parent.bounds.width,
                                 sidebarWidth: anchor.midX < sidebarWidth ? 0 : sidebarWidth, alignRight: aboveTrailing)
        let list = ZStack(alignment: above ? .bottomLeading : .topLeading) {
            Color.clear
            options
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [weak self] in
                    self?.optionsRect = $0
                }
                .padding(.leading, left)
                .padding(above ? .bottom : .top, above ? parent.bounds.height - top + 6 : below)
        }
        let host = NSHostingView(rootView: list.workbenchStyle())
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.frame = bounds
        addSubview(host)
        parent.window?.makeFirstResponder(nil)
        parent.addSubview(self)
    }

    func dismiss() {
        window?.makeFirstResponder(nil)
        removeFromSuperview()
        didClose?()
        didClose = nil
    }
}

struct SelectAnchor<Options: View>: NSViewRepresentable {
    @Environment(Workspace.self) private var model
    let width: CGFloat
    var panelHeight: CGFloat?
    var aboveTrailing = false
    let close: () -> Void
    @ViewBuilder let options: () -> Options

    final class Anchor: NSView {
        weak var surface: SelectSurface?
        var onMount: ((Anchor) -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            // SwiftUI can construct the anchor a frame before it joins the window.
            DispatchQueue.main.async { [weak self] in
                guard let self, window != nil else { return }
                onMount?(self)
                onMount = nil
            }
        }
    }

    func makeNSView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.onMount = { anchor in
            guard let window = anchor.window, let parent = window.contentView else { return }
            SelectSurface.current(in: window)?.dismiss()
            let surface = SelectSurface(frame: parent.bounds)
            anchor.surface = surface
            surface.present(options(), in: parent, at: anchor.convert(anchor.bounds, to: parent),
                            width: width, panelHeight: panelHeight, sidebarWidth: model.sidebarCollapsed ? 0 : Theme.sidebarWidth,
                            aboveTrailing: aboveTrailing, close: close)
        }
        return anchor
    }

    func updateNSView(_ anchor: Anchor, context: Context) {}
    static func dismantleNSView(_ anchor: Anchor, coordinator: ()) {
        anchor.onMount = nil
        anchor.surface?.removeFromSuperview()
    }
}
