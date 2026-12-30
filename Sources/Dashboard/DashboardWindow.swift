import SwiftUI
import Instrument
import MenuPanel
import WorkbenchCore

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
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown]) { [weak self] event in
            guard let self else { return event }
            if let panel = model.agent.panel, event.window === panel, event.type == .keyDown,
               event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
               event.charactersIgnoringModifiers == "k", window.isVisible && !window.isMiniaturized {
                model.showCommands()
                window.makeKey()
                return nil
            }
            guard event.window === window else { return event }
            if model.agent.recorder.consume(event) { return nil }
            if event.type == .flagsChanged { return event }
            if event.type == .leftMouseDown {
                // Commit the active field before a preset or reset button changes the same value.
                if model.agentNameDraft != nil || SelectSurface.current(in: window) != nil,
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
                if ["\\", "k", "w", "q", "1", "2", "3", "4", "5", "6"].contains(event.charactersIgnoringModifiers) { menu.dismiss() }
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
    func windowDidMiniaturize(_ notification: Notification) { model.setWindowVisible(false) }
    func windowDidDeminiaturize(_ notification: Notification) { updateVisibility() }
    func windowDidResize(_ notification: Notification) {
        centerWindowButtons()
        SelectSurface.current(in: window)?.dismiss()
    }
    func windowDidResignKey(_ notification: Notification) {
        model.saveAgentName()
        model.agent.recorder.cancel()
        SelectSurface.current(in: window)?.dismiss()
    }
    func windowWillClose(_ notification: Notification) {
        SelectSurface.current(in: window)?.dismiss()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        model.setWindowVisible(false)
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

@MainActor final class DashboardApp: NSObject, NSApplicationDelegate {
    private var controller: DashboardWindow?
    private var channel: Channel?
    private var exiting = false
    private var retire: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do { try await launch() }
            catch {
                FileHandle.standardError.write(Data(("Meridian 启动失败 · " + error.localizedDescription + "\n").utf8))
                exit(1)
            }
        }
    }

    private func launch() async throws {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--capture-qa") {
            try require(args.indices.contains(i + 1), "请指定截图目录")
            try await Capture.run(URL(fileURLWithPath: args[i + 1], isDirectory: true))
            exit(0)
        }
        if let i = args.firstIndex(of: "--panel") {
            try require(args.indices.contains(i + 1), "缺少面板操作")
            guard !args.contains("--sample") else { exit(2) }
            var root = LedgerPulse.root
            var codex = home.appending(path: ".codex")
            if let pos = args.firstIndex(of: "--measure-root") {
                guard args.indices.contains(pos + 1), args[i + 1] == "refresh" else { exit(2) }
                root = URL(fileURLWithPath: args[pos + 1])
                codex = root.appending(path: ".codex")
            }
            await Self.quick(args[i + 1], codex: codex, root: root)
            exit(0)
        }
        let paired = args.contains("--paired")
        let model: Workspace
        if args.contains("--sample") {
            model = Scenes.make()
        } else if let i = args.firstIndex(of: "--measure-root"), args.indices.contains(i + 1) {
            model = Workspace(profile: nil, root: URL(fileURLWithPath: args[i + 1]))
        } else {
            model = Workspace(profile: home, root: LedgerPulse.root, preferences: UserDefaults(suiteName: "app.bigbrother.mac"))
        }
        if paired {
            let output = Channel(.standardOutput)
            channel = output
            model.accounts.menuAddresses = Self.menuLabels
            model.agent.recorder.notify = { output.send($0) }
            model.agent.idle = { [weak self, weak model] in
                if let model { self?.retireIfIdle(model, after: .seconds(300)) }
            }
            model.accounts.onUpdate = { output.send($0) }
            model.token.forecast = { output.send($0) }
            model.setWindowVisible(false)
        }
        await model.start()
        if paired {
            Channel.receive(.standardInput) { [weak self] message in self?.receive(message, model: model) }
        } else {
            attach(model).show(activate: true)
        }
    }

    private func retireIfIdle(_ model: Workspace, after delay: Duration) {
        guard controller == nil, !exiting else { return }
        retire?.cancel()
        retire = Task { [weak self, weak model] in
            do { try await Task.sleep(for: delay, tolerance: .milliseconds(100)) } catch { return }
            guard let self, let model, controller == nil, model.agent.stage == .idle else { return }
            receive(nil, model: model)
        }
    }

    private func attach(_ model: Workspace) -> DashboardWindow {
        retire?.cancel()
        retire = nil
        let controller = DashboardWindow(model)
        self.controller = controller
        model.delivery.revealForFeedback = { [weak controller, weak model] in
            guard let controller, let model else { return }
            controller.show(activate: !model.sample && !CommandLine.arguments.contains("--measure-root"))
        }
        controller.closed = { [weak self] in
            guard let self else { return }
            self.controller = nil
            guard model.agent.panel != nil else { finish(model); return }
            // Keep the existing pipe, microphone and delivery alive until the panel closes.
            model.agent.idle = { [weak self, weak model] in
                guard let self, let model, self.controller == nil else { return }
                self.finish(model)
            }
        }
        if channel != nil {
            controller.requestQuit = { [weak self] in self?.channel?.send(Message(.quit)) }
        }
        return controller
    }

    private func receive(_ message: Message?, model: Workspace) {
        guard let message, message.action != .close else {
            if message != nil, let controller { controller.window.performClose(nil) }
            else { finish(model) }
            return
        }
        if message.action == .quit { channel?.send(Message(.quit)); return }
        // A cold menu choice needs the target card before acknowledging the confirmation.
        if message.action == .account, model.accounts.store != nil, model.accounts.cards.isEmpty {
            Task {
                await model.accounts.load()
                if !exiting { present(message, model: model) }
            }
        } else { present(message, model: model) }
    }

    private func present(_ message: Message, model: Workspace) {
        if message.action == .open, message.id == "focus", controller == nil { return }
        // A modifier chord may abandon a cold start before a recording ever begins.
        if message.action == .voicePrepare, retire == nil { retireIfIdle(model, after: .seconds(5)) }
        model.handle(message)
        if [.open, .assistant, .account].contains(message.action) {
            let controller = controller ?? attach(model)
            let silent = message.action == .open && message.id.hasPrefix("conversation:")
            if !silent {
                controller.show(activate: !controller.model.sample && !CommandLine.arguments.contains("--measure-root"))
            }
            let state = controller.model
            let id = state.commands.visible ? "commands" : state.accounts.prompt?.id ?? ""
            channel?.send(Message(.ready, state.page, id: id, sequence: message.sequence))
        }
    }

    private func finish(_ model: Workspace) {
        guard !exiting else { return }
        exiting = true
        retire?.cancel()
        model.stop()
        Task {
            channel?.send(Message(.close))
            await model.finish()
            await channel?.finish()
            NSApp.terminate(nil)
        }
    }

    // Full addresses stay on the local resident's private pipe. Ordinary CLI output stays masked.
    private static var menuLabels: Bool {
        var info = stat()
        return CommandLine.arguments.contains("--menu-labels") && fstat(STDOUT_FILENO, &info) == 0 &&
            info.st_mode & S_IFMT == S_IFIFO
    }

    private static func quick(_ action: String, codex: URL, root: URL) async {
        let output = Channel(.standardOutput)
        let store = AccountStore(codexHome: codex, vault: root.appending(path: "Accounts"))
        let auto = CommandLine.arguments.contains("--auto")
        let fetch = action == "refresh" && menuLabels && CommandLine.arguments.contains("--quota")
            && !CommandLine.arguments.contains("--measure-root")
        let state = AccountState(store: store, online: fetch ? codex.appending(path: "auth.json") : nil,
                                 now: Date(), preferences: nil)
        await state.load()
        state.menuAddresses = menuLabels
        state.onUpdate = { output.send($0) }
        if action == "check" && !state.pending.isEmpty { await state.resume() }
        if action == "cancel" {
            do {
                try await SwitchCoordinator(store).cancel()
                state.pending = ""
                state.publish(.cancelled)
            } catch { state.publish(.failed) }
        }
        state.publish()
        if fetch {
            if auto { state.refreshIfStale(grace: AccountState.autoRefreshGrace) }
            else { state.refresh() }
        }
        if action == "refresh" && !auto, let book = try? await LedgerFeed().load(root: root) {
            let message = await Task.detached(priority: .utility) { TokenState.menuMessage(book) }.value
            output.send(message)
        }
        if fetch { await state.finish() }
        await output.finish()
    }
}
