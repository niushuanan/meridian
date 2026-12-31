import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testGitActivity() async throws {
        let root = Self.scratch.appending(path: "efficiency-project")
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = root.appending(path: "studio")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        func git(_ args: String...) throws {
            _ = try EfficiencyProcess("git", profile: root, seconds: 8).output(["-C", repo.path] + args)
        }
        try git("init", "-b", "trunk")
        try git("config", "--global", "user.name", "Earlier")
        try git("config", "user.name", "Developer")
        try git("config", "user.email", "demo@example.invalid")
        try git("commit", "--allow-empty", "-m", "feat(ui): 新建列表")
        try git("branch", "copy")
        try git("commit", "--allow-empty", "-m", "docs: notes", "--author=Teammate <team@example.invalid>")
        try git("commit", "--allow-empty", "-m", "fix: 修正日期", "--date=2026-08-10T23:30:00-07:00")
        let linked = root.appending(path: "linked")
        try git("worktree", "add", linked.path, "copy")
        _ = try EfficiencyProcess("git", profile: root, seconds: 8)
            .output(["-C", linked.path, "commit", "--allow-empty", "-m", "fix: 修正日期", "--date=2026-08-10T23:30:00-07:00"])
        try git("merge", "--no-ff", "copy", "-m", "集成")
        try Data("draft".utf8).write(to: repo.appending(path: "draft"))
        try git("add", "draft")
        try git("stash", "push", "-m", "未提交的草稿")
        let link = root.appending(path: "shortcut")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: linked)
        let entry = WorkspaceEntry(id: "one", path: repo.path)
        let source = try GitActivity(entry: entry, profile: root)
        let other = try GitActivity(entry: .init(id: "two", path: link.path), profile: root)
        equal(other.common.path, source.common.path)
        equal(try source.authors(aliases: []).contains("earlier"), true)
        var row = RepositoryCache(common: source.common.path)
        equal(try row.scan(source, aliases: []), true)
        equal(try row.scan(source, aliases: []), false)
        equal(row.days.filter { !$0.merge }.map(\.count).reduce(0, +), 2)
        equal(row.days.filter(\.merge).map(\.count).reduce(0, +), 1)
        equal(row.days.first { LocalDay.string($0.day) == "2026-08-11" && !$0.merge }?.hours[14], 1)
        equal(try row.scan(source, aliases: ["team@example.invalid"]), true)
        equal(row.days.map(\.count).reduce(0, +), 4)
        try git("commit", "--allow-empty", "-m", "test: 校验列表")
        equal(try row.scan(source, aliases: []), true)
        equal(row.days.map(\.count).reduce(0, +), 4)
        let cache = EfficiencyCache(root: root)
        try cache.write([row])
        func mode(_ url: URL) throws -> Int {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0
        }
        equal(try mode(cache.directory), 0o700)
        equal(try mode(cache.file), 0o600)
        var loaded = try cache.read()[0]
        equal(try loaded.scan(other, aliases: []), false)
        let checkout = EfficiencyProcess("git", profile: root, seconds: 8)
        _ = try checkout.output(["-C", linked.path, "switch", "--detach"])
        _ = try checkout.output(["-C", linked.path, "commit", "--allow-empty", "-m", "test: 独立检出"])
        equal(try loaded.scan(source, aliases: []), true)
        equal(loaded.days.map(\.count).reduce(0, +), 5)
        try await checkWorktreeProject(root: root, main: entry, linked: linked, shortcut: link)
        print("PASS Efficiency Git · authors, branches, stashes, worktree attribution, merges, ref changes and private cache")
    }

    private func checkWorktreeProject(root: URL, main: WorkspaceEntry, linked: URL, shortcut: URL) async throws {
        let reader = EfficiencyReader(profile: root, root: root)
        var config = WorkbenchConfig()
        let copy = WorkspaceEntry(id: "copy", path: linked.path, name: "工作副本")
        config.workspaces = [copy]
        let snapshot = try await reader.refresh(config)
        let now = Date()
        var update = WorkUpdate(currentDirectory: linked)
        update.client = .codex
        update.title = "调整主导航"
        let first = try update.event(after: [], at: now.addingTimeInterval(-300), checkout: update.checkout(using: config))
        update.state = .done
        let done = try update.event(after: [first], at: now)
        let ledger = EfficiencyLedger(now: now, config: config, tasks: [WorkItem([first, done])!], book: nil)
        let report = EfficiencyReport(snapshot: snapshot, ledger: ledger, rules: [], days: nil, project: first.project)
        equal(first.project, "studio")
        equal(report.commits, 4)
        equal(report.projects.first?.average, 300)
        let alias = WorkspaceEntry(id: "alias", path: shortcut.path, projectID: "app")
        config.projects = [.init(id: "app", name: "应用组")]
        for entries in [[main, copy, alias], [alias, copy, main]] {
            config.workspaces = entries
            let result = try await reader.refresh(config)
            equal(result.repositories.map(\.project), ["应用组"])
            equal(result.repositories.first?.days.map(\.count).reduce(0, +), 5)
        }
    }
}
