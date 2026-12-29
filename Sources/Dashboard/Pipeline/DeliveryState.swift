import SwiftUI
import Instrument
import WorkbenchCore

enum DeliveryTab: Int, CaseIterable, Sendable {
    case timeline, factory, history, digest
    var title: String { ["时间线", "交付总览", "历史交付", "工作总结"][rawValue] }
}

@Observable @MainActor final class DeliveryState {
    let actions: ConversationActions
    private let ledger: FactoryLedger?
    private let skills: SkillInstallation?
    @ObservationIgnored private var subscriptions = [NSObjectProtocol]()
    @ObservationIgnored private var request: Task<Void, Never>?
    @ObservationIgnored var opening: Task<Void, Never>?
    @ObservationIgnored var revealForFeedback: (() -> Void)?
    var data = FactorySnapshot() {
        didSet {
            if !project.isEmpty && !data.projects.contains(project) { project = projectName(project) }
            if let id = finishPrompt?.id { finishPrompt = activeTask(id) }
        }
    }
    var installed = [WorkClient]()
    var now: Date
    var tab = DeliveryTab.timeline {
        didSet { if tab != oldValue { resetQueue() } }
    }
    var project = "" {
        didSet {
            if oldValue.isEmpty != project.isEmpty || !WorkProject(oldValue).matches(project) { resetQueue() }
        }
    }
    var filter: WorkState?
    var selected: String?
    var preview: MediaPreview?
    private(set) var finishPrompt: WorkItem?
    private(set) var finishing = false
    var windowVisible = true {
        didSet { if !windowVisible { preview?.player.suspend() } }
    }
    var compactPage = 0
    var feedRange = 1
    var layout = 0 {
        didSet { if layout != oldValue { stageFocus = filteredStage } }
    }
    var stageFocus: Int?
    @ObservationIgnored var firstVisibleStage = 0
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
        self.skills = profile.map { SkillInstallation(profile: $0, executable: Bundle.main.executableURL!) }
    }

    var activeCount: Int { data.tasks.count { $0.state != .done } }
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
    private var filteredStage: Int? {
        guard tab == .factory, layout == 0 else { return nil }
        let matches = queue
        return WorkStage.allCases.firstIndex { stage in matches.contains { $0.latest.stage == stage } }
    }
    var decision: WorkItem? { items.first { $0.state == .needsYou } }
    var inspected: WorkItem? {
        guard let selected, let item = data.tasks.first(where: { $0.id == selected }) else { return nil }
        return tab == .digest ? item.summary(summaryWindow, project: project) : item
    }
    var history: [WorkItem] {
        let filter = WorkProject(query)
        return items.filter { item in
            item.state == .done && (query.isEmpty ||
                [item.title, item.project, item.deliverable, item.latest.note, item.latest.mr, item.latest.branch]
                    .contains { $0.localizedCaseInsensitiveContains(query) } || filter.matches(item.project))
        }
    }
    var feedWindow: DigestWindow {
        feedRange == 2 ? .init(.day, now: now) : .rolling(hours: feedRange == 0 ? 1 : 3, now: now)
    }
    var summaryWindow: DigestWindow {
        let hours = DigestWindow.supportedHours
        if period < hours.count { return .rolling(hours: hours[period], now: now) }
        return .init(DigestGranularity.allCases[period - hours.count], now: now, offset: offset)
    }

    func start() {
        guard let ledger else { return }
        subscriptions = [ledger.observe { [weak self] in self?.reload() },
                         ledger.observe(FactoryLedger.skillsChanged) { [weak self] in self?.reload() }]
    }

    func stop() {
        dismissPreview()
        opening?.cancel()
        request?.cancel()
        for token in subscriptions { DistributedNotificationCenter.default().removeObserver(token) }
        subscriptions = []
    }

    nonisolated private static func read(_ ledger: FactoryLedger, _ skills: SkillInstallation?, since previous: FactorySnapshot) async throws
        -> (FactorySnapshot, [WorkClient]) {
        let snapshot = try previous.refreshed(from: ledger)
        let ready = [WorkClient.antigravity, .codex].filter { skills?.ready($0) == true }
        return (snapshot, ready)
    }

    private func load() async {
        guard let ledger else { return }
        loading = true
        do {
            let (snapshot, ready) = try await Self.read(ledger, skills, since: data)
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
                          task.latest.id != preview.item.latest.id || task.project != preview.item.project {
                    preview.refresh(task)
                }
            }
            now = Date()
            data = snapshot
            installed = ready
            notice = ""
        } catch {
            guard !Task.isCancelled else { return }
            notice = "打卡记录读取失败，请检查本机 Factory 目录后刷新。"
        }
        loading = false
    }

    @discardableResult func reload() -> Task<Void, Never> {
        request?.cancel()
        let next = Task { await load() }
        request = next
        return next
    }

    func showTask(_ id: String) {
        dismissPreview()
        if let task = data.tasks.first(where: { $0.id == id }) {
            if !project.isEmpty && !WorkProject(project).matches(task.project) { project = "" }
            tab = task.state == .done ? .history : .timeline
            filter = nil
            compactPage = 0
            selected = id
        }
    }

    private func activeTask(_ id: String) -> WorkItem? {
        data.tasks.first { $0.id == id && $0.state != .done }
    }

    func canFinish(_ item: WorkItem) -> Bool {
        item.state != .done && (tab != .digest || activeTask(item.id) != nil)
    }

    func requestFinish(_ item: WorkItem) {
        guard ledger != nil, !finishing else { return }
        finishPrompt = activeTask(item.id)
    }

    func cancelFinish() { if !finishing { finishPrompt = nil } }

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

    private func resetQueue() {
        dismissPreview()
        filter = nil
        selected = nil
        stageFocus = filteredStage
    }

    func focus(_ state: WorkState) {
        if tab != .factory { tab = .timeline; compactPage = 0 }
        selected = nil
        filter = filter == state ? nil : state
        if tab == .factory { stageFocus = filteredStage }
    }

    private func projectName(_ name: String) -> String {
        let value = WorkProject(name)
        return data.projects.first(where: value.matches) ?? value.displayName
    }

    func openSummary(_ id: String) {
        tab = .digest
        let parts = id.split(separator: ":", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 5 else { return }
        project = projectName(parts[4])
        let hours = DigestWindow.supportedHours
        if let hour = Int(parts[3]), let index = hours.firstIndex(of: hour) {
            period = index
            offset = 0
        } else {
            period = hours.count + (DigestGranularity.allCases.firstIndex { $0.rawValue == parts[1] } ?? 0)
            offset = max(-999, min(0, Int(parts[2]) ?? 0))
        }
    }

    func shortcut(_ event: NSEvent) -> Bool {
        if let preview {
            if event.keyCode == 53 { dismissPreview(); return true }
            if preview.shortcut(event.keyCode) { return true }
        }
        if event.keyCode == 53 {
            if launch != nil { launch = nil }
            else if selected != nil { selected = nil }
            else if tab == .history && !query.isEmpty { query = "" }
            else if filter != nil { resetQueue() }
            else { return false }
            return true
        }
        if tab == .factory, layout == 0, selected == nil, !event.modifierFlags.contains(.shift),
           event.keyCode == 123 || event.keyCode == 124 {
            let next = (stageFocus ?? firstVisibleStage) + (event.keyCode == 123 ? -1 : 1)
            stageFocus = min(WorkStage.allCases.count - 1, max(0, next))
            return true
        }
        let key = event.charactersIgnoringModifiers ?? ""
        if let n = Int(key), let tab = DeliveryTab(rawValue: n - 1) { self.tab = tab; return true }
        if key == "r" { reload(); return true }
        return false
    }
}
