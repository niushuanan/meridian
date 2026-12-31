import Foundation
@testable import Instrument
@testable import WorkbenchCore

struct CIWorkspace: Sendable {
    let root: URL
    var reader: EfficiencyReader { EfficiencyReader(profile: root, root: root) }
    var cache: EfficiencyCache { EfficiencyCache(root: root) }
    var config = WorkbenchConfig()

    init(_ root: URL) throws {
        self.root = root
        try FileManager.default.createDirectory(at: root.appending(path: ".local/bin"), withIntermediateDirectories: true)
    }

    func tool(_ name: String, _ script: String) throws {
        let file = root.appending(path: ".local/bin/" + name)
        try Data(("#!/bin/zsh -f\n" + script + "\n").utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
    }

    mutating func add(_ name: String, origin: String, email: String? = "dev@example.invalid", user: String? = nil) throws {
        let repo = root.appending(path: name)
        let git = EfficiencyProcess("git", profile: root, seconds: 8)
        _ = try git.output(["init", "-b", "trunk", repo.path])
        if let email { _ = try git.output(["-C", repo.path, "config", "user.email", email]) }
        if let user { _ = try git.output(["-C", repo.path, "config", "user.name", user]) }
        _ = try git.output(["-C", repo.path, "remote", "add", "origin", origin])
        config.workspaces.append(.init(id: name, path: repo.path))
    }

    func write(_ value: Any, to name: String) throws {
        try JSONSerialization.data(withJSONObject: value).write(to: root.appending(path: name))
    }

    func calls(_ name: String) throws -> [String] {
        let file = root.appending(path: name)
        guard file.exists else { return [] }
        return try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
    }
}

extension Core {
    func checkPersonalCI(_ root: URL, now: Date) async throws {
        var work = try CIWorkspace(root.appending(path: "personal-ci"))
        try work.add("actions", origin: "git@github.com:sample/actions.git")
        try work.add("second", origin: "git@github.com:sample/second.git")
        try work.add("pipelines", origin: "git@gitlab.example.org:sample/pipelines.git")
        work.config.gitAuthorAliases = ["Former@Example.invalid"]
        try work.tool("gh", #"""
        [[ "$1 $2 $3" == "api --hostname github.com" && "$5" == --jq ]] || exit 1
        case "$4" in
          user) [[ "$6" == .login ]] || exit 1; echo user >> "$HOME/lookups"; echo Owner ;;
          repos/sample/second/*) echo '[]' ;;
          *runs\?per_page=100\&page=1) /usr/bin/jq "$6" "$HOME/first" ;;
          *runs\?per_page=100\&page=2) echo page >> "$HOME/actions-log"; /usr/bin/jq "$6" "$HOME/second-page" ;;
          *jobs*) echo "$4" >> "$HOME/actions-log"; echo '{"jobs":[{"name":"lint","conclusion":"failure"}]}' | /usr/bin/jq "$6" ;;
          *) echo "$4" >> "$HOME/unexpected"; exit 1 ;;
        esac
        """#)
        try work.tool("glab", #"""
        [[ "$1 $2 $3" == "api --hostname gitlab.example.org" ]] || exit 1
        if [[ "$4" == user ]]; then echo '{"username":"Owner"}'; exit 0; fi
        [[ "$4" == *"&username=owner" ]] || exit 1
        case "$4" in
          *"per_page=100&page=1&"*) cat "$HOME/pipes-1" ;;
          *"per_page=100&page=2&"*) cat "$HOME/pipes-2" ;;
          *) echo "$4" >> "$HOME/unexpected"; exit 1 ;;
        esac
        """#)
        typealias Row = CIRemoteReader.Row
        let date = now.addingTimeInterval(-3600).ISO8601Format()
        func action(_ id: Int, _ event: String, _ user: String = "owner") -> Row {
            ["id": id, "event": event, "actor": ["login": user], "head_branch": "work", "name": "build",
             "pull_requests": [["number": id]], "status": "completed", "conclusion": "success", "created_at": date]
        }
        let excluded = ["schedule", "issues", "issue_comment", "workflow_dispatch", "repository_dispatch", "release"]
        let first: [Row] = (1...100).map { index in
            var row = action(index, excluded[index % excluded.count])
            row["run_attempt"] = 2
            row["conclusion"] = "failure"
            return row
        }
        try work.write(["workflow_runs": first], to: "first")
        var rows = [action(101, "push"), action(102, "pull_request", "other"),
                    action(103, "pull_request_target", "other"), action(104, "merge_group", "OWNER"),
                    action(105, "push", "other"), action(106, "push")]
        rows[1]["head_commit"] = ["author": ["email": "DEV@example.invalid"]]
        rows[2]["head_commit"] = ["committer": ["email": "former@example.invalid"]]
        rows[4]["triggering_actor"] = ["login": "OWNER"]
        rows[4]["run_attempt"] = 2
        rows[5]["created_at"] = now.addingTimeInterval(-91 * 86400).ISO8601Format()
        for id in 110...132 {
            var failed = action(id, "push")
            failed["conclusion"] = "failure"
            failed["created_at"] = now.addingTimeInterval(Double(-id)).ISO8601Format()
            rows.append(failed)
        }
        try work.write(["workflow_runs": rows], to: "second-page")

        func pipeline(_ id: Int, _ source: String, _ user: String = "owner") -> Row {
            ["id": id, "source": source, "user": ["username": user], "ref": "topic", "status": "success",
             "created_at": date, "updated_at": date]
        }
        try work.write((1...100).map { pipeline($0, "schedule") }, to: "pipes-1")
        var pipes = [pipeline(101, "push"), pipeline(102, "web"), pipeline(103, "merge_request_event"),
                     pipeline(104, "parent_pipeline"), pipeline(105, "trigger"), pipeline(106, "external"),
                     pipeline(107, "push", "robot"), pipeline(108, "push", "other")]
        pipes[7]["user"] = ["email": "former@example.invalid"]
        pipes[2]["user"] = nil
        try work.write(pipes, to: "pipes-2")
        let snapshot = try await work.reader.refresh(work.config, now: now)
        equal(snapshot.repositories.map(\.status.ready), [true, true, true])
        let runs = snapshot.repositories[0].changes.flatMap(\.attempts)
        equal(runs.compactMap(\.runID).sorted(), [101, 102, 103, 104] + Array(110...132))
        equal(runs.filter { $0.failed == ["lint"] }.count, 20)
        equal(runs.filter { $0.failed == ["build"] }.compactMap(\.runID).sorted(), [130, 131, 132])
        equal(try work.calls("lookups"), ["user"])
        let calls = try work.calls("actions-log")
        equal(calls.first, "page")
        equal(calls.count, 21)
        equal(try work.calls("unexpected"), [])
        equal(snapshot.repositories[2].changes.flatMap(\.attempts).compactMap(\.runID).sorted(), [101, 103, 108])
        let day = ActivityClock.day(now)
        let stats = CIResults(snapshot.repositories[0].changes, range: (day - 29)...day)
        equal([stats.firstPassed, stats.firstCount, stats.total], [4, 27, 27])

        // A change of aliases invalidates the CI history and the cooldown, including fallback results.
        work.config.gitAuthorAliases = nil
        let filtered = try await work.reader.refresh(work.config, only: "actions", now: now.addingTimeInterval(1))
        let revised = filtered.repositories[0].changes.flatMap(\.attempts)
        equal(revised.count, 26)
        equal(revised.contains { $0.runID == 103 }, false)
        work.config.gitAuthorAliases = ["Former@Example.invalid"]
        var old = try work.cache.read().first { $0.common.hasSuffix("/second/.git") }!
        old.ci.login = nil
        old.ci.runs = [CIRun(date: now, branch: "scheduled", passed: false)]
        try work.cache.write([old])
        let migrated = try await work.reader.refresh(work.config, only: "second", now: now.addingTimeInterval(2)) {
            precondition($0.repositories[0].changes.isEmpty)
        }
        equal(migrated.repositories[0].changes.count, 0)
        equal(migrated.repositories[0].status.synced, now.addingTimeInterval(2))

        work.config.gitAuthorAliases = nil
        try work.tool("gh", #"[[ "$4" == user ]] && echo "new-owner" || exit 1"#)
        let switched = try await work.reader.refresh(work.config, force: true, only: "actions", now: now.addingTimeInterval(3))
        equal(switched.repositories[0].changes.count, 0)
        equal(switched.repositories[0].status.ready, false)
        let cleared = try work.cache.read().first { $0.common.hasSuffix("/actions/.git") }!.ci
        equal(cleared.login, "new-owner")
        equal(cleared.synced, nil)
        equal(cleared.runs.count, 0)
        print("PASS Personal CI · full scheduled pages, allowed events, two hosts, account switch on failed fetch and 20 newest jobs")
    }
}
