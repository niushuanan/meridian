import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    @MainActor func testCollaborationHost() async throws {
        let root = Self.scratch.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let runner = try managedFixture(root)
        let cli = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MERIDIAN_TEST_BINARY"]!)
        var input = WorkUpdate()
        input.id = "flow"
        input.project = "门店"
        input.title = "订单详情"
        input.workspace = root.path
        let plan = try runner.launch(input, loop: Self.collab, brief: "原始需求", key: "workflow", access: .confirm)
        let host = CollaborationHost(runner, cli: cli)
        try await host.run(scope: plan.scope)
        let events = try runner.ledger.history(for: "flow")
        equal(events.last?.state, .done)
        equal(events.last?.note, "复审通过")
        equal(events.filter(\.rework).count, 1)
        equal(try runner.execution(plan.id).status, .completed)
        let records = try String(contentsOf: root.appending(path: "events"), encoding: .utf8)
            .split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
        equal(records.map { $0[0] }, ["session/new", "make", "child", "correct", "review", "session/resume", "redo", "review"])
        equal(records[0][1], records[3][1])
        equal(records[0][1], records[6][1])
        equal(records[4][1] != records[7][1], true)

        input.id = "approve"
        let single = CollabLoop(id: "check", name: "审批", steps: [Self.collab.steps[0]])
        let approval = try runner.launch(input, loop: single, brief: "测试审批", key: "control", access: .confirm)
        var requests = [String]()
        let controlled = CollaborationHost(runner, cli: cli) { id, event in
            guard case .permission(let call) = event else { return }
            requests.append(call.id)
            do {
                try runner.answer(id, call: call.id, allow: true)
                try runner.answer(id, call: call.id, allow: true)
            }
            catch { preconditionFailure(error.localizedDescription) }
        }
        try await controlled.run(scope: approval.scope)
        equal(requests, ["ask", "ask"])
        equal(try runner.ledger.inspect { db in
            try db.rows("SELECT COUNT(*) FROM dispatches WHERE operation='approval'") { $0.number(0) }.first
        } ?? nil, 2)
        equal(try runner.ledger.history(for: "approve").last?.note, "完成审批")
        equal(try runner.ledger.inspect { db in
            try db.rows("SELECT COUNT(*) FROM dispatches WHERE state!='confirmed'") { $0.number(0) }.first
        } ?? nil, 0)
        print("PASS Collaboration host · ACP → synchronous Codex child → correction → independent review → same-session revision → clean review, repeated approval IDs")
    }
}
