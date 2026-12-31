import Foundation
import SQLite3
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testMCP(binary: URL, root: URL, forbidden: [String], archivedID: String) throws {
        try runMCP(binary: binary, root: root, forbidden: forbidden, archivedID: archivedID)
        let sample = ContextFixture()
        defer { try? FileManager.default.removeItem(at: sample.profile) }
        try sample.prepare()
        try Data("let alert = \"连接已过期\"".utf8).write(to: sample.folder.appending(path: "Access.swift"))
        let target = RouterCandidate(client: .codex, folderPath: sample.folder.path, conversationId: sample.codex)
        let summary = ConversationSummary(originAnchor: "出库扫码", milestones: ["接入重连"], currentFocus: "盘点", keywords: ["Scanner"])
        let record = SummaryRecord(target, alias: "", summary: summary, cursor: .init())
        let map = RouterMap(profile: sample.profile)
        try map.save(record, replacing: nil)
        try RouteMemory.learn("纸船那边看看", path: sample.folder.path, db: RouterMap.Writer(map.file))
        try runMCP(binary: binary, root: sample.profile, forbidden: forbidden, archivedID: archivedID, router: sample)
    }

    private func runMCP(binary: URL, root: URL, forbidden: [String], archivedID: String, router: ContextFixture? = nil) throws {
        typealias Row = [String: Any]
        let thread = try router == nil ? codexSources(root) : ""
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = binary
        process.arguments = router == nil ? ["mcp"] : ["mcp", "--router"]
        process.currentDirectoryURL = root
        process.environment = ["MERIDIAN_TEST_HOME": root.path, "HOME": root.path,
                               "MERIDIAN_CONTEXT": "interactive",
                               "TMPDIR": FileManager.default.temporaryDirectory.path + "/", "PATH": "/usr/bin:/bin"]
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        var sequence = 0
        @discardableResult
        func frame(_ method: String, _ params: Row = [:], notify: Bool = false) throws -> Row {
            var request: Row = ["jsonrpc": "2.0", "method": method, "params": params]
            if !notify { sequence += 1; request["id"] = sequence }
            try input.fileHandleForWriting.write(contentsOf: JSONSerialization.data(withJSONObject: request) + Data([10]))
            if notify { return [:] }
            var bytes = Data()
            repeat {
                let chunk = output.fileHandleForReading.availableData
                guard !chunk.isEmpty else { throw Problem("MCP 提前退出。") }
                bytes.append(chunk)
            } while bytes.last != 10
            guard let reply = object(bytes), reply.text("jsonrpc") == "2.0", reply.number("id") == sequence else {
                throw Problem("MCP 标准输出混入非协议内容。")
            }
            return reply
        }
        @discardableResult
        func call(_ name: String, _ args: Row = [:], fails: Bool = false) throws -> Row {
            let reply = try frame("tools/call", ["name": "meridian_" + name, "arguments": args])
            let result = reply["result"] as? Row ?? [:]
            if fails { equal(result["isError"] as? Bool, true); return result }
            guard let data = result["structuredContent"] as? Row, result["isError"] == nil else {
                throw Problem("MCP \(name) 没有返回结构化结果。")
            }
            return data
        }
        let hello = try frame("initialize", ["protocolVersion": "2025-06-18", "capabilities": Row()])
        equal((hello["result"] as? Row)?.text("protocolVersion"), "2025-06-18")
        try frame("notifications/initialized", notify: true)
        let catalog = try frame("tools/list")["result"] as? Row
        let tools = catalog?["tools"] as? [Row]
        func finish() throws {
            try input.fileHandleForWriting.close()
            equal(output.fileHandleForReading.readDataToEndOfFile().count, 0)
            process.waitUntilExit()
            equal(process.terminationStatus, 0)
        }
        if let router {
            equal(tools?.map { $0.text("name") }.sorted(), ["meridian_probe_workspace", "meridian_read_transcript", "meridian_search_context",
                  "meridian_search_rooms", "meridian_work_inspect", "meridian_work_list"])
            equal(tools?.allSatisfy { ($0["annotations"] as? Row)?["readOnlyHint"] as? Bool == true }, true)
            let probe = try call("probe_workspace", ["query": "连接已过期"])["hits"] as? [Row]
            equal(probe?.first?.text("relativePath"), "Access.swift")
            equal(probe?.first?.text("folderPath"), "~/Workspace/春 季")
            equal((try call("probe_workspace", ["query": "连接已过期", "folder": "../"])["hits"] as? [Row])?.count, 0)
            let hits = try call("search_context", ["query": "Scanner"])["candidates"] as? [Row]
            equal(hits?.first?.text("conversationId"), router.ag)
            let messages = try call("read_transcript", ["client": "codex", "conversationId": router.codex])["messages"] as? [Row]
            equal(messages?.last?.text("text"), "已调整")
            equal((try call("work_list")["tasks"] as? [Row])?.first?.text("id"), "ongoing")
            let found = try call("search_rooms", ["query": "Scanner"])["candidates"] as? [Row]
            equal(found?.first?.text("summary").contains("接入重连"), true)
            let remembered = try call("search_rooms", ["query": "纸船", "client": "codex"])["历史改选参考"] as? [Row]
            equal(remembered?.first?.text("folder"), "~/Workspace/春 季")
            equal(try call("search_rooms", ["query": "另一个需求"])["历史改选参考"] == nil, true)
            let scope = RouterScope(folders: [.init(.antigravity, path: router.folder.path)])
            try scope.save(profile: root)
            equal((try call("search_rooms", ["query": "Scanner"])["candidates"] as? [Row])?.count, 0)
            equal(try call("search_rooms", ["query": "纸船", "client": "codex"])["历史改选参考"] == nil, true)
            let tasks = try call("work_inspect", ["id": "ongoing"])["tasks"] as? [Row]
            equal((tasks?.first?["sources"] as? [Row])?.map { $0.text("conversationId") }, [router.ag])
            try call("work_inspect", ["id": "earlier"], fails: true)
            let ledger = FactoryLedger(root: root.appending(path: "Library/Application Support/BigBrother"))
            var update = WorkUpdate()
            update.id = "ongoing"
            update.client = .codex
            update.conversation = router.codex
            update.note = "范围外的接力进展"
            update.state = .blocked
            update.progress = 70
            try ledger.append(update)
            equal((try call("work_list", ["state": "working"])["tasks"] as? [Row])?.count, 0)
            let blocked = try call("work_list", ["state": "blocked"])["tasks"] as? [Row]
            equal(blocked?.first?.text("state"), "blocked")
            equal(blocked?.first?.number("progress"), 70)
            update.state = .done
            try ledger.append(update, closing: true)
            equal((try call("work_list")["tasks"] as? [Row])?.count, 0)
            let done = try call("work_list", ["state": "done"])["tasks"] as? [Row]
            equal(done?.map { $0.text("id") }, ["ongoing"])
            equal(done?.first?.text("state"), "done")
            let delivered = try call("work_list", ["stage": "08"])["tasks"] as? [Row]
            equal(delivered?.map { $0.text("id") }, ["ongoing"])
            equal(delivered?.first?.text("stage"), "delivered")
            let closed = (try call("work_inspect", ["id": "ongoing"])["tasks"] as? [Row])?.first
            equal(closed?.text("state"), "done")
            equal(closed?.number("progress"), 100)
            equal(closed?.text("note"), tasks?.first?.text("note"))
            equal((closed?["sources"] as? [Row])?.map { $0.text("conversationId") }, [router.ag])
            equal((closed?["steps"] as? [Row])?.map { $0.text("client") }, ["antigravity"])
            let rejected = try frame("tools/call", ["name": "meridian_codex_relay", "arguments": ["action": "new"]])
            equal((rejected["error"] as? Row)?.number("code"), -32602)
            try RouterScope().save(profile: root)
            equal((try call("probe_workspace", ["query": "连接已过期"])["hits"] as? [Row])?.count, 0)
            try finish()
            print("PASS Router MCP · six scoped read-only tools, live revocation, no relay or account operations")
            return
        }
        equal(tools?.count, 10)
        let unknown = try frame("tools/call", ["name": "meridian_probe_workspace", "arguments": ["query": "alert"]])
        equal((unknown["error"] as? Row)?.number("code"), -32602)
        let relay = tools?.first { $0.text("name") == "meridian_codex_relay" }
        let properties = (relay?["inputSchema"] as? Row)?["properties"] as? Row
        equal((properties?["allMessages"] as? Row)?.text("type"), "boolean")
        let open = tools?.first { $0.text("name") == "meridian_open_surface" }
        let options = (open?["inputSchema"] as? Row)?["properties"] as? Row
        equal((options?["hours"] as? Row)?["enum"] as? [Int], DigestWindow.supportedHours)
        let workList = tools?.first { $0.text("name") == "meridian_work_list" }
        let fields = (workList?["inputSchema"] as? Row)?["properties"] as? Row
        let numbers = ["01", "02", "03", "04", "05", "06", "07", "08"]
        equal((fields?["stage"] as? Row)?["enum"] as? [String], WorkflowConfig.v8.all.map(\.id) + numbers)
        let active = try call("work_list", ["project": "studio-wt-ui", "stage": "check"])
        let current = (active["tasks"] as? [Row])?.first
        let media = current?["media"] as? [[String: String]]
        equal(media?.compactMap { $0["kind"] }, ["gif", "image"])
        let paths = media?.compactMap { $0["path"] } ?? []
        try require(paths.count == 2 && paths.allSatisfy { FileManager.default.isReadableFile(atPath: $0) },
                    "MCP 未返回可用的本机归档路径")
        equal(current?.text("id"), "work")
        equal(current?.text("project"), "Studio")
        equal(current?.text("stageLabel"), "自检复审")
        equal((try call("work_list", ["stage": "deploy"])["tasks"] as? [Row])?.count, 0)
        try call("work_list", ["stage": "invalid"], fails: true)
        let inspected = try call("work_inspect", ["id": "work"])
        let detail = (inspected["tasks"] as? [Row])?.first
        equal(detail?.text("stage"), "check")
        equal(detail?.text("stageLabel"), "自检复审")
        let steps = detail?["steps"] as? [Row]
        equal(detail?["media"] as? [[String: String]], media)
        equal(steps?.first?["media"] as? [[String: String]], media)
        equal(steps?.count, 1)
        equal(steps?.first?.text("stage"), "check")
        let archive = try call("work_inspect", ["id": archivedID])
        let item = (archive["tasks"] as? [Row])?.first
        equal((item?["media"] as? [Row])?.first?.text("caption"), "关键 截图")
        equal(item?.text("state"), "done")
        equal(item?.text("stage"), "delivered")
        let delivered = try call("work_list", ["stage": "delivered"])["tasks"] as? [Row]
        let numbered = try call("work_list", ["stage": "08"])["tasks"] as? [Row]
        equal(delivered?.first?.text("state"), "done")
        equal(numbered?.map { $0.text("id") }, delivered?.map { $0.text("id") })
        equal(numbered?.allSatisfy { $0.text("stage") == "delivered" && $0.text("state") == "done" }, true)
        equal(item?.text("ask"), "")
        let questions = item?["questions"] as? [Row] ?? []
        equal(questions.map { $0.text("ask") }, ["先试一家店好吗？", "已隐藏"])
        for question in questions { precondition(ISO8601DateFormatter().date(from: question.text("at")) != nil) }
        let recent = try call("digest", ["hours": 3])
        equal((recent["tasks"] as? [Row])?.count, 2)
        let project = try call("digest", ["hours": 3, "project": "STUDIO_MONO"])
        equal((project["tasks"] as? [Row])?.map { $0.text("project") }, ["Studio"])
        try call("work_inspect", ["id": "missing"], fails: true)
        try call("codex_threads", ["project": "Evidence"])
        let last = try call("codex_relay", ["action": "read", "thread": thread])
        let entire = try call("codex_relay", ["action": "read", "thread": thread, "allMessages": true])
        equal((last["messages"] as? [Row])?.count, 16)
        equal((entire["messages"] as? [Row])?.count, 24)
        equal((entire["messages"] as? [Row])?.first?.text("text"), "原始记录 1")
        let store = ConfigStore(profile: root)
        let original = try store.load()
        var disabled = original
        for i in disabled.agents.indices where disabled.agents[i].adapter == .codex { disabled.agents[i].enabled = false }
        try store.save(disabled)
        let changed = try frame("tools/list")["result"] as? Row
        let names = (changed?["tools"] as? [Row])?.map { $0.text("name") }
        for name in ["meridian_codex_threads", "meridian_codex_relay"] {
            equal(names?.contains(name), false)
            let denied = try frame("tools/call", ["name": name, "arguments": ["action": "read", "thread": thread]])
            equal((denied["error"] as? Row)?.number("code"), -32602)
        }
        try store.save(original)
        try call("codex_threads", ["project": "Evidence"])
        let accounts = try call("accounts_status")
        let raw = String(decoding: try JSONSerialization.data(withJSONObject: accounts), as: UTF8.self)
        try require(!forbidden.contains(where: raw.contains), "MCP 账号结果泄露了凭据。")
        try call("account_switch", ["id": "unapproved"], fails: true)
        try call("open_surface", ["surface": "agent"], fails: true)
        equal((try frame("not/a/method")["error"] as? Row)?.number("code"), -32601)
        try frame("ping")
        try finish()
        print("PASS MCP · 10 tools, clean stdio, read-only check-ins, archived questions and redaction, structured summary, explicit transcript, guarded actions")
    }

    private func codexSources(_ root: URL) throws -> String {
        let folder = root.appending(path: ".codex")
        let thread = UUID().uuidString.lowercased()
        let path = folder.appending(path: "rollout-\(thread).jsonl")
        let transcript = (1...24).map { #"{"type":"event_msg","payload":{"type":"agent_message","message":"原始记录 \#($0)"}}"# }
        try (transcript.joined(separator: "\n") + "\n").write(to: path, atomically: true, encoding: .utf8)
        let stamp = Int(Date().timeIntervalSince1970) - 30
        var db: OpaquePointer?
        equal(sqlite3_open(folder.appending(path: "state_5.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
        ALTER TABLE threads ADD COLUMN archived DEFAULT 0;
        ALTER TABLE threads ADD COLUMN updated_at;
        ALTER TABLE threads ADD COLUMN cwd;
        ALTER TABLE threads ADD COLUMN name;
        ALTER TABLE threads ADD COLUMN title;
        ALTER TABLE threads ADD COLUMN source;
        ALTER TABLE threads ADD COLUMN thread_source;
        INSERT INTO threads(id, rollout_path, updated_at, cwd, title) VALUES
          ('\(thread)','\(path.path.replacingOccurrences(of: "'", with: "''"))',\(stamp),'Evidence','可查'),
          ('\(UUID().uuidString)','',\(stamp - 1),'Evidence','取证失败'),
          ('\(UUID().uuidString)','',\(stamp - 2),'Evidence','尚未取证');
        """
        equal(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        return thread
    }
}
