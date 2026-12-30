import Foundation
import SQLite3
@testable import Instrument
@testable import WorkbenchCore

struct ContextFixture {
    let profile = Core.scratch.appending(path: UUID().uuidString)
    let ag = UUID().uuidString.lowercased(), codex = UUID().uuidString.lowercased()
    let archived = UUID().uuidString.lowercased(), bridge = UUID().uuidString.lowercased()
    let cli = UUID().uuidString.lowercased()
    var folder: URL { profile.appending(path: "Workspace/春 季") }

    func database(_ path: String, _ sql: String) throws {
        let file = profile.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        guard sqlite3_open(file.path, &db) == SQLITE_OK else { throw Problem("无法创建路由样本。") }
        defer { sqlite3_close(db) }
        if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK { throw Problem(String(cString: sqlite3_errmsg(db))) }
    }

    func prepare() throws {
        let fm = FileManager.default
        func make(_ path: String) throws -> URL {
            let file = profile.appending(path: path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            return file
        }
        func write(_ path: String, _ text: String) throws {
            try Data(text.utf8).write(to: make(path))
        }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.absoluteString
        try write(".gemini/config/projects/a.json", """
            {"id":"alpha","name":"春季活动","projectResources":{"resources":[{"gitFolder":{"folderUri":"\(path)"}},{"folderUri":"file:///ignored"}]}}
            """)
        try write(".gemini/config/projects/b.json", """
            {"id":"bridge","name":"后台桥","sidecar":{},"projectResources":{"resources":[{"folderUri":"\(path)"}]}}
            """)
        try write(".gemini/config/demo-coord/board.json", """
            {"tasks":{"one":{"owner":"\(codex)","areas":["出库"]}},"locks":{"x":{"holder":"\(ag)","topic":"盘点"}}}
            """)
        try database(".gemini/antigravity/conversation_summaries.db", """
            CREATE TABLE conversation_summaries(conversation_id PRIMARY KEY,title,workspace_uris,project_id,
              last_modified_time DEFAULT '2026-12-15 10:00:00.123456+08:00',parent_conversation_id DEFAULT '',
              nesting_depth DEFAULT 0,killed DEFAULT 0,source DEFAULT '');
            INSERT INTO conversation_summaries(conversation_id,title,workspace_uris,project_id,source) VALUES
              ('\(ag)','扫码方式','','alpha','desktop'),
              ('\(bridge)','后台工作','["\(path)"]','bridge','desktop'),
              ('cli','路由会话','["\(path)"]','alpha','CORTEX_TRAJECTORY_SOURCE_CLI'),
              ('default','命令行','["\(path)"]','default-cli-project','');
            INSERT INTO conversation_summaries(conversation_id,project_id,nesting_depth) VALUES('sub','alpha',1);
            CREATE VIRTUAL TABLE conversations_fts USING fts5(conversation_id UNINDEXED,user_body);
            INSERT INTO conversations_fts VALUES('\(ag)','Scanner checkout'),('cli','Scanner cli');
            """)
        let longTool = String(repeating: "x", count: 380_000)
        try write(".gemini/antigravity/brain/\(ag)/.system_generated/logs/transcript.jsonl", """
            {"type":"USER_INPUT","source":"USER_EXPLICIT","content":"<USER_REQUEST>扫码    失败</USER_REQUEST>环境文字"}
            {"type":"PLANNER_RESPONSE","content":"正在排查"}
            {"type":"PLANNER_RESPONSE","thinking":"不可见","content":"已修复 password=private-example"}
            {"type":"USER_INPUT","source":"SYSTEM","content":"内部流程"}
            {"type":"GENERIC","content":"\(longTool)"}

            """)
        try database(".codex/state_5.sqlite", """
            CREATE TABLE projects(id,name);
            CREATE TABLE project_roots(project_id,position,path);
            INSERT INTO projects VALUES ('beta','商品页');
            INSERT INTO project_roots VALUES ('beta',0,'\(folder.path)'),('beta',1,'/ignored');
            CREATE TABLE threads(id PRIMARY KEY,updated_at_ms DEFAULT 1800000000000,cwd DEFAULT '\(folder.path)',name,title,
              rollout_path DEFAULT '',first_user_message DEFAULT '',preview DEFAULT '有消息',attached_thread_parent_id,
              source DEFAULT 'vscode',thread_source,archived DEFAULT 0);
            INSERT INTO threads(id,title,thread_source,archived) VALUES
              ('\(codex)','修复重连',NULL,0),('\(archived)','已归档',NULL,1),
              ('review','内部','guardian_review',0),('child','开发助手','subagent',0),
              ('init','会话初始化确认：仅回复 OK',NULL,0);
            INSERT INTO threads(id,title,source,updated_at_ms) VALUES ('\(cli)','终端重连','cli',1900000000000);
            CREATE INDEX idx_threads_interactive_updated_at_ms ON threads(archived,updated_at_ms DESC,id DESC)
              WHERE archived=0 AND preview<>'' AND attached_thread_parent_id IS NULL
              AND source IN ('cli','vscode','{"custom":"atlas"}','{"custom":"chatgpt"}');
            """)
        try database(".codex/thread_history_1.sqlite", """
            CREATE TABLE thread_items(thread_id,item_type,rollout_ordinal,item_json);
            CREATE INDEX idx_thread_items_user_messages ON thread_items(thread_id,rollout_ordinal) WHERE item_type='userMessage';
            INSERT INTO thread_items VALUES
              ('\(codex)','userMessage',1,'{"content":[{"text":"上一个问题"}]}'),
              ('\(codex)','userMessage',2,'{"content":[{"text":"调低"},{"text":"延时"}]}'),
              ('\(codex)','agentMessage',3,'{"text":"正在调整"}'),
              ('\(codex)','agentMessage',4,'{"text":"已调整"}'),
              ('\(codex)','userMessage',6,'{"content":[{"text":"会话初始化确认：仅回复 OK"}]}'),
              ('\(codex)','userMessage',5,'{"content":[{"text":"<send_user_message_question_reply>"}]}');
            """)
        let ledger = FactoryLedger(root: profile.appending(path: "Library/Application Support/BigBrother"))
        var update = WorkUpdate()
        update.id = "ongoing"
        update.title = "扫码重连"
        update.project = "商品页"
        update.client = .antigravity
        update.conversation = ag
        try ledger.append(update)
        update.client = .codex
        update.conversation = codex
        try ledger.append(update)
        update.id = "earlier"
        try ledger.append(update)
        update.state = .done
        try ledger.append(update, closing: true)
    }
}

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
        equal(rows.first { $0.conversationId == sample.ag }?.displayLabel, "Antigravity / 春 季 - 扫码方式")
        equal(rows.first { $0.conversationId == sample.codex }?.displayLabel, "Codex / 春 季 - 修复重连")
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
        print("PASS Router · desktop snapshots, active handoff, reverse transcripts, indexed search and local target checks")
    }
}
