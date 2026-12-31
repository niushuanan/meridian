import SwiftUI
import Instrument
import WorkbenchCore

@Observable @MainActor final class EfficiencyState {
    var range = 2 { didSet { rebuild() } }
    var project = "" { didSet { rebuild() } }
    var merge = 0 { didSet { rebuild() } }
    var chart = 0
    var detail = 0
    var order = 0
    var showTokens = true
    var insights = false
    private(set) var report: EfficiencyReport?
    private(set) var projects = [String]()
    private(set) var statuses = [String: RepositoryStatus]()
    private(set) var refreshing = false
    private(set) var checking = ""
    private(set) var issue = ""
    @ObservationIgnored private var source: (RepositorySnapshot, EfficiencyLedger, [ProjectRule])?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var visible = false

    func install(_ snapshot: RepositorySnapshot, ledger: EfficiencyLedger, rules: [ProjectRule]) {
        guard !Task.isCancelled else { return }
        source = (snapshot, ledger, rules)
        projects = Dictionary(grouping: snapshot.repositories, by: \.project).keys.sorted()
        statuses = Dictionary(uniqueKeysWithValues: snapshot.repositories.map { ($0.id, $0.status) })
        if !project.isEmpty && !projects.contains(project) { project = "" }
        else { rebuild() }
    }

    private func rebuild() {
        guard let (snapshot, ledger, rules) = source else { return }
        let spans: [Int?] = [1, 7, 30, nil]
        report = EfficiencyReport(snapshot: snapshot, ledger: ledger, rules: rules,
                                  days: spans[range], project: project, includeMerges: merge == 1)
    }

    func setVisible(_ active: Bool, in model: Workspace) {
        guard active != visible else { return }
        visible = active
        if active { refresh(model) }
        else if refreshing { cancel() }
    }

    func cancel() {
        work?.cancel()
        refreshing = false
        checking = ""
    }

    func finish() async { await work?.value }

    // A rapid reopen must read the cache after the previous refresh has saved its completed rows.
    private func start(_ operation: @escaping @MainActor () async -> Void) {
        let previous = work
        work = Task { [weak self] in
            await previous?.value
            guard !Task.isCancelled else { return }
            await operation()
            guard !Task.isCancelled else { return }
            self?.refreshing = false
            self?.checking = ""
            self?.work = nil
        }
    }

    func changed(from previous: WorkbenchConfig, to next: WorkbenchConfig, in model: Workspace) {
        guard previous.workspaces != next.workspaces || previous.gitAuthorAliases != next.gitAuthorAliases ||
              previous.projects != next.projects || previous.usage != next.usage || previous.workflow != next.workflow else { return }
        cancel()
        for id in statuses.keys {
            guard let old = previous.workspaces.first(where: { $0.id == id }),
                  let current = next.workspaces.first(where: { $0.id == id }),
                  current.enabled, current.trackEfficiency, old.path == current.path, old.ciAdapter == current.ciAdapter else {
                statuses[id] = nil
                continue
            }
            if old.organizationId != current.organizationId || old.repositoryPath != current.repositoryPath ||
                old.keychainService != current.keychainService {
                // Keep detected fields visible while editing, but require a new connection test.
                statuses[id] = RepositoryStatus(statuses[id]?.adapter ?? current.ciAdapter)
            }
        }
        source = nil
        report = nil
        if visible { refresh(model) }
    }

    func refresh(_ model: Workspace, force: Bool = false) {
        guard let store = model.config.store, visible, !refreshing else { return }
        cancel()
        refreshing = true
        issue = ""
        let config = model.config.value
        let now = Date(), previous = model.delivery.data, feed = model.token.feed
        let reader = EfficiencyReader(profile: store.profile, root: store.root)
        start { [weak self] in
            let ledger = await EfficiencyLedger.read(root: store.root, config: config, feed: feed, previous: previous, now: now)
            do {
                let snapshot = try await reader.refresh(config, force: force, now: now) { [weak self] local in
                    await self?.install(local, ledger: ledger, rules: config.projects)
                }
                self?.install(snapshot, ledger: ledger, rules: config.projects)
            } catch {
                guard !Task.isCancelled else { return }
                self?.issue = error.localizedDescription
            }
        }
    }

    func check(_ entry: WorkspaceEntry, config: ConfigState, sync: Bool) {
        guard let store = config.store, checking.isEmpty else { return }
        let reader = EfficiencyReader(profile: store.profile, root: store.root)
        let value = config.value, previous = statuses[entry.id]
        checking = entry.id
        start { [weak self] in
            var status: RepositoryStatus
            do {
                if sync {
                    let result = try await reader.refresh(value, force: true, only: entry.id)
                    guard let row = result.repositories.first else {
                        throw Problem(result.warnings.first ?? "请先启用工作区和开发效能统计。")
                    }
                    status = row.status
                    if status.issue.isEmpty, let warning = result.warnings.first { status.issue = warning }
                    if status.adapter == .none { status.issue = "未能识别 origin，请选择 CI 适配器。" }
                } else {
                    status = try await reader.probe(entry)
                    status.synced = previous?.synced
                }
            } catch {
                status = RepositoryStatus(previous?.adapter ?? entry.ciAdapter, synced: previous?.synced,
                                          issue: error.localizedDescription)
            }
            guard !Task.isCancelled else { return }
            self?.statuses[entry.id] = status
        }
    }
}
