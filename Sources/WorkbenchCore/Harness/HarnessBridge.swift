import Foundation
import Instrument

package actor HarnessBridge {
    package typealias Listener = @MainActor @Sendable (HarnessEvent) -> Void
    let installation: HarnessInstallation
    private var child: HarnessProcess?
    private var sequence = 0
    private var waiting = [Int: CheckedContinuation<Data, Error>]()
    private var starting: Task<Void, Error>?
    private var guarded = false
    private var idle: Task<Void, Never>?
    private var sessions = [String: HarnessSession]()
    private var policies = [String: HarnessPolicy]()
    private var turns = [String: HarnessTurn]()
    private var selection: HarnessModel?
    private var reasoning: String?
    private let idleDelay: Duration

    package init(home: URL, cli: URL? = nil, idleDelay: Duration = .seconds(900)) {
        installation = HarnessInstallation(home, cli: cli)
        self.idleDelay = idleDelay
    }

    package nonisolated var workspace: URL { installation.workspace }
    package var memory: UInt64? {
        guard let child, child.task.isRunning else { return nil }
        return ProcessSample(child.pid)?.footprint
    }

    private func connect() async throws {
        if let starting { return try await starting.value }
        if child != nil { return }
        let startup = Task { try await start() }
        starting = startup
        defer { starting = nil }
        do { try await startup.value }
        catch { disconnect(error); throw error }
    }

    private func start() async throws {
        try installation.prepare()
        let process = try HarnessProcess(installation)
        child = process
        Task { [weak self] in
            for await frame in process.frames {
                guard let self else { process.stop(); break }
                await self.receive(frame, from: process)
            }
        }
        let timeout = Task {
            try await Task.sleep(for: .seconds(30))
            if child === process { disconnect(Problem("DSH 启动超时，请检查 meridian 配置。")) }
        }
        defer { timeout.cancel() }
        let hello = try await rpc("initialize", ["protocolVersion": 1, "clientCapabilities": [:] as [String: String],
                                                "clientInfo": ["name": "Meridian", "version": "8.0"]])
        guard hello.number("protocolVersion") == 1 else { throw Problem("DSH 不支持 ACP v1。") }
        // Separate pipes can deliver the startup diagnostic just after initialize.
        for _ in 0..<50 where !guarded { try await Task.sleep(for: .milliseconds(20)) }
        guard guarded else { throw Problem("DSH 权限检查未启动，已停止本次任务。请检查 meridian 的审批插件。") }
    }

    private func disconnect(_ error: Error) {
        idle?.cancel()
        child?.stop()
        child = nil
        guarded = false
        for request in waiting.values { request.resume(throwing: error) }
        waiting.removeAll()
        turns.removeAll()
        for id in sessions.keys { forget(id) }
    }

    package func shutdown() async {
        guard let process = child else { return }
        for session in turns.keys { cancel(session) }
        disconnect(CancellationError())
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { process.task.waitUntilExit(); done.resume() }
        }
    }

    private func scheduleIdle() {
        idle?.cancel()
        guard waiting.isEmpty, turns.isEmpty, child != nil else { return }
        let delay = idleDelay
        idle = Task { [weak self] in
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { await self?.expire() }
        }
    }

    private func expire() {
        if waiting.isEmpty && turns.isEmpty { disconnect(CancellationError()) }
    }

    private func rpc(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        guard let child else { throw Problem("DSH 已断开，请重试。") }
        idle?.cancel()
        defer { scheduleIdle() }
        sequence += 1
        let id = sequence
        let bytes: Data = try await withCheckedThrowingContinuation { continuation in
            do {
                try child.send(["id": id, "method": method, "params": params])
                waiting[id] = continuation
            } catch { continuation.resume(throwing: error) }
        }
        guard let frame = object(bytes) else { throw Problem("DSH 返回了无效的协议消息。") }
        if let error = frame["error"] as? [String: Any] { throw Problem(Evidence.redact(error.text("message"))) }
        return frame["result"] as? [String: Any] ?? [:]
    }

    package func list() async throws -> [String] {
        try await connect()
        var ids = [String](), cursor = ""
        repeat {
            var params = ["cwd": workspace.path]
            if !cursor.isEmpty { params["cursor"] = cursor }
            let response = try await rpc("session/list", params)
            ids += (response["sessions"] as? [[String: Any]] ?? []).map { $0.text("sessionId") }
            cursor = response.text("nextCursor")
        } while !cursor.isEmpty
        return ids
    }

    package func open(resuming id: String? = nil) async throws -> HarnessSession {
        try await connect()
        if let id, let session = sessions[id] { return session }
        let model = selection, effort = reasoning
        var params: [String: Any] = ["cwd": workspace.path, "mcpServers": [installation.server]]
        if let id { params["sessionId"] = id }
        let result = try await rpc(id == nil ? "session/new" : "session/resume", params)
        let key = id ?? result.text("sessionId")
        guard !key.isEmpty else { throw Problem("DSH 未返回会话。") }
        let session = HarnessSession(key, result["configOptions"] as? [[String: Any]] ?? [])
        policies[key] = HarnessPolicy(workspace: workspace)
        do {
            try install(session)
            if let model, session.model.id != model.id { _ = try await setOption(key, "model", model.id) }
            if let effort, sessions[key]?.effort != effort, sessions[key]?.efforts.contains(effort) == true {
                _ = try await setOption(key, "reasoning_effort", effort)
            }
            return sessions[key] ?? session
        } catch { await close(key); throw error }
    }

    package func configure(_ id: String, _ option: String, _ value: String) async throws -> HarnessSession {
        let session = try await setOption(id, option, value)
        selection = session.model
        reasoning = session.effort
        return session
    }

    private func setOption(_ id: String, _ option: String, _ value: String) async throws -> HarnessSession {
        let result = try await rpc("session/set_config_option", ["sessionId": id, "configId": option, "value": value])
        let session = HarnessSession(id, result["configOptions"] as? [[String: Any]] ?? [])
        try install(session)
        return session
    }

    private func install(_ session: HarnessSession) throws {
        let id = session.id
        guard policies[id] != nil else { throw CancellationError() }
        sessions[id] = session
    }

    private func forget(_ id: String) {
        sessions[id] = nil
        policies[id] = nil
    }

    package func close(_ id: String) async {
        guard sessions[id] != nil else { return }
        if turns[id] != nil { cancel(id) }
        _ = try? await rpc("session/close", ["sessionId": id])
        forget(id)
    }

    package func cancel(_ id: String) {
        guard let turn = turns[id] else { return }
        turn.cancelled = true
        for key in turn.approvals.keys { answer(id, call: key, .reject) }
        try? child?.send(["method": "session/cancel", "params": ["sessionId": id]])
    }

    package func prompt(_ id: String, _ text: String, access: AgentAccess = .confirm,
                        receive: @escaping Listener = { _ in }) async throws {
        try Task.checkCancellation()
        guard policies[id] != nil else { throw Problem("会话已休眠，请恢复会话后重试。") }
        guard turns[id] == nil else { throw Problem("此会话正在执行任务。") }
        policies[id]?.access = access
        let turn = HarnessTurn(receive: receive)
        turns[id] = turn
        defer {
            if turns[id] === turn { turns[id] = nil }
            scheduleIdle()
        }
        let result = try await withTaskCancellationHandler {
            try await rpc("session/prompt", ["sessionId": id, "prompt": [["type": "text", "text": text]]])
        } onCancel: { Task { await self.cancel(id) } }
        try Task.checkCancellation()
        let reason = result.text("stopReason")
        if turn.cancelled || reason == "cancelled" { throw CancellationError() }
        guard reason == "end_turn" else { throw Problem("DSH 提前停止，已保留本轮内容。") }
    }

    private func receive(_ frame: HarnessProcess.Frame, from process: HarnessProcess) async {
        guard process === child else { return }
        switch frame {
        case .policyReady: guarded = true
        case .ended: disconnect(Problem("DSH 进程已退出，可重新连接后继续。"))
        case .rpc(let data):
            guard let row = object(data) else { disconnect(Problem("DSH 输出了无效消息。")); return }
            if row["method"] == nil, let key = row.number("id") {
                waiting.removeValue(forKey: key)?.resume(returning: data)
                return
            }
            guard let params = row["params"] as? [String: Any] else { return }
            let id = params.text("sessionId")
            if row.text("method") == "session/request_permission", let request = row["id"],
               let tool = params["toolCall"] as? [String: Any] {
                let key = tool.text("toolCallId")
                guard let turn = turns[id] else { reply(to: request, allow: false); return }
                turn.approvals[key] = request
                guard !turn.cancelled, let call = turn.calls[key], let policy = policies[id] else {
                    answer(id, call: key, .reject); return
                }
                switch policy.decide(call) {
                case .ask: await turn.receive(.permission(call))
                case .allow: answer(id, call: key, .once)
                case .reject: answer(id, call: key, .reject)
                }
            } else if row.text("method") == "session/update", let update = params["update"] as? [String: Any] {
                if update.text("sessionUpdate") == "config_option_update", policies[id] != nil {
                    let session = HarnessSession(id, update["configOptions"] as? [[String: Any]] ?? [])
                    do { try install(session) }
                    catch { cancel(id); return }
                    await turns[id]?.receive(.configuration(session))
                } else if let turn = turns[id], let event = event(turn, update) {
                    await turn.receive(event)
                }
            }
        }
    }

    package func answer(_ id: String, call key: String, _ decision: Approval) {
        guard let turn = turns[id], let request = turn.approvals.removeValue(forKey: key) else { return }
        if decision == .session, let call = turn.calls[key] { policies[id]?.grants.append(call.name) }
        reply(to: request, allow: decision == .session || decision == .once)
    }

    private func reply(to request: Any, allow: Bool) {
        let choice = allow ? "allow-once" : "reject-once"
        do { try child?.send(["id": request, "result": ["outcome": ["outcome": "selected", "optionId": choice]]]) }
        catch { disconnect(error) }
    }

    private func event(_ turn: HarnessTurn, _ update: [String: Any]) -> HarnessEvent? {
        let key = update.text("toolCallId")
        switch update.text("sessionUpdate") {
        case "agent_message_chunk", "agent_thought_chunk":
            guard let content = update["content"] as? [String: Any], content.text("type") == "text" else { return nil }
            return update.text("sessionUpdate") == "agent_message_chunk" ? .text(content.text("text")) : .thought(content.text("text"))
        case "tool_call":
            let raw = update["rawInput"] as? [String: Any] ?? [:]
            guard let data = try? JSONSerialization.data(withJSONObject: raw, options: [.withoutEscapingSlashes]) else { return nil }
            let prefix = "mcp__meridian__"
            let name = update.text("title")
            let call = HarnessCall(key, name.hasPrefix(prefix) ? String(name.dropFirst(prefix.count)) : name,
                                   input: String(decoding: data, as: UTF8.self))
            turn.calls[key] = call
            return .tool(call)
        case "tool_call_update":
            guard var call = turn.calls.removeValue(forKey: key) else { return nil }
            call.status = update.text("status")
            let parts = update["content"] as? [[String: Any]] ?? []
            call.output = parts.compactMap { ($0["content"] as? [String: Any])?["text"] as? String }.joined(separator: "\n")
            return .tool(call)
        default: return nil
        }
    }
}
