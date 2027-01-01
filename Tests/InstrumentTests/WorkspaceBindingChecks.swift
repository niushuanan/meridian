import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testWorkspaceBinding() async throws {
        let sample = ContextFixture()
        let profile = sample.profile, repo = sample.folder
        defer { try? FileManager.default.removeItem(at: profile) }
        try sample.prepare()
        func git(_ arguments: String...) throws {
            _ = try EfficiencyProcess("git", profile: profile, seconds: 8).output(["-C", repo.path] + arguments)
        }
        try git("init", "-b", "trunk")
        try git("-c", "user.name=Reviewer", "-c", "user.email=test@example.invalid", "commit", "--allow-empty", "-m", "原稿")
        let tree = profile.appending(path: "store-wt/receipt")
        try git("worktree", "add", "-b", "receipt", tree.path)
        try sample.database(".codex/state_5.sqlite", """
            UPDATE threads SET cwd='\(tree.path)' WHERE id='\(sample.codex)';
            INSERT INTO threads(id,title,cwd) VALUES('another','同目录其他任务','\(tree.path)');
            """)
        try RouterScope(folders: [.init(.codex, path: repo.path)]).save(profile: profile)
        let ledger = FactoryLedger(root: profile.appending(path: "Library/Application Support/BigBrother"))
        let probe = ContextProbe(profile: profile)
        equal(try probe.scope().allows(.codex, tree.path, conversation: sample.codex), false)
        var input = WorkUpdate()
        input.client = .codex
        input.project = "门店"
        input.title = "核对新订单"
        input.conversation = sample.codex
        input.workspace = tree.path
        let task = try ledger.append(input).taskID
        let sibling = profile.appending(path: "store-wt/stock")
        try git("worktree", "add", "-b", "stock", sibling.path)
        var second = input
        second.id = task
        second.conversation = "inventory"
        second.workspace = sibling.path
        equal(try ledger.append(second).branch, "stock")
        input.id = task
        input.workspace = nil
        let resumed = try ledger.append(input)
        try require(resumed.workspace == tree.path && resumed.branch == "receipt", "再次打卡继承了并行会话的目录或分支")
        let scope = try probe.scope()
        equal(scope.allows(.codex, sibling.path, conversation: "inventory", task: task), true)
        equal(scope.allows(.codex, tree.path, conversation: sample.codex, task: task), true)
        equal(scope.allows(.codex, tree.path, conversation: sample.codex, task: "other"), false)
        equal(scope.allows(.codex, tree.path, conversation: "another"), false)
        equal(scope.allows(.antigravity, tree.path, conversation: sample.codex), false)
        equal(try RouterScope.read(profile)?.folders.map(\.path), [repo.path])
        try ConfigStore(profile: profile).update { $0.monitor.dispatchAgentID = "codex" }
        let routing = BoardRouting(profile: profile)
        let target = BoardRoutePlan(workspace: tree.path, conversationID: sample.codex, collab: .init(rawValue: ""))
        let candidate = RouterCandidate(client: .codex, folderPath: tree.path, conversationId: sample.codex)
        let brief = ConversationSummary(originAnchor: "订单", milestones: [], currentFocus: "复核", keywords: [])
        try RouterMap(profile: profile).save(.init(candidate, alias: "", summary: brief, cursor: .init()), replacing: nil)
        equal(try routing.options().first { $0.plan.conversationID == sample.codex }?.summary, brief.headline)
        equal(routing.resolve(target, defaultWorkspace: "").plan.conversationID, sample.codex)
        let snapshot = await ContextSnapshot.capture(profile: profile)
        equal(snapshot.candidates.first { $0.conversationId == sample.codex }?.meridianTaskId, task)
        equal(snapshot.candidates.contains { $0.conversationId == "another" }, false)
        equal(try WorkspaceBinding.destination(parent: repo.path, proposed: tree.path,
                                               access: .verify, profile: profile), tree.path)
        try Data("未提交".utf8).write(to: repo.appending(path: "draft"))
        equal(try WorkspaceBinding.destination(parent: repo.path, proposed: tree.path,
                                               access: .verify, profile: profile), repo.path)
        do {
            _ = try WorkspaceBinding.destination(parent: repo.path, proposed: tree.path, access: .confirm, profile: profile)
            preconditionFailure("遗漏了未提交的修改")
        } catch let error as Problem { equal(error.localizedDescription.contains("未提交"), true) }
        try await ledger.finish(task)
        equal(routing.resolve(target, defaultWorkspace: "").error != nil, true)
        equal(try probe.scope().allows(.codex, tree.path, conversation: sample.codex), false)
        print("PASS Workspace binding · exact live conversation, private sibling, dirty review shares originals, closing revokes access")
    }
}
