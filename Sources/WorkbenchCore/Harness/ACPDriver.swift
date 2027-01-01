import Foundation
import Instrument

actor ACPDriver {
    typealias Purpose = RuntimePurpose
    typealias Listener = HarnessBridge.Listener
    let provider: RuntimeProvider
    let profile: MCPProfile
    var native: Bool { provider.isAntigravityACP }
    var instructions = [String: String]()
    let installation: HarnessInstallation
    var child: HarnessProcess?
    var sequence = 0
    var waiting = [Int: (reply: CheckedContinuation<Data, Error>, prompt: String?)]()
    var starting: Task<Void, Error>?
    var idle: Task<Void, Never>?
    var sessions = [String: HarnessSession]()
    var policies = [String: HarnessPolicy]()
    var turns = [String: HarnessTurn]()
    var selection = HarnessModel.neon.id
    var reasoning: String?
    let idleDelay: Duration

    init(_ installation: HarnessInstallation, provider: RuntimeProvider, profile: MCPProfile, idleDelay: Duration) {
        self.installation = installation
        self.provider = provider
        self.profile = profile
        self.idleDelay = idleDelay
    }

    nonisolated var workspace: URL { installation.workspace }
    var memory: UInt64? {
        guard let child, child.task.isRunning else { return nil }
        return ProcessSample(child.pid)?.footprint
    }

    func endSession(_ id: String) {
        guard sessions.removeValue(forKey: id) != nil else { return }
        instructions[id] = nil
        policies[id] = nil
        for (key, request) in waiting where request.prompt == id {
            waiting[key] = nil
            request.reply.resume(throwing: turns[id]?.cancellation ?? CancellationError())
        }
        sequence += 1
        try? child?.send(["id": sequence, "method": "session/close", "params": ["sessionId": id]])
    }

    func close(_ id: String) {
        cancel(id)
        endSession(id)
        scheduleIdle()
    }

    func cancel(_ id: String, cause: Error = CancellationError()) {
        guard let turn = turns[id], !turn.cancelled else { return }
        turn.cancellation = cause
        for permission in turn.approvals.values { reply(permission, allow: false) }
        turn.approvals.removeAll()
        do { try child?.send(["method": "session/cancel", "params": ["sessionId": id]]) }
        catch { disconnect(error); return }
        // Until the prompt replies, later chunks and permission requests still belong to this turn.
        turn.cancelDeadline = Task {
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            if turns[id] === turn { endSession(id) }
        }
    }

    func steer(_ id: String, _ text: String) async throws {
        guard native, profile == .interactive, let turn = turns[id], !turn.cancelled else {
            throw Problem("当前没有可追加指令的任务。")
        }
        turn.steering += 1
        defer {
            turn.steering -= 1
            if turn.steering == 0 { turn.steersFinished?.resume(); turn.steersFinished = nil }
        }
        let content = [["type": "text", "text": text]]
        let result = try await rpc("session/prompt", ["sessionId": id, "prompt": content])
        if turn.cancelled || result.text("stopReason") == "cancelled" { throw CancellationError() }
        guard result.text("stopReason") == "end_turn" else { throw Problem("追加指令未完成。") }
    }

    @discardableResult package func prompt(_ id: String, _ text: String, access: AgentAccess = .confirm, audio: VoiceAudio? = nil,
                                          timeout: Duration? = nil, receive: @escaping Listener = { _ in }) async throws -> String {
        try Task.checkCancellation()
        if let previous = turns[id], previous.cancelled {
            await withCheckedContinuation { previous.followers.append($0) }
            try Task.checkCancellation()
        }
        guard let session = sessions[id], session.mode == "default" || (!native && session.mode.isEmpty) else { throw Problem("会话已休眠，请恢复会话后重试。") }
        guard turns[id] == nil else { throw Problem("此会话正在执行任务。") }
        let sessionAccess = policies[id]?.access
        if sessionAccess == .confirm { policies[id]?.access = access }
        let turn = HarnessTurn(receive: receive)
        turns[id] = turn
        defer {
            turn.cancelDeadline?.cancel()
            if turns[id] === turn {
                turns[id] = nil
                if let sessionAccess { policies[id]?.access = sessionAccess }
            }
            for next in turn.followers { next.resume() }
            scheduleIdle()
        }
        let prefix = instructions.removeValue(forKey: id).map { $0 + "\n" } ?? ""
        var content = [["type": "text", "text": prefix + text]]
        if let audio { content.append(["type": "audio", "mimeType": audio.format.rawValue, "data": audio.data.base64EncodedString()]) }
        let response: Result<String, Error>
        do {
            let result = try await rpc("session/prompt", ["sessionId": id, "prompt": content], budget: timeout)
            response = .success(result.text("stopReason"))
        } catch { response = .failure(error) }
        // agy can finish the previous reply before the appended prompt. Keep the listener alive for both.
        if turn.steering > 0 {
            await withTaskCancellationHandler {
                await withCheckedContinuation { turn.steersFinished = $0 }
            } onCancel: { Task { await self.cancel(id) } }
        }
        try Task.checkCancellation()
        if let cause = turn.cancellation { throw cause }
        let reason = try response.get()
        if reason == "cancelled" { throw CancellationError() }
        guard reason == "end_turn" else { throw Problem("\(provider.name) 提前停止，已保留本轮内容。") }
        // A rejected permission can end the turn with no assistant message.
        if sessionAccess == .confirm && turn.text.isEmpty && !turn.declined.isEmpty {
            turn.text = turn.declined
            await turn.receive(.text(turn.text))
        }
        return turn.text
    }

    func handle(_ row: [String: Any]) async {
        guard let params = row["params"] as? [String: Any] else { return }
        let id = params.text("sessionId")
        if row.text("method") == "session/request_permission", let request = row["id"] {
            let permission = HarnessPermission(id: request, options: params["options"] as? [[String: Any]] ?? [])
            guard let turn = turns[id], !turn.cancelled, let policy = policies[id],
                  let tool = params["toolCall"] as? [String: Any],
                  let call = HarnessCall.parse(tool) ?? turn.calls[tool.text("toolCallId")] else {
                reply(permission, allow: false)
                return
            }
            turn.calls[call.id] = call
            turn.approvals[call.id] = permission
            switch policy.decide(call) {
            case .ask: await turn.receive(.permission(call))
            case .allow:
                if policy.access == .routerOnly { turn.checking = true }
                answer(id, call: call.id, .once)
            case .reject: answer(id, call: call.id, .reject)
            }
        } else if row.text("method") == "session/update", let update = params["update"] as? [String: Any] {
            if update.text("sessionUpdate") == "config_option_update", sessions[id] != nil,
               let options = update["configOptions"] as? [[String: Any]] {
                let session = updateOptions(id, options)
                if let turn = turns[id], !turn.cancelled { await turn.receive(.configuration(session)) }
            } else if let turn = turns[id], !turn.cancelled, let event = turn.event(update) {
                if case .tool(let call) = event, let policy = policies[id],
                   policy.access == .routerOnly, policy.decide(call) == .allow { turn.checking = true }
                await turn.receive(event)
            }
        }
    }

    func answer(_ id: String, call key: String, _ decision: Approval) {
        guard let turn = turns[id], let request = turn.approvals.removeValue(forKey: key) else { return }
        if decision == .session, let call = turn.calls[key] { policies[id]?.grants.append(call.name) }
        if decision == .reject { turn.declined = "已拒绝这次操作。" }
        if decision == .copy { turn.declined = "已复制内容，未执行这次操作。" }
        reply(request, allow: decision == .session || decision == .once)
    }

    private func reply(_ permission: HarnessPermission, allow: Bool) {
        do { try child?.send(permission.response(allow: allow)) }
        catch { disconnect(error) }
    }
}
