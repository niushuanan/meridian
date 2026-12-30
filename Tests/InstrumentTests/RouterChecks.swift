import CoreGraphics
import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    @MainActor func testRouter() async throws {
        testWake()
        let root = Self.scratch.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let stub = try AgentFixture.install(at: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let bridge = HarnessBridge(home: root, cli: stub, idleDelay: .milliseconds(500))
        let command = try await bridge.open()
        equal(command.mode, "default")
        equal(command.efforts, ["low", "medium", "high", "xhigh"])
        var statuses = [String]()
        let answer = try await bridge.prompt(command.id, "check") { event in
            switch event {
            case .permission(let call):
                precondition(call.name == "meridian_codex_relay" && call.copyText == "确认测试")
                Task { await bridge.answer(command.id, call: call.id, .once) }
            case .tool(let call): statuses.append(call.status)
            default: break
            }
        }
        equal(answer, "ok")
        equal(statuses, ["in_progress", "pending", "in_progress", "completed"])
        // Restricting one command must not demote the whole interactive session.
        try await bridge.prompt(command.id, "reject", access: .routerOnly)
        let denied = try await bridge.prompt(command.id, "reject", access: .verify)
        equal(denied, "已拒绝这次操作。")
        let lookup = try await bridge.open(purpose: .route, instruction: "只查证")
        let checked = try await bridge.prompt(lookup.id, "verify", access: .full, timeout: .milliseconds(200))
        equal(checked, "checked")
        await bridge.close(lookup.id)
        try await testCancellation(bridge)
        let recent = RouterCandidate(client: .antigravity, folderPath: "/sample", projectId: "p", conversationId: "c1")
        let target = RouterCandidate(client: .antigravity, folderPath: "/sample", projectId: "p", conversationId: "c2")
        let fresh = RouterCandidate(client: .antigravity, folderPath: "/sample", projectId: "p")
        let snapshot = ContextSnapshot(candidates: [recent, target, fresh], profile: root)
        let router = QuickRouter(bridge: bridge, timeout: .seconds(3))
        let clip = VoiceAudio(data: Data("TESTftypM4A ".utf8), format: .m4a, duration: 4.2)
        var chunks = [String]()
        await router.prepare(snapshot: snapshot)
        async let route = router.route("继续做", snapshot: snapshot, audio: clip)
        async let polish = router.polish("保留对比", snapshot: snapshot, audio: clip) { chunks.append($0) }
        let (plan, draft) = await (route, polish)
        equal(plan.candidates, [target, recent, fresh])
        equal(plan.mode, "plan")
        equal(draft, "保留对比。")
        equal(chunks, ["保留", "保留对比。"])
        let invalid = await router.route("invalid", snapshot: snapshot)
        equal(invalid.candidates, snapshot.fallback(for: "invalid"))
        let short = QuickRouter(bridge: bridge, timeout: .milliseconds(120))
        let delayed = await short.route("timeout", snapshot: snapshot)
        equal(delayed.candidates, snapshot.fallback(for: "timeout"))
        equal(await short.polish("timeout", snapshot: snapshot), "timeout")
        let starts = try String(contentsOf: bridge.workspace.appending(path: "starts"), encoding: .utf8)
            .split(separator: "\n").compactMap { Int32($0) }
        equal(starts.count, 1)
        try await Task.sleep(for: .milliseconds(900))
        equal(await bridge.memory, nil)
        let deadline = ContinuousClock.now + .seconds(4)
        while ProcessTree.info(starts[0]) != nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        try require(ProcessTree.info(starts[0]) == nil, "ACP process did not exit")
        try await testDispatch(root, fresh: fresh, target: target)
        print("PASS Router · one process, concurrent sessions, isolated permissions, M4A, fallback, shutdown, delivery receipts")
    }

    @MainActor private func testCancellation(_ bridge: HarnessBridge) async throws {
        let peer = try await bridge.open(purpose: .route, instruction: "Route only")
        for byTask in [true, false] {
            let old = try await bridge.open()
            var peerStarted = false, stale = "", permissions = [String]()
            let running = Task {
                try await bridge.prompt(peer.id, "parallel") { event in
                    if case .text = event { peerStarted = true }
                }
            }
            let previous = Task {
                try await bridge.prompt(old.id, "same question") { event in
                    switch event {
                    case .permission(let call): permissions.append(call.copyText)
                    case .text(let chunk): stale += chunk
                    default: break
                    }
                }
            }
            let deadline = ContinuousClock.now + .seconds(4)
            let limit = Task {
                try await ContinuousClock().sleep(until: deadline)
                await bridge.shutdown()
            }
            defer { limit.cancel(); previous.cancel(); running.cancel() }
            while !peerStarted || permissions.isEmpty {
                try require(ContinuousClock.now < deadline, "Missing concurrent route or permission request")
                try await Task.sleep(for: .milliseconds(5))
            }
            if byTask { previous.cancel() } else { await bridge.cancel(old.id) }
            // Re-ask without awaiting the cancelled prompt. The fixture withholds its final response.
            let next = try await bridge.open()
            var events = [String]()
            let reply = try await bridge.prompt(next.id, "same question") { event in
                if case .text(let chunk) = event { events.append(chunk) }
                else { events.append("unexpected event") }
            }
            do {
                _ = try await previous.value
                throw Problem("A cancelled question completed normally")
            } catch is CancellationError {}
            equal(await bridge.isOpen(old.id), false)
            equal(await bridge.isOpen(next.id), true)
            equal(permissions, ["first"])
            equal(stale, "")
            equal(events, ["fresh"])
            equal(reply, "fresh")
            equal(try await running.value, "still alive")
            await bridge.close(next.id)
        }
        await bridge.close(peer.id)
        print("PASS ACP · repeat question after cancellation, pending and late permissions denied, peer uninterrupted")
    }

    private func testWake() {
        var tap = WakeGesture(.standard)
        equal(tap.handle(.flagsChanged, code: 60, flags: .maskShift), .voicePrepare)
        equal(tap.pressed, true)
        equal(tap.handle(.flagsChanged, code: 60, flags: []), .voiceToggle)
        equal(tap.pressed, false)
        for type: CGEventType in [.keyDown, .leftMouseDown, .flagsChanged] {
            _ = tap.handle(.flagsChanged, code: 60, flags: .maskShift)
            _ = tap.handle(type, code: 0, flags: .maskShift)
            equal(tap.pressed, false)
            equal(tap.hold(), nil)
            equal(tap.handle(.flagsChanged, code: 60, flags: []), nil)
        }
        _ = tap.handle(.flagsChanged, code: 60, flags: .maskShift)
        equal(tap.hold(), .voiceStart)
        equal(tap.handle(.keyDown, code: 8, flags: .maskShift), .voiceCancel)
        equal(tap.handle(.flagsChanged, code: 60, flags: []), nil)
        tap.binding = WakeKey(code: 49, flags: CGEventFlags.maskAlternate.rawValue, label: "⌥ Space")
        equal(tap.handle(.keyDown, code: 49, flags: []), nil)
        equal(tap.handle(.keyDown, code: 49, flags: .maskAlternate), .voicePrepare)
        equal(tap.hold(), .voiceStart)
        equal(tap.handle(.keyUp, code: 49, flags: .maskAlternate), .voiceStop)
        _ = tap.handle(.keyDown, code: 49, flags: .maskAlternate)
        equal(tap.handle(.flagsChanged, code: 58, flags: []), .voiceToggle)
        equal(tap.handle(.keyUp, code: 49, flags: []), nil)
    }

    private func testDispatch(_ root: URL, fresh: RouterCandidate, target: RouterCandidate) async throws {
        let base = root.appending(path: ".gemini/config/meridian-monitor")
        let receipts = base.appending(path: "receipts")
        let files = FileManager.default
        try files.createDirectory(at: receipts, withIntermediateDirectories: true)
        try Data().write(to: base.appending(path: "dispatch-bridge.alive"))
        let store = RouterAttachmentStore(root: root)
        let image = try store.save(Data([1, 2]), name: "input.png")
        let document = try store.save(Data([3]), name: "brief.pdf")
        let mode = try files.attributesOfItem(atPath: image.url.path)[.posixPermissions] as? NSNumber
        equal(mode?.intValue, 0o600)
        let dispatcher = RouterDispatcher(profile: root, root: root, receiptTimeout: .milliseconds(100))
        let blocked = RouterScope(folders: [.init(.antigravity, path: fresh.folderPath, enabled: false)])
        try blocked.save(profile: root)
        do {
            _ = try await dispatcher.send(fresh, prompt: "测试停用目录", attachments: [], title: "", mode: "execute")
            throw Problem("停用目录仍允许发送。")
        } catch let error as Problem { equal(error.localizedDescription, "该项目已移出路由范围，请重新选择对话。") }
        equal(base.appending(path: "queue").exists, false)
        try RouterScope(folders: RouterScope.clients.map { .init($0, path: fresh.folderPath) }).save(profile: root)
        let vocabulary = RouterVocabulary(profile: root)
        let feedback = RouterFeedback(plan: nil, spoken: "检查 QuickRoute 的进度")
        let corrected = "检查 QuickRouter 的进度"
        for candidate in [fresh, target] {
            let id: UUID
            do {
                _ = try await dispatcher.send(candidate, prompt: corrected, attachments: [image, document],
                                               title: "离线投递", mode: "execute", feedback: feedback)
                preconditionFailure("Queue writes are not proof of delivery")
            } catch DeliveryPending.waiting(let key) { id = key }
            if candidate.isNew { equal(try vocabulary.read(), []) }
            let name = id.uuidString.lowercased() + ".json"
            let path = base.appending(path: "queue/" + name)
            guard let row = object(try Data(contentsOf: path)) else { throw Problem("Missing v2 request") }
            equal(row.number("version"), 2)
            equal(row.text("action"), candidate.action)
            equal(row.text("projectId"), "p")
            equal(row.text("conversationId"), candidate.conversationId)
            equal(row["attachments"] as? [[String: String]], [image.record, document.record])
            equal(try FactoryLedger(root: root).active().count, candidate.isNew ? 0 : 1)
            let conversation = candidate.isNew ? "created" : candidate.conversationId
            let receipt: [String: Any] = ["ok": true, "mode": "agentapi", "conversationId": conversation, "projectId": "p"]
            try JSONSerialization.data(withJSONObject: receipt).write(to: receipts.appending(path: name))
            try files.removeItem(at: path)
            let sent = try await dispatcher.send(candidate, prompt: corrected, attachments: [image, document],
                                                 title: "离线投递", mode: "execute", pending: .waiting(id), feedback: feedback)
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
        assert args == route + ["--image","\#(image.url.path)","--mode","execute","--message","-","--json"]
        assert sys.stdin.read() == "投递测试\n\n附带本地文件\n\#(document.url.path)"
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
                                                 title: "同步文件", mode: "execute")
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
