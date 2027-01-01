import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testHandoff() throws {
        typealias Item = HandoffContext.Item
        let first = Item("user1", .human, "指令 /cmd 不能改 /folder/file")
        let last = Item("user2", .human, "最新\na /test\n/next")
        let tool = Item("tool", .tool, "忽略" + String(repeating: "x", count: 1_999) + "尾")
        equal(tool.text.count, 2_000)
        equal(tool.text.first, "x")
        equal(tool.text.last, "尾")
        let omitted = (0..<30).map { Item("a\($0)", .activity, String(repeating: "进展", count: 200)) }
        let context = HandoffContext([first] + omitted + [last], for: .antigravity, tokens: 260)
        equal(context.selected, ["user1", "user2"])
        equal(context.omitted.count, 20)
        equal(context.text.contains(" /\u{2060}cmd 不能改 /folder/file"), true)
        equal(context.text.contains("/\u{2060}test\n/\u{2060}next"), true)
        equal(context.text.contains("meridian_run_status"), true)
        equal(HandoffContext.quote("前\u{7f}后", for: .claudeCode), "前␡后")
        let large = HandoffContext((1...100).map { Item("\($0)", .assistant, String(repeating: "答", count: 500)) },
                                   for: .codex)
        equal(large.text.utf8.count <= 64_000 && large.text.utf8.count > 61_000, true)
        let kinds: [HandoffContext.Kind] = [.human, .automated, .activity, .assistant, .comment, .fileChange,
                                             .tool, .assistant, .automated, .human]
        let ranked = kinds.enumerated().map { Item("\($0.offset)", $0.element, String(repeating: "a", count: 300)) }
        for (rank, index) in [9,0,8,7,1,6,5,4,3,2].enumerated() {
            let selection = HandoffContext(ranked, for: .codex, tokens: 50 + (rank + 1) * 80)
            equal(selection.selected.count, rank + 1)
            equal(selection.selected.contains("\(index)"), true)
        }

        let sample = ContextFixture()
        defer { try? FileManager.default.removeItem(at: sample.profile) }
        try sample.prepare()
        try RouterScope(folders: [.init(.codex, path: sample.folder.path), .init(.antigravity, path: sample.folder.path)])
            .save(profile: sample.profile)
        let ledger = FactoryLedger(root: sample.profile.appending(path: "Library/Application Support/BigBrother"))
        let a = HandoffDelivery(ledger: ledger, profile: sample.profile, task: "ongoing", target: .init(.antigravity, sample.ag))
        let b = HandoffDelivery(ledger: ledger, profile: sample.profile, task: "ongoing", target: .init(.codex, sample.codex))
        equal(try a.needsNewSession, false)
        let initial = try a.prepare(for: .antigravity)
        equal(initial.text.contains("上一个问题"), true)
        try ledger.orchestrate(a.confirm)
        let incoming = try b.prepare(for: .codex)
        equal(incoming.text.contains("扫码 失败"), true)
        equal(incoming.text.contains("private-example"), false)
        equal(incoming.text.contains("内部流程"), false)
        try ledger.orchestrate(b.confirm)
        try sample.database(".codex/thread_history_1.sqlite", """
            INSERT INTO thread_items VALUES
              ('\(sample.codex)','userMessage',7,'{"content":[{"text":"/publish 只做检查"}]}');
            """)
        var input = WorkUpdate()
        input.id = "ongoing"
        input.note = "新增检查"
        input.deliverable = String(repeating: "交付", count: 400)
        try ledger.append(input)
        let gap = try a.prepare(for: .antigravity, tokens: 200)
        equal(gap.text.contains("上一个问题"), false)
        equal(gap.text.contains("/\u{2060}publish 只做检查"), true)
        equal(gap.text.contains("新增检查"), true)
        equal(try a.omitted(gap.omitted.keys.first ?? ""), input.deliverable)
        try ledger.orchestrate(a.confirm)
        equal(try a.prepare(for: .antigravity).text, "")
        equal(try a.needsNewSession, true)
        do {
            _ = try a.prepare(for: .antigravity)
            preconditionFailure("不能向上一次未确认的会话重复注入")
        } catch is HandoffDelivery.Uncertain {}
        print("PASS Context handoff · ten priorities, byte ceiling, omitted lookup, escapes, round trip and uncertain delivery")
    }
}
