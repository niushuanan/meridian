import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testIncrementalSummaries() async throws {
        try await checkProfileSync()
        let fixture = ContextFixture()
        let root = fixture.profile
        defer { try? FileManager.default.removeItem(at: root) }
        try fixture.prepare()
        let stub = try AgentFixture.install(at: root)
        try fixture.database(".codex/thread_history_1.sqlite", """
            ALTER TABLE thread_items ADD COLUMN item_id;
            UPDATE thread_items SET item_id = 'item-' || rollout_ordinal;
            CREATE TABLE thread_turns(thread_id,final_agent_item_id);
            INSERT INTO thread_turns VALUES('\(fixture.codex)','item-4');
            """)
        let source = ContextTranscript(profile: root)
        let log = source.antigravityFile(fixture.ag)!
        func append(_ data: String, to url: URL) throws {
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            try file.seekToEnd()
            try file.write(contentsOf: Data((data + "\n").utf8))
        }
        try append(#"{"step_index":12,"type":"USER_INPUT","source":"USER_EXPLICIT","content":"库存盘点"}"#, to: log)
        let bridge = HarnessBridge(home: root, cli: stub)
        let writer = RoomSummarizer(profile: root, bridge: bridge)
        let map = RouterMap(profile: root)
        try checkSyncCommand(root, profilesOnly: true)
        equal(bridge.workspace.appending(path: "summaries").exists, false)
        let existing = try await writer.sync(profilesOnly: true)
        equal(existing.profilesUpdated, 0)
        equal(existing.profilesIndexed, 1)
        equal(try await writer.sync(backfill: true), 2)
        let scope = try ContextProbe(profile: root).scope()
        let initial = try map.read(scope)
        equal(initial.projects.count, 1)
        equal(initial.projects[fixture.folder.path]?.summary.product, "仓储工作台")
        let codex = initial.records["codex:" + fixture.codex]
        let ag = initial.records["antigravity:" + fixture.ag]
        equal(initial.records.count, 2)
        equal(codex?.cursor.ordinal, 6)
        equal(ag?.cursor.ordinal, 12)
        equal(ag?.cursor.offset, FileStamp(log)?.size)
        func prompts() throws -> [String] {
            try String(contentsOf: bridge.workspace.appending(path: "summaries"), encoding: .utf8)
                .split(separator: "\n").map(String.init)
        }
        let inputs = try prompts()
        equal(inputs.count, 2)
        let all = inputs.joined()
        try require(all.contains("已调整") && all.contains("调低 延时") && all.contains("库存盘点")
                    && all.contains("扫码 失败"), "漏掉了明确的提问或最终回复。")
        for noise in ["正在调整", "private-example", "不可见", "内部流程", "会话初始化确认"] {
            equal(all.contains(noise), false)
        }
        // Metadata can advance while only a tool reports progress. No new prompt is warranted.
        try fixture.database(".codex/state_5.sqlite", "UPDATE threads SET updated_at_ms=updated_at_ms+10")
        try append(#"{"step_index":12,"type":"USER_INPUT","source":"USER_EXPLICIT","content":"重复步骤"}"#, to: log)
        try append(#"{"step_index":13,"type":"TOOL","content":"工具输出"}"#, to: log)
        equal(try await writer.sync(), 0)
        equal(try await writer.sync(backfill: true), 0)
        equal(try prompts(), inputs)
        equal(try map.read(scope).version, initial.version)
        try append(#"{"step_index":14,"type":"PLANNER_RESPONSE","content":"盘点完成"}"#, to: log)
        try fixture.database(".codex/thread_history_1.sqlite", """
            INSERT INTO thread_items VALUES('\(fixture.codex)','userMessage',7,'{"content":[{"text":"追加检查"}]}','item-7');
            """)
        try fixture.database(".codex/state_5.sqlite", "UPDATE threads SET updated_at_ms=updated_at_ms+10")
        // The first reply lacks required fields. Only that conversation should be retried.
        equal(try await writer.sync(), 1)
        let partial = try map.read(scope)
        equal(partial.records["codex:" + fixture.codex]?.cursor, codex?.cursor)
        equal(partial.records["codex:" + fixture.codex]?.summary, codex?.summary)
        equal(partial.records["antigravity:" + fixture.ag]?.cursor.ordinal, 14)
        let changes = try prompts().dropFirst(2)
        equal(changes.count, 2)
        equal(changes.contains { $0.contains("盘点完成") }, true)
        equal(changes.first?.contains("追加检查"), true)
        equal(changes.contains { $0.contains("调低 延时") || $0.contains("重复步骤") || $0.contains("库存盘点") }, false)
        equal(try await writer.sync(), 1)
        equal(try prompts().last, changes.first)
        let next = try map.read(scope)
        equal(next.records["codex:" + fixture.codex]?.cursor.ordinal, 7)
        equal(next.records["codex:" + fixture.codex]?.summary?.originAnchor, codex?.summary?.originAnchor)
        equal(next.records["codex:" + fixture.codex]?.summary?.milestones, ["确认范围", "完成复测"])
        // No state_5 update accompanies this late final answer.
        try fixture.database(".codex/thread_history_1.sqlite", """
            INSERT INTO thread_items VALUES('\(fixture.codex)','agentMessage',8,'{"text":"延迟到达的最终回复"}','item-8');
            INSERT INTO thread_turns VALUES('\(fixture.codex)','item-8');
            """)
        _ = try await writer.sync()
        equal(try map.read(scope).records["codex:" + fixture.codex]?.cursor.ordinal, 8)
        let late = try prompts()
        equal(late.count, 6)
        equal(late.last?.contains("延迟到达的最终回复"), true)
        equal(late.last?.contains("追加检查"), false)
        equal(try await writer.sync(), 0)
        equal(try prompts(), late)
        try RouterScope(folders: []).save(profile: root)
        try append(#"{"step_index":15,"type":"PLANNER_RESPONSE","content":"不在范围"}"#, to: log)
        equal(try await writer.sync(backfill: true), 0)
        equal(try prompts(), late)
        let stale = try Database.readSQLite(.file(map.file)) { db in
            var rows = [Int64]()
            for table in ["projects", "project_words", "project_parts"] {
                try db.query("SELECT count(*) FROM \(table)") { rows.append($0.number(0)) }
            }
            return rows
        }
        equal(stale, [0, 0, 0])
        await bridge.shutdown()
        try RouterScope(folders: [.init(.antigravity, path: fixture.folder.path)]).save(profile: root)
        try checkSyncCommand(root)
        equal(try prompts().count, late.count + 1)

        let path = root.appending(path: ".codex/rollout-example.jsonl")
        try Data("""
            {"type":"event_msg","payload":{"type":"user_message","message":"恢复历史"}}
            {"type":"response_item","payload":{"type":"message","role":"assistant","phase":"final_answer","content":[{"text":"完成恢复"}]}}

            """.utf8).write(to: path)
        let target = RouterCandidate(client: .codex, folderPath: fixture.folder.path, conversationId: "unprojected")
        let hit = ContextProbe.Hit(candidate: target, rollout: path.path)
        let fallback = try source.delta(hit, after: .init())
        equal(fallback.messages.compactMap { $0["text"] }, ["恢复历史", "完成恢复"])
        equal(try source.delta(hit, after: fallback.cursor).messages.count, 0)
        try append(#"{"payload":{"type":"user_message","message":"追问"}}"#, to: path)
        equal(try source.delta(hit, after: fallback.cursor).messages.compactMap { $0["text"] }, ["追问"])
        print("PASS Summaries · Helium xhigh, per-thread retry, late finals, step and byte cursors, rollout fallback, no-op and scope")
    }

    private func checkProfileSync() async throws {
        let start = ContinuousClock.now
        let mixed = RoomSummarizer.Budget(backfill: false, reserveRooms: true, now: start)
        equal(mixed.deadline(forProfile: true, now: start), start + .seconds(55))
        equal(mixed.deadline(forProfile: true, now: start + .seconds(48)), start + .seconds(55))
        equal(mixed.deadline(forProfile: false, now: start), start + .seconds(25))
        equal(mixed.deadline(forProfile: false, now: start + .seconds(55)), start + .seconds(80))
        let single = RoomSummarizer.Budget(backfill: false, reserveRooms: false, now: start)
        equal(single.deadline(forProfile: true, now: start), start + .seconds(55))
        equal(single.deadline(forProfile: true, now: start + .seconds(48)), start + .seconds(80))
        let manual = RoomSummarizer.Budget(backfill: true, reserveRooms: true)
        equal(manual.deadline(forProfile: true), nil)
        equal(manual.deadline(forProfile: false), nil)

        var failure = RoomSummarizer.Progress()
        failure.record(Problem("连接失败，REDIS_PASS=demo，请重试"))
        failure.record(Problem("另一个错误"))
        equal(failure.failures, 2)
        equal(failure.firstError, "连接失败，〔已隐藏〕，请重试")

        let fixture = ContextFixture()
        let root = fixture.profile
        defer { try? FileManager.default.removeItem(at: root) }
        try fixture.prepare()
        let stub = try AgentFixture.install(at: root)
        let store = ConfigStore(profile: root)
        var config = try store.update {
            $0.routing.contextSources = []
            $0.workspaces = [.init(id: "offline", path: fixture.folder.path, name: "模拟画像失败")]
        }
        equal(config.hasRouterContent, true)
        config.workspaces[0].agentAliases = ["other": "未启用"]
        equal(config.hasRouterContent, false)
        config.workspaces[0].agentAliases = [:]
        config.workspaces[0].enabled = false
        equal(config.hasRouterContent, false)
        config.routing.contextSources = config.routeAgents.map(\.id)
        equal(config.hasRouterContent, true)
        config.workspaces[0].enabled = true
        config.agents = []
        equal(config.hasRouterContent, false)

        let bridge = HarnessBridge(home: root, cli: stub)
        let writer = RoomSummarizer(profile: root, bridge: bridge)
        let failed = try await writer.sync(profilesOnly: false)
        equal(failed.total, 0)
        equal(failed.failures, 1)
        equal(failed.firstError, failure.firstError)
        do {
            _ = try await writer.sync(backfill: true)
            throw Problem("全部失败时没有向页面返回错误。")
        } catch let error as Problem {
            try require(error.localizedDescription == failure.firstError,
                        "摘要重试未返回原始错误，实际收到 \(Evidence.redact(error.localizedDescription))")
        }
        try store.update { $0.workspaces[0].name = "盘点台" }
        equal(try await writer.sync(backfill: true), 1)
        equal(try await writer.sync(), 0)
        equal(bridge.workspace.appending(path: "summaries").exists, false)
        await bridge.shutdown()
        print("PASS Profile sync · 80s total, 55s per profile, 25s per room, no history, redacted failures and retry")
    }

    private func checkSyncCommand(_ profile: URL, profilesOnly: Bool = false) throws {
        let executable = ProcessInfo.processInfo.environment["MERIDIAN_TEST_BINARY"]!
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        let flags = profilesOnly ? ["--backfill", "--profiles-only", "--limit", "1"] : []
        process.arguments = ["router", "sync"] + flags + ["--json"]
        process.environment = ["MERIDIAN_TEST_HOME": profile.path, "HOME": profile.path, "TMPDIR": profile.path + "/",
                               "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        process.currentDirectoryURL = profile
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        try process.run()
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        equal(process.terminationStatus, 0)
        let data = object(bytes)?["data"] as? [String: Any]
        equal(data?.number("updated"), 0) // The stub confirms an already-recorded milestone.
        equal(data?.number("failures"), 0)
        equal(data?.number("profilesUpdated"), 1)
        equal(data?.number("profilesIndexed"), 1)
        equal(data?.number("profilesTotal"), 1)
        equal(data?.number("indexed"), profilesOnly ? 0 : 1)
        equal(data?.number("total"), profilesOnly ? 2 : 1)
    }
}
