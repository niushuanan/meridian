import SwiftUI
import Instrument
import WorkbenchCore

enum DeliveryTab: Int, CaseIterable, Sendable {
    case factory, timeline, history, digest
    var title: String { ["交付总览", "时间线", "历史交付", "工作总结"][rawValue] }
}

@Observable @MainActor final class DeliveryState {
    let actions: ConversationActions
    let spriteClock = WorkSpriteClock()
    private let ledger: FactoryLedger?
    let profile: URL?
    var workflow = WorkflowConfig()
    var agents = [AgentProfile]()
    var projects = [ProjectRule]()
    @ObservationIgnored var skillCheck: Task<Void, Never>?
    @ObservationIgnored var skillsDirty = true
    @ObservationIgnored private var subscriptions = [NSObjectProtocol]()
    @ObservationIgnored private var request: Task<Void, Never>?
    @ObservationIgnored var opening: Task<Void, Never>?
    @ObservationIgnored var revealForFeedback: (() -> Void)?
    enum Scope { case hidden, sidebar, page }
    @ObservationIgnored var scope = Scope.page
    @ObservationIgnored private var snapshotDirty = true
    @ObservationIgnored private var summaryDirty = true
    @ObservationIgnored private var requestedTask: String?
    private var summary: [WorkEvent]?
    private var snapshot = FactorySnapshot(rules: [])
    var data: FactorySnapshot {
        get { snapshot }
        set {
            let oldValue = snapshot
            // A ledger read can finish after the settings window has changed the workflow.
            snapshot = newValue.regrouped(by: projects, terminal: workflow.terminal)
            if visible && windowVisible { spriteClock.record(oldValue.tasks, data.tasks) }
            summary = nil
            snapshotDirty = false
            summaryDirty = false
            if !project.isEmpty && !data.projects.contains(project) { project = projectName(project) }
            if offset < minimumSummaryOffset { offset = minimumSummaryOffset }
            if let id = finishPrompt?.id { finishPrompt = activeTask(id) }
            if tab == .factory, layout == 0, !data.tasks.isEmpty {
                let wasActive = oldValue.items(project: project).contains { $0.state != .done }
                let active = items.contains { $0.state != .done }
                if (oldValue.tasks.isEmpty && stageFocusID == nil) || (filter == nil && wasActive != active) {
                    stageFocusID = filteredStageID
                } else { reconcileFocus() }
            }
        }
    }
    var installed = [WorkClient]()
    var now: Date
    var tab = DeliveryTab.factory {
        didSet {
            requestedTask = nil
            if tab != oldValue { resetQueue() }
        }
    }
    private var selectedProject = ""
    var project: String {
        get { selectedProject }
        set {
            let old = selectedProject
            selectedProject = newValue
            if old.isEmpty != newValue.isEmpty || !WorkProject(old, rules: projects).matches(newValue) { resetQueue() }
        }
    }

    // A display-name edit must not acknowledge an unread ledger notification or close the inspector.
    func relabel(_ renamed: FactorySnapshot) {
        if !project.isEmpty, let id = inspected?.id ?? items.first?.id,
           let task = renamed.tasks.first(where: { $0.id == id }) { selectedProject = task.project }
        snapshot = renamed
        if let preview, let task = inspected ?? renamed.tasks.first(where: { $0.id == preview.item.id }) {
            preview.refresh(task)
        }
    }
    var filter: WorkState?
    var selected: String? {
        didSet { if selected != nil { requestedTask = nil } }
    }
    var preview: MediaPreview?
    private(set) var finishPrompt: WorkItem?
    private(set) var finishing = false
    var windowVisible = true {
        didSet { if !windowVisible { preview?.player.suspend() } }
    }
    var compactPage = 0
    var feedRange = 1
    var layout = 0 {
        didSet { if layout != oldValue { stageFocusID = filteredStageID } }
    }
    var stageFocusID: String?
    @ObservationIgnored var fixedStageAnchor: UnitPoint?
    @ObservationIgnored var firstVisibleStageID: String?
    var query = ""
    var period = DigestWindow.supportedHours.count
    var offset = 0
    var notice = ""
    var launch: LaunchFeedback?
    var loading = false
    var visible = false

    init(root: URL?, profile: URL?, now: Date, actions: ConversationActions) {
        self.now = now
        self.actions = actions
        self.ledger = root.map(FactoryLedger.init)
        self.profile = profile
        if let root {
            let config = ConfigFile(root: root).value
            agents = config.agents
            workflow = config.workflow
            projects = config.projects
        }
    }

    var activeCount: Int { summary?.count ?? data.tasks.count { $0.state != .done } }
    var activeEntries: [WorkEvent] { summary ?? data.tasks.compactMap { $0.state == .done ? nil : $0.latest } }
    var items: [WorkItem] { data.items(project: project) }
    var completedToday: [WorkItem] {
        let day = DigestWindow(.day, now: now)
        return items.filter { $0.state == .done && day.includes($0.latest.date) }
    }
    var queue: [WorkItem] {
        if filter == .done { return completedToday }
        if let filter { return items.filter { $0.state == filter } }
        return items.filter { $0.state != .done }
    }
    var overviewItems: [WorkItem] {
        guard layout == 0 && filter == nil else { return queue }
        let day = DigestWindow(.day, now: now)
        return items.filter { $0.state != .done || day.includes($0.latest.date) }
    }
    var decision: WorkItem? { items.first { $0.state == .needsYou } }
    var inspected: WorkItem? {
        guard let selected, let item = data.tasks.first(where: { $0.id == selected }) else { return nil }
        return tab == .digest ? item.summary(summaryWindow, project: project) : item
    }
    var history: [WorkItem] {
        let filter = WorkProject(query, rules: projects)
        return items.filter { item in
            item.state == .done && (query.isEmpty ||
                [item.title, item.project, item.deliverable, item.latest.note, item.latest.mr, item.latest.branch]
                    .contains { $0.localizedCaseInsensitiveContains(query) } || filter.matches(item.project))
        }
    }
    var feedWindow: DigestWindow {
        feedRange == 2 ? .init(.day, now: now) : .rolling(hours: feedRange == 0 ? 1 : 3, now: now)
    }
    var elapsedThrough: Date { tab == .digest ? min(now, summaryWindow.end) : now }
    var minimumSummaryOffset: Int {
        let hours = DigestWindow.supportedHours
        guard period >= hours.count else { return 0 }
        let granularity = DigestGranularity.allCases[period - hours.count]
        return DigestWindow.minimumOffset(granularity, now: now, earliest: data.earliestDate)
    }
    var summaryWindow: DigestWindow {
        let hours = DigestWindow.supportedHours
        if period < hours.count { return .rolling(hours: hours[period], now: now) }
        let clamped = max(minimumSummaryOffset, min(0, offset))
        return .init(DigestGranularity.allCases[period - hours.count], now: now, offset: clamped)
    }
    var canRetreatSummary: Bool { summaryWindow.canRetreat(earliest: data.earliestDate) }
    func retreatSummary() {
        guard canRetreatSummary else { return }
        offset = max(minimumSummaryOffset, offset - 1)
    }
    func advanceSummary() {
        guard summaryWindow.canAdvance else { return }
        offset = min(0, offset + 1)
    }

    func start() {
        guard let ledger else { return }
        subscriptions = [ledger.observe { [weak self] in self?.invalidate() },
                         ledger.observe(FactoryLedger.skillsChanged) { [weak self] in self?.invalidateSkills() }]
    }

    func invalidate() {
        snapshotDirty = true
        summaryDirty = true
        display(scope)
    }

    // Outside the pipeline, the badge and command palette need only the latest active events.
    func display(_ target: Scope) {
        if scope != target {
            request?.cancel()
            if loading { loading = false }
            scope = target
        }
        if target == .page {
            checkSkills()
            if snapshotDirty { reload() }
        } else if target == .sidebar {
            requestedTask = nil
            guard summaryDirty, let ledger else { return }
            request?.cancel()
            request = Task {
                guard !Task.isCancelled else { return }
                do {
                    let rows = try await Task.detached(priority: .utility) { try ledger.active() }.value
                    guard !Task.isCancelled else { return }
                    summary = rows
                    summaryDirty = false
                } catch {
                    if !Task.isCancelled { notice = "打卡记录读取失败，请检查本机 Factory 目录后刷新。" }
                }
            }
        }
    }

    func stop() {
        dismissPreview()
        opening?.cancel()
        skillCheck?.cancel()
        skillCheck = nil
        request?.cancel()
        for token in subscriptions { DistributedNotificationCenter.default().removeObserver(token) }
        subscriptions = []
    }

    private func load() async {
        guard let ledger, !Task.isCancelled else { return }
        do {
            let previous = data
            let snapshot = try await Task.detached(priority: .userInitiated) {
                try previous.refreshed(from: ledger)
            }.value
            guard !Task.isCancelled else { return }
            // A digest can show a working step from a task completed on a later day.
            func justFinished(_ id: String) -> Bool {
                activeTask(id) != nil && snapshot.tasks.contains { $0.id == id && $0.state == .done }
            }
            if let selected, tab == .factory || tab == .timeline, justFinished(selected) { self.selected = nil }
            if let preview {
                if justFinished(preview.item.id) {
                    dismissPreview()
                } else if tab != .digest, let task = snapshot.tasks.first(where: { $0.id == preview.item.id }),
                          task.events.last?.id != preview.item.events.last?.id || task.project != preview.item.project {
                    preview.refresh(task)
                }
            }
            now = Date()
            data = snapshot
            if let id = requestedTask { requestedTask = nil; showTask(id) }
            notice = ""
        } catch {
            guard !Task.isCancelled else { return }
            notice = "打卡记录读取失败，请检查本机 Factory 目录后刷新。"
        }
        loading = false
    }

    @discardableResult func reload() -> Task<Void, Never> {
        if scope == .page { checkSkills() }
        snapshotDirty = true
        request?.cancel()
        loading = ledger != nil
        let next = Task { await load() }
        request = next
        return next
    }

    func showTask(_ id: String) {
        dismissPreview()
        if snapshotDirty, ledger != nil { requestedTask = id; return }
        if let task = data.tasks.first(where: { $0.id == id }) {
            if !project.isEmpty && !WorkProject(project, rules: projects).matches(task.project) { project = "" }
            tab = task.state == .done ? .history : .factory
            filter = nil
            compactPage = 0
            if tab == .factory && layout == 0 {
                stageFocusID = task.latest.stage.rawValue
            }
            selected = id
        }
    }

    private func activeTask(_ id: String) -> WorkItem? {
        data.tasks.first { $0.id == id && $0.state != .done }
    }

    func canFinish(_ item: WorkItem) -> Bool {
        workflow.definition(item.latest.stage) != nil && item.state != .done && (tab != .digest || activeTask(item.id) != nil)
    }

    func requestFinish(_ item: WorkItem) {
        guard ledger != nil, canFinish(item), !finishing else { return }
        finishPrompt = activeTask(item.id)
    }

    func cancelFinish() {
        if finishPrompt != nil && !finishing { finishPrompt = nil }
    }

    func confirmFinish() {
        guard let ledger, let item = finishPrompt, !finishing else { return }
        finishing = true
        Task {
            defer { finishing = false; finishPrompt = nil }
            do {
                try await ledger.finish(item.id)
                if preview?.item.id == item.id { dismissPreview() }
                if selected == item.id { selected = nil }
                launch = LaunchFeedback(completing: item)
            } catch {
                launch = LaunchFeedback(completing: item, failure: error.localizedDescription)
            }
        }
    }
}
