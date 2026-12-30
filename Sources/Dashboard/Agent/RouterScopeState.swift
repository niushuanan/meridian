import Foundation
import Instrument
import Observation
import WorkbenchCore

@MainActor @Observable final class RouterScopeState {
    let profile: URL?
    private let summarizer: RoomSummarizer?
    @ObservationIgnored private var sync: Task<Void, Never>?
    @ObservationIgnored private var revision = 0
    var overview = RouterOverview()
    private(set) var agents = [AgentProfile]()
    private(set) var summaryProvider: RuntimeProvider?
    private(set) var client: WorkClient?
    var presented = false
    var expanded = false
    var editing: String?
    var draft = ""
    @ObservationIgnored var onChange: () -> Void = {}
    var updating = false
    var status = ""
    var error = ""

    init(profile: URL?, bridge: HarnessBridge?) {
        self.profile = profile
        if let profile, let bridge { summarizer = RoomSummarizer(profile: profile, bridge: bridge) }
        else { summarizer = nil }
    }

    func configure(_ config: WorkbenchConfig, refresh: Bool) {
        let choices = config.routeAgents
        if agents != choices { agents = choices }
        if !choices.contains(where: { $0.client == client }) {
            finishAlias(save: false)
            client = choices.first { $0.id == config.routing.defaultAgentID }?.client ?? choices.first?.client
            expanded = false
        }
        let provider = config.runtime.provider(for: .summarize)
        if provider != summaryProvider {
            summaryProvider = provider
            status = ""
            error = ""
            sync?.cancel()
        }
        guard refresh else { return }
        revision += 1
        overview.scope.folders.removeAll { folder in !choices.contains { $0.client == folder.client } }
        if presented { Task { await self.refresh() } }
    }

    var count: Int { overview.scope.enabledCount }

    func refresh() async {
        guard let profile else { return }
        let start = revision
        do {
            let snapshot = try await RouterOverview.load(profile: profile)
            guard revision == start, !Task.isCancelled else { return }
            overview = snapshot
            error = ""
        } catch { self.error = error.localizedDescription }
    }

    func select(_ client: WorkClient) {
        finishAlias()
        self.client = client
        expanded = false
    }

    func close() {
        finishAlias()
        presented = false
        expanded = false
    }

    func editAlias(_ folder: RouterScope.Folder) {
        finishAlias()
        editing = folder.id
        draft = folder.alias
    }

    func finishAlias(save commit: Bool = true) {
        defer { editing = nil; draft = "" }
        guard commit, let editing, var folder = overview.scope.folders.first(where: { $0.id == editing }) else { return }
        folder.alias = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        save(folder)
    }

    func enable(_ item: RouterScope.Folder, _ enabled: Bool) {
        finishAlias()
        guard var folder = overview.scope.folders.first(where: { $0.id == item.id }) else { return }
        folder.enabled = enabled
        save(folder)
        if enabled { Task { await refresh() } }
    }

    private func save(_ folder: RouterScope.Folder) {
        var scope = overview.scope
        guard let index = scope.folders.firstIndex(where: { $0.id == folder.id }),
              scope.folders[index] != folder else { return }
        scope.folders[index] = folder
        do {
            if let profile { try scope.save(profile: profile) }
            revision += 1
            overview.scope = scope
            onChange()
            status = ""
            error = ""
        } catch { self.error = error.localizedDescription }
    }

    func update(backfill: Bool = false) {
        guard let summarizer, sync == nil else { return }
        updating = true
        status = ""
        error = ""
        let start = revision
        sync = Task(priority: .utility) {
            defer { sync = nil; updating = false }
            do {
                let changed = try await summarizer.sync(backfill: backfill)
                guard !Task.isCancelled else { return }
                if backfill, start == revision { status = changed == 0 ? "摘要已是最新" : "已更新 \(changed) 条对话摘要" }
                await refresh()
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    func stop() { sync?.cancel() }
}
