import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testContext() async throws {
        let sample = ContextFixture()
        defer { try? FileManager.default.removeItem(at: sample.profile) }
        try sample.prepare()
        let snapshot = await ContextSnapshot.capture(profile: sample.profile)
        let rows = snapshot.candidates
        equal(rows.count, 4)
        equal(rows.filter(\.isNew).count, 2)
        equal(rows.filter { !$0.isNew }.map(\.meridianTaskId), ["ongoing", "ongoing"])
        equal(rows.first { $0.conversationId == sample.ag }?.displayLabel, "Antigravity / 春 季 / 扫码方式")
        equal(rows.first { $0.conversationId == sample.codex }?.displayLabel, "Codex / 春 季 / 修复重连")
        equal(snapshot.contextualStrings.contains("春 季"), true)
        equal(snapshot.index.prefix.contains("盘点") && snapshot.index.prefix.contains("出库"), true)
        equal(snapshot.index.prefix.contains(sample.profile.path), false)
        let route = snapshot.fallback(for: "修复重连")
        equal(route.count, 3)
        equal(route.first?.client, .antigravity)
        equal(snapshot.fallback(for: "Codex 修复重连").first?.conversationId, sample.codex)
        let target = await snapshot.resolve(client: .antigravity, conversationId: "", projectId: "alpha", folderPath: "~/Workspace/春 季")
        equal(target?.displayLabel, "Antigravity / 春 季 / 新对话")
        let probe = ContextProbe(profile: sample.profile)
        let hits = try probe.search(query: "Scanner")
        equal(hits.map { $0["conversationId"] }, [sample.ag])
        equal(hits.first?["snippet"]?.contains("checkout"), true)
        equal(try probe.search(query: "商品页", client: "codex").first?["projectId"], "beta")
        equal(try probe.search(query: "重连", client: "codex", limit: 1).first?["conversationId"], sample.codex)
        let past = ContextSnapshot(candidates: [], profile: sample.profile)
        equal(await past.resolve(client: .antigravity, conversationId: sample.ag)?.lastUserQuestion, "扫码 失败")
        equal(await past.resolve(client: .codex, conversationId: sample.archived), nil)
        equal(await past.resolve(client: .codex, conversationId: sample.cli), nil)
        equal(await past.resolve(client: .antigravity, conversationId: sample.bridge), nil)
        let turns = try probe.messages(client: "antigravity", conversationId: sample.ag)
        equal(turns.compactMap { $0["role"] }, ["user", "assistant"])
        equal(turns.last?["text"], "已修复 〔已隐藏〕")
        equal(try probe.messages(client: "codex", conversationId: sample.codex, lastN: 1).compactMap { $0["text"] },
              ["调低 延时", "已调整"])
        try sample.database(".codex/thread_history_1.sqlite", """
            INSERT INTO thread_items VALUES('init','userMessage',1,'{"content":[{"text":"核对周报口径"}]}');
            """)
        let refreshed = await ContextSnapshot.capture(profile: sample.profile)
        equal(refreshed.candidates.first { $0.conversationId == "init" }?.summaryText, "核对周报口径")
        try await checkManualFolders(sample)
        print("PASS Router · desktop snapshots, active handoff, reverse transcripts, indexed search and local target checks")
    }

    private func checkManualFolders(_ sample: ContextFixture) async throws {
        let store = ConfigStore(profile: sample.profile)
        let manual = sample.profile.appending(path: "Manual")
        try FileManager.default.createDirectory(at: manual, withIntermediateDirectories: true)
        try store.update {
            $0.projects = [.init(id: "studio", name: "Studio")]
            $0.workspaces = [.init(id: "shared", path: sample.folder.path + "/.", name: "共用目录", projectID: "studio"),
                             .init(id: "added", path: "~/Manual", name: "手动添加", agentAliases: ["codex": ""])]
            $0.monitor.dispatchAgentID = "codex"
        }
        let rows = await ContextSnapshot.capture(profile: sample.profile).candidates.filter(\.isNew)
        equal(rows.count, 3)
        equal(rows.filter { $0.folderPath == sample.folder.path }.map(\.projectId).sorted(), ["alpha", "beta"])
        equal(rows.filter { $0.folderPath == manual.path }.map(\.client), [.codex])
        let routing = BoardRouting(profile: sample.profile)
        equal(try routing.options().contains { $0.plan.workspace == manual.path }, true)
        var scope = try RouterScope.read(sample.profile)!
        scope.folders[0].enabled = false
        try scope.save(profile: sample.profile)
        let split = try store.load().workspaces.filter { $0.path == sample.folder.path }
        equal(split.map(\.name), ["共用目录", "共用目录"])
        equal(split.map(\.projectID), ["studio", "studio"])
        equal(split[0].id == split[1].id, false)

        try store.update { config in
            let i = config.workspaces.firstIndex { $0.id == split[1].id }!
            config.workspaces[i].trackEfficiency = false
            config.workspaces[i].ciAdapter = .codeup
            config.workspaces[i].keychainService = "Studio CI"
        }
        scope.folders[0].enabled = true
        try scope.save(profile: sample.profile)
        let merged = try store.load().workspaces.filter { $0.path == sample.folder.path }
        equal(merged.map(\.id), [split[1].id])
        equal(merged.first?.trackEfficiency, false)
        equal(merged.first?.ciAdapter, .codeup)
        equal(merged.first?.keychainService, "Studio CI")
    }
}
