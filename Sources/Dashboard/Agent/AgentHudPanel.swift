import SwiftUI

@MainActor final class AgentHudPanel: NSPanel {
    static let stage = CGSize(width: 560, height: 460)
    private let state: AgentState
    private var regions = [HudRegion]()
    var spriteCenter = CGPoint(x: 50, y: 62)
    private var global: Any?
    private var local: Any?
    private(set) var acceptsKeys = true
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    override var canBecomeKey: Bool { acceptsKeys }
    override var canBecomeMain: Bool { false }

    init(_ state: AgentState) {
        self.state = state
        super.init(contentRect: CGRect(origin: .zero, size: Self.stage),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        isMovable = false
        isRestorable = false
        animationBehavior = .none
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let host = AgentHost(rootView: AgentHudView(state: state).workbenchStyle())
        host.agent = state
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.frame = CGRect(origin: .zero, size: Self.stage)
        contentView = host
    }

    func observe(_ view: HudRegion) {
        regions.removeAll { $0.window !== self || $0 === view }
        regions.append(view)
    }

    func containsSurface(_ point: CGPoint) -> Bool {
        regions.contains { view in
            guard view.window === self, !view.isHiddenOrHasHiddenAncestor else { return false }
            return view.hitArea.contains(view.convert(point, from: nil))
        }
    }

    func show() {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let headroom = min(212, max(0, visible.height - Self.stage.height))
        setFrameOrigin(.init(x: visible.midX - Self.stage.width / 2, y: visible.maxY - Self.stage.height - headroom))
        orderFrontRegardless()
        contentView?.layoutSubtreeIfNeeded()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(applicationChanged),
                                                          name: NSWorkspace.didActivateApplicationNotification, object: nil)
        guard state.profile != nil else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseDown, .rightMouseDown]
        global = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in self?.mouse(event) }
        local = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.mouse(event)
            return event
        }
        mouse(nil)
        if acceptsKeys { watchKeys() }
    }

    func menuChanged() {
        // A menu can appear or disappear under a stationary pointer. Read the new regions after layout.
        guard local != nil else { return }
        DispatchQueue.main.async { [weak self] in self?.mouse(nil) }
    }

    private func mouse(_ event: NSEvent?) {
        guard state.previewAttachmentID == nil else { return }
        let outside = state.stage == .dispatched || !containsSurface(mouseLocationOutsideOfEventStream)
        if ignoresMouseEvents != outside { ignoresMouseEvents = outside }
        if outside, event?.type == .leftMouseDown || event?.type == .rightMouseDown { pause() }
    }

    @objc private func applicationChanged(_ notification: Notification) {
        state.closeAttachmentPreview()
        pause()
    }

    func resume() {
        guard !acceptsKeys else { return }
        acceptsKeys = true
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        else if state.profile != nil { watchKeys() }
    }

    func pause() {
        acceptsKeys = false
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        state.focusRequested = false
        state.inputKeys.removeAll()
        state.presetMenuOpen = false
        state.clearPreview()
        state.expanded = false
        state.highlighted = nil
        if firstResponder is PromptText { makeFirstResponder(nil) }
        if isKeyWindow { resignKey() }
    }

    // Before the user edits, the foreground app keeps its key window.
    private func watchKeys() {
        let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
                                     eventsOfInterest: 1 << CGEventType.keyDown.rawValue, callback: { _, type, event, ref in
            let handled = MainActor.assumeIsolated {
                let panel = Unmanaged<AgentHudPanel>.fromOpaque(ref!).takeUnretainedValue()
                if type != .keyDown {
                    if panel.acceptsKeys, let tap = panel.tap { CGEvent.tapEnable(tap: tap, enable: true) }
                    return false
                }
                guard panel.acceptsKeys, !panel.isKeyWindow, let key = NSEvent(cgEvent: event) else { return false }
                if panel.state.held && !(key.keyCode == 9 && key.modifierFlags.contains(.command)) { return false }
                return panel.state.shortcut(key)
            }
            return handled ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let port else { return }
        tap = port
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    override func sendEvent(_ event: NSEvent) {
        if !acceptsKeys, event.type == .leftMouseDown || event.type == .rightMouseDown {
            resume()
        }
        if event.type == .keyDown, acceptsKeys {
            if state.shortcut(event) { return }
            if event.modifierFlags.contains(.command), let editor = firstResponder as? PromptText {
                switch event.charactersIgnoringModifiers {
                case "v": editor.paste(nil); return
                case "a": editor.selectAll(nil); return
                case "c": editor.copy(nil); return
                case "x": editor.cut(nil); return
                case "z": editor.undoManager?.undo(); return
                default: break
                }
            }
        }
        super.sendEvent(event)
    }

    func hide() {
        state.clearPreview()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        if let global { NSEvent.removeMonitor(global) }
        if let local { NSEvent.removeMonitor(local) }
        orderOut(nil)
        contentView = nil
        regions.removeAll()
    }
}

struct AgentHudView: View {
    let state: AgentState
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var entered = false
    @State private var hovered = false
    @State private var spriteCenter = CGPoint.zero

    var body: some View {
        let listen = state.stage == .listening
        let smooth = !reduced && state.poster == nil
        let retreat = state.fading && smooth && state.stage != .dispatched
        HStack(alignment: .top, spacing: listen ? 10 : 12) {
            Button(action: state.listen) {
                SpriteView(size: 56, phase: state.dragging ? .dragHover : state.pose, floating: true,
                           rms: state.rms, pointer: state.dragOffset(from: spriteCenter), hovered: hovered,
                           candidate: state.expanded ? state.highlighted : nil, editing: state.editing,
                           poster: state.poster)
                    .background { HudFootprint(radius: 26, elevated: false) }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { area in
                        spriteCenter = CGPoint(x: area.midX, y: area.midY)
                        state.panel?.spriteCenter = spriteCenter
                    }
            }
            .buttonStyle(.plain).focusEffectDisabled().onHover { hovered = $0 }
            .accessibilityLabel(listen ? "结束聆听" : "继续口述")
            .padding(.top, listen ? 0 : state.attachments.isEmpty ? 18 : 34)
            .animation(smooth ? .spring(duration: 0.3, bounce: 0.14) : nil, value: state.attachments.isEmpty)
            Group {
                if listen {
                    VoicePulse(state: state).padding(.top, 8)
                } else if state.stage == .dispatched {
                    if let receipt = state.flight.receipt {
                        DispatchToast(receipt: receipt, agent: state.routing.agents.identity(receipt.client))
                            .frame(width: 448, alignment: .leading)
                            .padding(.top, state.attachments.isEmpty ? 28 : 44)
                    }
                } else {
                    AgentCapsules(state: state, room: AgentHudPanel.stage.height - 16)
                        .transition(reduced ? .opacity : .scale(scale: 0.78, anchor: .leading).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.14), value: state.stage == .dispatched)
            .scaleEffect(x: entered || !smooth ? 1 : 0.65, y: 1, anchor: .leading)
            .opacity(entered || !smooth ? 1 : 0)
            .animation(smooth ? .spring(duration: 0.28, bounce: 0.22).delay(0.045) : nil, value: entered)
        }
        .padding(.top, 16)
        .frame(width: AgentHudPanel.stage.width, height: AgentHudPanel.stage.height, alignment: .top)
        .opacity(state.fading ? 0 : 1)
        .scaleEffect(retreat ? 0.92 : 1, anchor: .top)
        .offset(y: retreat ? -22 : 0)
        .animation(smooth ? .spring(duration: 0.38, bounce: 0.16) : nil, value: listen)
        .animation(.easeIn(duration: 0.18), value: state.fading)
        .onAppear { entered = true }
    }
}
