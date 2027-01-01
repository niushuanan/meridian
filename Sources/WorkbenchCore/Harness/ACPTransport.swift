import Foundation
import Instrument

extension ACPDriver {
    func connect() async throws {
        if let starting { return try await starting.value }
        if child != nil { return }
        let startup = Task { try await start() }
        starting = startup
        defer { starting = nil }
        do { try await startup.value }
        catch { disconnect(error); throw error }
    }

    private func start() async throws {
        try Task.checkCancellation()
        let process = try HarnessProcess(installation, provider: provider)
        child = process
        Task { [weak self] in
            for await frame in process.frames {
                guard let self else { process.stop(); return }
                await self.receive(frame, from: process)
            }
            await self?.ended(process)
        }
        let hello = try await rpc("initialize", ["protocolVersion": 1, "clientCapabilities": [:] as [String: String],
                                                "clientInfo": ["name": "Meridian", "version": "8.0"]])
        try ACPHandshake.validate(hello, provider: provider.name)
    }

    private func ended(_ process: HarnessProcess) {
        guard child === process else { return }
        let reason = process.diagnostic
        disconnect(Problem("\(provider.name) 已退出。" + (reason.isEmpty ? "请重新连接。" : reason)))
    }

    func disconnect(_ error: Error) {
        idle?.cancel()
        child?.stop()
        child = nil
        for request in waiting.values { request.reply.resume(throwing: error) }
        waiting.removeAll()
        turns.removeAll()
        sessions.removeAll()
        policies.removeAll()
        instructions.removeAll()
    }

    func shutdown() async {
        starting?.cancel()
        guard let process = child else { return }
        for id in sessions.keys { close(id) }
        disconnect(CancellationError())
        _ = await process.exitStatus.first { _ in true }
    }

    func scheduleIdle() {
        idle?.cancel()
        guard waiting.isEmpty, turns.isEmpty, child != nil else { return }
        let delay = idleDelay
        idle = Task { [weak self] in
            try? await Task.sleep(for: delay, tolerance: .milliseconds(100))
            if !Task.isCancelled { await self?.expire() }
        }
    }

    private func expire() async {
        if !Task.isCancelled && waiting.isEmpty && turns.isEmpty { await shutdown() }
    }

    private func abandon(_ id: Int, error: Error) {
        guard let request = waiting[id] else { return }
        if let session = request.prompt {
            cancel(session, cause: error)
        } else {
            waiting.removeValue(forKey: id)?.reply.resume(throwing: error)
        }
    }

    func rpc(_ method: String, _ params: [String: Any], budget: Duration? = nil) async throws -> [String: Any] {
        guard let child else { throw Problem("\(provider.name) 已断开，请重试。") }
        try Task.checkCancellation()
        idle?.cancel()
        sequence += 1
        let id = sequence
        let duration = method == "session/prompt" ? budget : .seconds(method == "initialize" ? 10 : 20)
        let timeout = duration.map { delay in
            Task {
                try await Task.sleep(for: delay)
                if let session = waiting[id]?.prompt, turns[session]?.checking == true {
                    try await Task.sleep(for: .seconds(12))
                }
                let note = child.diagnostic
                abandon(id, error: Problem("\(provider.name) 响应超时。" + (note.isEmpty ? "请检查登录状态后重试。" : note)))
            }
        }
        defer { timeout?.cancel(); scheduleIdle() }
        let bytes: Data = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                do {
                    try child.send(["id": id, "method": method, "params": params])
                    waiting[id] = (continuation, method == "session/prompt" ? params.text("sessionId") : nil)
                } catch { continuation.resume(throwing: error) }
            }
        } onCancel: { Task { await self.abandon(id, error: CancellationError()) } }
        guard let frame = object(bytes) else { throw Problem("\(provider.name) 返回了无效的协议消息。") }
        if let error = frame["error"] as? [String: Any] { throw Problem(Evidence.redact(error.text("message"))) }
        return frame["result"] as? [String: Any] ?? [:]
    }

    private func receive(_ data: Data, from process: HarnessProcess) async {
        guard process === child else { return }
        guard let row = object(data) else { return }
        if row["method"] == nil, let key = row.number("id"), row["result"] != nil || row["error"] != nil {
            guard let request = waiting.removeValue(forKey: key) else { return }
            if let id = request.prompt, let cause = turns[id]?.cancellation {
                request.reply.resume(throwing: cause)
            } else {
                request.reply.resume(returning: data)
            }
            return
        }
        await handle(row)
    }
}
