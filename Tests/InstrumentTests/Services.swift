import Foundation
import SQLite3
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testServices() async throws {
        let root = Self.scratch.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let memory = root.appending(path: "memory")
        try FileManager.default.createDirectory(at: memory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let writing = HarnessCall("write", "write_file", input: #"{"AbsolutePath":"memory/notes.md"}"#)
        let shell = HarnessCall("shell", "run_command", input: #"{"CommandLine":"echo ok"}"#)
        let steer = HarnessCall("push", "meridian_codex_relay", input: #"{"action":"steer","message":"请先复核"}"#)
        let read = HarnessCall("read", "meridian_codex_relay", input: #"{"action":"read"}"#)
        var interactive = HarnessPolicy(workspace: root)
        precondition(interactive.decide(read) == .allow)
        precondition(interactive.decide(HarnessCall("work", "meridian_work_inspect")) == .allow)
        precondition(interactive.decide(steer) == .ask && interactive.decide(shell) == .ask)
        equal(steer.copyText, "请先复核")
        equal(shell.approvalText(in: root), "工作目录　\(root.path)\necho ok")
        let job = HarnessCall("a", "run_command", input: #"{"CommandLine":"pwd","Cwd":"skills"}"#)
        equal(job.approvalText(in: root), "工作目录　\(root.path)/skills\npwd")
        let absolute = HarnessCall("a", "run_command", input: #"{"CommandLine":"pwd","Cwd":"/Users"}"#)
        equal(absolute.approvalText(in: root), "工作目录　/Users\npwd")
        let code = HarnessCall("file", "read_file", input: #"{"Path":"../Meridian/Sources/App.swift"}"#)
        let secrets = ["~/.codex/auth.json", "~/.gemini/.credentials.yaml", "~/.ssh/id_ed25519", "~/.cc-switch/cc-switch.db"]
        for path in secrets {
            let request = HarnessCall("file", "read_file", input: #"{"Path":"\#(path)"}"#)
            precondition(interactive.decide(request) == .ask)
            interactive.access = .verify
            precondition(interactive.decide(request) == .reject && interactive.decide(code) == .allow)
            interactive.access = .confirm
        }
        precondition(interactive.decide(HarnessCall("search", "grep_search", input: #"{"SearchPath":"~/.ssh"}"#)) == .ask)
        precondition(interactive.decide(code) == .allow)
        interactive.grants = [steer.name]
        precondition(interactive.decide(steer) == .allow && interactive.decide(shell) == .ask)
        interactive.access = .verify
        precondition(interactive.decide(steer) == .reject && interactive.decide(writing) == .reject)
        interactive.access = .full
        precondition(interactive.decide(shell) == .allow)
        interactive.access = .routerOnly
        for call in [read, steer, shell, writing, HarnessCall("edit", "edit_file"), HarnessCall("mcp", "call_mcp_tool")] {
            precondition(interactive.decide(call) == .reject)
        }
        for tool in ["search_rooms", "search_context", "read_transcript", "work_list", "work_inspect"] {
            let call = HarnessCall("query", "meridian_" + tool)
            precondition(interactive.decide(call) == .allow)
            precondition(HarnessPolicy(workspace: root, access: .noTools).decide(call) == .reject)
        }
        for tool in ["read_file", "meridian_account_switch", "meridian_digest", "meridian_work_update"] {
            precondition(interactive.decide(HarnessCall("no", tool, input: #"{"Path":"~/.ssh"}"#)) == .reject)
        }
        equal(HarnessModel.neon.id, "gemini-4-neon")
        equal(Evidence.redact("Token 用量与 Token 观测台"), "Token 用量与 Token 观测台")
        equal(Page.allCases.count, 7)
        equal(Message.destination("agent")?.page, .agent)
        equal(Message.destination("settings")?.page, .settings)
        equal(Message.destination(URL(string: "meridian://settings?section=stages")!)?.id, "section:stages")
        equal(Message.destination("tour")?.id, "tour")
        precondition(Message.destination("dsh") == nil)
        precondition(Message.destination(URL(string: "dsh://session")!) == nil)
        equal(Message.destination(URL(string: "meridian://pipeline?id=work-1")!)?.id, "work:work-1")
        equal(Message.destination(URL(string: "meridian://digest?hours=12&project=Meridian")!)?.id, "digest:day:0:12:Meridian")
        let value = Evidence.redact("a@example.invalid /Users/example token=sensitive")
        precondition(!value.contains("sensitive") && !value.contains("@") && !value.contains("/Users"))
        try testFullConversation(root)
        try testCodexDelivery(root)
        print("PASS ACP · read permissions, credential gates, approval targets, relay receipts, six pages, long conversations")
    }

    private func testFullConversation(_ root: URL) throws {
        let id = UUID().uuidString.lowercased()
        let sessions = root.appending(path: ".codex/sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let long = String(repeating: "逐条核对完整记录。", count: 6000) + "末尾核查标记"
        let rows: [[String: Any]] = [
            ["type": "event_msg", "payload": ["type": "user_message", "message": "需求正文 token=test-secret"]],
            ["type": "response_item", "payload": ["type": "message", "role": "assistant",
                "content": [["text": long + "\n<oai-mem-citation>internal</oai-mem-citation>"]]]],
            ["type": "event_msg", "payload": ["type": "agent_message", "message": long]],
            ["type": "event_msg", "payload": ["type": "patch_apply_end", "success": true,
                                             "changes": ["Sources/Example.swift": ["type": "update"]]]]
        ]
        var bytes = Data()
        for row in rows { bytes += try JSONSerialization.data(withJSONObject: row); bytes.append(10) }
        try bytes.write(to: sessions.appending(path: "rollout-\(id).jsonl"))
        var db: OpaquePointer?
        equal(sqlite3_open(root.appending(path: ".codex/state_5.sqlite").path, &db), SQLITE_OK)
        let path = sessions.appending(path: "rollout-\(id).jsonl").path.replacingOccurrences(of: "'", with: "''")
        let sql = "CREATE TABLE threads(id,rollout_path); INSERT INTO threads VALUES ('\(id)','\(path)');"
        equal(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        equal(sqlite3_close(db), SQLITE_OK)
        let archive = EvidenceArchive(profile: root)
        let result = try archive.conversation(id)
        let messages = result["messages"] as? [[String: String]]
        equal(messages?.count, 2)
        equal(messages?.last?["text"], long)
        precondition(messages?.first?["text"]?.contains("test-secret") == false)
        equal(result["files"] as? [String], ["Sources/Example.swift"])
    }
}
