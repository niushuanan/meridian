import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testProjectRouting() async throws {
        let sample = ContextFixture()
        let profile = sample.profile
        defer { try? FileManager.default.removeItem(at: profile) }
        try sample.prepare()
        let stub = try AgentFixture.install(at: profile)
        let bridge = HarnessBridge(home: profile, cli: stub)
        let writer = RoomSummarizer(profile: profile, bridge: bridge)
        let map = RouterMap(profile: profile)
        let store = ConfigStore(profile: profile)
        let second = profile.appending(path: "Workshop")
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        let doc = sample.folder.appending(path: "README.md")
        try Data("# 扫描枪管理\npassword=private-example".utf8).write(to: doc)
        try store.update {
            $0.projects = [.init(id: "warehouse", name: "北仓作业", aliases: ["仓管端", "EchoCounter"])]
            $0.workspaces = [
                .init(id: "stock", path: sample.folder.path, name: "库房", projectID: "warehouse"),
                .init(id: "shop", path: second.path, name: "工单调度")
            ]
        }
        let cold = await ContextSnapshot.capture(profile: profile)
        equal(cold.index.projects.count, 2)
        for name in ["北仓作业", "库房", "仓管端"] {
            equal(cold.index.prefix.contains(name), true)
            equal(cold.contextualStrings.contains(name), true)
        }
        equal(cold.index.prefix.contains("扫描枪管理"), true)
        equal(cold.fallback(for: "工单调度加个新入口").first?.folderPath, second.path)
        equal(cold.clues(for: "仓管端增加一个样式").projects.first?.source.path, sample.folder.path)
        equal(map.file.exists, false)
        let first = try await writer.sync(profilesOnly: true, limit: 1)
        equal(first.profilesUpdated, 1)
        equal(first.profilesTotal, 2)
        equal(first.indexed, 0)
        let next = try await writer.sync(profilesOnly: true)
        equal(next.profilesUpdated, 1)
        equal(next.profilesIndexed, 2)
        equal(try await writer.sync(profilesOnly: true).profilesUpdated, 0)
        let recorded = try String(contentsOf: bridge.workspace.appending(path: "profiles"), encoding: .utf8)
        equal(recorded.contains("private-example"), false)
        let warm = await ContextSnapshot.capture(profile: profile)
        equal(warm.index.changes(from: cold.index)?.contains("货架校准"), true)
        equal(warm.index.changes(from: warm.index), "")
        equal(warm.contextualStrings.contains("BinLocator"), true)
        equal(warm.clues(for: "Locator").projects.count, 2)
        equal(warm.clues(for: "inLoc").projects.count, 2)
        equal(warm.clues(for: "hoCou").projects.first?.source.path, sample.folder.path)
        try Data("# 新版本\n多了盘点页".utf8).write(to: doc)
        equal(try await writer.sync(profilesOnly: true).profilesUpdated, 1)
        try store.update { $0.projects[0].aliases = ["仓库平板"] }
        let renamed = await ContextSnapshot.capture(profile: profile)
        equal(renamed.clues(for: "仓管端").projects.isEmpty, true)
        equal(renamed.clues(for: "hoCou").projects.isEmpty, true)
        equal(renamed.clues(for: "仓库平板").projects.first?.source.path, sample.folder.path)
        equal(renamed.clues(for: "盘点页").projects.first?.source.path, sample.folder.path)
        equal(renamed.clues(for: "inLoc").projects.map(\.source.path), [second.path])
        equal(try await writer.sync(profilesOnly: true).profilesUpdated, 1)
        let ready = try await writer.sync(profilesOnly: false, limit: 1)
        equal(ready.total, 2)
        equal(ready.indexed, 1)
        let initial = try map.read(warm.scope)
        guard let known = initial.records.values.first else { throw Problem("同步没有写入对话。") }
        equal(known.conversationId, sample.codex)
        try sample.database(".codex/thread_history_1.sqlite", """
            INSERT INTO thread_items VALUES('\(sample.codex)','userMessage',7,'{"content":[{"text":"盘点复核"}]}');
            """)
        let fair = try await writer.sync(profilesOnly: false, limit: 1)
        equal(fair.indexed, 2)
        let both = try map.read(warm.scope)
        equal(both.records[known.key]?.cursor, known.cursor)
        let final = try await writer.sync(backfill: true, profilesOnly: false)
        equal(final.updated, 1)
        equal(final.failures, 0)
        let refreshed = await ContextSnapshot.capture(profile: profile)
        let clues = refreshed.clues(for: "仓库平板的 Scanner")
        equal(clues.projects.first?.source.path, sample.folder.path)
        equal(clues.rooms.isEmpty, false)
        try checkCorrection(refreshed, profile: profile, other: second)
        let offline = profile.appending(path: "offline")
        try FileManager.default.moveItem(at: second, to: offline)
        let skipped = try await writer.sync(profilesOnly: true)
        equal(skipped.profilesTotal, 2)
        equal(skipped.profilesUpdated, 0)
        equal(try map.read(warm.scope).projects[second.path], both.projects[second.path])
        let unavailable = await ContextSnapshot.capture(profile: profile)
        equal(unavailable.clues(for: "蓝鲸").memory.first?["folder"], "~/Workshop")
        equal(unavailable.clues(for: "inLoc").projects.count, 2)
        try FileManager.default.moveItem(at: offline, to: second)
        equal(try await writer.sync(profilesOnly: true).profilesUpdated, 0)
        try store.update { $0.workspaces.removeLast() }
        _ = try await writer.sync(profilesOnly: true)
        let reduced = await ContextSnapshot.capture(profile: profile)
        equal(reduced.index.changes(from: refreshed.index), nil)
        equal(reduced.clues(for: "蓝鲸").memory.isEmpty, true)
        equal(try map.read(warm.scope).projects.count, 1)
        await bridge.shutdown()
        print("PASS Projects · cold start, dual search, incremental refresh, fair sync, choices and correction memory")
    }

    private func checkCorrection(_ snapshot: ContextSnapshot, profile: URL, other: URL) throws {
        let group = snapshot.candidates.filter { $0.folderPath != other.path }
        let alternative = snapshot.candidates.first { $0.folderPath == other.path }!
        let choices = group.prefix(3).map { RouteChoice($0, entry: ["evidenceTier": "unique_topic_match"]) }
        let clues = snapshot.clues(for: "工单调度也需要这个")
        var plan = RoutePlan(choices: choices, matched: true)
        let original = plan.diversified(in: snapshot, clues: clues, fallback: [], text: "").candidates
        equal(original, plan.candidates)
        plan.uncertain = true
        let split = plan.diversified(in: snapshot, clues: clues, fallback: [], text: "")
        equal(split.candidates.prefix(2), original.prefix(2))
        equal(split.candidates.last?.folderPath, other.path)
        let weak = RoutePlan(choices: group.prefix(3).map { RouteChoice($0) }, matched: true)
        equal(weak.diversified(in: snapshot, clues: clues, fallback: [], text: "").candidates.last?.folderPath, other.path)
        let local = weak.diversified(in: snapshot, clues: .init(), fallback: [alternative], text: "Workshop 也要改")
        equal(local.candidates.last?.folderPath, other.path)
        equal(QuickRouter.topic("解决访客二维码跨零点打不开问题"), "解决访客二维码跨零点打不开")
        let corrected = RoutePlan(choices: [choices[0], choices[1], RouteChoice(alternative)], matched: true)
        let feedback = RouterFeedback(plan: corrected, spoken: "")
        let prompt = "蓝鲸 车间排期 password=never-show 请帮我看看"
        feedback.record(profile: profile, target: group[1], prompt: prompt)
        equal(snapshot.clues(for: "蓝鲸").memory.isEmpty, true)
        for _ in 0..<2 { feedback.record(profile: profile, target: alternative, prompt: prompt) }
        equal(snapshot.clues(for: "蓝鲸").memory.first?["times"], "2")
        equal(snapshot.clues(for: "蓝鲸").memory.first?["folder"], "~/Workshop")
        equal(snapshot.clues(for: "另一个问题").memory.isEmpty, true)
        let map = RouterMap(profile: profile)
        func stored() throws -> [String] {
            try Database.readSQLite(.file(map.file)) { db in
                var rows = [String]()
                try db.query("SELECT term FROM route_memory") { rows.append($0.text(0)) }
                return rows
            }
        }
        let terms = try stored()
        equal(terms.count <= 4, true)
        equal(terms.joined().contains("never"), false)
        equal(terms.contains(prompt), false)
        let db = try RouterMap.Writer(map.file)
        for i in 0...128 {
            let suffix = String(UnicodeScalar(97 + i / 26)!) + String(UnicodeScalar(97 + i % 26)!)
            try RouteMemory.learn("area" + suffix, path: other.path, db: db)
        }
        equal(try stored().count, 128)
        equal(snapshot.clues(for: "蓝鲸").memory.isEmpty, true)
        feedback.record(profile: profile, target: alternative, prompt: prompt)
        equal(snapshot.clues(for: "蓝鲸").memory.first?["times"], "1")
    }
}
