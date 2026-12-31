import Foundation
import Instrument

package struct RepositoryStatus: Sendable {
    package var adapter: CIAdapter
    package var synced: Date?
    package var issue: String
    package var ready: Bool

    package init(_ adapter: CIAdapter, synced: Date? = nil, issue: String = "", ready: Bool = false) {
        self.adapter = adapter
        self.synced = synced
        self.issue = issue
        self.ready = ready
    }
}

package struct RepositoryActivity: Sendable {
    package let id, name, project: String
    package let status: RepositoryStatus
    package let days: [CommitDay]
    package let changes: [CIChange]

    package init(id: String, name: String, project: String, status: RepositoryStatus, days: [CommitDay],
                 runs: [CIRun], prior: [String: CIChange.FirstRound] = [:]) {
        self.id = id
        self.name = name
        self.project = project
        self.status = status
        self.days = days
        changes = CIChange.group(runs, project: project, name: name, adapter: status.adapter, prior: prior)
    }
}

package struct RepositorySnapshot: Sendable {
    package var repositories = [RepositoryActivity]()
    package var warnings = [String]()
    package init() {}
}

package struct EfficiencyReader: Sendable {
    private let profile: URL
    private let cache: EfficiencyCache
    package init(profile: URL, root: URL) {
        self.profile = profile
        cache = EfficiencyCache(root: root)
    }

    package func probe(_ entry: WorkspaceEntry) async throws -> RepositoryStatus {
        let git = try GitActivity(entry: entry, profile: profile)
        let remote = try git.remote(for: entry)
        var history = CIHistory()
        _ = try await CIRemoteReader(remote, profile: profile, service: entry.keychainService, now: Date(), probe: true)
            .read(previous: &history)
        return RepositoryStatus(remote.adapter, ready: true)
    }

    private struct Checkout {
        let git: GitActivity
        let entry: WorkspaceEntry
        let name: String
        let group: String?
        var root: URL { WorkProject.repositoryRoot(common: git.common) }

        // A configured project wins even when a linked checkout appears after the primary one.
        var priority: (Int, Int, String, String) {
            let primary = URL(fileURLWithPath: git.location).standardizedFileURL.path == root.path
            return (group == nil ? 1 : 0, primary ? 0 : 1, git.location, entry.id)
        }
    }

    private struct Source: Sendable {
        let id, name, project: String
        var row: RepositoryCache
        let dirty: Bool

        var activity: RepositoryActivity {
            let ci = row.ci
            let status = RepositoryStatus(ci.remote?.adapter ?? .none, synced: ci.synced, issue: ci.issue,
                                          ready: ci.backfill == true || (ci.synced != nil && ci.synced == ci.attempted))
            return RepositoryActivity(id: id, name: name, project: project, status: status, days: row.days,
                                      runs: ci.runs, prior: ci.prior ?? [:])
        }
    }

    // Paint the local results before waiting for the network. A settings sync touches only its own row.
    package func refresh(_ config: WorkbenchConfig, force: Bool = false, only: String? = nil, now: Date = Date(),
                         local: (@Sendable (RepositorySnapshot) async -> Void)? = nil) async throws -> RepositorySnapshot {
        try Task.checkCancellation()
        let saved = try cache.read()
        var checkouts = [Checkout](), sources = [Source](), result = RepositorySnapshot()
        for entry in config.workspaces where entry.enabled && entry.trackEfficiency && (only == nil || only == entry.id) {
            try Task.checkCancellation()
            let name = entry.name.isEmpty ? (entry.path as NSString).lastPathComponent : entry.name
            do {
                let git = try GitActivity(entry: entry, profile: profile)
                let group = config.projects.first { $0.id == entry.projectID }?.name
                let checkout = Checkout(git: git, entry: entry, name: name, group: group)
                if let i = checkouts.firstIndex(where: { $0.git.common.path == git.common.path }) {
                    if checkout.priority < checkouts[i].priority { checkouts[i] = checkout }
                } else { checkouts.append(checkout) }
            } catch is CancellationError { throw CancellationError() }
            catch { result.warnings.append("\(name) · " + error.localizedDescription) }
        }
        for checkout in checkouts {
            try Task.checkCancellation()
            let git = checkout.git, entry = checkout.entry, name = checkout.name
            do {
                let path = git.common.path
                var row = saved.first { $0.common == path } ?? RepositoryCache(common: path)
                let previousAuthors = row.authors
                var dirty = false
                do {
                    dirty = try row.scan(git, aliases: config.gitAuthorAliases ?? [])
                    if row.authors.isEmpty {
                        result.warnings.append("\(name) · 请在工作区设置中补充 Git 用户名或邮箱。")
                    }
                }
                catch is CancellationError { throw CancellationError() }
                catch {
                    result.warnings.append("\(name) · " + error.localizedDescription)
                    row.days = []
                    row.stamps = []
                }
                let remote = try git.remote(for: entry)
                if row.ci.remote != remote || row.ci.service != entry.keychainService ||
                    row.ci.login == nil || previousAuthors != row.authors {
                    row.ci = CIHistory(remote: remote, service: entry.keychainService)
                    dirty = true
                }
                let project = checkout.group ?? WorkProject(checkout.root.lastPathComponent, rules: config.projects).displayName
                sources.append(Source(id: entry.id, name: name, project: project, row: row, dirty: dirty))
            } catch is CancellationError { throw CancellationError() }
            catch { result.warnings.append("\(name) · " + error.localizedDescription) }
        }

        // Closing a page during a slow CI request must not discard the completed Git scan.
        try Task.checkCancellation()
        let active = sources.map(\.row.common)
        let updates = sources.filter(\.dirty).map(\.row)
        let complete = only == nil && result.warnings.isEmpty
        if !updates.isEmpty || (complete && saved.count != active.count) {
            try cache.write(updates, keeping: complete ? active : nil)
        }
        let pending = sources.indices.filter { sources[$0].row.ci.needsSync(at: now, force: force) }
        if !pending.isEmpty, let local {
            result.repositories = sources.map(\.activity)
            await local(result)
        }
        var finished = [RepositoryCache]()
        let logins = CILogins()
        try await withThrowingTaskGroup(of: (Int, CIHistory?).self) { group in
            var queue = pending.makeIterator()
            func schedule(_ index: Int, _ row: RepositoryCache) {
                _ = group.addTaskUnlessCancelled { (index, await sync(row, now: now, force: force, logins: logins)) }
            }
            for _ in 0..<2 {
                if let i = queue.next() { schedule(i, sources[i].row) }
            }
            while let (index, updated) = try await group.next() {
                if let updated {
                    sources[index].row.ci = updated
                    if updated.backfill == true {
                        try cache.write([sources[index].row])
                    } else {
                        finished.append(sources[index].row)
                    }
                }
                if !Task.isCancelled, let i = queue.next() { schedule(i, sources[i].row) }
            }
        }
        // Drain completed requests and commit them together even if another slot was cancelled.
        if !finished.isEmpty { try cache.write(finished) }
        try Task.checkCancellation()
        result.repositories = sources.map(\.activity)
        return result
    }

    private func sync(_ row: RepositoryCache, now: Date, force: Bool, logins: CILogins) async -> CIHistory? {
        let previous = row.ci
        guard !Task.isCancelled, let remote = previous.remote else { return nil }
        var ci = previous
        do {
            let reader = CIRemoteReader(remote, profile: profile, service: ci.service, now: now,
                                        seconds: previous.budget(force: force))
            let page = try await reader.read(previous: &ci, authors: row.authors, logins: logins) { partial in
                var snapshot = row
                snapshot.ci.record(partial, at: now)
                try cache.write([snapshot])
            }
            ci.record(page, at: now)
        } catch {
            guard !Task.isCancelled else { return nil }
            ci.attempted = now
            ci.backfill = nil
            ci.issue = (error as? Problem)?.localizedDescription ?? "CI 同步失败，请检查网络后重试。"
        }
        return ci
    }
}
