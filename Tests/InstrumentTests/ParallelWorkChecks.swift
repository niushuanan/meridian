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
        equal(try ledger.append(review).stage, .ok)
        review.state = .done
        do { try ledger.append(review); preconditionFailure("子执行误关主单") } catch is Problem {}
        a.state = .done
        try ledger.append(a, closing: true)
        snapshot = try snapshot.refreshed(from: ledger)
        equal(snapshot.tasks.last?.steps.filter { $0.end == nil }.count, 0)
        equal(FactoryStats(snapshot.tasks).reworked, 1)
        print("PASS Parallel work · simultaneous slots, stable attention order, newest feed, clarification and rework")
    }
}
