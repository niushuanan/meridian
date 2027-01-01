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
        let dispatcher = RouterDispatcher(profile: root, root: root, receiptTimeout: .milliseconds(100))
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
        let script = root.appending(path: ".gemini/config/skills/codex-relay/scripts/codex_relay.py")
        try files.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        let stub = #"""
        import json, sys
        args = sys.argv[1:]
        route = ["new","--project","/sample","--method","app-server","--no-wait"] if args[0]=="new" else ["steer","--thread","\#(thread)"]
        if args[0] == "new": route += ["--speed-tier", "fast", "--persistent"]
        assert args == route + ["--image","\#(image.url.path)","--mode","execute","--message","-","--json"]
        assert sys.stdin.read() == "投递测试\n\nFast+persistent 模式。Codex 完成大部分工作。\n\n附带本地文件\n\#(document.url.path)"
        payload = {"ok":True, "thread_id":"\#(thread)", "via":"desktop_queue"}
        if args[0] == "new":
            payload.update(turn_id="turn", turn_status="inProgress")
        else:
            payload.update(delivered="queued_fallback", queued_in_ui=True, verified_in_rollout=False)
        print(json.dumps(payload))
        """#
        try stub.write(to: script, atomically: true, encoding: .utf8)
        for id in ["", thread] {
            let candidate = RouterCandidate(client: .codex, folderPath: "/sample", conversationId: id)
            let sent = try await dispatcher.send(candidate, prompt: "投递测试", attachments: [image, document],
                                                 title: "同步文件", mode: "execute", preset: turbo)
            equal(sent.conversationID, thread)
            equal(sent.mode, "desktop_queue")
            equal(sent.queued, !id.isEmpty)
            precondition(!sent.taskID.isEmpty)
        }
        let ledger = FactoryLedger(root: root)
        equal(try ledger.active().count, 3)
        equal(try ledger.active().filter { $0.note.contains("排队") }.count, 1)
        try await testUncertainDelivery(dispatcher, fresh: fresh, receipts: receipts, relay: script, thread: thread)
        equal(try ledger.active().count, 3)
    }

    private func testUncertainDelivery(_ dispatcher: RouterDispatcher, fresh: RouterCandidate, receipts: URL,
                                       relay: URL, thread: String) async throws {
        let queue = receipts.deletingLastPathComponent().appending(path: "queue")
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
        let new = RouterCandidate(client: .codex, folderPath: "/sample")
        let script = #"""
        import json, sys
        from pathlib import Path
        sys.stdin.read()
        with Path(__file__).with_name('attempts').open('a') as f:
            f.write('1')
        print(json.dumps(dict(thread_id="\#(thread)", **RESULT)))
        """#
        let unconfirmed = [
            (follow, "dict(ok=True, delivered='unverified_gui_submit')"),
            (follow, "dict(ok=True, delivered='queued_fallback', queued_in_ui=False, code='QUEUED_MATCH_NOT_FOUND')"),
            (follow, "dict(ok=True, delivered='steered_unconfirmed', queued_in_ui=False)"),
            (follow, "dict(ok=True, delivered='steered', verified_in_rollout=False)"),
            (follow, "dict(ok=False, delivered='failed', stderr='Command timed out after 60 seconds')"),
            (follow, "dict(ok=False, code='STEER_FAILED', queue_cli_error='Command timed out after 60 seconds')"),
            (follow, "dict(ok=False, code='STEER_FAILED', error='Command timed out after 15 seconds')"),
            (new, "dict(ok=False, code='MODEL_OR_EFFORT_MISMATCH', turn_id='original')"),
            (new, "dict(ok=True)")
        ]
        for (candidate, reply) in unconfirmed {
            try script.replacingOccurrences(of: "RESULT", with: reply).write(to: relay, atomically: true, encoding: .utf8)
            do { try await send(candidate) }
            catch let pending as DeliveryPending {
                equal(pending.reference.contains(thread), true)
                equal(pending.canCheck, false)
                if reply.contains("original") { equal(pending.reference.contains("original"), true) }
                do { try await send(candidate, pending) } catch DeliveryPending.unknown { }
            }
        }
        equal(try Data(contentsOf: relay.deletingLastPathComponent().appending(path: "attempts")).count, unconfirmed.count)
        for (key, reason) in [("code", "NON_DESKTOP_THREAD"), ("error", "未找到对应的 Codex 对话: sample"), ("code", "STEER_FAILED")] {
            try script.replacingOccurrences(of: "RESULT", with: "dict(ok=False, \(key)='\(reason)')")
                .write(to: relay, atomically: true, encoding: .utf8)
            do { try await send(follow) }
            catch let error as Problem { equal(error.localizedDescription.contains(reason), true) }
        }
        let queued = "dict(ok=True, delivered='steered_unconfirmed', queued_in_ui=True, verified_in_rollout=False)"
        try script.replacingOccurrences(of: "RESULT", with: queued)
            .write(to: relay, atomically: true, encoding: .utf8)
        let delivery = try await dispatcher.send(follow, prompt: "仍在排队", attachments: [], title: "", mode: "execute")
        equal(delivery.queued, true)
    }
}
