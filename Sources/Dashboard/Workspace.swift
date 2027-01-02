import SwiftUI
import Instrument
import WorkbenchCore

@Observable @MainActor final class Workspace {
    let sample: Bool
    let config: ConfigState
    let tour = TourState()
    var settingsSection: Int?
    let token: TokenState
    let efficiency = EfficiencyState()
    var overviewTab = 0 {
        didSet {
            guard overviewTab != oldValue else { return }
            token.filtersOpen = false
            updateActivity()
        }
    }
    let accounts: AccountState
    let board: BoardState
    let delivery: DeliveryState
    let memory: MemoryState
    let approvals: ApprovalCenter
    let phone: RemoteApprovalServer
    let commands: CommandState
    let agent: AgentState
    let coordinator: CoordinatorState
    private(set) var page = Page.token
    private let preferences: UserDefaults?
    private static let sidebarKey = "sidebarCollapsed"
    private static let agentNameKey = "agentDisplayName"
    var agentName: String { config.value.agentDisplayName ?? Page.agent.title }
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
    var tourActive: Bool { tour.active }
    var visiblePrimaryPages: [Page] { config.value.sidebar.compactMap(Page.fromConfigID) }
    var sidebarPages: [Page] { visiblePrimaryPages.filter { $0 != .pipeline } }
    var homePage: Page {
        if config.value.home == "settings" { return .settings }
        let visible = sidebarPages
        return visible.first { $0.configID == config.value.home } ?? visible.first ?? .settings
    }

    init(profile: URL?, root: URL?, now: Date = Date(), preferences: UserDefaults? = nil,
         actions: ConversationActions? = nil, autoOnboarding: Bool = false) {
        sample = root == nil
        self.preferences = root == nil ? nil : preferences
        config = ConfigState(profile: profile, root: root)
        if config.store != nil, let name = self.preferences?.string(forKey: Self.agentNameKey),
           config.save({ if $0.agentDisplayName == nil { $0.agentDisplayName = name } }) {
            self.preferences?.removeObject(forKey: Self.agentNameKey)
        }
        if let root, root.path == LedgerPulse.root.path { WorkbenchConfig.present(config.value) }
        sidebarCollapsed = self.preferences?.bool(forKey: Self.sidebarKey) ?? false
        token = TokenState(root: root, profile: profile, usage: config.value.usage, preferences: preferences)
        let codex = profile?.appending(path: ".codex")
        let store = root.flatMap { directory in
            codex.map { AccountStore(codexHome: $0, vault: directory.appending(path: "Accounts")) }
        }
        accounts = AccountState(store: store, online: codex?.appending(path: "auth.json"), now: now, preferences: preferences)
        approvals = ApprovalCenter(profile: profile, root: root)
        phone = RemoteApprovalServer(approvals, profile: root == nil ? nil : profile)
        commands = CommandState(center: approvals)
        agent = AgentState(profile: profile, root: root, client: commands.client, preferences: self.preferences)
        coordinator = CoordinatorState(profile: profile, root: root, bridge: commands.client, preferences: self.preferences)
        board = BoardState(root: root, profile: profile, now: now)
        delivery = DeliveryState(root: root, profile: profile, now: now,
                                 actions: actions ?? (profile == nil ? Scenes.inertConversations : .init()))
        memory = MemoryState(live: profile != nil, root: root)
        agent.flight.activeCount = { [weak delivery] in delivery?.activeCount }
        agent.flight.refresh = { [weak delivery] in delivery?.invalidate() }
        board.workspace = self
        agent.workspace = self
        coordinator.workspace = self
        coordinator.configure(config.value)
        tour.workspace = self
        commands.connect(to: config.value.runtime.provider(for: .interactive))
        if autoOnboarding || config.store != nil { page = homePage }
        config.onChange = { [weak self] previous, next in self?.applyConfiguration(previous, next) }
        if autoOnboarding { startOnboarding(replay: false) }
    }

    private func applyConfiguration(_ previous: WorkbenchConfig, _ next: WorkbenchConfig) {
        if previous.sidebar != next.sidebar { applyVisibility() }
        token.usage = next.usage
        efficiency.changed(from: previous, to: next, in: self)
        delivery.configure(next)
        board.configure(next)
        agent.configure(next)
        coordinator.configure(next)
        commands.connect(to: next.runtime.provider(for: .interactive))
    }

    private func applyVisibility() {
        guard !tourActive, page != .settings, page != .pipeline, !sidebarPages.contains(page) else { return }
        navigate(sidebarPages.first ?? .settings)
    }

    func restoreAfterTour() {
        applyVisibility()
        updateActivity()
    }

    func start() async {
        guard !sample, !running else { return }
        running = true
        config.start()
        approvals.start()
        delivery.start()
        coordinator.start()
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
            coordinator.scheduleMaintenance()
            DispatchQueue.global(qos: .utility).async { _ = malloc_zone_pressure_relief(nil, 0) }
        }
    }

    private func updateActivity() {
        let shown = delivery.windowVisible
        let showAgent = shown && page == .agent
        if agentPageVisible != showAgent { agentPageVisible = showAgent }
        let showDelivery = shown && (page == .pipeline || page == .agent)
        if delivery.visible != showDelivery { delivery.visible = showDelivery }
        coordinator.setVisible(showAgent)
        board.setVisible(shown && page == .board && !tourActive)
        config.setActive(shown && (page == .settings || tourActive))
        guard running else { return }
        token.setVisible(shown && page == .token && overviewTab == 0)
        efficiency.setVisible(shown && page == .token && overviewTab == 1, in: self)
        if !shown { efficiency.cancel() }
        memory.active = shown && page == .memory
        if memory.active {
            if Date().timeIntervalSince(memory.snapshot?.system.generatedAt ?? .distantPast) >= 3 { memory.sample() }
        } else if shown { memory.readBadge() }
        delivery.display(shown ? (showDelivery ? .page : .sidebar) : .hidden)
        if shown { board.refreshBadgeIfNeeded() }
        if showDelivery { delivery.now = Date(); lastPipelineTick = delivery.now }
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
        if (page == .pipeline || page == .agent) && now.timeIntervalSince(lastPipelineTick) >= 30 {
            lastPipelineTick = now
            delivery.now = now
        }
        if page == .board {
            if board.snapshot.workerExited { board.reload() }
            board.refreshSchedule(ifChanged: true)
            await board.checkPendingReceipts()
        }
        if page == .memory { memory.sample() }
        else { memory.readBadge() }
        if page == .accounts || !accounts.pending.isEmpty || now.timeIntervalSince(lastCheck) >= 15 {
            lastCheck = now
            await accounts.tick(now, showCountdown: page == .accounts, autoRefresh: true)
        }
    }

    func stop() {
        running = false
        config.stop()
        phone.stop()
        approvals.stop()
        clock?.cancel()
        accountRead?.cancel()
        token.setVisible(false)
        efficiency.setVisible(false, in: self)
        efficiency.cancel()
        memory.active = false
        board.stop()
        delivery.stop()
        accounts.cancelLogin()
        accounts.stopRefreshing()
        coordinator.stop()
        agent.stop()
        commands.close()
    }

    func finish() async {
        await commands.client?.shutdown()
        await coordinator.finish()
        await clock?.value
        await accountRead?.value
        await accounts.finish()
        await efficiency.finish()
    }

    func activatePage(_ target: Page) {
        guard page != target else { return }
        if page == .board {
            board.closePanels()
            if delivery.launch != nil { delivery.launch = nil }
        }
        if page == .agent, !agent.floating {
            agent.recorder.cancel()
            if agent.expanded { agent.expanded = false }
            if agent.presetMenuOpen { agent.presetMenuOpen = false }
            if agent.stage == .listening { agent.interrupt() }
        }
        page = target
        updateActivity()
    }

    func saveAgentName() {
        guard let draft = agentNameDraft else { return }
        agentNameDraft = nil
        let name = String(draft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        let title = name.isEmpty ? Page.agent.title : name
        guard title != agentName else { return }
        config.save { $0.agentDisplayName = title == Page.agent.title ? nil : title }
    }
}
