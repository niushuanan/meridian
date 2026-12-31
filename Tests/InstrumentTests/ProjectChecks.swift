import Foundation
import SQLite3
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testProjects(_ request: WorkUpdate, root: URL) throws {
        let rules = [ProjectRule(id: "studio", name: "Studio")]
        for name in ["Studio", "stUDio-mono", "STUDIO_MONO", "studio mono", "studio-monorepo", "studio-wt-fix",
                     "studio-wt_ui", "studio wt ui", "studio_worktree-fix",
                     "studio_wt_1", "studio-worktree-release", " ~/AGI/studio-mono.git/ ", "/tmp/StUdiO-mono-wt-ui"] {
            equal(WorkProject(name, rules: rules).key, "studio")
            equal(WorkProject(name, rules: rules).displayName, "Studio")
        }
        let aliases = [ProjectRule(id: "editor", name: "Editor", aliases: ["desktop app", "writer"])]
        for name in ["editor", "desktop app", "desktop-app", "writer"] {
            equal(WorkProject(name, rules: aliases).key, "editor")
            equal(WorkProject(name, rules: aliases).displayName, "Editor")
        }
        for name in ["DSH", "iOS App", "门店体验", "Studio 官网"] {
            equal(WorkProject(name).displayName, name)
        }
        let website = WorkProject(" Studio   官网 ")
        equal(website.displayName, "Studio 官网")
        equal(website.key, "studio官网")
        precondition(website.matches("studio-官网") && !website.matches("Studio"))

        try legacyConfig(root, root: root)
        let ledger = FactoryLedger(root: root)
        var first = request
        for name in [" \t", "/", ".git", "---"] {
            first.project = name
            do {
                try ledger.append(first)
                preconditionFailure("An empty project should not create a task")
            } catch is Problem {}
        }
        equal(try ledger.histories().count, 0)
        first.project = "NovaChat"
        let opened = try ledger.append(first)
        var next = WorkUpdate()
        next.project = "nova_chat_wt_1"
        next.conversation = first.conversation
        next.client = .codex
        let resumed = try ledger.append(next)
        equal(resumed.taskID, opened.taskID)
        equal(resumed.project, "NovaChat")
        next.project = " \t"
        equal(try ledger.append(next).taskID, opened.taskID)
        first.project = "nova-chat-mono"
        first.conversation = "new"
        let second = try ledger.append(first)
        equal(second.project, "NovaChat")
        precondition(second.taskID != opened.taskID)

        // Simulate mixed spellings in a pre-existing private ledger, including two active tasks.
        var db: OpaquePointer?
        equal(sqlite3_open(ledger.file.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let legacy = """
            UPDATE events SET project=CASE seq WHEN 2 THEN 'nova-chat' WHEN 3 THEN 'Meridian'
                WHEN 4 THEN '/tmp/nova-chat-mono.git' ELSE project END;
            UPDATE events SET body=json_set(body, '$.project', project);
            """
        equal(sqlite3_exec(db, legacy, nil, nil, nil), SQLITE_OK)
        let before = try Data(contentsOf: ledger.file)
        let snapshot = try FactorySnapshot(ledger.histories())
        equal(snapshot.projects, ["NovaChat"])
        equal(snapshot.feed.map(\.project), Array(repeating: "NovaChat", count: 4))
        equal(try ledger.active(), snapshot.tasks.map(\.latest))
        let now = DigestWindow.rolling(hours: 1)
        equal(snapshot.summary(now, project: "Meridian").count, 0)
        for name in ["NovaChat", "nova-chat-mono", "nova_chat_wt_1", "/tmp/nova-chat.git", " \t\n"] {
            equal(snapshot.items(project: name).count, 2)
            equal(snapshot.recent(now, project: name), snapshot.feed)
            equal(snapshot.summary(now, project: name).count, 2)
            equal(snapshot.tasks.last?.summary(now, project: name)?.project, "NovaChat")
        }
        equal(try Data(contentsOf: ledger.file), before)
        next.project = "NOVA-CHAT"
        equal(try ledger.append(next).taskID, opened.taskID)

        first.project = "/tmp/Nova-Chat-monorepo.git"
        first.conversation = "from-path"
        equal(try ledger.append(first).project, "NovaChat")

        first.project = "NovaChat 官网"
        first.conversation = request.conversation
        let websiteTask = try ledger.append(first)
        precondition(websiteTask.taskID != opened.taskID)
        next.project = nil
        do {
            try ledger.append(next)
            preconditionFailure("A conversation shared by two projects needs a project or task ID")
        } catch is Problem {}
        next.project = "nova-chat-wt-publish"
        equal(try ledger.append(next).taskID, opened.taskID)
        print("PASS Projects · repository names, business domains, handoffs, menu, snapshots and unchanged legacy rows")
    }
}
