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
    var client = WorkClient.antigravity
    var presented = false
    var expanded = false
    var updating = false
    var status = ""
    var error = ""

    init(profile: URL?, bridge: HarnessBridge?) {
        self.profile = profile
        if let profile, let bridge { summarizer = RoomSummarizer(profile: profile, bridge: bridge) }
        else { summarizer = nil }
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

    func save(_ folder: RouterScope.Folder) {
        var scope = overview.scope
        guard let index = scope.folders.firstIndex(where: { $0.id == folder.id }),
              scope.folders[index] != folder else { return }
        scope.folders[index] = folder
        do {
            if let profile { try scope.save(profile: profile) }
            revision += 1
            overview.scope = scope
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
