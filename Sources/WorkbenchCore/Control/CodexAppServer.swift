import Foundation
import Instrument

// Short-lived official `codex app-server --stdio` and `codex queue` protocol driver.
package struct CodexProtocol: Sendable {
    package let profile: URL
    package var codexHome: URL { profile.appending(path: ".codex") }

    package init(profile: URL) { self.profile = profile }

    package struct CreatedThread: Sendable {
        package let threadID, model, effort, turnID: String
    }

    package func environment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["CODEX_HOME"] = codexHome.path
        if profile != home { env["HOME"] = profile.path }
        return env
    }

    package func createDesktopThread(
        binary: URL, cwd: String, model: String, effort: String, speedTier: String,
        title: String, images: [String]
    ) throws -> CreatedThread {
        var args = ["app-server", "--stdio"]
        let edits = configEdits(model: model, effort: effort, tier: speedTier)
        for edit in edits {
            if let key = edit["keyPath"] as? String, let val = edit["value"] as? String {
                args += ["-c", "\(key)=\"\(val)\""]
            }
        }
        return try withAppServer(binary: binary, args: args) { rpc in
            if !edits.isEmpty { _ = try rpc.request(2, "config/batchWrite", ["edits": edits], timeout: 15) }
            var params: [String: Any] = ["cwd": cwd, "ephemeral": false, "approvalPolicy": "never"]
            if !model.isEmpty { params["model"] = model }
            if !speedTier.isEmpty { params["serviceTier"] = speedTier }
            if !effort.isEmpty { params["config"] = ["model_reasoning_effort": effort] }
            let started = try rpc.request(3, "thread/start", params, timeout: 25)
            let result = started["result"] as? [String: Any] ?? [:]
            let tid = ((result["thread"] as? [String: Any])?.text("id") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tid.isEmpty else { throw Problem("codex app-server 未返回新会话 ID。") }
            let actualModel = result.text("model").isEmpty ? model : result.text("model")
            let actualEffort = result.text("reasoningEffort").isEmpty ? effort : result.text("reasoningEffort")
            var turnID = ""
            if !effort.isEmpty || !images.isEmpty || !model.isEmpty || !speedTier.isEmpty {
                turnID = try rpc.bootstrap(tid: tid, images: images, model: model, effort: effort, tier: speedTier)
            }
            if !title.isEmpty {
                _ = try? rpc.request(5, "thread/name/set", ["threadId": tid, "name": title], timeout: 5)
            }
            return CreatedThread(threadID: tid, model: actualModel, effort: actualEffort, turnID: turnID)
        }
    }

    package func attachImagesOnIdle(binary: URL, thread: String, images: [String]) -> String {
        guard !images.isEmpty else { return "" }
        return (try? withAppServer(binary: binary, args: ["app-server", "--stdio"]) { rpc in
            let res = try rpc.request(3, "thread/resume", ["threadId": thread, "excludeTurns": true], timeout: 15)
            if res["error"] != nil { return "" }
            guard let info = (res["result"] as? [String: Any])?["thread"] as? [String: Any],
                  info.text("id") == thread,
                  (info["status"] as? [String: Any])?.text("type") == "idle",
                  info["canAcceptDirectInput"] as? Bool != false else { return "" }
            return try rpc.bootstrap(tid: thread, images: images, model: "", effort: "", tier: "")
        }) ?? ""
    }

    package func queueMessage(
        binary: URL, cwd: String, thread: String, message: String, resume: Bool = true
    ) -> (ok: Bool, stdout: String, stderr: String) {
        var args = ["queue"]
        if !cwd.isEmpty && FileManager.default.fileExists(atPath: cwd) { args += ["-C", cwd] }
        args += ["--thread", thread, "--message", message]
        if resume { args.append("--resume") }
        let proc = Process(), out = Pipe(), err = Pipe()
        proc.executableURL = binary
        proc.arguments = args
        proc.environment = environment()
        if !cwd.isEmpty && FileManager.default.fileExists(atPath: cwd) {
            proc.currentDirectoryURL = URL(fileURLWithPath: cwd, isDirectory: true)
        }
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = out
        proc.standardError = err
        do { try proc.run() } catch { return (false, "", error.localizedDescription) }
        let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 45, execute: killer)
        let stdout = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let stderr = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        proc.waitUntilExit()
        killer.cancel()
        return (proc.terminationStatus == 0, stdout, stderr)
    }

    private func configEdits(model: String, effort: String, tier: String) -> [[String: Any]] {
        let items = [("model", model), ("model_reasoning_effort", effort), ("service_tier", tier)]
        return items.compactMap { key, val in
            val.isEmpty ? nil : ["keyPath": key, "mergeStrategy": "replace", "value": val]
        }
    }

    private func withAppServer<T>(binary: URL, args: [String], body: (SyncRPC) throws -> T) throws -> T {
        let proc = Process(), stdin = Pipe(), stdout = Pipe()
        proc.executableURL = binary
        proc.arguments = args
        proc.environment = environment()
        proc.standardInput = stdin
        proc.standardOutput = stdout
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        let rpc = SyncRPC(writer: stdin.fileHandleForWriting, reader: stdout.fileHandleForReading)
        defer {
            try? stdin.fileHandleForWriting.close()
            if proc.isRunning { proc.terminate() }
            let deadline = Date().addingTimeInterval(3)
            while proc.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
            if proc.isRunning { kill(proc.processIdentifier, SIGKILL) }
            proc.waitUntilExit()
        }
        _ = try rpc.request(1, "initialize", [
            "clientInfo": ["name": "codex_vscode", "version": "1.0.0"],
            "capabilities": ["experimentalApi": true]
        ], timeout: 20)
        try rpc.send(["jsonrpc": "2.0", "method": "initialized", "params": [:] as [String: Any]])
        return try body(rpc)
    }
}

private final class SyncRPC {
    let writer, reader: FileHandle
    private var buffer = Data()

    init(writer: FileHandle, reader: FileHandle) {
        self.writer = writer
        self.reader = reader
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
    }

    func send(_ frame: [String: Any]) throws {
        var bytes = try JSONSerialization.data(withJSONObject: frame, options: [.withoutEscapingSlashes])
        bytes.append(10)
        try writer.write(contentsOf: bytes)
    }

    func request(_ id: Int, _ method: String, _ params: [String: Any], timeout: Double) throws -> [String: Any] {
        try send(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        let deadline = Date().addingTimeInterval(timeout)
        while let msg = try nextMessage(until: deadline) {
            if msg.number("id") == id {
                if let err = msg["error"] as? [String: Any] {
                    throw Problem("codex app-server \(method) 失败：\(Evidence.redact(err.text("message")))")
                }
                return msg
            }
        }
        throw Problem("codex app-server \(method) 超时未返回。")
    }

    func bootstrap(tid: String, images: [String], model: String, effort: String, tier: String) throws -> String {
        let inputs: [[String: Any]] = images.isEmpty
            ? [["type": "text", "text": "会话初始化确认：仅回复 OK，不要调用任何工具，也不要读任何文件。"]]
            : [["type": "text", "text": "会话初始化并加载本轮附图：仅回复 OK，不要调用工具。"]]
                + images.map { ["type": "localImage", "path": $0] }
        var params: [String: Any] = ["threadId": tid, "input": inputs]
        if !model.isEmpty { params["model"] = model }
        if !effort.isEmpty { params["effort"] = effort }
        if !tier.isEmpty { params["serviceTier"] = tier }
        let res = try request(4, "turn/start", params, timeout: 25)
        let turnID = ((res["result"] as? [String: Any])?["turn"] as? [String: Any])?.text("id") ?? ""
        let deadline = Date().addingTimeInterval(45)
        while let msg = try nextMessage(until: deadline) {
            guard msg.text("method") == "turn/completed",
                  let ev = msg["params"] as? [String: Any],
                  ev.text("threadId") == tid else { continue }
            let turn = ev["turn"] as? [String: Any] ?? [:]
            if !turnID.isEmpty && !turn.text("id").isEmpty && turn.text("id") != turnID { continue }
            if turn.text("status") == "failed" {
                let err = (turn["error"] as? [String: Any])?.text("message") ?? "failed"
                throw Problem("Codex 初始化轮次失败：\(Evidence.redact(err))")
            }
            return turnID.isEmpty ? turn.text("id") : turnID
        }
        throw Problem("Codex 初始化轮次超时未完成。")
    }

    private func nextMessage(until deadline: Date) throws -> [String: Any]? {
        let fd = reader.fileDescriptor
        while true {
            if let nl = buffer.firstIndex(of: 10) {
                let line = Data(buffer[..<nl])
                buffer.removeSubrange(...nl)
                if let obj = object(line) { return obj }
                continue
            }
            let left = deadline.timeIntervalSinceNow
            if left <= 0 { return nil }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, Int32(min(left, 0.25) * 1000))
            if ready < 0 { if errno == EINTR { continue }; return nil }
            if ready == 0 { continue }
            var temp = [UInt8](repeating: 0, count: 16384)
            let n = read(fd, &temp, temp.count)
            if n <= 0 { return nil }
            buffer.append(contentsOf: temp.prefix(n))
        }
    }
}
