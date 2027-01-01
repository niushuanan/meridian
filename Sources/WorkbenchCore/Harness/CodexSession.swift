import Foundation
import Instrument

// A turn is registered before the write. Notifications may finish it before turn/start replies.
actor CodexSession {
    typealias Listener = HarnessBridge.Listener
    enum Steering: String { case applied, queueAfterActive = "queue_after_active" }
    struct Direction: Codable { let text: String; let images: [String] }

    final class Turn {
        let key = UUID()
        var id = ""
        var text = ""
        var messageID = ""
        var tools = [String: [String: Any]]()
        var cancelled = false
        var interruptSent = false
        let approvals: TurnApprovals
        init(_ message: String) { approvals = TurnApprovals(message) }
        var result: Result<String, Error>?
        var reply: CheckedContinuation<String, Error>?
        var followers = [CheckedContinuation<Void, Never>]()
    }

    let installation: HarnessInstallation
    let provider: RuntimeProvider
    var child: HarnessProcess?
    var sequence = 0, noise = 0
    var waiting = [Int: CheckedContinuation<Data, Error>]()
    var threads = [String: (access: AgentAccess, receive: Listener)]()
    var pendingRootTurns = [String: Turn]()

    init(_ installation: HarnessInstallation, command: String = "codex", model: String = "", effort: String = "") {
        self.installation = installation
        provider = .init(id: "codex", name: "Codex", driver: .cli, command: [command, "app-server"],
                         model: model, effort: effort.isEmpty ? "medium" : effort)
    }

    func open(resuming id: String = "", access: AgentAccess, receive: @escaping Listener = { _ in }) async throws -> String {
        try await connect()
        var config: [String: Any] = ["model_reasoning_effort": provider.effort]
        if installation.scope != nil {
            config["mcp_servers.meridian"] = ["command": installation.cli.path, "args": ["mcp"],
                                               "env": installation.toolEnvironment, "tool_timeout_sec": 180] as [String: Any]
        }
        let sandbox = access == .full ? "danger-full-access" : access == .confirm ? "workspace-write" : "read-only"
        var params: [String: Any] = ["cwd": installation.workspace.path, "config": config, "sandbox": sandbox,
                                     "approvalPolicy": access == .confirm ? "on-request" : "never"]
        if !id.isEmpty { params["threadId"] = id }
        if !provider.model.isEmpty { params["model"] = provider.model }
        let response = try await rpc(id.isEmpty ? "thread/start" : "thread/resume", params)
        guard let thread = response["thread"] as? [String: Any], !thread.text("id").isEmpty,
              id.isEmpty || thread.text("id") == id else { throw Problem("Codex 未确认目标会话。") }
        let key = thread.text("id")
        threads[key] = (access, receive)
        var session = HarnessSession(id: key)
        let model = response.text("model").isEmpty ? provider.model : response.text("model")
        session.model = .init(id: model, provider: "Codex", model: model)
        session.effort = provider.effort
        await receive(.configuration(session))
        return key
    }

    private func input(_ id: String, _ text: String, message: String, images: [String]) -> [String: Any] {
        let parts = [["type": "text", "text": text]] + images.map { ["type": "localImage", "path": $0] }
        return ["threadId": id, "clientUserMessageId": message, "input": parts]
    }

    @discardableResult
    func prompt(_ id: String, _ text: String, message: String = UUID().uuidString, images: [String] = []) async throws -> String {
        guard threads[id] != nil else { throw Problem("请先打开 Codex 会话。") }
        guard pendingRootTurns[id] == nil else { throw Problem("当前轮次还在执行，请追加指令。") }
        let turn = Turn(message)
        pendingRootTurns[id] = turn
        let key = turn.key
        var params = input(id, text, message: message, images: images)
        params["effort"] = provider.effort
        return try await withTaskCancellationHandler {
            do {
                let response = try await rpc("turn/start", params)
                if pendingRootTurns[id] === turn {
                    guard let value = response["turn"] as? [String: Any], !value.text("id").isEmpty else {
                        throw Problem("Codex 没有返回本轮编号，请先核对会话。")
                    }
                    bind(id, turn, turnID: value.text("id"))
                }
            } catch {
                if turn.id.isEmpty { finish(id, turn, with: .failure(error)) }
            }
            if let result = turn.result { return try result.get() }
            return try await withCheckedThrowingContinuation { turn.reply = $0 }
        } onCancel: { Task { try await self.interrupt(id, key: key) } }
    }

    func bind(_ id: String, _ turn: Turn, turnID: String) {
        if turn.id.isEmpty { turn.id = turnID }
        if turn.cancelled { Task { try await interrupt(id, key: turn.key) } }
    }

    func finish(_ id: String, _ turn: Turn, with result: Result<String, Error>) {
        guard pendingRootTurns[id] === turn else { return }
        pendingRootTurns[id] = nil
        turn.result = result
        turn.reply?.resume(with: result)
        for waiter in turn.followers { waiter.resume() }
    }

    @discardableResult
    func steer(_ id: String, _ text: String, message: String = UUID().uuidString, images: [String] = [],
               beforeNextTurn: @Sendable () throws -> Void = {}) async throws -> Steering {
        if let turn = pendingRootTurns[id], !turn.id.isEmpty, !turn.cancelled {
            var params = input(id, text, message: message, images: images)
            params["expectedTurnId"] = turn.id
            do {
                _ = try await rpc("turn/steer", params)
                return .applied
            } catch let error as RequestFailure where error.turnEnded {
                // A rejected steer was not consumed. Queue the same message after the active turn.
            }
        }
        while let turn = pendingRootTurns[id] { await withCheckedContinuation { turn.followers.append($0) } }
        try Task.checkCancellation()
        try beforeNextTurn()
        try await prompt(id, text, message: message, images: images)
        return .queueAfterActive
    }

    func interrupt(_ id: String, key: UUID? = nil) async throws {
        guard let turn = pendingRootTurns[id], key == nil || key == turn.key, !turn.interruptSent else { return }
        turn.cancelled = true
        guard !turn.id.isEmpty else { return }
        turn.interruptSent = true
        _ = try await rpc("turn/interrupt", ["threadId": id, "turnId": turn.id])
    }
}
