import Foundation
import SQLite3
@testable import Instrument
@testable import WorkbenchCore

final class StubCodexDesktop: CodexDesktopBridge, @unchecked Sendable {
    var accessibilityTrusted: Bool
    var steerOutcome: CodexAXOutcome
    var answerOutcome: CodexAXOutcome
    var onSteer: ((String, String) -> Void)?
    var onAnswer: ((String, [String]) -> Void)?
    var opened = [String]()
    var steerCalls = 0
    var answerCalls = 0

    init(
        trusted: Bool = true,
        steer: CodexAXOutcome = CodexAXOutcome(ok: true, clickedLabel: "引导", clickedCount: 1, remainingQueued: 0),
        answer: CodexAXOutcome = CodexAXOutcome(ok: true, clickedLabel: "提交", clickedCount: 1)
    ) {
        self.accessibilityTrusted = trusted
        self.steerOutcome = steer
        self.answerOutcome = answer
    }

    func ensureRunning(binary: URL, cwd: String) {}
    func openThread(_ id: String, focus: Bool) -> Bool { opened.append(id); return true }
    func inspect(thread: String, expectedTitle: String, focus: Bool) -> CodexUIStatus {
        CodexUIStatus(available: true, accessibilityTrusted: accessibilityTrusted, appName: "ChatGPT",
                      windowTitle: expectedTitle, webTitle: expectedTitle, followUpMode: "steer",
                      queuedCount: 0, questionVisible: answerOutcome.ok, questionHasCustomInput: answerOutcome.ok)
    }

    func clickSteer(
        thread: String, expectedTitle: String, matchSnippet: String, exactIndex: Int?,
        beforeCount: Int?, steerAll: Bool, dedup: Bool, waitSeconds: Double, focus: Bool
    ) -> CodexAXOutcome {
        steerCalls += 1
        onSteer?(thread, matchSnippet)
        return steerOutcome
    }

    func answerQuestionRow3(thread: String, expectedTitle: String, answers: [String], focus: Bool) -> CodexAXOutcome {
        answerCalls += 1
        onAnswer?(thread, answers)
        return answerOutcome
    }
}

enum CodexControlFixture {
    @discardableResult
    static func installCodexCLI(
        in profile: URL, newThreadID: String, failQueue: Bool = false, writeQueueDB: Bool = true
    ) throws -> URL {
        let bin = profile.appending(path: ".local/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let exe = bin.appending(path: "codex")
        let script = """
        #!/usr/bin/python3
        import json, os, sqlite3, sys
        from pathlib import Path
        args = sys.argv[1:]
        home = Path(os.environ.get("CODEX_HOME") or (Path.home() / ".codex"))
        log = Path(__file__).with_name("codex.calls")
        with log.open("a", encoding="utf-8") as f:
            f.write(json.dumps(args, ensure_ascii=False) + "\\n")
        if args and args[0] == "app":
            sys.exit(0)
        if args and args[0] == "app-server":
            for raw in sys.stdin:
                raw = raw.strip()
                if not raw: continue
                msg = json.loads(raw)
                mid = msg.get("id")
                method = msg.get("method", "")
                if mid is None: continue
                if method == "initialize":
                    out = {"jsonrpc": "2.0", "id": mid, "result": {"ready": True}}
                elif method in ("config/batchWrite", "thread/name/set"):
                    out = {"jsonrpc": "2.0", "id": mid, "result": {}}
                elif method == "thread/start":
                    params = msg.get("params") or {}
                    out = {"jsonrpc": "2.0", "id": mid, "result": {
                        "thread": {"id": "\(newThreadID)"},
                        "model": params.get("model") or "gpt-6.3-astra",
                        "reasoningEffort": ((params.get("config") or {}).get("model_reasoning_effort")) or "xhigh"
                    }}
                elif method == "thread/resume":
                    tid = (msg.get("params") or {}).get("threadId", "\(newThreadID)")
                    out = {"jsonrpc": "2.0", "id": mid, "result": {"thread": {"id": tid, "status": {"type": "idle"}}}}
                elif method == "turn/start":
                    tid = (msg.get("params") or {}).get("threadId", "\(newThreadID)")
                    print(json.dumps({"jsonrpc": "2.0", "id": mid, "result": {"turn": {"id": "turn-boot"}}}), flush=True)
                    print(json.dumps({"jsonrpc": "2.0", "method": "turn/completed", "params": {"threadId": tid, "turn": {"id": "turn-boot", "status": "completed"}}}), flush=True)
                    continue
                else:
                    out = {"jsonrpc": "2.0", "id": mid, "result": {}}
                print(json.dumps(out), flush=True)
            sys.exit(0)
        if args and args[0] == "queue":
            if \(failQueue ? "True" : "False") or Path(__file__).with_name("codex.fail").exists():
                print("queue rejected", file=sys.stderr)
                sys.exit(1)
            tid = args[args.index("--thread") + 1] if "--thread" in args else ""
            text = args[args.index("--message") + 1] if "--message" in args else ""
            if \(writeQueueDB ? "True" : "False") and not Path(__file__).with_name("codex.noqueue").exists():
                home.mkdir(parents=True, exist_ok=True)
                qdb = home / "queue_1.sqlite"
                con = sqlite3.connect(qdb)
                con.execute("CREATE TABLE IF NOT EXISTS queued_items (id TEXT, thread_id TEXT, queue_order INTEGER, payload_json TEXT, created_at_ms INTEGER)")
                payload = json.dumps({"UserInput": {"content": [{"type": "text", "text": text}]}}, ensure_ascii=False)
                con.execute("INSERT INTO queued_items VALUES (?, ?, 1, ?, 1)", (f"q-{os.getpid()}", tid, payload))
                con.commit()
                con.close()
            print(json.dumps({"ok": True, "thread": tid}))
            sys.exit(0)
        sys.exit(0)
        """
        try Data(script.utf8).write(to: exe)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: exe.path)
        return exe
    }

    @discardableResult
    static func seedThread(
        in profile: URL, id: String, cwd: String, title: String,
        source: String = "vscode", running: Bool = false, asyncQuestion: String = ""
    ) throws -> URL {
        let codex = profile.appending(path: ".codex")
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)
        let log = codex.appending(path: "rollout-\(id).jsonl")
        var lines = [#"{"type":"event_msg","payload":{"type":"task_started","turn_id":"t-1"}}"#]
        if !asyncQuestion.isEmpty {
            let escaped = asyncQuestion.replacingOccurrences(of: "\"", with: "\\\"")
            lines.append(#"{"type":"response_item","payload":{"type":"function_call","name":"request_user_input_async","call_id":"call-q1","arguments":"{\"questions\":[{\"question\":\"\#(escaped)\",\"options\":[\"选项A\",\"选项B\"]}]}"}}"#)
        }
        if !running {
            lines.append(#"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"t-1","last_agent_message":"完成"}}"#)
        }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: log)
        var db: OpaquePointer?
        guard sqlite3_open(codex.appending(path: "state_5.sqlite").path, &db) == SQLITE_OK else {
            throw Problem("无法创建 state_5.sqlite 测试库。")
        }
        defer { sqlite3_close(db) }
        let sql = """
        CREATE TABLE IF NOT EXISTS threads (
          id TEXT PRIMARY KEY, updated_at INTEGER, cwd TEXT, name TEXT, title TEXT,
          source TEXT, model TEXT, reasoning_effort TEXT, rollout_path TEXT,
          archived INTEGER DEFAULT 0, thread_source TEXT DEFAULT ''
        );
        INSERT OR REPLACE INTO threads(id, updated_at, cwd, name, title, source, model, reasoning_effort, rollout_path, archived)
        VALUES('\(id)', \(Int(Date().timeIntervalSince1970)), '\(cwd.replacingOccurrences(of: "'", with: "''"))',
               '\(title.replacingOccurrences(of: "'", with: "''"))', '\(title.replacingOccurrences(of: "'", with: "''"))',
               '\(source)', 'gpt-6.3-astra', 'xhigh', '\(log.path.replacingOccurrences(of: "'", with: "''"))', 0);
        """
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw Problem("无法写入 threads 测试记录：\(String(cString: sqlite3_errmsg(db)))")
        }
        return log
    }

    static func appendUserMessage(to log: URL, text: String) throws {
        let row = #"{"type":"event_msg","payload":{"type":"user_message","message":\#(jsonString(text))}}"# + "\n"
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(row.utf8))
    }

    private static func jsonString(_ text: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [text])) ?? Data("[\"\"]".utf8)
        let str = String(decoding: data, as: UTF8.self)
        return String(str.dropFirst().dropLast())
    }
}
