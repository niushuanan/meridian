import Foundation
import Instrument

package enum CoordinatorEvent: Sendable {
    case turnStarted(messageID: String, isAutoWake: Bool)
    case textDelta(messageID: String, chunk: String)
    case thoughtDelta(messageID: String, chunk: String)
    case toolUpdate(messageID: String, call: HarnessCall)
    case permission(ApprovalRequest)
    case permissionReceipt(id: String, delivered: Bool)
    case sessionConfigured(HarnessSession)
    case turnFinished(CoordinatorMessage)
    case turnFailed(messageID: String, error: String)
    case compacted(segmentID: String)
    case ledgerUpdated
}

package actor CoordinatorEngine {
    package typealias Listener = @MainActor @Sendable (CoordinatorEvent) -> Void
    static let defaultIdleDelay: Duration = .seconds(180)
    private static let toolCatalogVersion = "coordinator-v1-14"

    let profile, root: URL
    let ledger: CoordinatorLedger
    let factory: FactoryLedger
    let bridge: HarnessBridge
    let compactor: CoordinatorCompactor
    let dispatcher: CoordinatorDispatcher
    private let ownsBridge: Bool
    private let idleDelay: Duration
    private var listener: Listener?
    private var inboxWorker: CoordinatorInboxWorker?
    private var activeSessionID, activeSegmentID, boundProviderID, activeTurnID: String?
    private var boundCatalogVersion = ""
    private var session: HarnessSession?
    private var pendingApprovals = [String: (sessionID: String, request: ApprovalRequest)]()
    private var started = false, turnInFlight = false, cancelRequested = false
    private var trace = TraceTracker()

    package init(profile: URL, root: URL, bridge: HarnessBridge? = nil) {
        self.init(profile: profile, root: root, bridge: bridge, compactorBudget: .default, idleDelay: Self.defaultIdleDelay)
    }

    init(profile: URL, root: URL, bridge: HarnessBridge? = nil,
         compactorBudget: CoordinatorCompactor.Budget = .default, idleDelay: Duration = defaultIdleDelay) {
        self.profile = profile; self.root = root; self.idleDelay = idleDelay
        ledger = CoordinatorLedger(root: root); factory = FactoryLedger(root: root)
        self.bridge = bridge ?? HarnessBridge(home: profile, idleDelay: idleDelay)
        ownsBridge = bridge == nil; compactor = CoordinatorCompactor(budget: compactorBudget)
        dispatcher = CoordinatorDispatcher(profile: profile, root: root)
    }

    var isRunning: Bool { turnInFlight || activeTurnID != nil }
    var currentSession: HarnessSession? { session }
    package func setListener(_ listener: Listener?) { self.listener = listener }

    package func start() async {
        guard !started else { return }
        started = true
        _ = try? ledger.ensureActiveSegment()
        let worker = CoordinatorInboxWorker(
            ledger: ledger, factory: factory,
            isTurnActive: { [weak self] in await self?.isRunning ?? false },
            onWake: { [weak self] reasons, summary, _ in
                await self?.runAutoWake(reasons: reasons, summary: summary) ?? false
            },
            onChange: { [weak self] in await self?.emit(.ledgerUpdated) }
        )
        inboxWorker = worker
        await worker.start()
        await emit(.ledgerUpdated)
    }

    package func stop() async {
        started = false
        await cancelCurrentTurn()
        await inboxWorker?.stop(); inboxWorker = nil
        await compactor.shutdown()
        pendingApprovals.removeAll(); listener = nil
        await closeActiveSession()
        if ownsBridge { await bridge.shutdown() }
    }

    @discardableResult
    package func startNewConversation() async throws -> CoordinatorSegment {
        await cancelCurrentTurn()
        await closeActiveSession()
        await compactor.shutdown(); pendingApprovals.removeAll()
        let fresh = try ledger.startFreshSegment()
        await emit(.ledgerUpdated)
        return fresh
    }

    private func closeActiveSession() async {
        if let sid = activeSessionID { activeSessionID = nil; activeSegmentID = nil; await bridge.close(sid) }
    }

    @discardableResult
    package func sendUserMessage(_ rawText: String, attachments: [CoordinatorAttachment] = [],
                                 preset: RouterPreset? = nil, quotedTaskID: String? = nil) async throws -> CoordinatorMessage {
        let composed = RouterPresetStore.compose(prompt: CoordinatorPrompt.stripStateEnvelope(rawText), preset: preset)
        guard !composed.isEmpty || !attachments.isEmpty else { throw Problem("请先输入要发送的内容。") }
        if turnInFlight {
            guard activeTurnID != nil, activeSessionID != nil else { throw Problem("上一轮对话正在准备中，请稍候片刻再发送。") }
            try await steer(composed)
            let seg = try ledger.ensureActiveSegment()
            let saved = try ledger.appendMessage(.init(segmentID: seg.id, role: .user, text: composed,
                                                       attachments: attachments, taskID: quotedTaskID ?? ""))
            await emit(.ledgerUpdated)
            return saved
        }
        turnInFlight = true; cancelRequested = false
        await inboxWorker?.wakeFromUserSubmit()
        return try await executeTurn(userText: composed, attachments: attachments,
                                     quotedTaskID: quotedTaskID, wakeReasons: ["user"], isAutoWake: false)
    }

    func steer(_ text: String) async throws {
        let clean = CoordinatorPrompt.stripStateEnvelope(text)
        guard !clean.isEmpty, activeTurnID != nil, let sid = activeSessionID else {
            throw Problem("当前没有正在进行的对话可追加指令。")
        }
        try await bridge.steer(sid, clean)
    }

    // Cancelling a user turn NEVER cancels an in-flight background compaction.
    package func cancelCurrentTurn() async {
        guard turnInFlight else { return }
        cancelRequested = true
        if let sid = activeSessionID { await bridge.cancel(sid) }
    }

    func configure(option: String, value: String) async throws -> HarnessSession {
        let sid: String
        if let live = activeSessionID, await bridge.isOpen(live) { sid = live }
        else { sid = try await ensureACP(for: try ledger.ensureActiveSegment(), excludeIDs: []).sessionID }
        let updated = try await bridge.configure(sid, option, value)
        session = updated
        if option == "model" { boundProviderID = nil; try? ledger.setMeta("bound_provider_id", value: "") }
        await emit(.sessionConfigured(updated))
        return updated
    }

    package func answerApproval(_ request: ApprovalRequest, decision: Approval) async throws {
        guard let entry = pendingApprovals[request.id] else { throw ApprovalRequest.expired }
        try await bridge.answer(entry.sessionID, request, decision)
    }

    private func runAutoWake(reasons: [String], summary: String) async -> Bool {
        guard !turnInFlight else { return false }
        turnInFlight = true; cancelRequested = false
        return (try? await executeTurn(userText: summary, attachments: [], quotedTaskID: nil,
                                       wakeReasons: reasons, isAutoWake: true)) != nil
    }

    private func executeTurn(userText: String, attachments: [CoordinatorAttachment], quotedTaskID: String?,
                             wakeReasons: [String], isAutoWake: Bool) async throws -> CoordinatorMessage {
        var assistantID: String?
        defer {
            activeTurnID = nil; turnInFlight = false; cancelRequested = false
            try? ledger.setMeta("current_turn_message_id", value: "")
            if started, let worker = inboxWorker { Task { await worker.wakeFromTurnEnded() } }
        }
        do {
            var segment = try ledger.ensureActiveSegment()
            if let rolled = try await compactor.commitReadyIfAvailable(for: segment, ledger: ledger, factory: factory, bridge: bridge) {
                await closeActiveSession()
                segment = rolled; await emit(.compacted(segmentID: rolled.id))
            }
            if cancelRequested || Task.isCancelled { throw CancellationError() }
            var excludeIDs = [String](), excludeMsgID: String?
            if !isAutoWake {
                let userMsg = try ledger.appendMessage(.init(segmentID: segment.id, role: .user, text: userText,
                                                             attachments: attachments, taskID: quotedTaskID ?? ""))
                excludeMsgID = userMsg.id; excludeIDs.append(userMsg.id)
                try? ledger.setMeta("current_turn_message_id", value: userMsg.id)
            }
            let assistant = try ledger.appendMessage(.init(segmentID: segment.id, role: .assistant, text: "",
                                                           trace: CoordinatorTrace(inProgress: true), indexInSearch: false))
            assistantID = assistant.id; excludeIDs.append(assistant.id); activeTurnID = assistant.id
            await emit(.turnStarted(messageID: assistant.id, isAutoWake: isAutoWake))
            let (sid, seed) = try await ensureACP(for: segment, excludeIDs: excludeIDs)
            if cancelRequested || Task.isCancelled { await closeActiveSession(); throw CancellationError() }
            let delta = buildDeltaEnvelope(segment: segment, userText: userText, excludeMsgID: excludeMsgID, wakeReasons: wakeReasons)
            let prompt = CoordinatorPrompt.composeTurnPrompt(openingSeed: seed, deltaEnvelope: delta,
                                                             userText: userText, attachments: attachments.map(\.path))
            let reply = try await streamPrompt(sid: sid, prompt: prompt, messageID: assistant.id)
            let finalMsg = try ledger.updateMessage(id: assistant.id, text: CoordinatorPrompt.stripStateEnvelope(reply),
                                                    trace: trace.finish()) ?? assistant
            _ = try? ledger.appendOutbox(kind: "assistant_reply", segmentID: segment.id, messageID: finalMsg.id, dedupeKey: "reply:\(finalMsg.id)")
            _ = try? ledger.appendOutbox(kind: "main_turn_ended", segmentID: segment.id, messageID: finalMsg.id, dedupeKey: "turn_end:\(finalMsg.id)")
            await emit(.turnFinished(finalMsg))
            if let refreshed = try? ledger.segment(id: segment.id) {
                await compactor.scheduleIfNeeded(segment: refreshed, ledger: ledger, bridge: bridge)
            }
            return finalMsg
        } catch {
            let msg = Evidence.redact(error.localizedDescription)
            if let assistantID {
                _ = try? ledger.updateMessage(id: assistantID, trace: CoordinatorTrace(summary: msg, inProgress: false))
                await emit(.turnFailed(messageID: assistantID, error: msg))
            }
            throw error
        }
    }

    private func streamPrompt(sid: String, prompt: String, messageID: String) async throws -> String {
        let emitNow = listener
        trace = TraceTracker()
        let (events, sink) = AsyncStream.makeStream(of: ProviderEvent.self)
        let consumer = Task { [weak self] in
            for await ev in events { await self?.handleControlEvent(ev, messageID: messageID, sessionID: sid) }
        }
        let result: Result<String, Error>
        do {
            let text = try await bridge.prompt(sid, prompt, access: .coordinator) { event in
                switch event {
                case .text(let chunk): emitNow?(.textDelta(messageID: messageID, chunk: chunk))
                case .thought(let chunk): emitNow?(.thoughtDelta(messageID: messageID, chunk: chunk))
                default: sink.yield(event)
                }
            }
            result = .success(text)
        } catch { result = .failure(error) }
        sink.finish(); await consumer.value
        return try result.get()
    }

    // Prefix Freeze: reuse live session; after 180s idle or restart try session/resume; on failure roll over cleanly.
    private func ensureACP(for segment: CoordinatorSegment, excludeIDs: [String]) async throws -> (sessionID: String, seed: String?) {
        if boundProviderID == nil { boundProviderID = try? ledger.meta("bound_provider_id") }
        if boundCatalogVersion.isEmpty { boundCatalogVersion = (try? ledger.meta("bound_catalog_version")) ?? "" }
        let providerID = await bridge.activeProviderID(.interactive)
        let prefixStale = boundProviderID != providerID || boundCatalogVersion != Self.toolCatalogVersion
        if let sid = activeSessionID, activeSegmentID == segment.id, !prefixStale, await bridge.isOpen(sid) { return (sid, nil) }
        await closeActiveSession()
        if !prefixStale, let saved = segment.acpSessionID, !saved.isEmpty,
           let resumed = try? await bridge.open(resuming: saved, purpose: .interactive,
                                                instruction: CoordinatorPrompt.systemPrompt,
                                                profile: .coordinator, idleDelay: idleDelay) {
            bindSession(resumed, segmentID: segment.id, providerID: providerID)
            await emit(.sessionConfigured(resumed))
            return (resumed.id, nil)
        }
        let fresh = try await bridge.open(resuming: nil, purpose: .interactive,
                                          instruction: CoordinatorPrompt.systemPrompt,
                                          profile: .coordinator, idleDelay: idleDelay)
        bindSession(fresh, segmentID: segment.id, providerID: providerID)
        try? ledger.updateSegmentSession(id: segment.id, acpSessionID: await bridge.remoteID(for: fresh.id) ?? fresh.id)
        await emit(.sessionConfigured(fresh))
        return (fresh.id, buildOpeningSeed(for: segment, excludeIDs: excludeIDs))
    }

    private func bindSession(_ opened: HarnessSession, segmentID: String, providerID: String?) {
        activeSessionID = opened.id; activeSegmentID = segmentID; boundProviderID = providerID
        boundCatalogVersion = Self.toolCatalogVersion; session = opened
        try? ledger.setMeta("bound_provider_id", value: providerID ?? "")
        try? ledger.setMeta("bound_catalog_version", value: Self.toolCatalogVersion)
    }

    private func buildOpeningSeed(for segment: CoordinatorSegment, excludeIDs: [String]) -> String? {
        var prior = [CoordinatorMessage]()
        if let parent = segment.parentID, !parent.isEmpty, segment.coveredThroughSeq > 0 {
            prior += (try? ledger.messages(inSegment: parent, afterSeq: segment.coveredThroughSeq, limit: 20)) ?? []
        }
        let segMsgs = ((try? ledger.messages(inSegment: segment.id, limit: 80)) ?? []).filter { !excludeIDs.contains($0.id) }
        prior += segMsgs
        let visible = prior.filter { $0.role != .compaction && !$0.text.isEmpty }
        let retained = visible.suffix(6).map { CoordinatorPrompt.TurnExcerpt(role: $0.role.rawValue, text: $0.text) }
        let olderUsers = visible.filter { $0.role == .user }.dropLast(3).map(\.text)
        var header = segment.handoffHeader
        let hasMidSegmentMsgs = segMsgs.contains { $0.role != .compaction }
        if header.isEmpty || hasMidSegmentMsgs {
            let ws = (try? ledger.workingStateEntries(includeClosed: true)) ?? []
            let block = CoordinatorLedger.renderCoordinatorBlock(entries: ws, tokenCap: 2_000)
            if !block.markdown.isEmpty {
                let section = "## 生效工作状态与偏好\n" + block.markdown
                header = header.isEmpty ? section : header + "\n\n" + section
            }
        }
        let seed = CoordinatorPrompt.openingSeed(handoffHeader: header, retainedTurns: Array(retained),
                                                 olderUserWords: Array(olderUsers), budget: compactor.budget.openingBudget)
        return seed.isEmpty ? nil : seed
    }

    private func buildDeltaEnvelope(segment: CoordinatorSegment, userText: String,
                                    excludeMsgID: String?, wakeReasons: [String]) -> String {
        let baselineItems = ((try? factory.active()) ?? []).map(TaskBaselineItem.init(event:))
        let taskDelta = try? ledger.syncTaskBaseline(segmentID: segment.id, items: baselineItems)
        let promptTasks = (taskDelta?.changed ?? []).map { item in
            CoordinatorPrompt.TaskDelta(taskID: item.taskID, project: item.project, title: item.title,
                                        state: item.state, stageLabel: item.stage, progress: item.progress,
                                        summary: item.headline, ask: item.state == .needsYou ? item.headline : "",
                                        deliverable: item.deliverable)
        }
        let wsChanges = (try? ledger.syncWorkingStateBaseline(segmentID: segment.id))?.changed ?? []
        let wsText = wsChanges.isEmpty ? "" : CoordinatorLedger.renderCoordinatorBlock(entries: wsChanges, tokenCap: 1_200).markdown
        let precheck = (try? ledger.precheckRecall(userText: userText, activeSegmentID: segment.id, excludeMessageID: excludeMsgID)) ?? []
        let hints = precheck.map {
            CoordinatorPrompt.RecallHint(messageID: $0.messageID,
                                         createdLabel: Date(timeIntervalSince1970: Double($0.createdAtMs) / 1000).formatted(.iso8601),
                                         role: "history", excerpt: $0.excerpt)
        }
        return CoordinatorPrompt.deltaEnvelope(wakeReasons: wakeReasons, changedTasks: promptTasks,
                                               undeliveredTasks: taskDelta?.undeliveredCount ?? 0,
                                               ledgerDelta: wsText, precheckPointers: hints)
    }

    private func handleControlEvent(_ event: ProviderEvent, messageID: String, sessionID: String) async {
        switch event {
        case .tool(let call): trace.record(call); await emit(.toolUpdate(messageID: messageID, call: call))
        case .permission(let req): pendingApprovals[req.id] = (sessionID, req); await emit(.permission(req))
        case .receipt(let id, let ok): pendingApprovals[id] = nil; await emit(.permissionReceipt(id: id, delivered: ok))
        case .configuration(let cfg): session = cfg; await emit(.sessionConfigured(cfg))
        case .text, .thought: break
        }
    }

    private func emit(_ event: CoordinatorEvent) async {
        guard let listener else { return }
        await MainActor.run { listener(event) }
    }
}

private struct TraceTracker {
    var toolIDs = [String](), legs = [CoordinatorDispatchLeg]()
    mutating func record(_ call: HarnessCall) {
        if !toolIDs.contains(call.id) { toolIDs.append(call.id) }
        guard call.name == "meridian_dispatch", call.finished,
              let rows = object(Data(call.output.utf8))?["outcomes"] as? [[String: Any]] else { return }
        for row in rows {
            let tid = row.text("taskId"), ok = row["ok"] as? Bool == true
            let leg = CoordinatorDispatchLeg(client: row.text("client"), target: row.text("folderName"), taskID: tid,
                                             conversation: row.text("conversationId"),
                                             summary: ok ? row.text("mode") : row.text("error"),
                                             status: ok ? (row["queued"] as? Bool == true ? "queued" : "running") : "failed")
            if !tid.isEmpty, let idx = legs.firstIndex(where: { $0.taskID == tid }) { legs[idx] = leg } else { legs.append(leg) }
        }
    }
    func finish() -> CoordinatorTrace? {
        guard !toolIDs.isEmpty || !legs.isEmpty else { return nil }
        let summary = legs.isEmpty ? "已调用 \(toolIDs.count) 项工具" : "已派发 \(legs.count) 条并行子任务 · 工具 \(toolIDs.count) 次"
        return CoordinatorTrace(summary: summary, toolCount: toolIDs.count, legs: legs, inProgress: false)
    }
}
