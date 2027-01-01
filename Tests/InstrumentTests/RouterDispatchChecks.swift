import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testDispatch(_ root: URL, fresh: RouterCandidate, target: RouterCandidate) async throws {
        let base = root.appending(path: ".gemini/config/meridian-monitor")
        let receipts = base.appending(path: "receipts")
        let files = FileManager.default
        try files.createDirectory(at: receipts, withIntermediateDirectories: true)
        try Data().write(to: base.appending(path: "dispatch-bridge.alive"))
        let store = RouterAttachmentStore(root: root)
        let image = try store.save(Data([1, 2]), name: "input.png")
        try testWindowCapture(image)
        let document = try store.save(Data([3]), name: "brief.pdf")
        let mode = try files.attributesOfItem(atPath: image.url.path)[.posixPermissions] as? NSNumber
        equal(mode?.intValue, 0o600)
        let desktop = StubCodexDesktop(
            steer: CodexAXOutcome(ok: false, code: "ACCESSIBILITY_DENIED", error: "需要授权")
        )
        let dispatcher = RouterDispatcher(profile: root, root: root, receiptTimeout: .milliseconds(100), codexDesktop: desktop)
        let config = try legacyConfig(root)
        let blocked = RouterScope(folders: [.init(.antigravity, path: fresh.folderPath, enabled: false)])
        try blocked.save(profile: root)
        do {
            _ = try await dispatcher.send(fresh, prompt: "测试停用目录", attachments: [], title: "", mode: "execute")
            throw Problem("停用目录仍允许发送。")
        } catch let error as Problem { equal(error.localizedDescription, "该项目已移出路由范围，请重新选择对话。") }
        equal(base.appending(path: "queue").exists, false)
        try RouterScope(folders: config.routeAgents.map { .init($0.client, path: fresh.folderPath) }).save(profile: root)
        let vocabulary = RouterVocabulary(profile: root)
        let feedback = RouterFeedback(plan: nil, spoken: "检查 QuickRoute 的进度")
        let corrected = "检查 QuickRouter 的进度"
        let presets = try RouterPresetStore(root: nil).load()
        let turbo = presets[2]
        let scoped = try AgentFixture.scopedPreset()
        for candidate in [fresh, target] {
            let preset = candidate.isNew ? turbo : scoped
            let id: UUID
            do {
                _ = try await dispatcher.send(candidate, prompt: corrected, attachments: [image, document],
                                              title: "离线投递", mode: "execute", preset: preset, feedback: feedback)
                preconditionFailure("Queue writes are not proof of delivery")
            } catch DeliveryPending.waiting(let key) { id = key }
            if candidate.isNew { equal(try vocabulary.read(), []) }
            let name = id.uuidString.lowercased() + ".json"
            let path = base.appending(path: "queue/" + name)
            guard let row = object(try Data(contentsOf: path)) else { throw Problem("Missing v2 request") }
            equal(row.number("version"), 2)
            equal(row.text("action"), candidate.action)
            equal(row.text("prompt"), candidate.isNew ? corrected + "\n\nFast+persistent 模式。Codex 完成大部分工作。" : corrected)
            equal(row.text("projectId"), "p")
            equal(row.text("conversationId"), candidate.conversationId)
            equal(row["attachments"] as? [[String: String]], [image.record, document.record])
            equal(try FactoryLedger(root: root).active().count, candidate.isNew ? 0 : 1)
            let conversation = candidate.isNew ? "created" : candidate.conversationId
            let receipt: [String: Any] = ["ok": true, "mode": "agentapi", "conversationId": conversation, "projectId": "p"]
            try JSONSerialization.data(withJSONObject: receipt).write(to: receipts.appending(path: name))
            try files.removeItem(at: path)
            let sent = try await dispatcher.send(candidate, prompt: corrected, attachments: [image, document],
                                                 title: "离线投递", mode: "execute", preset: preset, pending: .waiting(id), feedback: feedback)
            equal(try vocabulary.read(), ["QuickRouter"])
            equal(sent.conversationID, conversation)
            equal(sent.projectID, "p")
            precondition(!sent.taskID.isEmpty && !path.exists)
        }
        let thread = UUID().uuidString.lowercased()
        let codexBin = try CodexControlFixture.installCodexCLI(in: root, newThreadID: thread)
        let log = try CodexControlFixture.seedThread(in: root, id: thread, cwd: "/sample", title: "同步文件", running: true)
        for id in ["", thread] {
            let candidate = RouterCandidate(client: .codex, folderPath: "/sample", conversationId: id)
            let sent = try await dispatcher.send(candidate, prompt: "投递测试", attachments: [image, document],
                                                 title: "同步文件", mode: "execute", preset: turbo)
            equal(sent.conversationID, thread)
            equal(sent.mode, id.isEmpty ? "codex_app_server_then_queue" : "desktop_queue_then_ax_steer")
            equal(sent.queued, !id.isEmpty)
            precondition(!sent.taskID.isEmpty)
        }
        let calls = try String(contentsOf: codexBin.deletingLastPathComponent().appending(path: "codex.calls"), encoding: .utf8)
        precondition(calls.contains("service_tier=\\\"fast\\\"") && calls.contains("model_reasoning_effort=\\\"persistent\\\""))
        precondition(calls.contains(document.url.path))
        let ledger = FactoryLedger(root: root)
        equal(try ledger.active().count, 3)
        equal(try ledger.active().filter { $0.note.contains("排队") }.count, 1)
        try await testUncertainDelivery(
            dispatcher, root: root, fresh: fresh, receipts: receipts,
            codexBin: codexBin, desktop: desktop, log: log, thread: thread
        )
        equal(try ledger.active().count, 3)
    }

    private func testUncertainDelivery(
        _ dispatcher: RouterDispatcher, root: URL, fresh: RouterCandidate, receipts: URL,
        codexBin: URL, desktop: StubCodexDesktop, log: URL, thread: String
    ) async throws {
        let queue = receipts.deletingLastPathComponent().appending(path: "queue")
        let binDir = codexBin.deletingLastPathComponent()
        func send(_ candidate: RouterCandidate, _ pending: DeliveryPending? = nil) async throws {
            _ = try await dispatcher.send(candidate, prompt: "只发送一次", attachments: [], title: "", mode: "execute", pending: pending)
            throw Problem("Unverified delivery counted as success")
        }
        let key = UUID()
        let receipt = receipts.appending(path: key.uuidString.lowercased() + ".json")
        try Data(#"{"ok":false,"mode":"conversation-service","error":"新建对话结果未知"}"#.utf8).write(to: receipt)
        do { try await send(fresh, .waiting(key)) }
        catch let pending as DeliveryPending {
            equal(pending.reference, key.uuidString.lowercased())
            equal(pending.canCheck, false)
            do { try await send(fresh, pending) } catch DeliveryPending.unknown { }
        }
        equal(try FileManager.default.contentsOfDirectory(atPath: queue.path).count, 0)
        let follow = RouterCandidate(client: .codex, folderPath: "/sample", conversationId: thread)
        let uncertainOutcomes: [(CodexAXOutcome, Bool)] = [
            (CodexAXOutcome(ok: false, code: "QUEUED_MATCH_NOT_FOUND", error: "未匹配"), false),
            (CodexAXOutcome(ok: true, clickedLabel: "引导", clickedCount: 1, remainingQueued: 0), false),
            (CodexAXOutcome(ok: false, code: "NO_QUEUED_MESSAGES", error: "已消费"), true)
        ]
        let noQueueMarker = binDir.appending(path: "codex.noqueue")
        for (outcome, dropQueue) in uncertainOutcomes {
            desktop.steerOutcome = outcome
            desktop.onSteer = nil
            if dropQueue {
                try? FileManager.default.removeItem(at: root.appending(path: ".codex/queue_1.sqlite"))
                try Data().write(to: noQueueMarker)
            } else {
                try? FileManager.default.removeItem(at: noQueueMarker)
            }
            do { try await send(follow) }
            catch let pending as DeliveryPending {
                equal(pending.reference.contains(thread), true)
                equal(pending.canCheck, false)
                do { try await send(follow, pending) } catch DeliveryPending.unknown { }
            }
        }
        try? FileManager.default.removeItem(at: noQueueMarker)
        let cliThread = UUID().uuidString.lowercased()
        _ = try CodexControlFixture.seedThread(in: root, id: cliThread, cwd: "/sample", title: "命令行", source: "cli", running: true)
        do { try await send(RouterCandidate(client: .codex, folderPath: "/sample", conversationId: cliThread)) }
        catch let error as Problem { equal(error.localizedDescription.contains("NON_DESKTOP_THREAD"), true) }

        let missingThread = UUID().uuidString.lowercased()
        do { try await send(RouterCandidate(client: .codex, folderPath: "/sample", conversationId: missingThread)) }
        catch let error as Problem { equal(error.localizedDescription.contains("未找到对应的 Codex 对话"), true) }

        let failMarker = binDir.appending(path: "codex.fail")
        try? FileManager.default.removeItem(at: root.appending(path: ".codex/queue_1.sqlite"))
        try Data().write(to: failMarker)
        do { try await send(follow) }
        catch let error as Problem { equal(error.localizedDescription.contains("Codex 入队失败"), true) }
        try? FileManager.default.removeItem(at: failMarker)

        desktop.steerOutcome = CodexAXOutcome(ok: false, code: "APP_OR_WINDOW_NOT_FOUND", error: "未找到窗口")
        let queuedDelivery = try await dispatcher.send(follow, prompt: "仍在排队", attachments: [], title: "", mode: "execute")
        equal(queuedDelivery.queued, true)

        desktop.steerOutcome = CodexAXOutcome(ok: true, clickedLabel: "引导", clickedCount: 1, remainingQueued: 0)
        desktop.onSteer = { _, _ in try? CodexControlFixture.appendUserMessage(to: log, text: "立即引导成功") }
        let steeredDelivery = try await dispatcher.send(follow, prompt: "立即引导成功", attachments: [], title: "", mode: "execute")
        equal(steeredDelivery.queued, false)
    }
}
