import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

@Observable @MainActor final class Workspace {
    let sample: Bool
    let token: TokenState
    let accounts: AccountState
    let board: BoardState
    let delivery: DeliveryState
    let memory: MemoryState
    let commands: CommandState
    let agent: AgentState
    private(set) var page = Page.token
    private let preferences: UserDefaults?
    private static let sidebarKey = "sidebarCollapsed"
    private static let agentNameKey = "agentDisplayName"
    private(set) var agentName: String
    var agentNameDraft: String?
    var sidebarCollapsed: Bool {
        didSet { preferences?.set(sidebarCollapsed, forKey: Self.sidebarKey) }
    }
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var accountRead: Task<Void, Never>?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var lastCheck = Date.distantPast
    @ObservationIgnored private var lastPipelineTick = Date.distantPast
    // The mounted sprite only needs enter/leave events, even when other pages switch rapidly.
    private(set) var agentPageVisible = false

    init(profile: URL?, root: URL?, now: Date = Date(), preferences: UserDefaults? = nil,
         actions: ConversationActions? = nil) {
        sample = root == nil
        self.preferences = root == nil ? nil : preferences
        agentName = self.preferences?.string(forKey: Self.agentNameKey) ?? Page.agent.title
        sidebarCollapsed = self.preferences?.bool(forKey: Self.sidebarKey) ?? false
        token = TokenState(root: root, preferences: preferences)
        let codex = profile?.appending(path: ".codex")
        let store = root.flatMap { directory in
            codex.map { AccountStore(codexHome: $0, vault: directory.appending(path: "Accounts")) }
        }
        accounts = AccountState(store: store, online: codex?.appending(path: "auth.json"), now: now, preferences: preferences)
        commands = CommandState(profile: profile)
        agent = AgentState(profile: profile, root: root, client: commands.client, preferences: self.preferences)
        board = BoardState(root: root, profile: profile, now: now)
        delivery = DeliveryState(root: root, profile: profile, now: now,
                                 actions: actions ?? (profile == nil ? Scenes.inertConversations : .init()))
        memory = MemoryState(live: profile != nil)
        agent.flight.activeCount = { [weak delivery] in delivery?.activeCount }
        agent.flight.refresh = { [weak delivery] in delivery?.invalidate() }
    }

    func start() async {
        guard !sample, !running else { return }
        running = true
        delivery.start()
        if !delivery.windowVisible { accounts.pending = await accounts.coordinator?.pending ?? "" }
        accounts.reservationChanged = { [weak self] in self?.scheduleClock() }
        updateActivity()
        if delivery.windowVisible { readAccounts() }
    }

    func readAccounts() {
        guard running, delivery.windowVisible, accountRead == nil else { return }
        accountRead = Task {
            defer { accountRead = nil }
            guard delivery.windowVisible, !Task.isCancelled else { return }
            accounts.now = Date()
            await accounts.load()
            lastCheck = Date()
            accounts.refreshIfStale(at: lastCheck)
        }
    }

    func setWindowVisible(_ visible: Bool) {
        guard delivery.windowVisible != visible else { return }
        delivery.windowVisible = visible
        updateActivity()
        guard running else { return }
        if visible {
            readAccounts()
        } else {
            DispatchQueue.global(qos: .utility).async { _ = malloc_zone_pressure_relief(nil, 0) }
        }
    }

    private func updateActivity() {
        let shown = delivery.windowVisible
        let showAgent = shown && page == .agent
        if agentPageVisible != showAgent { agentPageVisible = showAgent }
        let pipeline = shown && page == .pipeline
        if delivery.visible != pipeline { delivery.visible = pipeline }
        board.setVisible(shown && page == .board)
        guard running else { return }
        token.setVisible(shown && page == .token)
        memory.active = shown && page == .memory
        if memory.active {
            if Date().timeIntervalSince(memory.snapshot?.system.generatedAt ?? .distantPast) >= 3 { memory.sample() }
        } else if shown { memory.readBadge() }
        delivery.display(shown ? (pipeline ? .page : .sidebar) : .hidden)
        if shown { board.refreshBadgeIfNeeded() }
        if pipeline { delivery.now = Date(); lastPipelineTick = delivery.now }
        if shown && page == .accounts { accounts.now = Date() }
        scheduleClock()
    }

    // A hidden window has no timer unless a scheduled switch still needs to run.
    private func scheduleClock() {
        clock?.cancel()
        guard running, delivery.windowVisible || !accounts.pending.isEmpty else { clock = nil; return }
        let seconds: Int
        if !delivery.windowVisible { seconds = 6 }
        else if page == .memory { seconds = 3 }
        else if page == .accounts || !accounts.pending.isEmpty { seconds = 2 }
        else { seconds = 15 }
        clock = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                guard let self else { return }
                await tick()
            }
        }
    }

    private func tick() async {
        guard delivery.windowVisible else {
            if !accounts.pending.isEmpty { await accounts.resume() }
            return
        }
        let now = Date()
        if page == .pipeline && now.timeIntervalSince(lastPipelineTick) >= 30 {
            lastPipelineTick = now
            delivery.now = now
        }
        if page == .board { board.refreshSchedule(ifChanged: true) }
        if page == .memory { memory.sample() }
        else { memory.readBadge() }
        if page == .accounts || !accounts.pending.isEmpty || now.timeIntervalSince(lastCheck) >= 15 {
            lastCheck = now
            await accounts.tick(now, showCountdown: page == .accounts, autoRefresh: true)
        }
    }

    func stop() {
        running = false
        clock?.cancel()
        accountRead?.cancel()
        token.setVisible(false)
        memory.active = false
        board.stop()
        delivery.stop()
        accounts.cancelLogin()
        accounts.stopRefreshing()
        agent.stop()
        commands.close()
    }

    func finish() async {
        await commands.client?.shutdown()
        await clock?.value
        await accountRead?.value
        await accounts.finish()
    }

    func navigate(_ target: Page, id: String = "") {
        delivery.cancelFinish()
        if commands.visible { commands.close() }
        if target != .agent && agent.routing.presented { agent.routing.close() }
        if target != .token && token.filtersOpen { token.filtersOpen = false }
        if target != .accounts { accounts.dismissPrompt() }
        if target != .memory { memory.cancelConfirmation() }
        if target != .pipeline {
            if delivery.launch != nil { delivery.launch = nil }
            if delivery.preview != nil { delivery.dismissPreview() }
        }
        if page != target {
            if page == .board {
                board.closePanels()
                delivery.launch = nil
            }
            if page == .agent, !agent.floating {
                agent.recorder.cancel()
                agent.expanded = false
                agent.presetMenuOpen = false
                if agent.stage == .listening { agent.interrupt() }
            }
            page = target
            updateActivity()
        }
        switch target {
        case .agent, .token: break
        case .accounts:
            if !id.isEmpty, let card = accounts.cards.first(where: { $0.id == id }), accounts.pending.isEmpty {
                accounts.choose(card)
            }
        case .board:
            if id.hasPrefix("pin:") { board.openPin(String(id.dropFirst(4))) }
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

    func title(for page: Page) -> String {
        page == .agent ? agentName : page.title
    }

    func saveAgentName() {
        guard let draft = agentNameDraft else { return }
        agentNameDraft = nil
        let name = String(draft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        let title = name.isEmpty ? Page.agent.title : name
        guard title != agentName else { return }
        agentName = title
        if title == Page.agent.title { preferences?.removeObject(forKey: Self.agentNameKey) }
        else { preferences?.set(title, forKey: Self.agentNameKey) }
    }

    func badge(for page: Page) -> String {
        if page == .board { return board.badgeText }
        if page == .pipeline { return String(agent.flight.previousCount ?? delivery.activeCount) }
        if page == .memory, let used = memory.used {
            return String(format: "%.1fG", Double(used) / 1_073_741_824)
        }
        return ""
    }

    private var hasModal: Bool {
        accounts.prompting || delivery.finishPrompt != nil || memory.quitting != nil || board.production != nil || board.preview != nil
    }

    func showCommands() {
        if hasModal { return }
        agent.panel?.pause()
        if commands.visible { return }
        commands.open()
    }

    func handle(_ message: Message) {
        switch message.action {
        case .routerSync: agent.routing.update()
        case .voicePrepare, .voiceToggle, .voiceStart, .voiceStop, .voiceCancel:
            agent.handle(message.action, onPage: agentPageVisible)
        case .keyEnabled, .keyDisabled:
            agent.recorder.available = message.action == .keyEnabled
        case .assistant: showCommands()
        case .open: if let target = message.page { navigate(target, id: message.id) }
        case .account: navigate(.accounts, id: message.id)
        case .batch: token.batch()
        case .refresh:
            if message.page == .accounts && message.id == "auto" {
                guard !accounts.refreshing else { return }
                Task {
                    await accounts.load()
                    accounts.refreshIfStale(at: Date(), grace: AccountState.autoRefreshGrace)
                }
                return
            }
            token.refreshMenu(automatic: message.page == .token)
            if message.page == .token { return }
            delivery.invalidate()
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
        if page == .board, board.production != nil || board.preview != nil {
            if event.keyCode == 53 { return board.escape() }
            return event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "k"
        }
        if delivery.finishPrompt != nil {
            if event.keyCode == 53 { delivery.cancelFinish(); return true }
            return event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "k"
        }
        if accounts.prompting {
            if event.keyCode == 53 {
                if (event.window?.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
                if !accounts.working { accounts.dismissPrompt() }
                return true
            }
            return event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "k"
        }
        if memory.quitting != nil {
            if event.keyCode == 53 { memory.cancelConfirmation(); return true }
            return event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "k"
        }
        if page == .agent, agentNameDraft == nil, agent.routing.presented, !commands.visible {
            if event.keyCode == 53 {
                if (event.window?.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
                if agent.routing.editing != nil { agent.routing.finishAlias(save: false) }
                else { agent.routing.close() }
                return true
            }
            if !event.modifierFlags.contains(.command) { return false }
        }
        if page == .agent, agentNameDraft == nil, !agent.floating, !agent.routing.presented,
           !commands.visible, agent.shortcut(event) { return true }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == .command {
            let key = event.charactersIgnoringModifiers ?? ""
            if key == "\\" { sidebarCollapsed.toggle(); return true }
            if key == "k" { showCommands(); return true }
            if let number = Int(key), Page.allCases.indices.contains(number - 1) {
                navigate(Page.allCases[number - 1])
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
        if event.keyCode == 53, page == .token, token.filtersOpen { token.filtersOpen = false; return true }
        if page == .board {
            if event.keyCode == 53 { return board.escape() }
            guard flags.isEmpty, board.mode == .carousel, !board.inputBlocked, board.visible,
                  !(event.window?.firstResponder is NSText), event.keyCode == 123 || event.keyCode == 124 else { return false }
            board.step(event.keyCode == 123 ? -1 : 1)
            return true
        }
        if page == .pipeline {
            let typing = event.window?.firstResponder is NSTextView
            if delivery.preview != nil || !typing || event.keyCode == 53 { return delivery.shortcut(event) }
        }
        return false
    }
}
