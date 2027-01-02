import Foundation
import Instrument

actor CoordinatorCompactor {
    struct Budget: Sendable {
        let contextWindow, maxOutput, softTokens, hardTokens, softTurns, hardTurns: Int
        var effectiveWindow: Int { max(1, contextWindow - min(maxOutput, contextWindow / 4)) }
        var openingBudget: Int { min(Int(floor(0.2 * Double(softTokens))), 25_000) }
        var summaryBudget: Int { min(15_000, max(2_500, Int(floor(0.12 * Double(openingBudget))))) }
        var ledgerBudget: Int { max(2_500, Int(floor(0.12 * Double(openingBudget)))) }

        static let `default` = Budget(contextWindow: 128_000, maxOutput: 28_000,
                                      softTokens: 60_000, hardTokens: 95_000, softTurns: 24, hardTurns: 40)

        init(contextWindow: Int = 128_000, maxOutput: Int = 28_000,
             softTokens: Int? = nil, hardTokens: Int? = nil, softTurns: Int = 24, hardTurns: Int = 40) {
            self.contextWindow = max(4_000, contextWindow); self.maxOutput = max(1_000, maxOutput)
            let eff = max(1, self.contextWindow - min(self.maxOutput, self.contextWindow / 4))
            self.softTokens = softTokens ?? Int(floor(0.6 * Double(eff)))
            self.hardTokens = hardTokens ?? Int(floor(0.95 * Double(eff)))
            self.softTurns = max(2, softTurns); self.hardTurns = max(self.softTurns + 1, hardTurns)
        }
    }

    struct ReadyCompaction: Sendable {
        let compactionID, segmentID, summaryMarkdown: String
        let coveredThroughSeq: Int64
        let coveredCount: Int
        let deltaOps: [WorkingStateDeltaOp]
        let allowedSourceMessageIDs: [String]
    }

    let budget: Budget
    private var inFlight: Task<ReadyCompaction?, Never>?
    private var inFlightSegmentID: String?
    private var ready: ReadyCompaction?

    init(budget: Budget = .default) { self.budget = budget }
    var hasInFlight: Bool { inFlight != nil }
    var readySegmentID: String? { ready?.segmentID }

    func shouldTriggerSoft(_ segment: CoordinatorSegment) -> Bool {
        segment.estTokens >= budget.softTokens || segment.turnCount >= budget.softTurns
    }

    func exceedsHard(_ segment: CoordinatorSegment) -> Bool {
        segment.estTokens >= budget.hardTokens || segment.turnCount >= budget.hardTurns
    }

    func shutdown() {
        inFlight?.cancel(); inFlight = nil; inFlightSegmentID = nil; ready = nil
    }

    // Launch background compaction via tool-less .summarize. Stopping a user turn NEVER cancels compaction.
    func scheduleIfNeeded(segment: CoordinatorSegment, ledger: CoordinatorLedger, bridge: HarnessBridge) {
        guard shouldTriggerSoft(segment), ready?.segmentID != segment.id, inFlightSegmentID != segment.id else { return }
        inFlightSegmentID = segment.id
        let budget = self.budget
        let task = Task<ReadyCompaction?, Never> { await Self.runSummary(segment: segment, ledger: ledger, bridge: bridge, budget: budget) }
        inFlight = task
        Task { [weak self] in
            let result = await task.value
            await self?.storeResult(result, for: segment.id)
        }
    }

    private func storeResult(_ result: ReadyCompaction?, for segmentID: String) {
        if inFlightSegmentID == segmentID { inFlight = nil; inFlightSegmentID = nil }
        if let result { ready = result }
    }

    func commitReadyIfAvailable(for segment: CoordinatorSegment, ledger: CoordinatorLedger,
                                        factory: FactoryLedger, bridge: HarnessBridge,
                                        waitOnHard: Bool = true, hardWaitSeconds: Int = 15) async throws -> CoordinatorSegment? {
        if let ready, ready.segmentID == segment.id {
            self.ready = nil
            do { return try commit(ready, ledger: ledger, factory: factory) }
            catch {
                if exceedsHard(segment) { return try deterministicRollover(segment: segment, ledger: ledger, factory: factory) }
                return nil
            }
        }
        guard exceedsHard(segment) else { return nil }
        if waitOnHard {
            if inFlightSegmentID != segment.id { scheduleIfNeeded(segment: segment, ledger: ledger, bridge: bridge) }
            if let task = inFlight, let waited = await Self.waitBounded(task, seconds: hardWaitSeconds),
               waited.segmentID == segment.id {
                self.ready = nil
                if let committed = try? commit(waited, ledger: ledger, factory: factory) { return committed }
            }
        }
        return try deterministicRollover(segment: segment, ledger: ledger, factory: factory)
    }

    func deterministicRollover(segment: CoordinatorSegment, ledger: CoordinatorLedger,
                                       factory: FactoryLedger) throws -> CoordinatorSegment {
        let covered = Self.coveredSlice(try ledger.messages(inSegment: segment.id, limit: 2000))
        guard let last = covered.last else { return segment }
        let count = try ledger.messageCount(inSegment: segment.id, throughSeq: last.seq)
        let summary = Self.buildDeterministicSummary(covered, maxTokens: budget.summaryBudget)
        let fallback = ReadyCompaction(compactionID: CoordinatorLedger.shortID("cmp"), segmentID: segment.id,
                                       summaryMarkdown: summary, coveredThroughSeq: last.seq, coveredCount: count,
                                       deltaOps: [], allowedSourceMessageIDs: covered.map(\.id))
        return try commit(fallback, ledger: ledger, factory: factory)
    }

    private func commit(_ item: ReadyCompaction, ledger: CoordinatorLedger,
                        factory: FactoryLedger) throws -> CoordinatorSegment {
        let nowMs = CoordinatorLedger.nowMs()
        if !item.deltaOps.isEmpty {
            _ = try? ledger.applyCompactorDelta(compactionID: item.compactionID, ops: item.deltaOps,
                                                allowedSourceMessageIDs: item.allowedSourceMessageIDs, nowMs: nowMs)
        }
        let entries = try ledger.workingStateEntries(includeClosed: true, nowMs: nowMs)
        let wsBlock = CoordinatorLedger.renderCoordinatorBlock(entries: entries, tokenCap: min(2_000, budget.ledgerBudget), nowMs: nowMs)
        let shownTasks = Array(((try? factory.active()) ?? []).map(TaskBaselineItem.init(event:)).prefix(10))
        let header = Self.assembleHandoffHeader(summary: item.summaryMarkdown, workingState: wsBlock.markdown,
                                                activeTasks: shownTasks, budget: budget)
        let fresh = try ledger.rolloverSegment(
            from: item.segmentID, coveredThroughSeq: item.coveredThroughSeq, expectedCoveredCount: item.coveredCount,
            handoffHeader: header, carriedWorkingStateIDs: wsBlock.includedIDs, nowMs: nowMs
        )
        let carried = entries.filter { wsBlock.includedIDs.contains($0.id) }
        try ledger.seedBaselineFromHandoff(segmentID: fresh.id, entries: carried, tasks: shownTasks, nowMs: nowMs)
        return fresh
    }

    // Protect Retrieval Hints with a 25% reserve so FTS keywords survive truncation.
    static func truncateSummaryPreservingHints(_ raw: String, maxTokens: Int) -> String {
        let clean = CoordinatorPrompt.stripStateEnvelope(raw)
        guard CoordinatorPrompt.estimateTokens(clean) > maxTokens else { return clean }
        let markers = ["## Retrieval Hints", "## 检索线索", "### Retrieval Hints", "### 检索线索"]
        guard let range = markers.compactMap({ clean.range(of: $0, options: .caseInsensitive) }).first else {
            return CoordinatorPrompt.truncatePrefix(clean, maxTokens: maxTokens)
        }
        let mainPart = String(clean[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let hintsPart = String(clean[range.lowerBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        let keptHints = CoordinatorPrompt.truncatePrefix(hintsPart, maxTokens: max(120, maxTokens / 4))
        let mainBudget = max(100, maxTokens - CoordinatorPrompt.estimateTokens(keptHints) - 4)
        return CoordinatorPrompt.truncatePrefix(mainPart, maxTokens: mainBudget) + "\n\n" + keptHints
    }

    static func parseCompactionOutput(_ raw: String) -> (summary: String, ops: [WorkingStateDeltaOp]) {
        var summary = raw, ops = [WorkingStateDeltaOp]()
        if let start = raw.range(of: "<ledger_delta>"),
           let end = raw.range(of: "</ledger_delta>", range: start.upperBound..<raw.endIndex) {
            let block = String(raw[start.upperBound..<end.lowerBound])
            summary.removeSubrange(start.lowerBound..<end.upperBound)
            for line in block.split(whereSeparator: \.isNewline) {
                let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard text.hasPrefix("{"), let row = object(Data(text.utf8)), !row.text("op").isEmpty else { continue }
                func opt(_ keys: String...) -> String? { keys.map(row.text).first { !$0.isEmpty } }
                let exp = (row["expires_at"] as? NSNumber)?.int64Value ?? (row["expiresAtMs"] as? NSNumber)?.int64Value
                ops.append(WorkingStateDeltaOp(
                    op: row.text("op"), targetID: opt("target_id", "targetID", "id"),
                    kind: WorkingStateKind(rawValue: row.text("kind")), scope: opt("scope"), text: opt("text"),
                    replaces: opt("replaces"), expiresAtMs: exp,
                    closeReason: opt("close_reason", "closeReason").flatMap(WorkingStateCloseReason.init),
                    closeNote: opt("close_note", "closeNote"),
                    sourceMessageID: opt("source_message_id", "sourceMessageID"),
                    inferred: row["inferred"] as? Bool
                ))
            }
        }
        return (CoordinatorPrompt.stripStateEnvelope(summary), ops)
    }

    private static func coveredSlice(_ messages: [CoordinatorMessage]) -> [CoordinatorMessage] {
        let visible = messages.filter { $0.role != .compaction }
        return visible.count > 4 ? Array(visible.dropLast(4)) : visible
    }

    private static func buildDeterministicSummary(_ covered: [CoordinatorMessage], maxTokens: Int) -> String {
        var goals = [String](), tasks = [String](), hints = [String]()
        for msg in covered {
            let clean = CoordinatorPrompt.stripStateEnvelope(msg.text)
            if msg.role == .user && !clean.isEmpty { goals.append("- " + String(clean.prefix(120))) }
            if let card = msg.card {
                tasks.append("- [\(card.taskID)] \(card.project) \(card.title): \(card.state) \(String(card.summary.prefix(80)))")
                for term in [card.project, card.taskID] where !term.isEmpty && !hints.contains(term) { hints.append(term) }
            }
        }
        let body = """
        ## Goal/Context
        \(goals.suffix(6).joined(separator: "\n"))

        ## Decisions
        沿用生效工作状态台账。

        ## Progress/Tasks
        \(tasks.isEmpty ? "暂无任务事件。" : tasks.suffix(8).joined(separator: "\n"))

        ## Open Issues
        见工作状态台账中的待确认项。

        ## Retrieval Hints
        \(hints.isEmpty ? "使用 meridian_chat_search 检索历史原文。" : hints.joined(separator: ", "))
        """
        return truncateSummaryPreservingHints(body, maxTokens: maxTokens)
    }

    private static func assembleHandoffHeader(summary: String, workingState: String,
                                              activeTasks: [TaskBaselineItem], budget: Budget) -> String {
        var parts = [truncateSummaryPreservingHints(summary, maxTokens: budget.summaryBudget)]
        if !workingState.isEmpty { parts.append("## 生效工作状态与偏好\n" + workingState) }
        if !activeTasks.isEmpty {
            let lines = activeTasks.prefix(10).map { "[\($0.taskID)] \($0.project) · \($0.title) (\($0.state.rawValue) \($0.progress)%)" }
            parts.append("## 活跃任务快照\n" + lines.joined(separator: "\n"))
        }
        return parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private static func runSummary(segment: CoordinatorSegment, ledger: CoordinatorLedger,
                                   bridge: HarnessBridge, budget: Budget) async -> ReadyCompaction? {
        guard let all = try? ledger.messages(inSegment: segment.id, limit: 2000) else { return nil }
        let covered = coveredSlice(all)
        guard let last = covered.last,
              let count = try? ledger.messageCount(inSegment: segment.id, throughSeq: last.seq) else { return nil }
        let transcript = covered.map { msg -> String in
            let body = msg.card.map { "task=\($0.taskID) state=\($0.state) title=\($0.title) conclusion=\(String($0.summary.prefix(240)))" }
                ?? String(CoordinatorPrompt.stripStateEnvelope(msg.text).prefix(800))
            return "[\(msg.id) \(msg.role.rawValue)] \(body)"
        }.joined(separator: "\n")
        let ws = (try? ledger.workingStateEntries(includeClosed: true)) ?? []
        let wsText = CoordinatorLedger.renderCoordinatorBlock(entries: ws, tokenCap: 1_500).markdown
        let input = "当前工作状态台账：\n\(wsText.isEmpty ? "（空）" : wsText)\n\n待压缩对话段：\n\(transcript)"
        guard let session = try? await bridge.open(purpose: .summarize, instruction: compactionInstruction, profile: MCPProfile.none) else { return nil }
        let reply = try? await bridge.prompt(session.id, input, access: .noTools, timeout: .seconds(45))
        await bridge.close(session.id, releaseDriver: true)
        guard let reply, !reply.isEmpty else { return nil }
        let parsed = parseCompactionOutput(reply)
        return ReadyCompaction(compactionID: CoordinatorLedger.shortID("cmp"), segmentID: segment.id,
                               summaryMarkdown: truncateSummaryPreservingHints(parsed.summary, maxTokens: budget.summaryBudget),
                               coveredThroughSeq: last.seq, coveredCount: count, deltaOps: parsed.ops,
                               allowedSourceMessageIDs: covered.map(\.id))
    }

    private static func waitBounded(_ task: Task<ReadyCompaction?, Never>, seconds: Int) async -> ReadyCompaction? {
        await withTaskGroup(of: ReadyCompaction?.self) { group in
            group.addTask { await task.value }
            group.addTask { try? await Task.sleep(for: .seconds(max(1, seconds))); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private static let compactionInstruction = """
    你是对话归档压缩器，不调用任何工具。请将给定对话段压缩为严格 5 个 Markdown 小节：
    ## Goal/Context
    ## Decisions
    ## Progress/Tasks
    ## Open Issues
    ## Retrieval Hints
    在 Retrieval Hints 中保留关键项目名、任务 ID、文件名、版本号和专有名词，便于后续检索。
    若对话中出现需要记录或关闭的约束/纠正/待决问题，在正文末尾附加 <ledger_delta>...</ledger_delta>，每行一个 JSON（含 op、kind、scope、text、replaces、target_id、close_reason、close_note、source_message_id）。无变更则不输出该标签。
    """
}
