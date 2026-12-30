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
    private(set) var loaded = false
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
        }
        let provider = config.runtime.provider(for: .summarize)
        if provider != summaryProvider {
            summaryProvider = provider
            status = ""
            error = ""
            sync?.cancel()
        }
        guard refresh else { return }
        loaded = false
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
            loaded = true
            error = ""
        } catch { self.error = error.localizedDescription }
    }

    func select(_ client: WorkClient) {
        finishAlias()
        self.client = client
    }

    func close() {
        finishAlias()
        presented = false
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
        save([folder])
    }

    func enable(_ item: RouterScope.Folder, _ enabled: Bool) {
        finishAlias()
        guard var folder = overview.scope.folders.first(where: { $0.id == item.id }) else { return }
        folder.enabled = enabled
        save([folder])
        if enabled { Task { await refresh() } }
    }

    func add(_ directories: [URL]) {
        guard let client else { return }
        finishAlias()
        let additions = directories.map { url in
            var folder = RouterScope.Folder(client, path: url.path)
            folder.alias = overview.scope.folders.first { $0.id == folder.id }?.alias ?? ""
            return folder
        }
        save(additions)
    }

    private func save(_ changes: [RouterScope.Folder]) {
        var scope = overview.scope
        for folder in changes {
            if let i = scope.folders.firstIndex(where: { $0.id == folder.id }) {
                scope.folders[i] = folder
            } else {
                scope.folders.append(folder)
            }
        }
        guard scope != overview.scope else { return }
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
                let report = try await summarizer.sync(backfill: backfill, profilesOnly: false)
                guard !Task.isCancelled else { return }
                await refresh()
                guard backfill, start == revision, error.isEmpty else { return }
                var updates = [String]()
                if report.profilesUpdated > 0 { updates.append("\(report.profilesUpdated) 个项目") }
                if report.updated > 0 { updates.append("\(report.updated) 条对话") }
                status = updates.isEmpty ? "摘要已是最新" : "已更新 " + updates.joined(separator: "和 ") + "的摘要"
                if report.failures > 0 {
                    error = "\(report.failures) 项摘要未更新，\(report.firstError)"
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    func stop() { sync?.cancel() }
}
