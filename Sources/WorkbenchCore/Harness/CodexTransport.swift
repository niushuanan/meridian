import Foundation
import Instrument

extension CodexSession {
    struct ThreadInUse: LocalizedError {
        var errorDescription: String? { "另一个 Codex 客户端正在写入这条会话，请先在那里结束会话或新开一条。" }
    }
    struct RequestFailure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
        var turnEnded: Bool {
            let text = message.lowercased()
            return ["no active turn", "turn is not active", "turn has ended", "no longer active",
                    "turn already completed", "expected active turn"].contains(where: text.contains)
        }
    }

    func connect() async throws {
        guard child == nil else { return }
        let process = try HarnessProcess(installation, provider: provider)
        child = process
        Task { [weak self] in
            for await line in process.frames {
                guard let self else { process.stop(); return }
                await self.read(line, from: process)
            }
            await self?.closed(process)
        }
        do {
            _ = try await rpc("initialize", [
                "clientInfo": ["name": "meridian", "version": "8.0"],
                "capabilities": ["experimentalApi": true]
            ])
            try send(["method": "initialized", "params": [:] as [String: String]])
        } catch { disconnect(error); throw error }
    }

    func send(_ frame: [String: Any]) throws {
        guard let child else { throw Problem("Codex 长连接已断开。") }
        try child.send(frame, versioned: false)
    }

    func rpc(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        try Task.checkCancellation()
        sequence += 1
        let id = sequence
        let timeout = Task {
            try await Task.sleep(for: .seconds(20))
            waiting.removeValue(forKey: id)?.resume(throwing: Problem("Codex 没有确认 \(method)，请先核对会话状态。"))
        }
        defer { timeout.cancel() }
        let bytes: Data = try await withCheckedThrowingContinuation { reply in
            waiting[id] = reply
            do { try send(["id": id, "method": method, "params": params]) }
            catch { waiting.removeValue(forKey: id)?.resume(throwing: error) }
        }
        guard let frame = object(bytes) else { throw Problem("Codex 返回了无法读取的响应。") }
        if let error = frame["error"] as? [String: Any] {
            let message = Evidence.redact(error.text("message"))
            if message.contains("ThreadInUse") || (error.number("code") == -32600 && message.contains("already has an active writer")) {
                throw ThreadInUse()
            }
            throw RequestFailure(message: message)
        }
        return frame["result"] as? [String: Any] ?? [:]
    }

    private func read(_ data: Data, from process: HarnessProcess) async {
        guard process === child else { return }
        guard let frame = object(data), frame["method"] != nil || frame["result"] != nil || frame["error"] != nil else {
            noise += 1
            if noise > 100 { disconnect(Problem("Codex 连续返回了超过 100 行无效消息，请检查启动命令。")) }
            return
        }
        noise = 0
        if frame["method"] == nil, let id = frame.number("id") {
            waiting.removeValue(forKey: id)?.resume(returning: data)
        } else {
            do { try await event(frame) } catch { disconnect(error) }
        }
    }

    private func closed(_ process: HarnessProcess) {
        if process === child { disconnect(Problem("Codex 长连接已结束。" + process.diagnostic)) }
    }

    func disconnect(_ error: Error) {
        child?.stop()
        child = nil
        for reply in waiting.values { reply.resume(throwing: error) }
        waiting.removeAll()
        for (thread, turn) in pendingRootTurns { finish(thread, turn, with: .failure(error)) }
        threads.removeAll()
    }

    func shutdown() async {
        guard let process = child else { return }
        disconnect(CancellationError())
        _ = await process.exitStatus.first { _ in true }
    }
}
