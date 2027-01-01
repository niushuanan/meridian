import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func checkBoardDelivery(_ sample: ContextFixture, root: URL) async throws {
        let profile = sample.profile, path = sample.folder.path
        let routing = BoardRouting(profile: profile)
        let plan = BoardRoutePlan(workspace: path, conversationID: sample.ag)
        equal(routing.resolve(plan, defaultWorkspace: "").action, "send")
        let bridge = profile.appending(path: ".gemini/config/meridian-monitor")
        let dispatch = BoardDispatcher(profile: profile, root: root, workspace: path)
        let board = BoardLedger(root: root), factory = FactoryLedger(root: root)
        var input = BoardPinInput()
        input.title = "验真投递"
        input.issueKey = "receipt"
        input.prodAction = "重启线上服务"
        input.route = plan
        input.media = [WorkMedia(path: try MediaFixture(root).png.path)]
        input.dossierSourcePath = root.appending(path: "note.md").path
        try Data("深研原文".utf8).write(to: URL(fileURLWithPath: input.dossierSourcePath))
        let pin = try board.add(input)
        do {
            _ = try await dispatch.dispatchExecuteVerified(pin: pin)
            preconditionFailure("Missing desktop bridge")
        } catch let error as Problem { equal(error.localizedDescription.contains("派发桥"), true) }
        do {
            _ = try await dispatch.dispatchCollectVerified(environments: [], windows: [])
            preconditionFailure("Missing collection bridge")
        } catch let error as Problem { equal(error.localizedDescription.contains("派发桥"), true) }
        equal(try board.runs(), [])
        for name in ["receipts", "queue"] {
            try FileManager.default.createDirectory(at: bridge.appending(path: name), withIntermediateDirectories: true)
        }
        try Data().write(to: bridge.appending(path: "dispatch-bridge.alive"))
        for (ok, id) in [(false, ""), (true, ""), (true, "wrong")] {
            async let request = boardReply(bridge, conversation: id, ok: ok)
            do { _ = try await dispatch.dispatchExecuteVerified(pin: pin); preconditionFailure("Unverified delivery") }
            catch let error as Problem { equal(ok, false); equal(error.localizedDescription, "拒绝投递") }
            catch let pending as BoardPendingDispatch { equal(ok, true); try dispatch.abandon(pending) }
            _ = try await request
        }
        do { _ = try await dispatch.dispatchCollectVerified(environments: ["示例"], windows: [], receiptTimeout: .milliseconds(50))
            preconditionFailure("Missing receipt") }
        catch let error as Problem { equal(error.localizedDescription.contains("超时"), true) }
        equal(try board.runs().first?.status, "failed")
        equal(try board.pin(id: pin.id), pin)
        equal(try factory.histories().isEmpty, true)

        async let request = boardReply(bridge, conversation: sample.ag)
        let sent = try await dispatch.dispatchExecuteVerified(pin: pin, userNote: " 保留原稿 ", codeOnly: true)
        let row = object(try await request)!
        equal(row.number("version"), 2)
        equal([row.text("kind"), row.text("action"), row.text("projectId"), row.text("conversationId")], ["board", "send", "alpha", sample.ag])
        equal([row.text("taskId"), row.text("pinId")], [sent.taskID, pin.id])
        let prompt = row.text("prompt")
        try require([sent.taskID, "保留原稿", pin.dossierPath, "read_file", "独立只读复审", "禁止任何生产写操作"].allSatisfy(prompt.contains)
                    && !prompt.contains(input.prodAction) && !prompt.contains("深研原文"), "Unsafe prompt or inline dossier")
        equal(row["attachments"] as? [[String: String]], [["path": pin.media[0].path, "kind": "image", "mimeType": "image/png"]])
        let linked = try board.pin(id: pin.id)!
        equal(linked.status, .active)
        equal([linked.route.conversationID, linked.conversationID, linked.linkedTaskID, linked.userNote], [sample.ag, sample.ag, sent.taskID, "保留原稿"])
        equal(try factory.histories().map { $0.map(\.source.conversation) }, [[sample.ag]])
        var update = WorkUpdate()
        update.id = sent.taskID
        update.progress = 65
        for (state, label) in [(WorkState.needsYou, "等你拍板"), (.blocked, "卡住了"), (.paused, "已暂停"),
                               (.working, "处理中 65%"), (.done, "已交付 · 待复检")] {
            update.state = state
            try factory.append(update)
            let events = try factory.latest(for: [sent.taskID])
            equal(BoardSnapshot(pins: [linked], runs: [], latest: events).entries.first?.deliveryLabel, label)
        }
        var newer = BoardPinInput()
        newer.title = "另一项正在开发"
        try board.update(board.add(newer).id) { $0.status = .active }
        equal(try board.pins(status: .verifying, limit: 1).first?.id, pin.id)
        var observation = input
        observation.prodAction = "更改生产配置"
        observation.evidence = "复检样本不足"
        observation.metrics = [.init("8 次", "请求")]
        observation.day = BoardClock.shifted(pin.day, by: 1)
        for count in [2, 3] {
            let waiting = try board.add(observation)
            equal(waiting.status, .verifying)
            equal([waiting.id, waiting.linkedTaskID, waiting.conversationID, waiting.day, waiting.prodAction],
                  [pin.id, sent.taskID, sample.ag, pin.day, input.prodAction])
            equal(waiting.seenCount, count)
            equal(waiting.metrics, observation.metrics)
            equal(waiting.evidence, observation.evidence)
        }
        let reopened = try board.verify(id: pin.id, cleared: false)
        try require(reopened.status == .unread && reopened.linkedTaskID.isEmpty && reopened.conversationID.isEmpty
                    && reopened.verificationNote.contains("复发"), "Explicit recurrence did not reopen the card")
        try await checkRecipientHistory(sample, dispatch: dispatch, board: board, factory: factory, media: pin.media)

        try sample.database(".gemini/antigravity/conversation_summaries.db", "UPDATE conversation_summaries SET killed=1")
        let fallback = routing.resolve(plan, defaultWorkspace: "")
        try require(fallback.fellBackToNew && fallback.action == "new" && fallback.plan.workspace == path, "Wrong fallback")
        let preview = try await dispatch.dispatchExecuteVerified(pin: reopened, dryRun: true)
        try require(preview.fellBackToNew && preview.conversationID.isEmpty, "Preview and actual route differ")
        let solo = BoardRoutePlan(workspace: path, conversationID: sample.ag, collab: .agSolo)
        let pending: BoardPendingDispatch
        do {
            _ = try await dispatch.dispatchExecuteVerified(pin: reopened, userNote: "保留回退点", routeOverride: solo,
                                                           codeOnly: false, receiptTimeout: .milliseconds(50))
            preconditionFailure("Accepted without a receipt")
        } catch let waiting as BoardPendingDispatch { pending = waiting }
        do { _ = try await dispatch.checkReceipt(for: pending); preconditionFailure("Missing receipt accepted") }
        catch let waiting as BoardPendingDispatch { equal(waiting.requestID, pending.requestID) }
        equal(try board.pin(id: pin.id), reopened)
        let queue = bridge.appending(path: "queue")
        equal(try FileManager.default.contentsOfDirectory(atPath: queue.path), [pending.requestID.uuidString.lowercased() + ".json"])
        let late = object(try await boardReply(bridge, conversation: "new-conversation"))!
        let heartbeat = bridge.appending(path: "dispatch-bridge.alive")
        try FileManager.default.removeItem(at: heartbeat)
        async let firstCheck = dispatch.checkReceipt(for: pending)
        async let secondCheck = dispatch.checkReceipt(for: pending)
        let (next, duplicate) = try await (firstCheck, secondCheck)
        try Data().write(to: heartbeat)
        equal([late.text("taskId"), next.taskID], [pending.taskID, pending.taskID])
        let approved = late.text("prompt")
        try require(next.fellBackToNew && approved.contains(input.prodAction) && approved.contains("Antigravity 独立执行"), "Approval scope")
        let saved = try board.pin(id: pin.id)!
        equal([saved.conversationID, saved.linkedTaskID, saved.userNote], ["new-conversation", pending.taskID, "保留回退点"])
        equal(try factory.latest(for: [pending.taskID]).map(\.source.conversation), ["new-conversation"])
        equal(duplicate, next)
        equal(try factory.history(for: pending.taskID).count, 1)
        let firstLine = String(approved.prefix { !$0.isNewline })
        try require(firstLine.hasPrefix("Meridian 任务 ID：\(pending.taskID)。") &&
                    ["--id \(pending.taskID)", "--project", "--title", "--client", "--conversation"].allSatisfy(firstLine.contains),
                    "Missing first check-in arguments")
        equal(try FileManager.default.contentsOfDirectory(atPath: queue.path), [])
        async let collection = boardReply(bridge, conversation: "inspection")
        let run = try await dispatch.dispatchCollectVerified(environments: ["示例"], windows: [])
        equal(object(try await collection)?.text("runId"), run.runID)
        equal(try board.runs().first?.conversationID, "inspection")
        try await checkQueuedDispatch(sample, dispatch: dispatch, board: board)
        try RouterScope(folders: []).save(profile: profile)
        equal(try routing.options(), [])
        try require(routing.resolve(plan, defaultWorkspace: "").error != nil, "Disabled directory accepted")
    }

    private func checkRecipientHistory(_ sample: ContextFixture, dispatch: BoardDispatcher,
                                       board: BoardLedger, factory: FactoryLedger, media: [WorkMedia]) async throws {
        let bridge = DesktopBridge(profile: sample.profile)
        for (mode, ok, expected) in [("agentapi-new", false, ""), ("conversation-service", false, ""),
                                     ("", false, sample.ag), ("conversation-service", true, "")] {
            var input = BoardPinInput()
            input.title = "核对接收端打卡"
            input.media = media
            input.route = BoardRoutePlan(workspace: sample.folder.path, conversationID: expected)
            var pin = try board.add(input)
            var update = WorkUpdate()
            update.title = input.title
            update.project = "画板"
            update.client = .antigravity
            if !expected.isEmpty {
                update.conversation = expected
                let previous = try factory.append(update)
                pin = try board.update(pin.id) { $0.linkedTaskID = previous.taskID }
            }
            let pending: BoardPendingDispatch
            do {
                _ = try await dispatch.dispatchExecuteVerified(pin: pin, userNote: "保留现场", receiptTimeout: .zero)
                preconditionFailure("Accepted before delivery")
            } catch let waiting as BoardPendingDispatch { pending = waiting }
            let request = bridge.queueFile(pending.requestID)
            let conversation = expected.isEmpty ? UUID().uuidString.lowercased() : expected
            if mode.isEmpty {
                try FileManager.default.removeItem(at: request)
            } else {
                let sent = try await boardReply(bridge.directory, conversation: ok ? conversation : "", ok: ok, mode: mode)
                equal(object(sent)?.text("taskId"), pending.taskID)
            }
            update.id = pending.taskID
            if !ok {
                update.client = expected.isEmpty ? .codex : .antigravity
                update.conversation = expected.isEmpty ? sample.codex : "another-thread"
                try factory.append(update)
                do { _ = try await dispatch.checkReceipt(for: pending); preconditionFailure("Unrelated check-in matched") }
                catch let waiting as BoardPendingDispatch { equal(waiting.requestID, pending.requestID) }
                equal(try board.pin(id: pin.id), pin)
            }
            update.client = .antigravity
            update.conversation = conversation
            let received = try factory.append(update)
            update.client = .codex
            update.conversation = sample.codex
            update.progress = 72
            update.stage = .code
            let handoff = try factory.append(update)
            let receipt = try await dispatch.checkReceipt(for: pending)
            equal(receipt.conversationID, conversation)
            equal(receipt.action, expected.isEmpty ? "new" : "send")
            let saved = try board.pin(id: pin.id)!
            equal(saved.status, .active)
            equal([saved.linkedTaskID, saved.conversationID, saved.userNote], [pending.taskID, conversation, "保留现场"])
            equal(Array(try factory.history(for: pending.taskID).suffix(2)), [received, handoff])
            equal(factory.directory.appending(path: "media/\(pending.taskID)").exists, false)
            equal(try FileManager.default.contentsOfDirectory(atPath: request.deletingLastPathComponent().path), [])
        }
    }

    private func checkQueuedDispatch(_ sample: ContextFixture, dispatch: BoardDispatcher, board: BoardLedger) async throws {
        let store = ConfigStore(profile: sample.profile)
        let routing = BoardRouting(profile: sample.profile)
        let folder = sample.folder.path
        let solo = BoardRoutePlan(workspace: folder, conversationID: sample.ag, collab: .agSolo, agentID: "antigravity")
        try store.update {
            $0.monitor.dispatchAgentID = "codex"
            $0.routing.defaultAgentID = "codex"
            for i in $0.agents.indices where $0.agents[i].adapter == .antigravity { $0.agents[i].enabled = false }
        }
        let switched = routing.resolve(solo, defaultWorkspace: sample.profile.path)
        equal(switched.plan.workspace, folder)
        equal(switched.plan.conversationID, "")
        equal(switched.plan.collab, .agSolo)
        equal(switched.error?.contains("Antigravity"), true)
        var removed = solo
        removed.workspace = sample.profile.path
        equal(routing.resolve(removed, defaultWorkspace: folder).error?.contains("重新选择"), true)
        let collect = try await dispatch.dispatchCollectVerified(environments: ["示例"], windows: [], dryRun: true)
        equal(collect.previewIssue, nil)
        try store.update {
            for i in $0.agents.indices { $0.agents[i].enabled = true }
        }
        let codexBin = try CodexControlFixture.installCodexCLI(in: sample.profile, newThreadID: sample.codex)
        let codexLog = sample.profile.appending(path: ".codex/rollout-\(sample.codex).jsonl")
        try Data((#"{"type":"event_msg","payload":{"type":"task_started","turn_id":"t-1"}}"# + "\n").utf8).write(to: codexLog)
        try sample.database(".codex/state_5.sqlite", "UPDATE threads SET rollout_path='\(codexLog.path)' WHERE id='\(sample.codex)';")
        var input = BoardPinInput()
        input.title = "只派一次"
        input.route = BoardRoutePlan(workspace: folder, conversationID: sample.codex, collab: .agSolo, agentID: "codex")
        let pin = try board.add(input)
        let pending: BoardPendingDispatch
        do {
            _ = try await dispatch.dispatchExecuteVerified(pin: pin, userNote: "保留意见")
            preconditionFailure("Queued message treated as delivered")
        } catch let waiting as BoardPendingDispatch { pending = waiting }
        equal(pending.target.plan.conversationID, sample.codex)
        equal(try board.pin(id: pin.id)?.awaitingReceipt, true)
        try store.update { $0.monitor.dispatchAgentID = "antigravity" }
        do {
            _ = try await dispatch.dispatchExecuteVerified(pin: pin)
            preconditionFailure("Queued task was resent")
        } catch let waiting as BoardPendingDispatch {
            equal(waiting.taskID, pending.taskID)
            equal(waiting.target.plan, pending.target.plan)
        }
        try sample.database(".codex/thread_history_1.sqlite", """
            INSERT INTO thread_items VALUES('\(sample.codex)','userMessage',7,'{"content":[{"text":"Meridian 任务 ID：\(pending.taskID)。"}]}');
            """)
        let result = try await dispatch.dispatchExecuteVerified(pin: pin)
        equal([result.taskID, result.conversationID], [pending.taskID, sample.codex])
        equal(try board.pin(id: pin.id)?.userNote, "保留意见")
        equal(try board.pin(id: pin.id)?.status, .active)
        let calls = try String(contentsOf: codexBin.deletingLastPathComponent().appending(path: "codex.calls"), encoding: .utf8)
        equal(calls.split(separator: "\n").count, 1)
    }
}
