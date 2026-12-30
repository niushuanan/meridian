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
        try await testCancellation(bridge)
        let recent = RouterCandidate(client: .antigravity, folderPath: "/sample", projectId: "p", conversationId: "c1")
        let target = RouterCandidate(client: .antigravity, folderPath: "/sample", projectId: "p", conversationId: "c2")
        let fresh = RouterCandidate(client: .antigravity, folderPath: "/sample", projectId: "p")
        let snapshot = ContextSnapshot(candidates: [recent, target, fresh], profile: root)
        let router = QuickRouter(bridge: bridge, timeout: .seconds(3))
        let wav = Data("RIFF".utf8)
        var chunks = [String]()
        await router.prepare()
        async let route = router.route("继续做", snapshot: snapshot, wav: wav)
        async let polish = router.polish("保留对比", wav: wav) { chunks.append($0) }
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
        equal(await short.polish("timeout"), "timeout")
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
        print("PASS Router · one process, concurrent sessions, isolated permissions, WAV, fallback, shutdown, delivery receipts")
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
        for candidate in [fresh, target] {
            let id: UUID
            do {
                _ = try await dispatcher.send(candidate, prompt: "确认测试", attachments: [image, document], title: "离线投递", mode: "execute")
                preconditionFailure("Queue writes are not proof of delivery")
            } catch let pending as RouterDispatcher.Pending { id = pending.request }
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
            let sent = try await dispatcher.send(candidate, prompt: "确认测试", attachments: [image, document],
                                                 title: "离线投递", mode: "execute", pending: id)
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
        route = ["new","--project","/sample","--no-wait"] if args[0]=="new" else ["steer","--thread","\#(thread)"]
        assert args == route + ["--image","\#(image.url.path)","--mode","execute","--message","-","--json"]
        assert sys.stdin.read() == "投递测试\n\n附带本地文件\n\#(document.url.path)"
        print(json.dumps({"ok":True,"thread_id":"\#(thread)","via":"desktop_queue"}))
        """#
        try stub.write(to: script, atomically: true, encoding: .utf8)
        for id in ["", thread] {
            let candidate = RouterCandidate(client: .codex, folderPath: "/sample", conversationId: id)
            let sent = try await dispatcher.send(candidate, prompt: "投递测试", attachments: [image, document],
                                                 title: "同步文件", mode: "execute")
            equal(sent.conversationID, thread)
            equal(sent.mode, "desktop_queue")
            precondition(!sent.taskID.isEmpty)
        }
        equal(try FactoryLedger(root: root).active().count, 3)
    }
}
