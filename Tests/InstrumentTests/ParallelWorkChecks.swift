import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testParallelWork() throws {
        let root = Self.scratch.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try legacyConfig(root, root: root)
        let ledger = FactoryLedger(root: root)
        var a = WorkUpdate()
        a.id = "store"
        a.project = "门店"
        a.title = "核对月报"
        a.client = .antigravity
        a.conversation = "main"
        a.step = "对账"
        a.stage = .code
        let first = try ledger.append(a)
        var other = a
        other.id = "export"
        other.conversation = "output"
        try ledger.append(other)
        var snapshot = try FactorySnapshot().refreshed(from: ledger)
        equal(snapshot.tasks.map(\.id), ["export", "store"])
        var b = a
        b.client = .codex
        b.conversation = "list"
        b.step = "查明细"
        let second = try ledger.append(b)
        a.step = nil
        a.note = "已核对总额"
        let third = try ledger.append(a)
        snapshot = try snapshot.refreshed(from: ledger)
        equal(snapshot.tasks.map(\.id), ["export", "store"])
        equal(try ledger.active().map(\.taskID), ["export", "store"])
        equal(snapshot.feed.prefix(2).map(\.id), [third.id, second.id])
        equal(snapshot.tasks.last?.parallel.map(\.id), [first.id, second.id])
        equal(snapshot.tasks.last?.steps.first?.note, third.note)
        equal(third.step, "对账")
        let peer = Execution(taskID: second.taskID, client: .codex, workspace: root.path,
                             privilegeCap: .verify, requestKey: "background")
        try ledger.orchestrate { try $0.insert(peer) }
        equal(try snapshot.refreshed(from: ledger).feed, snapshot.feed)

        var review = b
        review.executionID = "review"
        review.step = "复审"
        review.stage = .check
        review.ask = "差额含优惠券吗？"
        let question = try ledger.append(review)
        equal(question.state, .working)
        equal(question.ask, "")
        equal(question.note, review.ask)
        equal(question.stage, .check)
        review.ask = nil
        review.outcome = .rejected
        let rejected = try ledger.append(review)
        b.outcome = .done
        let finished = try ledger.append(b)
        review.outcome = nil
        try ledger.append(review)
        snapshot = try snapshot.refreshed(from: ledger)
        let steps = snapshot.tasks.last!.steps
        equal(steps.map(\.outcome), [.active, .done, .rejected, .active])
        equal(steps[1].end, finished.date)
        equal(steps[2].end, rejected.date)
        equal(snapshot.tasks.last?.reworked, true)
        equal(snapshot.feed, try FactorySnapshot(ledger.histories()).feed)
        review.state = .needsYou
        review.ask = "是否以财务报表为准？"
        review.workspace = root.appending(path: "receipt").path
        review.branch = "review"
        equal(try ledger.append(review).stage, .ok)
        var sibling = a
        sibling.executionID = "billing"
        sibling.state = .working
        sibling.step = "核对账期"
        sibling.note = "正在核对第二批"
        let progress = try ledger.append(sibling)
        try require(progress.state == .needsYou && progress.ask == review.ask, "并行进度冲掉了待拍板问题")
        snapshot = try snapshot.refreshed(from: ledger)
        let decision = snapshot.tasks.first!
        equal(decision.latest.stage, .ok)
        try require(decision.latest.executionID == review.executionID && decision.sources.first?.conversation == review.conversation,
                    "拍板卡片跳到了其他执行的会话")
        equal(decision.latest.workspace, review.workspace)
        equal(decision.latest.branch, review.branch)
        equal(try ledger.active().first?.source, decision.latest.source)
        equal(snapshot.tasks.first?.steps.last?.stage, .code)
        equal(snapshot.tasks.first?.steps.last?.outcome, .active)
        equal(snapshot.feed.first?.headline, sibling.note)
        equal(snapshot.feed.first?.state, .working)
        sibling.outcome = .done
        sibling.deliverable = "第二批清单"
        try ledger.append(sibling)
        equal(try ledger.active().first?.ask, review.ask)
        equal(try ledger.latest(for: ["store"]).first?.state, .needsYou)
        sibling.outcome = nil
        sibling.deliverable = nil
        sibling.state = .needsYou
        sibling.ask = "第二批也要计入吗？"
        equal(try ledger.append(sibling).ask, sibling.ask)
        sibling.state = .working
        sibling.ask = nil
        equal(try ledger.append(sibling).ask, review.ask)
        equal(try ledger.active().first?.executionID, review.executionID)
        review.state = nil
        review.note = "补充差额说明"
        let questionText = review.ask
        review.ask = nil
        equal(try ledger.append(review).ask, questionText)
        review.state = .working
        let resolved = try ledger.append(review)
        equal(resolved.state, .working)
        equal(resolved.ask, "")
        equal(resolved.stage, .check)
        review.state = .done
        do { try ledger.append(review); preconditionFailure("子执行误关主单") } catch is Problem {}
        a.state = .done
        try ledger.append(a, closing: true)
        snapshot = try snapshot.refreshed(from: ledger)
        equal(snapshot.tasks.last?.steps.filter { $0.end == nil }.count, 0)
        equal(FactoryStats(snapshot.tasks).reworked, 1)
        print("PASS Parallel decisions · preserve the asking execution across progress and delivery, release explicitly")
        print("PASS Parallel work · simultaneous slots, stable attention order, newest feed, clarification and rework")
    }
}
