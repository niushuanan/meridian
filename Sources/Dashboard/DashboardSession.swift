import AppKit
import Observation
import Instrument
import WorkbenchCore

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
        #if !RELEASE_BUNDLE
        if let i = args.firstIndex(of: "--capture-qa") {
            try require(args.indices.contains(i + 1), "请指定截图目录")
            Self.prepareSample()
            try await Capture.run(URL(fileURLWithPath: args[i + 1], isDirectory: true))
            exit(0)
        }
        #endif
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
        let model = Self.makeWorkspace(arguments: args)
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
            finishWhenIdle(model)
        }
    }

    private func finishWhenIdle(_ model: Workspace) {
        guard controller == nil, !exiting else { return }
        if model.agent.panel != nil {
            model.agent.idle = { [weak self, weak model] in
                if let model { self?.finishWhenIdle(model) }
            }
            return
        }
        let held = withObservationTracking {
            model.phone.enabled || model.commands.busy
        } onChange: { [weak self, weak model] in
            Task { @MainActor in
                if let model { self?.finishWhenIdle(model) }
            }
        }
        if !held { finish(model) }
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
            finishWhenIdle(model)
        }
        if channel != nil {
            controller.requestQuit = { [weak self] in self?.channel?.send(Message(.quit)) }
        }
        return controller
    }

    private func receive(_ message: Message?, model: Workspace) {
        guard let message, message.action != .close else {
            if message != nil { controller?.window.performClose(nil) }
            finish(model)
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
        if controller == nil, message.action == .open, message.id == "home", model.config.store != nil {
            model.startOnboarding(replay: false)
        }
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
