import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testEfficiencyCI() async throws {
        let root = Self.scratch.appending(path: "efficiency-ci")
        defer { try? FileManager.default.removeItem(at: root) }
        let tools = root.appending(path: ".local/bin")
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
        let now = try Date("2026-11-15T08:00:00Z", strategy: .iso8601)
        let reader = EfficiencyReader(profile: root, root: root)
        var config = WorkbenchConfig()
        func source(_ name: String, _ origin: String, _ script: String) throws {
            let repo = root.appending(path: name)
            let file = tools.appending(path: name)
            try Data(("#!/bin/zsh -f\necho test >> \"$HOME/calls\"\n" + script).utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            let git = EfficiencyProcess("git", profile: root, seconds: 8)
            _ = try git.output(["init", "-b", "trunk", repo.path])
            _ = try git.output(["-C", repo.path, "config", "user.name", "tester"])
            _ = try git.output(["-C", repo.path, "remote", "add", "origin", origin])
            config.workspaces.append(.init(id: name, path: repo.path, name: name))
        }
        var workspace = WorkspaceEntry(id: "public", path: "/studio")
        let ssh = RepositoryRemote("ssh://ssh.github.com:443/example/studio.git", entry: workspace)
        equal(ssh.host, "github.com")
        equal(ssh.adapter, .github)
        equal(RepositoryRemote("git@github.com:example/studio.git", entry: workspace), ssh)
        workspace.ciAdapter = .github
        expectFailure { try RepositoryRemote("/example/studio", entry: workspace).validate() }
        try source("gh", "https://code.example.org:8443/example/studio.git", #"""
        [[ "$1" == api && "$2" == --hostname && "$3" == code.example.org:8443 ]] || exit 1
        case "$*" in
          *attempts/1/jobs*) echo '[{"name":"lint"}]' ;;
          *attempts/1*) echo '{"name":"build","head_branch":"ui","conclusion":"failure","created_at":"2026-11-13T00:00:01Z","run_started_at":"2026-11-13T00:04:00Z"}' ;;
          *repos/example/studio/actions/runs*) echo '[
            {"id":7,"workflow_id":17,"number":5,"name":"build","run_attempt":2,"head_branch":"ui","conclusion":"success","created_at":"2026-11-13T00:00:01Z","run_started_at":"2026-11-14T01:00:00Z"},
            {"id":8,"workflow_id":18,"number":5,"name":"test","run_attempt":1,"head_branch":"ui","conclusion":"success","created_at":"2026-11-13T00:00:00Z"},
            {"id":9,"workflow_id":17,"name":"build","run_attempt":2,"head_branch":"ui","conclusion":"success","created_at":"2026-11-13T00:00:01Z","run_started_at":"2026-11-14T01:00:00Z"}]' ;;
          *) exit 1 ;;
        esac
        """#)
        config.workspaces[0].ciAdapter = .github
        try source("glab", "ssh://git@gitlab.example.org:2222/team/web/app.git", #"""
        [[ "$*" == *"gitlab.example.org projects/team%2Fweb%2Fapp/pipelines?"* ]] || exit 1
        echo '[{"id":17,"ref":"refs/merge-requests/5/head","status":"success","created_at":"2026-11-13T00:01:00.000Z"},
               {"id":18,"ref":"work","status":"running","created_at":"2026-11-14T00:01:00Z"}]'
        """#)
        try source("aliyun", "https://codeup.aliyun.com/studio/group/desk.git", #"""
        case "$*" in
          *codeup-get-repository*"studio%2Fgroup%2Fdesk"*) echo '{"id":123}' ;;
          *codeup-list-change-requests*"--project-ids 123"*"--order-by updated_at --sort desc"*)
            echo '[{"localId":5,"sourceBranch":"desk","updatedAt":"2026-11-14T07:00:00Z"},
                   {"localId":4,"sourceBranch":"prior","updatedAt":"2026-01-01T00:00:00Z"}]' ;;
          *patch-sets*) echo '[{"patchSetBizId":"first","relatedMergeItemType":"MERGE_SOURCE","versionNo":1},
              {"patchSetBizId":"prior","relatedMergeItemType":"MERGE_SOURCE","versionNo":0,"createTime":"2025-11-01T01:30:22Z"},
              {"patchSetBizId":"next","relatedMergeItemType":"MERGE_SOURCE","versionNo":2}]' ;;
          *ci-check-list*"--patch-set-biz-id first"*) echo '{"checkList":[
              {"taskName":"lint","state":"PASS","createdAt":"2026-11-14T06:00:00+08:00"}],"commitStatuses":[
              {"context":"typecheck","state":"failed","createdAt":"2026-11-14T06:00:01+08:00"}]}' ;;
          *ci-check-list*"--patch-set-biz-id next"*) echo '{"commitStatuses":[
              {"context":"typecheck","state":"success","createdAt":"2026-11-14T07:00:01+08:00"}]}' ;;
          *) exit 1 ;;
        esac
        """#)
        var copy = config.workspaces[0]
        copy.id = "secondary"
        config.workspaces.append(copy)
        config.workspaces.append(.init(id: "disabled", path: "/missing", enabled: false))
        var off = WorkspaceEntry(id: "off", path: "/other")
        off.trackEfficiency = false
        config.workspaces.append(off)
        let first = try await reader.refresh(config, now: now) { local in
            let cache = EfficiencyCache(root: root)
            let rows = try? cache.read()
            precondition(rows?.count == 3 && rows?.allSatisfy { !$0.stamps.isEmpty && $0.ci.synced == nil } == true)
            precondition(local.repositories.allSatisfy { !$0.status.ready })
        }
        equal(first.repositories.map(\.status.adapter), [.github, .gitlab, .codeup])
        equal(first.warnings, [])
        equal(first.repositories.map(\.status.issue), ["", "", ""])
        let all = first.repositories.flatMap(\.changes)
        let today = ActivityClock.day(now)
        let stats = CIResults(all, range: (today - 6)...today)
        equal([stats.firstPassed, stats.firstCount, stats.passed, stats.total], [1, 4, 5, 8])
        let github = first.repositories[0].changes
        equal(github.count, 2)
        let pull = github.first { $0.label == "PR #5" }
        equal(pull?.first.passed, false)
        equal(pull?.first.failed, ["lint"])
        equal(pull?.attempts.compactMap(\.runID), [8, 7, 7])
        let branch = github.first { $0.label == "ui" }
        equal(branch?.first.passed, false)
        equal(branch?.attempts.compactMap(\.attempt), [1, 2])
        equal(try EfficiencyCache(root: root).read().first?.ci.runs.filter { $0.runID == 9 }.compactMap(\.attempt), [1, 2])
        checkGitHubBatches(now)
        try checkObservedRetries(now)
        equal(stats.failures.map(\.name), ["lint", "typecheck"])
        equal(CIResults(all, range: (today - 1)...today).firstPassed, 0)
        func calls() throws -> Int {
            try String(contentsOf: root.appending(path: "calls"), encoding: .utf8).split(separator: "\n").count
        }
        let count = try calls()
        _ = try await reader.refresh(config, now: now.addingTimeInterval(600))
        equal(try calls(), count)
        let status = try await reader.probe(config.workspaces[0])
        equal(status.ready, true)
        let updated = try await reader.refresh(config, force: true, only: "gh", now: now.addingTimeInterval(650))
        equal(updated.repositories.count, 1)
        equal(try calls(), count + 2)
        try Data("#!/bin/zsh -f\nexit 1\n".utf8).write(to: tools.appending(path: "gh"))
        let failed = try await reader.refresh(config, force: true, only: "gh", now: now.addingTimeInterval(700))
        equal(failed.repositories.first?.status.ready, false)
        equal(failed.repositories.first?.changes.count, 2)
        equal(failed.repositories.first?.status.synced, now.addingTimeInterval(650))
        try await checkRollingHistory(root: root, reader: reader, config: config, now: now)
        try await checkInterruptedSync(root)
        try checkCodeup(now)
        try checkHistoryCapacity(root: root, now: now)
        let runs = [0.0, 600, 4800].map { CIRun(date: now.addingTimeInterval($0), branch: "release", passed: $0 > 0) }
        equal(CIChange.group(runs, project: "Desk", name: "App", adapter: .gitlab).count, 2)
        print("PASS Efficiency CI · enterprise host, parallel checks, late retries, incomplete gates, cooldown and offline cache")
    }

    private func checkHistoryCapacity(root: URL, now: Date) throws {
        let start = now.addingTimeInterval(-90 * 86400)
        var history = CIPage(runs: (1...2_501).map { index in
            let passed = index % 5 != 0
            return CIRun(date: now.addingTimeInterval(Double(index - 2_501) * 1800), change: index,
                         branch: "feature/issue-\(index)", passed: passed, failed: passed ? [] : ["build"], attempt: 1)
        })
        history.limit(since: start, adapter: .codeup)
        equal(history.runs.count, 2_000)
        equal(history.prior.count, 500)
        equal(history.prior["500"]?.passed, false)
        let cache = EfficiencyCache(root: root.appending(path: "capacity"))
        var row = RepositoryCache(common: "example")
        row.ci = CIHistory(runs: history.runs, prior: history.prior)
        try cache.write([row])
        let size = FileStamp(cache.file)!.size
        equal(size < 1_000_000, true)
        let saved = try cache.read()[0].ci
        let retry = CIRun(date: now, change: 500, branch: "feature/issue-500", passed: true, attempt: 2)
        var next = CIPage(runs: [retry, retry, saved.runs[0]])
        next.limit(since: start, adapter: .codeup, previous: saved)
        equal(next.runs.count, 2_000)
        equal(next.runs.filter { $0.change == 500 }.count, 1)
        equal(next.prior["500"]?.passed, false)
        print("PASS CI capacity · 2,000 runs, 500 first rounds, overlapping pages and binary cache · \(size) B")
    }

    private func checkObservedRetries(_ now: Date) throws {
        let start = now.addingTimeInterval(-86400)
        func verify(_ adapter: CIAdapter, first: CIRun, retry: ([CIRun]) -> CIRun) {
            var history = CIHistory(runs: [first])
            for _ in 0..<2 {
                var page = CIPage(runs: [retry(history.runs)])
                page.limit(since: start, adapter: adapter, previous: history)
                history.runs = page.runs
            }
            let groups = CIChange.group(history.runs, project: "Desk", name: "App", adapter: adapter)
            equal(groups.map(\.first.passed), [false])
            equal(groups.first?.attempts.map(\.passed), [false, true])
            equal(groups.first?.latest, now)
        }

        var row: CIRemoteReader.Row = ["id": 37, "ref": "release", "status": "failed",
                                        "created_at": start.ISO8601Format(), "updated_at": now.ISO8601Format()]
        let failed = CIRemoteReader.pipeline(row, known: [])!
        row["status"] = "success"
        verify(.gitlab, first: failed) { CIRemoteReader.pipeline(row, known: $0)! }

        let gates = try [start, now].enumerated().map { index, time in
            let outcome = index == 0 ? "failed" : "success"
            let response = #"{"commitStatuses":[{"context":"build","state":"\#(outcome)","createdAt":"\#(time.ISO8601Format())"}]}"#
            return try CodeupChecks.read(Data(response.utf8)).run(7, branch: "ui", version: 1)!
        }
        verify(.codeup, first: gates[0]) { _ in gates[1] }
    }

    private func checkGitHubBatches(_ now: Date) {
        func run(_ id: Int, _ workflow: Int, _ offset: Double, _ passed: Bool, attempt: Int = 1) -> CIRun {
            CIRun(date: now.addingTimeInterval(offset), branch: "work", passed: passed,
                  runID: id, attempt: attempt, workflowID: workflow)
        }
        let runs = [run(1, 10, 0, true), run(2, 11, 3, false), run(2, 11, 7200, true, attempt: 2),
                    run(3, 10, 7205, true), run(4, 10, 7230, false)]
        let groups = CIChange.group(runs.reversed(), project: "Desk", name: "App", adapter: .github)
        equal(groups.map(\.first.passed), [false, true])
        equal(groups.map { $0.attempts.count }, [3, 2])
        equal(groups[0].latest, runs[2].date)

        // A busy repository can push an entire branch out of a page within its quiet hour.
        let initial = CIHistory(runs: [run(1, 10, 0, false), run(2, 10, 1500, true)])
        var full = CIPage(runs: (1...2_000).map {
            CIRun(date: now.addingTimeInterval(1800 + Double($0)), change: $0, branch: "other", passed: true)
        })
        full.limit(since: now, adapter: .github, previous: initial)
        equal(full.runs.count, 2_000)
        let next = [run(3, 10, 4000, true), run(4, 10, 8000, true)]
        let resumed = CIChange.group(next, project: "Desk", name: "App", adapter: .github, prior: full.prior)
        equal(resumed.map(\.first.passed), [false, true])
        equal(resumed[0].first.date, now)
    }

    private func checkInterruptedSync(_ root: URL) async throws {
        let fixture = try EfficiencyFixture(root)
        let reader = EfficiencyReader(profile: fixture.profile, root: fixture.store.root)
        let now = Date()
        let work = Task { try await reader.refresh(fixture.config, now: now) }
        defer { work.cancel() }
        try await fixture.waitForSlowRequests(1)
        work.cancel()
        do {
            _ = try await work.value
            preconditionFailure("A cancelled refresh should not replace the visible report")
        } catch is CancellationError {}
        try fixture.checkCache()
        try Data().write(to: fixture.profile.appending(path: "resume"))
        let next = try await reader.refresh(fixture.config, now: now.addingTimeInterval(120))
        equal(next.repositories.filter(\.status.ready).count, 4)
        equal(next.repositories.first?.status.synced, now)
        equal(try ["quick", "slow", "next", "queued"].map(fixture.calls), [1, 2, 2, 1])
        print("PASS CI cancellation · keep finished repository and cooldown, resume only unfinished requests")
    }

    private func checkRollingHistory(root: URL, reader: EfficiencyReader, config: WorkbenchConfig, now: Date) async throws {
        let script = #"""
        #!/bin/zsh -f
        [[ "$*" == *"actions/runs?status=completed&per_page=100"* ]] || exit 1
        echo list >> "$HOME/pages"
        cat "$HOME/current.json"
        """#
        let gh = root.appending(path: ".local/bin/gh")
        try Data((script + "\n").utf8).write(to: gh)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: gh.path)
        func refresh(_ numbers: [Int], _ time: Int) async throws -> [CIChange] {
            let rows: [CIRemoteReader.Row] = numbers.map { number in
                ["id": number + time, "number": number, "name": "build", "workflow_id": 17, "run_attempt": 1,
                 "created_at": now.addingTimeInterval(Double(time - number)).ISO8601Format(),
                 "head_branch": "ui", "conclusion": "success"]
            }
            try JSONSerialization.data(withJSONObject: rows).write(to: root.appending(path: "current.json"))
            let result = try await reader.refresh(config, force: true, only: "gh", now: now.addingTimeInterval(Double(time)))
            let source = result.repositories[0]
            equal(source.status.issue, "")
            return source.changes
        }
        // The original failure drops entirely off one page, then the same PR reappears green.
        let page = try await refresh(Array(101...199), 1000)
        equal(page.count, 101)
        let returning = try await refresh([5], 2000)
        equal(returning.first { $0.label == "PR #5" }?.first.passed, false)
        let competing = try await refresh([5] + Array(201...298), 3000)
        let result = competing.first { $0.label == "PR #5" }
        equal(result?.first.passed, false)
        equal(result?.first.day, ActivityClock.day(now) - 2)
        equal(competing.flatMap(\.attempts).count, 204)
        let cache = EfficiencyCache(root: root)
        let size = FileStamp(cache.file)!.size
        equal(size < 100_000, true)
        equal(try cache.read().first?.ci.prior == nil, true)
        equal(result?.first.failed, ["lint"])
        let later = try await refresh([5], 92 * 86400)
        equal(later.count, 1)
        equal(later.first?.first.passed, true)
        let calls = try String(contentsOf: root.appending(path: "pages"), encoding: .utf8)
        equal(calls.split(separator: "\n").count, 4)
        print("PASS CI history · rolling pages, retained first failure, 90-day expiry, one list per sync · \(size) B")
    }
}
