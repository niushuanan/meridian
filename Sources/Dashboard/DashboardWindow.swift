import SwiftUI
import Instrument
import MenuPanel

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor final class DashboardWindow: NSObject, NSWindowDelegate {
    static let standard = CGSize(width: 1180, height: 740)
    static let compact = CGSize(width: 960, height: 640)
    let window: NSWindow
    let model: Workspace
    let host: NSHostingView<WorkspaceView>
    var closed: (() -> Void)?
    var requestQuit: (() -> Void)?
    private var monitor: Any?

    init(_ model: Workspace, size: CGSize = standard) {
        self.model = model
        window = NSWindow(contentRect: .init(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "Meridian"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // The plain 28pt title bar clips the bottom of a button centered at 22pt.
        window.toolbarStyle = .unifiedCompact
        window.toolbar = NSToolbar(identifier: "Dashboard")
        host = FirstMouseHostingView(rootView: WorkspaceView(model: model))
        super.init()
        // The native title region would otherwise swallow the upper half of every toolbar control.
        window.isMovable = false
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = Daylight.canvas
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.appearance = NSAppearance(named: .aqua)
        window.delegate = self
        // Give AppKit ownership of the fixed window minimum. A direct hosting view would
        // recalculate the content minimum on each navigation or reset it to zero.
        let content = NSView(frame: NSRect(origin: .zero, size: size))
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.frame = content.bounds
        // Pin the root once so AppKit can reuse its layout engine across mounted pages.
        host.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            host.topAnchor.constraint(equalTo: content.topAnchor),
            host.widthAnchor.constraint(equalTo: content.widthAnchor),
            host.heightAnchor.constraint(equalTo: content.heightAnchor)
        ])
        window.contentView = content
        window.initialFirstResponder = host
        // Full-size content already includes the toolbar. minSize would add its height again.
        window.contentMinSize = Self.compact
        window.setContentSize(size)
        window.center()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown, .scrollWheel]) { [weak self] event in
            guard let self else { return event }
            if event.type == .scrollWheel { return event.window === window && model.tourActive ? nil : event }
            if let panel = model.agent.panel, event.window === panel, event.type == .keyDown,
               event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
               event.charactersIgnoringModifiers == "k", window.isVisible && !window.isMiniaturized {
                model.showCommands()
                window.makeKey()
                return nil
            }
            guard event.window === window else { return event }
            if !model.tourActive && model.agent.recorder.consume(event) { return nil }
            if event.type == .flagsChanged { return event }
            if event.type == .leftMouseDown {
                if model.tourActive { return event }
                // Commit the active field before a preset or reset button changes the same value.
                if model.page == .settings, let editor = window.firstResponder as? PromptText,
                   !editor.visibleRect.contains(editor.convert(event.locationInWindow, from: nil)) {
                    window.makeFirstResponder(nil)
                }
                if model.page == .settings || model.page == .board || model.agentNameDraft != nil || SelectSurface.current(in: window) != nil,
                   let field = (window.firstResponder as? NSTextView)?.delegate as? NSTextField,
                   !field.bounds.contains(field.convert(event.locationInWindow, from: nil)) {
                    window.makeFirstResponder(nil)
                }
                return event
            }
            if let menu = SelectSurface.current(in: window) {
                if event.keyCode == 53, (window.firstResponder as? NSTextView)?.hasMarkedText() != true {
                    menu.dismiss()
                    return nil
                }
                if !event.modifierFlags.contains(.command) { return event }
                if ["\\", "k", ",", "w", "q", "1", "2", "3", "4", "5", "6"].contains(event.charactersIgnoringModifiers) { menu.dismiss() }
            }
            if model.shortcut(event) { return nil }
            if event.modifierFlags.contains(.command) {
                let key = event.charactersIgnoringModifiers
                if key == "w" { window.performClose(nil); return nil }
                if key == "q" { quit(); return nil }
                let actions = ["a": #selector(NSText.selectAll(_:)), "c": #selector(NSText.copy(_:)),
                               "v": #selector(NSText.paste(_:)), "x": #selector(NSText.cut(_:))]
                if let key, let action = actions[key], NSApp.sendAction(action, to: nil, from: nil) { return nil }
            }
            return event
        }
    }

    func quit() {
        if let requestQuit { requestQuit() }
        else { window.performClose(nil) }
    }

    func show(activate: Bool) {
        if window.isMiniaturized { window.deminiaturize(nil) }
        if activate {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderBack(nil)
        }
        updateVisibility()
        host.layoutSubtreeIfNeeded()
        centerWindowButtons()
        window.displayIfNeeded()
    }

    private func updateVisibility() {
        model.setWindowVisible(!window.isMiniaturized && window.occlusionState.contains(.visible))
    }

    private func centerWindowButtons() {
        let center = NSPoint(x: 0, y: window.frame.height - Theme.headerHeight / 2)
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = window.standardWindowButton(kind), let bar = button.superview else { continue }
            let y = bar.convert(center, from: nil).y - button.frame.height / 2
            button.setFrameOrigin(NSPoint(x: button.frame.minX, y: y))
        }
    }

    func windowDidChangeOcclusionState(_ notification: Notification) { updateVisibility() }
    func windowDidMiniaturize(_ notification: Notification) {
        if !model.agent.floating { model.agent.clearPreview() }
        model.setWindowVisible(false)
    }
    func windowDidDeminiaturize(_ notification: Notification) { updateVisibility() }
    func windowDidMove(_ notification: Notification) {
        if !model.agent.floating { model.agent.repositionPreviewPanel() }
    }
    func windowDidResize(_ notification: Notification) {
        centerWindowButtons()
        SelectSurface.current(in: window)?.dismiss()
        if !model.agent.floating { model.agent.repositionPreviewPanel() }
    }
    func windowDidResignKey(_ notification: Notification) {
        model.saveAgentName()
        model.agent.recorder.cancel()
        SelectSurface.current(in: window)?.dismiss()
        if !model.agent.floating { model.agent.clearPreview() }
    }
    func windowWillClose(_ notification: Notification) {
        SelectSurface.current(in: window)?.dismiss()
        if !model.agent.floating { model.agent.clearPreview() }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        model.setWindowVisible(false)
        if model.tourActive { model.tour.dismiss(permanent: false) }
        model.commands.close()
        model.agent.detachWindow()
        if let closed { closed() }
        else if model.agent.panel == nil { model.stop() }
    }
    func windowDidBecomeKey(_ notification: Notification) {
        centerWindowButtons()
        model.readAccounts()
    }
}

extension DashboardApp {
    // The bundled sample histories refer to the eight v8 stages by ID.
    static func prepareSample() {
        var demo = WorkbenchConfig()
        demo.home = "token"
        demo.onboardingDismissed = true
        demo.workflow = .v8
        demo.agents = WorkClient.builtins.filter { $0.canDispatch }
        WorkbenchConfig.present(demo)
    }

    static func makeWorkspace(arguments args: [String]) -> Workspace {
        if args.contains("--sample") {
            prepareSample()
            let model = Scenes.make()
            model.config.save { $0 = .current }
            return model
        }
        if let i = args.firstIndex(of: "--measure-root"), args.indices.contains(i + 1) {
            return Workspace(profile: nil, root: URL(fileURLWithPath: args[i + 1]))
        }
        // In paired mode the first message distinguishes an ordinary launch from a deep link.
        let link = args.first { $0.hasPrefix("meridian://") }.flatMap { URL(string: $0) }.flatMap(Message.destination)
        let ordinary = link == nil && !args.contains("--paired") && !args.contains("--capture-qa") && !args.contains("--measure-root")
        let model = Workspace(profile: home, root: LedgerPulse.root, preferences: UserDefaults(suiteName: "app.bigbrother.mac"),
                              autoOnboarding: ordinary)
        if let link { model.handle(link) }
        return model
    }
}
