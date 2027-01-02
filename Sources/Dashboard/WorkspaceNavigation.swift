import AppKit
import Instrument
import WorkbenchCore

extension Workspace {
    func startOnboarding(replay: Bool) {
        guard replay || !config.value.onboardingDismissed else { return }
        tour.replay()
    }

    private func settingsStep(_ name: String) -> Int? {
        switch name.lowercased() {
        case "runtime": 1
        case "agents", "collaboration": 2
        case "stages", "workflow": 3
        case "workspaces", "workspace", "projects", "routing", "sidebar": 4
        case "protocol", "cli", "skills", "health": 5
        default: Int(name).flatMap { (1...5).contains($0) ? $0 : nil }
        }
    }

    func navigate(_ target: Page, id: String = "") {
        if target == .settings && id.lowercased() == "section:monitor" {
            navigate(.board, id: "environments")
            return
        }
        delivery.cancelFinish()
        if commands.visible { commands.close() }
        if target != .agent && agent.routing.presented { agent.routing.close() }
        if target != .token && token.filtersOpen { token.filtersOpen = false }
        if target != .accounts { accounts.dismissPrompt() }
        if target != .memory { memory.cancelConfirmation() }
        if target != .pipeline && target != .agent {
            if delivery.launch != nil { delivery.launch = nil }
            if delivery.preview != nil { delivery.dismissPreview() }
        }
        activatePage(target)
        switch target {
        case .agent:
            if delivery.tab == .digest { delivery.tab = .factory }
        case .token: break
        case .accounts:
            if !id.isEmpty, let card = accounts.cards.first(where: { $0.id == id }), accounts.pending.isEmpty {
                accounts.choose(card)
            }
        case .board:
            if id == "environments" { board.tool = .environments }
            if id.hasPrefix("pin:") { board.openPin(String(id.dropFirst(4))) }
        case .pipeline:
            if id == "approval" || id.isEmpty && approvals.items.contains(where: { $0.status.active }) {
                delivery.tab = .timeline
                delivery.project = ""
                delivery.filter = nil
                delivery.compactPage = 0
            }
            else if id == "digest" { delivery.tab = .digest }
            else if id.hasPrefix("digest:") { delivery.openSummary(id) }
            else if id.hasPrefix("work:") { delivery.showTask(String(id.dropFirst(5))) }
            else if id.hasPrefix("conversation:"), let event = Int64(id.dropFirst("conversation:".count)) {
                delivery.openEvent(event)
            }
        case .settings:
            if id.hasPrefix("section:") {
                settingsSection = settingsStep(String(id.dropFirst(8)))
            }
        case .memory: break
        }
    }

    func title(for page: Page) -> String {
        page == .agent ? agentName : page.title
    }

    func badge(for page: Page) -> String {
        if page == .board { return board.badgeText }
        if page == .pipeline {
            let pending = approvals.items.count { $0.status.active }
            return pending > 0 ? "\(pending) 待审批" : String(agent.flight.previousCount ?? delivery.activeCount)
        }
        if page == .memory, let used = memory.used {
            return String(format: "%.1fG", Double(used) / 1_073_741_824)
        }
        return ""
    }

    private var hasModal: Bool {
        accounts.prompting || delivery.finishPrompt != nil || memory.quitting != nil ||
            board.production != nil || board.preview != nil
    }

    func showCommands() {
        if hasModal || tourActive { return }
        agent.panel?.pause()
        if commands.visible { return }
        commands.open()
        commands.connect(to: config.value.runtime.provider(for: .interactive))
    }

    func handle(_ message: Message) {
        if message.action == .open, message.id == "tour" {
            startOnboarding(replay: true)
            return
        }
        if tourActive, message.action == .account || message.action == .assistant ||
            (message.action == .open && message.page != nil && message.id != "home") {
            tour.dismiss(permanent: false)
        }
        switch message.action {
        case .routerSync: agent.routing.update()
        case .snapShot:
            guard !tourActive else { return }
            agent.captureWindow(message.window, onPage: agentPageVisible && NSApp.isActive)
        case .voicePrepare, .voiceToggle, .voiceStart, .voiceStop, .voiceCancel:
            // Let the user finish an existing recording, but never start one behind the guide.
            guard !tourActive || agent.stage == .listening else { return }
            agent.handle(message.action, onPage: agentPageVisible && NSApp.isActive)
        case .keyEnabled, .keyDisabled:
            agent.recorder.available = message.action == .keyEnabled
        case .assistant: showCommands()
        case .open:
            if message.id == "home" {
                if !tourActive { navigate(homePage) }
            } else if let target = message.page {
                if target == .token { overviewTab = 0 }
                navigate(target, id: message.id)
            }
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
        if tourActive { return tour.shortcut(event) }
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
        if page == .agent, agentNameDraft == nil, !agent.floating, !agent.routing.presented, !commands.visible {
            if delivery.preview != nil, delivery.shortcut(event) { return true }
            if coordinator.shortcut(event) { return true }
            if agent.stage == .listening {
                if event.keyCode == 53 { agent.interrupt(); return true }
                if event.keyCode == 49 || event.keyCode == 36 || event.keyCode == 76 { agent.stopListening(); return true }
                if let text = event.characters, !text.isEmpty, text.rangeOfCharacter(from: .controlCharacters) == nil,
                   !event.modifierFlags.contains(.command), !event.modifierFlags.contains(.function) {
                    agent.interrupt()
                    coordinator.draft += text
                    coordinator.focusEditor()
                    return true
                }
            }
            if event.keyCode == 53, delivery.launch != nil || delivery.selected != nil, delivery.shortcut(event) {
                return true
            }
        }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == .command {
            let key = event.charactersIgnoringModifiers ?? ""
            if key == "\\" { sidebarCollapsed.toggle(); return true }
            if key == "k" { showCommands(); return true }
            if key == "," { navigate(.settings); return true }
            if let number = Int(key), sidebarPages.indices.contains(number - 1) {
                navigate(sidebarPages[number - 1])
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
            guard flags.isEmpty, board.mode == .review, !board.inputBlocked, board.visible,
                  !(event.window?.firstResponder is NSText) else { return false }
            if event.charactersIgnoringModifiers?.lowercased() == "g", !board.cards.isEmpty {
                board.changeLayout()
                return true
            }
            guard board.layout == .carousel, event.keyCode == 123 || event.keyCode == 124 else { return false }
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
