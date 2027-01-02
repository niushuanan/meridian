import Foundation
import SQLite3
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testCoordinatorLedger() throws {
        let root = Self.scratch.appending(path: "coord-ledger-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let ledger = CoordinatorLedger(root: root)
        equal(try ledger.activeSegment(), nil)
        equal(try ledger.recentMessages(), [])
        equal(ledger.directory.exists, false)
        equal(CoordinatorLedger(root: URL(fileURLWithPath: "/private/var/tmp/meridian")).channel, "/var/tmp/meridian/Coordinator")

        let baseMs: Int64 = 1_800_000_000_000
        let seg1 = try ledger.ensureActiveSegment(nowMs: baseMs)
        equal(seg1.status, .active)
        let fm = FileManager.default
        let attrs0 = try fm.attributesOfItem(atPath: ledger.directory.path)
        let attrs1 = try fm.attributesOfItem(atPath: ledger.file.path)
        equal((attrs0[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        equal((attrs1[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        try checkSQLitePragmas(ledger.file)
        try checkMessagesAndRollover(ledger, seg1: seg1, baseMs: baseMs)
        try checkWorkingStateAndBudgets(ledger, baseMs: baseMs)
        try checkDeliveryBaseline(ledger, baseMs: baseMs)
        try checkInboxOutboxAndFactory(ledger, root: root, baseMs: baseMs)
        try checkSearchPrecheckDeliverablesAndPrune(ledger, root: root, baseMs: baseMs)
        print("PASS CoordinatorLedger · WAL/0600, rollover, virtual expiry, 70/30 & 500-tok budgets, zero-echo baseline, inbox coalescing/cap, FTS5 CJK, precheck, deliverables & prune")
    }

    private func checkSQLitePragmas(_ file: URL) throws {
        var db: OpaquePointer?
        equal(sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        func pragmaText(_ name: String) -> String {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "PRAGMA \(name);", -1, &stmt, nil) == SQLITE_OK, let stmt else { return "" }
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_step(stmt) == SQLITE_ROW, let c = sqlite3_column_text(stmt, 0) else { return "" }
            return String(cString: c)
        }
        equal(pragmaText("journal_mode").lowercased(), "wal")
        equal(pragmaText("auto_vacuum"), "2")
    }

    private func checkMessagesAndRollover(_ ledger: CoordinatorLedger, seg1: CoordinatorSegment, baseMs: Int64) throws {
        let dirty = "<meridian-state><wake reasons=\"user\"/>secret-delta-marker</meridian-state>\n请核对库存灰度方案"
        let first = try ledger.appendMessage(.init(id: "m-1", segmentID: seg1.id, role: .user, text: dirty, project: "Meridian"), nowMs: baseMs + 10)
        equal(first.text, "请核对库存灰度方案")
        equal(CoordinatorLedger.stripStateEnvelope("正文<meridian-state>未闭合"), "正文")
        equal(try ledger.searchMessages(query: "secret-delta-marker").totalHits, 0)

        let updated = try ledger.updateMessage(id: first.id, text: "请核对库存灰度方案 · 补充指标",
                                               trace: .init(summary: "查证 2 项", toolCount: 2, legs: [.init(client: "codex", target: "Meridian", summary: "检查指标")]),
                                               project: "Meridian", nowMs: baseMs + 20)
        equal(updated?.trace?.toolCount, 2); equal(try ledger.message(id: first.id)?.text, "请核对库存灰度方案 · 补充指标")
        var lastSeq = first.seq
        for i in 2...75 {
            lastSeq = try ledger.appendMessage(.init(id: "m-\(i)", segmentID: seg1.id, role: i % 2 == 0 ? .assistant : .user,
                                                     text: "第 \(i) 条对话记录", project: "Meridian"), nowMs: baseMs + Int64(i * 100)).seq
        }
        let hot = try ledger.recentMessages()
        equal(hot.count, CoordinatorLedger.hotWindowLimit); equal(hot.first?.id, "m-16"); equal(hot.last?.id, "m-75")
        let older = try ledger.olderMessages(beforeSeq: hot[0].seq, limit: 40)
        equal(older.count, 15); equal(older.first?.id, "m-1"); equal(older.last?.id, "m-15")
        let snap = try ledger.hotSnapshot(limit: 60, nowMs: baseMs + 9_000)
        equal(snap.messages.count, 60); equal(snap.hasOlder, true)
        let page = try ledger.olderMessagesPage(beforeSeq: snap.messages[0].seq, limit: 10)
        equal(page.messages.count, 10); equal(page.hasMore, true)
        equal(try ledger.messageCount(inSegment: seg1.id, throughSeq: lastSeq), 75)
        expectFailure { try ledger.rolloverSegment(from: seg1.id, coveredThroughSeq: lastSeq, expectedCoveredCount: 74, handoffHeader: "fail", nowMs: baseMs + 9_000) }
        let carried = try ledger.addWorkingState(.init(id: "ws-carry", kind: .constraint, scope: "global", text: "始终用中文回复", author: .user), nowMs: baseMs + 8_000)
        try ledger.seedBaselineFromHandoff(segmentID: seg1.id, entries: [carried], nowMs: baseMs + 8_000)
        let seg2 = try ledger.rolloverSegment(from: seg1.id, coveredThroughSeq: lastSeq, expectedCoveredCount: 75,
                                              handoffHeader: "## 交接摘要\n库存灰度方案", carriedWorkingStateIDs: [carried.id],
                                              acpSessionID: "acp-2", nowMs: baseMs + 10_000)
        equal(seg2.parentID, seg1.id); equal(seg2.acpSessionID, "acp-2")
        equal(try ledger.segment(id: seg1.id)?.status, .archived)
        equal(try ledger.workingStateEntries(nowMs: baseMs + 10_000).first(where: { $0.id == carried.id })?.handoffAtMs, baseMs + 10_000)
        equal(try ledger.recentMessages(limit: 2).last?.role, .compaction)
        equal(try ledger.searchMessages(query: "更早对话已归档摘要").totalHits, 0)
        expectFailure { try ledger.rolloverSegment(from: seg1.id, coveredThroughSeq: lastSeq, handoffHeader: "dup", nowMs: baseMs + 11_000) }
    }

    private func checkWorkingStateAndBudgets(_ ledger: CoordinatorLedger, baseMs: Int64) throws {
        expectFailure { try ledger.addWorkingState(.init(kind: .constraint, scope: "project:", text: "无效"), nowMs: baseMs) }
        expectFailure { try ledger.addWorkingState(.init(kind: .constraint, scope: "global", text: "   "), nowMs: baseMs) }
        let expMs = baseMs + 50_000
        let tempRule = try ledger.addWorkingState(.init(id: "ws-exp", kind: .constraint, scope: "project:Meridian", text: "临时发版冻结窗口",
                                                        expiresAtMs: expMs, author: .user), nowMs: baseMs + 12_000)
        let revBeforeRead = try ledger.workingStateRevision()
        let expiredView = try ledger.workingStateEntries(nowMs: expMs + 1).first { $0.id == tempRule.id }
        equal(expiredView?.status, .done); equal(expiredView?.closeReason, .expired)
        equal(try ledger.workingStateRevision(), revBeforeRead)
        equal(try rawWorkingStateStatus(ledger.file, id: tempRule.id), "active")
        let replaced = try ledger.addWorkingState(.init(id: "ws-corr", kind: .correction, scope: "project:Meridian", text: "改用无边框白底样式",
                                                        replaces: "深色描边卡片", author: .front), nowMs: baseMs + 60_000)
        equal(try rawWorkingStateStatus(ledger.file, id: tempRule.id), "done"); equal(replaced.replaces, "深色描边卡片")
        let superseding = try ledger.addWorkingState(.init(id: "ws-corr-2", kind: .correction, scope: "project:Meridian", text: "完全零描边与零阴影",
                                                           replaces: "无边框白底样式", supersedes: replaced.id, author: .user), nowMs: baseMs + 61_000)
        equal(superseding.supersedes, replaced.id)
        equal(try ledger.workingStateEntries(nowMs: baseMs + 61_000).first(where: { $0.id == replaced.id })?.status, .superseded)
        let q = try ledger.addWorkingState(.init(id: "ws-q1", kind: .openQuestion, scope: "global", text: "是否保留旧导出格式？", author: .user), nowMs: baseMs + 62_000)
        expectFailure { try ledger.closeWorkingState(id: q.id, reason: .answered, note: nil, nowMs: baseMs + 63_000) }
        let closedQ = try ledger.closeWorkingState(id: q.id, reason: .answered, note: "只保留 JSON 格式", actor: .user, nowMs: baseMs + 63_000)
        equal(closedQ.status, .done); equal(closedQ.closeNote, "只保留 JSON 格式")
        let ops: [WorkingStateDeltaOp] = [
            .init(op: "add", kind: .constraint, scope: "global", text: "合规来源规则", sourceMessageID: "m-1"),
            .init(op: "add", kind: .constraint, scope: "global", text: "重复同源规则", sourceMessageID: "m-1"),
            .init(op: "add", kind: .constraint, scope: "global", text: "越界来源应拒绝", sourceMessageID: "m-999"),
            .init(op: "close", targetID: q.id, closeReason: .done)
        ]
        let applied1 = try ledger.applyCompactorDelta(compactionID: "cmp-1", ops: ops, allowedSourceMessageIDs: ["m-1"], nowMs: baseMs + 64_000)
        equal(applied1.map(\.text), ["合规来源规则"])
        equal(try ledger.applyCompactorDelta(compactionID: "cmp-1", ops: ops, allowedSourceMessageIDs: ["m-1"], nowMs: baseMs + 65_000).count, 0)

        let nowT = baseMs + 10 * 86_400_000
        var synth = [WorkingStateEntry]()
        for i in 1...12 {
            synth.append(.init(id: "g-\(i)", kind: .constraint, scope: "global", text: "全局规范第\(i)条：" + String(repeating: "保持零描边纯白卡片和清晰层级。", count: 4),
                               createdAtMs: nowT - Int64(i * 1000), updatedAtMs: nowT - Int64(i * 1000)))
        }
        synth.append(.init(id: "p-1", kind: .correction, scope: "project:Limix", text: "Limix 优先走东京极速热修验证", replaces: "全量构建",
                           createdAtMs: nowT - 50_000, updatedAtMs: nowT - 50_000))
        synth.append(.init(id: "p-other", kind: .constraint, scope: "project:Other", text: "其他项目规则不应混入",
                           createdAtMs: nowT, updatedAtMs: nowT))
        synth.append(.init(id: "q-open", kind: .openQuestion, scope: "project:Limix", text: "待确认问题不应下发",
                           createdAtMs: nowT, updatedAtMs: nowT))
        synth.append(.init(id: "q-stale", kind: .openQuestion, scope: "global", text: "超过七天的旧问题",
                           createdAtMs: nowT - 8 * 86_400_000, updatedAtMs: nowT - 8 * 86_400_000))
        synth.append(.init(id: "c-recent", kind: .openQuestion, scope: "global", text: "三天前已拍板的问题", status: .done,
                           closeReason: .answered, closeNote: "按方案 A", createdAtMs: nowT - 3 * 86_400_000,
                           updatedAtMs: nowT - 3 * 86_400_000, closedAtMs: nowT - 3 * 86_400_000))
        synth.append(.init(id: "c-old", kind: .constraint, scope: "global", text: "十天前关闭的旧约束", status: .done,
                           closeReason: .done, createdAtMs: nowT - 10 * 86_400_000,
                           updatedAtMs: nowT - 10 * 86_400_000, closedAtMs: nowT - 10 * 86_400_000))

        let downward = CoordinatorLedger.renderDownwardConstraints(entries: synth, project: "Limix", tokenCap: 500, nowMs: nowT)
        try require(downward.estTokens <= 500, "Downward constraints exceeded 500 tokens: \(downward.estTokens)")
        equal(downward.includedIDs.first, "p-1")
        equal(downward.includedIDs.contains("p-other") || downward.includedIDs.contains("q-open"), false)
        let block = CoordinatorLedger.renderCoordinatorBlock(entries: synth, tokenCap: 420, nowMs: nowT)
        try require(block.estTokens <= 420, "Coordinator block exceeded cap: \(block.estTokens)")
        equal(block.staleOpenQuestionCount, 1); equal(block.markdown.contains("+1 stale open questions"), true)
        equal(block.includedIDs.contains("q-open"), true)
        equal(block.includedIDs.contains("q-stale") || block.includedIDs.contains("c-old"), false)
        let generous = CoordinatorLedger.renderCoordinatorBlock(entries: synth, tokenCap: 2500, nowMs: nowT)
        equal(generous.includedIDs.contains("c-recent") && generous.markdown.contains("按方案 A"), true)
    }

    private func rawWorkingStateStatus(_ file: URL, id: String) throws -> String {
        var db: OpaquePointer?
        equal(sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        equal(sqlite3_prepare_v2(db, "SELECT status FROM working_state_entries WHERE id = ?;", -1, &stmt, nil), SQLITE_OK)
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, id, -1, transient)
        guard sqlite3_step(stmt) == SQLITE_ROW, let c = sqlite3_column_text(stmt, 0) else { return "" }
        return String(cString: c)
    }

    private func checkDeliveryBaseline(_ ledger: CoordinatorLedger, baseMs: Int64) throws {
        let seg = try ledger.startFreshSegment(handoffHeader: "baseline test", nowMs: baseMs + 200_000)
        let frontEntry = try ledger.addWorkingState(.init(id: "ws-front-echo", kind: .constraint, scope: "global", text: "前线自写规则", author: .front), nowMs: baseMs + 201_000)
        let userEntry = try ledger.addWorkingState(.init(id: "ws-user-delta", kind: .constraint, scope: "global", text: "用户界面新增规则", author: .user), nowMs: baseMs + 202_000)
        let firstDelta = try ledger.syncWorkingStateBaseline(segmentID: seg.id, nowMs: baseMs + 203_000)
        equal(firstDelta.silentlyAdvancedIDs.contains(frontEntry.id), true)
        equal(firstDelta.changed.contains(where: { $0.id == frontEntry.id }), false)
        equal(firstDelta.changed.contains(where: { $0.id == userEntry.id }), true)
        equal(firstDelta.changed.contains(where: { $0.status == .superseded }), false)
        let secondDelta = try ledger.syncWorkingStateBaseline(segmentID: seg.id, nowMs: baseMs + 204_000)
        equal(secondDelta.changed, [])
        equal(secondDelta.silentlyAdvancedIDs, [])

        var tasks = [TaskBaselineItem]()
        for i in 1...12 {
            let state: WorkState = i == 12 ? .needsYou : (i == 11 ? .blocked : (i == 10 ? .done : .working))
            tasks.append(.init(taskID: "t-\(i)", project: "Meridian", title: "任务 \(i)", state: state,
                               stage: "code", progress: i * 5, headline: "状态 \(i)", seq: Int64(i)))
        }
        let tDelta = try ledger.syncTaskBaseline(segmentID: seg.id, items: tasks, maxDelivered: 10, nowMs: baseMs + 205_000)
        equal(tDelta.changed.count, 10)
        equal(tDelta.undeliveredCount, 2)
        equal(tDelta.changed[0].state, .needsYou)
        equal(tDelta.changed[1].state, .blocked)
        equal(tDelta.changed[2].state, .done)
        let repeatDelta = try ledger.syncTaskBaseline(segmentID: seg.id, items: Array(tDelta.changed), maxDelivered: 10, nowMs: baseMs + 206_000)
        equal(repeatDelta.changed, [])
    }

    private func checkInboxOutboxAndFactory(_ ledger: CoordinatorLedger, root: URL, baseMs: Int64) throws {
        let t0 = baseMs + 300_000
        let a = try ledger.enqueueInbox(type: .taskEvent, source: "factory", taskID: "tk-a", payloadJSON: "{\"v\":1}",
                                        dedupeKey: "k-a1", coalesceBeat: true, replaceOpenForTask: true, nowMs: t0)!
        equal(a.notBeforeMs, t0 + CoordinatorLedger.reportBeatMs)
        equal((try ledger.enqueueInbox(type: .taskEvent, source: "factory", taskID: "tk-a", payloadJSON: "{\"v\":1}",
                                       dedupeKey: "k-a1", coalesceBeat: true, replaceOpenForTask: true, nowMs: t0 + 100)) == nil, true)
        let b = try ledger.enqueueInbox(type: .taskEvent, source: "factory", taskID: "tk-b", payloadJSON: "{\"v\":1}",
                                        dedupeKey: "k-b1", coalesceBeat: true, replaceOpenForTask: true, nowMs: t0 + 500)!
        equal(b.notBeforeMs, a.notBeforeMs)
        let aUpdated = try ledger.enqueueInbox(type: .taskEvent, source: "factory", taskID: "tk-a", payloadJSON: "{\"v\":2}",
                                               dedupeKey: "k-a2", coalesceBeat: true, replaceOpenForTask: true, nowMs: t0 + 700)!
        equal(aUpdated.seq, a.seq)
        equal(aUpdated.payloadJSON, "{\"v\":2}")

        let deferred = try ledger.enqueueInbox(type: .taskEvent, source: "factory", taskID: "tk-c", payloadJSON: "{\"v\":1}",
                                               dedupeKey: "k-c1", notBeforeMs: t0, awaitingIdle: true, nowMs: t0 + 800)!
        equal(try ledger.claimDueInbox(isTurnActive: true, nowMs: t0 + 3_000).count, 0)
        let due = try ledger.claimDueInbox(isTurnActive: false, nowMs: t0 + 2_500)
        equal(due.map(\.seq), [a.seq, b.seq])
        equal(due[0].attempts, 1)
        equal(try ledger.recoverStaleClaims(nowMs: t0 + 2_500 + CoordinatorLedger.claimLeaseMs + 1), 2)
        equal(try ledger.releaseAwaitingIdle(nowMs: t0 + 2_600), 1)
        let allClaimed = try ledger.claimDueInbox(isTurnActive: false, nowMs: t0 + 3_000)
        equal(allClaimed.map(\.seq).contains(deferred.seq), true)
        try ledger.finishInbox(seqs: allClaimed.map(\.seq), status: .done, nowMs: t0 + 3_100)

        for step in 0..<3 { equal(try ledger.tryConsumeAutoWakeSlot(nowMs: t0 + Int64(step * 5_000)).allowed, true) }
        let blocked = try ledger.tryConsumeAutoWakeSlot(nowMs: t0 + 20_000)
        equal(blocked.allowed, false)
        equal(blocked.retryAtMs, t0 + CoordinatorLedger.wakeWindowMs)
        equal(try ledger.tryConsumeAutoWakeSlot(nowMs: t0 + CoordinatorLedger.wakeWindowMs + 1).allowed, true)

        let out1 = try ledger.appendOutbox(kind: "turn_reply", segmentID: "seg-x", messageID: "m-x", dedupeKey: "out-1", nowMs: t0)
        equal(out1 != nil, true)
        equal(try ledger.appendOutbox(kind: "turn_reply", segmentID: "seg-x", messageID: "m-x", dedupeKey: "out-1", nowMs: t0 + 1), nil)
        equal(try ledger.recentOutbox(limit: 5).first?.dedupeKey, "out-1")

        let huge = String(repeating: "日志段落ABCD1234。", count: 900)
        let truncated = CoordinatorLedger.truncateReport(huge, taskID: "tk-big")
        equal(truncated.contains("meridian_work_inspect(id: \"tk-big\")"), true)
        try require(CoordinatorLedger.estimateTokens(truncated) < 2_200, "Truncated report too large")
        equal(CoordinatorLedger.truncateReport("简短报告", taskID: "tk-small"), "简短报告")

        let factory = FactoryLedger(root: root)
        var w1 = WorkUpdate()
        w1.id = "f-1"; w1.project = "Meridian"; w1.title = "后台构建"; w1.client = .codex; w1.state = .working; w1.note = "进行中"
        try factory.append(w1)
        let r1 = try ledger.ingestFactoryEvents(from: factory, isTurnActive: false, nowMs: t0 + 10_000)
        equal(r1.silentEvents.count, 1)
        equal(r1.wakeItems.count, 0)
        equal(r1.publishedCards.count, 0)

        w1.state = .needsYou; w1.ask = "可以上线灰度吗？"
        try factory.append(w1)
        var w2 = WorkUpdate()
        w2.id = "f-2"; w2.project = "Meridian"; w2.title = "导出报表"; w2.client = .antigravity; w2.state = .working; w2.note = "生成中"
        try factory.append(w2)
        w2.state = .done; w2.deliverable = "/tmp/report.csv"
        try factory.append(w2, closing: true)
        let r2 = try ledger.ingestFactoryEvents(from: factory, isTurnActive: true, nowMs: t0 + 11_000)
        equal(r2.wakeItems.count, 2)
        equal(r2.wakeItems.allSatisfy(\.awaitingIdle), true)
        equal(r2.publishedCards.map(\.card?.kind), [.decision, .milestone])
        let r3 = try ledger.ingestFactoryEvents(from: factory, isTurnActive: false, nowMs: t0 + 12_000)
        equal(r3.wakeItems.count, 0)
        equal(r3.publishedCards.count, 0)
    }

    private func checkSearchPrecheckDeliverablesAndPrune(_ ledger: CoordinatorLedger, root: URL, baseMs: Int64) throws {
        let oldSeg = try ledger.startFreshSegment(handoffHeader: "archive", nowMs: baseMs + 400_000)
        let m1 = try ledger.appendMessage(.init(id: "recall-1", segmentID: oldSeg.id, role: .user,
                                                text: "关于极光网关的超时参数配置，我们约定改成 45 秒并且保留熔断开关。",
                                                attachments: [.init(path: "/tmp/arch.png", caption: "架构图")],
                                                project: "Gateway", taskID: "gw-1"), nowMs: baseMs + 401_000)
        _ = try ledger.appendMessage(.init(id: "recall-2", segmentID: oldSeg.id, role: .assistant,
                                           text: "好的，已记录极光网关超时 45 秒，并核对了 AgentPageView 和 CoordinatorEngine 接线。", project: "Gateway", taskID: "gw-1"), nowMs: baseMs + 402_000)
        let curSeg = try ledger.startFreshSegment(handoffHeader: "current", nowMs: baseMs + 410_000)
        let curMsg = try ledger.appendMessage(.init(id: "cur-1", segmentID: curSeg.id, role: .user,
                                                    text: "上次说的极光网关超时参数怎么定来着？", project: "Gateway"), nowMs: baseMs + 411_000)

        let page = try ledger.searchMessages(query: "极光网关 超时", excludeMessageID: curMsg.id)
        equal(page.totalHits, 2)
        equal(page.hits.contains(where: { $0.messageID == curMsg.id }), false)
        equal(page.monthly.isEmpty, false)
        let mixed = try ledger.searchMessages(query: "查AgentPageView和CoordinatorEngine", excludeMessageID: curMsg.id)
        equal(mixed.hits.map(\.messageID), ["recall-2"])

        let read = try ledger.readMessage(id: m1.id, around: 2, offset: 0, maxChars: 12)!
        equal(read.excerpt.count, 12)
        equal(read.hasMore, true)
        equal(read.after.first?.id, "recall-2")
        equal(read.attachmentPaths, ["/tmp/arch.png"])

        let pointers = try ledger.precheckRecall(userText: curMsg.text, activeSegmentID: curSeg.id, excludeMessageID: curMsg.id)
        try require(!pointers.isEmpty && pointers.count <= 3, "Precheck should return 1..3 recall pointers")
        equal(pointers.allSatisfy { $0.segmentID != curSeg.id && $0.messageID != curMsg.id }, true)
        equal(try ledger.precheckRecall(userText: "今天天气不错", activeSegmentID: curSeg.id), [])

        let factory = FactoryLedger(root: root)
        let page1 = try ledger.deliverables(from: factory, limit: 1)
        equal(page1.items.count, 1)
        try require(page1.nextCursor != nil, "Deliverables should return keyset cursor")
        let page2 = try ledger.deliverables(from: factory, cursor: page1.nextCursor, limit: 10)
        equal(page2.items.contains(where: { $0.id == page1.items[0].id }), false)
        equal(CoordinatorLedger.classifyDeliverable("https://example.com/demo"), .webpage)
        equal(CoordinatorLedger.classifyDeliverable("sheet.xlsx"), .spreadsheet)
        equal(CoordinatorLedger.classifyDeliverable("spec.md"), .document)

        let oldDone = try ledger.enqueueInbox(type: .taskEvent, source: "factory", payloadJSON: "{}", dedupeKey: "prune-old", nowMs: baseMs)!
        try ledger.finishInbox(seqs: [oldDone.seq], status: .done, nowMs: baseMs)
        let report = try ledger.maintain(nowMs: baseMs + 20 * 86_400_000, inboxRetentionDays: 14, maxWorkingStateEvents: 3)
        try require(report.prunedInbox >= 1 && report.prunedWorkingStateEvents >= 1 && report.checkpointed, "Maintenance prune failed: \(report)")
    }
}
