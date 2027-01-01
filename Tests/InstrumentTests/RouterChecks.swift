import CoreGraphics
import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    @MainActor func testRouter() async throws {
        testWake()
        testWakeRecovery()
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
                case .permission(let request):
                    precondition(request.call.name == "meridian_codex_relay" && request.call.copyText == "确认测试")
                    Task { try await bridge.answer(command.id, request, .once) }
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
        try await testACPOptionsAndSteering(bridge)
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
        var titled = fresh
        titled.topic = "继续处理筛选条件"
        equal(plan.candidates, [target, recent, titled])
        equal(plan.mode, "plan")
        equal(draft, "保留对比。")
        equal(chunks, ["保留", "保留对比。"])
        let invalid = await router.route("invalid", snapshot: snapshot)
        equal(invalid.candidates, snapshot.fallback(for: "invalid"))
        try await testPresets(root, router, snapshot, clip)
        try await testSpeechGuard(router, root, clip)
        let short = QuickRouter(bridge: bridge, timeout: .milliseconds(120))
        let delayed = await short.route("timeout", snapshot: snapshot)
        equal(delayed.candidates, snapshot.fallback(for: "timeout"))
        equal(await short.polish("timeout", snapshot: snapshot), "timeout")
        let starts = try String(contentsOf: bridge.workspace.appending(path: "starts"), encoding: .utf8)
            .split(separator: "\n").compactMap { Int32($0) }
        try require(starts.count >= 3, "Expected independent command, router and tool-free processes")
        try await Task.sleep(for: .milliseconds(900))
        equal(await bridge.memory, nil)
        let deadline = ContinuousClock.now + .seconds(4)
        while starts.contains(where: { ProcessTree.info($0) != nil }) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        try require(starts.allSatisfy { ProcessTree.info($0) == nil }, "ACP process did not exit")
        try await testDispatch(root, fresh: fresh, target: target)
        print("PASS Router · separate MCP processes, concurrent sessions, isolated permissions, M4A, fallback, shutdown, delivery receipts")
    }

    private func testPresets(_ root: URL, _ router: QuickRouter, _ snapshot: ContextSnapshot, _ clip: VoiceAudio) async throws {
        let store = RouterPresetStore(root: root)
        equal(try store.load(), [])
        let seeds = try RouterPresetStore(root: nil).load()
        equal(seeds.map(\.name), ["规范软件开发流程", "UI/UX 设计师", "狂暴开发"])
        equal(seeds.map(\.id), ["standard-dev", "ui-ux-first", "turbo-direct"])
        equal(seeds.allSatisfy { $0.folderMatch.isEmpty }, true)
        for i in 1...4 { equal(seeds[0].suffix.contains("\n\(i). "), true) }
        let scoped = try AgentFixture.scopedPreset()
        equal(scoped.matches(RouterCandidate(client: .codex, folderPath: "/workspace/acme-web")), true)
        equal(scoped.matches(RouterCandidate(client: .codex, folderPath: "/workspace/not-acme-web")), false)
        equal(seeds[1].suffix.contains("Google Flow"), true)
        equal(seeds[2].speedLabel, "Fast + Persistent")
        let composed = RouterPresetStore.compose(prompt: "确认测试", preset: seeds[2])
        equal(RouterPresetStore.compose(prompt: composed, preset: seeds[2]), composed)
        guard let file = store.file else { throw Problem("缺少预设文件") }
        let custom = #"[{"id":"weekly","name":"排班","routingHint":"按周整理排班","folderMatch":["sample"],"suffix":"只在发送时追加"}]"#
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(custom.utf8).write(to: file)
        let choices = try store.load()
        let plan = await router.route("原音匹配排班任务", snapshot: snapshot, audio: clip, presets: choices)
        equal(plan.presetId, "weekly")
        equal(DispatchGate.estimate(plan), .direct)
        equal(plan.candidates.map(\.topic).map(\.count).allSatisfy { (6...14).contains($0) }, true)
        equal(plan.candidates.first?.displayLabel, "Antigravity / sample / 门店排班按周导出重构")
        equal(plan.candidates[1].destination.hasPrefix("新对话 · 排班汇总"), true)
        let outside = ContextSnapshot(candidates: [RouterCandidate(client: .antigravity, folderPath: "/else", conversationId: "c2")],
                                      profile: root)
        equal(await router.route("匹配排班任务", snapshot: outside, presets: choices).presetId, nil)
        equal(try Data(contentsOf: file), Data(custom.utf8))
        try Data("[]".utf8).write(to: file)
        equal(try store.load(), [])
        print("PASS Presets · clean defaults, v8 migration, edited file, ACP topics, semantic selection and folder scope")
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
                    case .permission(let request): permissions.append(request.call.copyText)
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
            // A late permission must be denied before the fixture acknowledges cancellation.
            if byTask { _ = try? await previous.value }
            let next = old
            var events = [String]()
            let reply = try await bridge.prompt(next.id, "same question") { event in
                if case .text(let chunk) = event { events.append(chunk) }
                else { events.append("unexpected event") }
            }
            do {
                _ = try await previous.value
                throw Problem("A cancelled question completed normally")
            } catch is CancellationError {}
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
}
