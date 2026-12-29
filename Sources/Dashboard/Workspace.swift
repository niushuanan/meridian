import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

@Observable @MainActor final class Workspace {
    let sample: Bool
    let token: TokenState
    let accounts: AccountState
    let delivery: DeliveryState
    let memory: MemoryState
    let commands: CommandState
    private(set) var page = Page.token
    private let preferences: UserDefaults?
    private static let sidebarKey = "sidebarCollapsed"
    var sidebarCollapsed: Bool {
        didSet { preferences?.set(sidebarCollapsed, forKey: Self.sidebarKey) }
    }
    private var clock: Task<Void, Never>?

    init(profile: URL?, root: URL?, now: Date = Date(), preferences: UserDefaults? = nil) {
        sample = root == nil
        self.preferences = root == nil ? nil : preferences
        sidebarCollapsed = self.preferences?.bool(forKey: Self.sidebarKey) ?? false
        token = TokenState(root: root, preferences: preferences)
        let codex = profile?.appending(path: ".codex")
        let store = root.flatMap { directory in
            codex.map { AccountStore(codexHome: $0, vault: directory.appending(path: "Accounts")) }
        }
        accounts = AccountState(store: store, online: codex?.appending(path: "auth.json"), now: now, preferences: preferences)
        commands = CommandState(profile: profile)
        delivery = DeliveryState(root: root, profile: profile, now: now,
                                 actions: profile == nil ? Scenes.inertConversations : .init())
        memory = MemoryState(live: profile != nil)
    }

    func prepare() async {
        guard !sample else { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [token] in await token.load() }
            group.addTask { [accounts] in await accounts.load() }
            group.addTask { [memory] in await memory.load() }
            group.addTask { [delivery] in await delivery.reload().value }
        }
    }

    func start() async {
        guard !sample else { return }
        delivery.start()
        await prepare()
        clock = Task { [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self else { return }
                ticks += 1
                if ticks.isMultiple(of: page == .accounts || !accounts.pending.isEmpty ? 2 : 15) { await accounts.tick(Date()) }
                if page == .pipeline && ticks.isMultiple(of: 30) { delivery.now = Date() }
                if page == .memory && ticks.isMultiple(of: 3) { memory.sample() }
                if ticks.isMultiple(of: 60) { token.refresh() }
            }
        }
    }

    func stop() {
        clock?.cancel()
        delivery.stop()
        accounts.cancelLogin()
        accounts.stopRefreshing()
        commands.close()
    }

    func finish() async {
        await commands.client?.shutdown()
        await clock?.value
        await accounts.finish()
    }

    // Visibility work follows the switch. A quick pass through a page never starts I/O.
    func activate(_ target: Page) async {
        guard !sample, clock != nil else { return }
        if target != .pipeline { delivery.visible = false }
        if target == .token { return }
        do { try await Task.sleep(for: .milliseconds(130)) } catch { return }
        guard page == target, !Task.isCancelled else { return }
        switch target {
        case .memory:
            if Date().timeIntervalSince(memory.snapshot?.system.generatedAt ?? .distantPast) >= 3 { memory.sample() }
        case .pipeline: delivery.visible = true; delivery.now = Date()
        case .accounts: await accounts.tick(Date())
        case .token: break
        }
    }

    func navigate(_ target: Page, id: String = "") {
        delivery.cancelFinish()
        if commands.visible { commands.close() }
        if target != .accounts { accounts.dismissPrompt() }
        if target != .memory { memory.cancelConfirmation() }
        if target != .pipeline {
            if delivery.launch != nil { delivery.launch = nil }
            if delivery.preview != nil { delivery.dismissPreview() }
        }
        if page != target { page = target }
        switch target {
        case .token: break
        case .accounts:
            if !id.isEmpty, let card = accounts.cards.first(where: { $0.id == id }), accounts.pending.isEmpty {
                accounts.choose(card)
            }
        case .pipeline:
            if id == "digest" { delivery.tab = .digest }
            else if id.hasPrefix("digest:") { delivery.openSummary(id) }
            else if id.hasPrefix("work:") { delivery.showTask(String(id.dropFirst(5))) }
            else if id.hasPrefix("conversation:"), let event = Int64(id.dropFirst("conversation:".count)) {
                delivery.openEvent(event)
            }
        case .memory: break
        }
    }

    func badge(for page: Page) -> String {
        if page == .pipeline { return String(delivery.activeCount) }
        if page == .memory, let sample = memory.snapshot {
            return String(format: "%.1fG", Double(sample.system.used) / 1_073_741_824)
        }
        return ""
    }

    func showCommands() {
        if commands.visible || accounts.relayRemovePrompt != nil || delivery.finishPrompt != nil { return }
        commands.open()
    }

    func handle(_ message: Message) {
        switch message.action {
        case .assistant: showCommands()
        case .open: if let target = message.page { navigate(target, id: message.id) }
        case .account: navigate(.accounts, id: message.id)
        case .batch: token.refresh()
        case .refresh:
            delivery.reload()
            token.refresh()
            Task {
                await accounts.load()
                if message.page == .accounts { accounts.refresh() }
            }
        case .cancel: accounts.cancel()
        case .check: Task { await accounts.resume() }
        default: break
        }
    }

    func shortcut(_ event: NSEvent) -> Bool {
        if delivery.finishPrompt != nil {
            if event.keyCode == 53 { delivery.cancelFinish(); return true }
            return event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "k"
        }
        if accounts.relayRemovePrompt != nil {
            if event.keyCode == 53, !accounts.working { accounts.dismissPrompt() }
            return event.keyCode == 53
        }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == .command {
            let key = event.charactersIgnoringModifiers ?? ""
            if key == "\\" { sidebarCollapsed.toggle(); return true }
            if key == "k" { showCommands(); return true }
            if let number = Int(key), let page = Page(rawValue: number - 1) {
                navigate(page)
                return true
            }
        }
        guard flags.subtracting([.shift, .capsLock, .numericPad, .function]).isEmpty else { return false }
        if let editor = event.window?.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        if commands.visible {
            switch event.keyCode {
            case 53: commands.escape()
            case 125: commands.move(1, count: choices.count)
            case 126: commands.move(-1, count: choices.count)
            case 36, 76: submit()
            default: return false
            }
            return true
        }
        if event.keyCode == 53 {
            if page == .accounts && accounts.prompting { accounts.dismissPrompt(); return true }
            if page == .memory && memory.quitting != nil { memory.cancelConfirmation(); return true }
        }
        if page == .pipeline {
            let typing = event.window?.firstResponder is NSTextView
            if delivery.preview != nil || !typing || event.keyCode == 53 { return delivery.shortcut(event) }
        }
        return false
    }
}
