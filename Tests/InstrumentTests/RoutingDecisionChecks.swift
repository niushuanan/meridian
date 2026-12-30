import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testRoutingDecisions() async throws {
        let profile = Self.scratch.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: profile) }
        let stub = try AgentFixture.install(at: profile)
        let vocabulary = RouterVocabulary(profile: profile)
        try vocabulary.learn(from: "检查 QuickRoute 的进度", edited: "检查 QuickRouter 的进度")
        try vocabulary.learn(from: "检查", edited: "检查 后面再加一句")
        equal(try vocabulary.read(), ["QuickRouter"])
        let scope = RouterScope(folders: [.init(.antigravity, path: "/Example/Store", alias: "仓储管理"),
                                          .init(.codex, path: "/Example/Closed", alias: "已停用名称", enabled: false)])
        let old = RouterCandidate(client: .antigravity, folderPath: "/Example/Store", conversationId: "c1", title: "历史检测")
        var live = RouterCandidate(client: .antigravity, folderPath: "/Example/Store", conversationId: "c2", updatedAt: .now)
        live.summary = ConversationSummary(originAnchor: "库存盘点", milestones: ["接通扫描枪"],
                                           currentFocus: "验证重连", keywords: ["Scanner"])
        let terms = try vocabulary.read()
        let first = ContextSnapshot(candidates: [old, live], profile: profile, scope: scope, mapVersion: 1, corrections: terms)
        equal(first.contextualStrings, ["Store", "仓储管理", "QuickRouter", "Scanner"])
        let steady = ["id": "ongoing", "note": "未变化的任务进度"]
        let before = RoutingIndex([live], profile: profile, scope: scope, version: 1,
                                  tasks: [steady, ["id": "active", "note": "未开始"]], board: [])
        let after = RoutingIndex([live], profile: profile, scope: scope, version: 1,
                                 tasks: [steady, ["id": "active", "note": "复测中"]], board: [])
        let diff = after.changes(from: before)
        equal(diff?.contains("未变化的任务进度"), false)
        equal(diff?.contains("复测中"), true)
        equal(after.changes(from: after), "")
        let bridge = HarnessBridge(home: profile, cli: stub)
        let router = QuickRouter(bridge: bridge)
        await router.prepare(snapshot: first)
        let pid = ProcessInfo.processInfo.processIdentifier
        let cue = RouteCue(page: "库存总览", windowVisible: true, foregroundPID: pid, frontmostApp: "库存助手")
        let external = RouteCue(page: "库存总览", windowVisible: true, foregroundPID: pid + 1, frontmostApp: "浏览器")
        let hidden = RouteCue(page: "库存总览", windowVisible: false, foregroundPID: pid, frontmostApp: "库存助手")
        equal(hidden.meridianPage, "")
        let plan = await router.route("改动测试库存盘点", snapshot: first, cue: cue)
        equal(plan.candidates, [live, old])
        equal(plan.choices.first?.reason, "指定了库存盘点")
        equal(plan.choices.last?.intentRisk, .edit)
        equal(plan.choices.last?.evidenceTier, .weak)
        equal(plan.margin, 0.75)
        equal(DispatchGate.estimate(plan), .direct)
        func estimate(_ score: Double, _ evidence: String, _ risk: String, _ runner: Double) -> DispatchGate {
            let pick = RouteChoice(live, entry: ["confidence": score, "evidenceTier": evidence, "intentRisk": risk])
            let next = RouteChoice(old, entry: ["confidence": runner])
            return DispatchGate.estimate(RoutePlan(choices: [pick, next], matched: true))
        }
        equal(estimate(0.89, "active_continuation", "normal_edit", 0.42), .delayed)
        equal(estimate(0.97, "explicit_target", "normal_edit", 0.85), .confirmation)
        equal(estimate(0.99, "explicit_target", "high_impact", 0.1), .confirmation)
        equal(estimate(0.99, "weak_guess", "read_or_discuss", 0.1), .confirmation)
        let map = RouterMap(profile: profile)
        try map.save(SummaryRecord(live, alias: "", summary: live.summary, cursor: .init()), replacing: nil)
        let offline = RoutePlan(choices: [RouteChoice(old)], matched: false)
        let local = await router.review(offline, transcript: "库存盘点", snapshot: first)
        equal(local.candidates.first, live)
        equal(DispatchGate.estimate(local), .confirmation)
        let conflicting = RoutePlan(choices: [
            RouteChoice(old, entry: ["confidence": 0.99, "intentRisk": "read_or_discuss", "evidenceTier": "unique_topic_match"]),
            RouteChoice(live, entry: ["confidence": 0.10])
        ], matched: true)
        let checked = await router.review(conflicting, transcript: "库存盘点", snapshot: first)
        equal(checked.candidates, conflicting.candidates)
        equal(DispatchGate.estimate(checked), .confirmation)
        try map.record(plan, delivered: live)
        try map.record(plan, delivered: old)
        let stats = try Database.readSQLite(.file(map.file)) { db in
            var values = [Int64]()
            try db.query("SELECT total,changed FROM dispatch_stats WHERE tier='L3'") { values = [$0.number(0), $0.number(1)] }
            return values
        }
        equal(stats, [2, 1])
        live.summary = ConversationSummary(originAnchor: "库存盘点", milestones: ["接通扫描枪"],
                                           currentFocus: "验证已完成", keywords: ["Scanner"])
        let second = ContextSnapshot(candidates: [live, old], profile: profile, scope: scope, mapVersion: 2, corrections: terms)
        _ = await router.route("改动测试二", snapshot: second, cue: external)
        _ = await router.route("改动测试三", snapshot: second)
        let reduced = ContextSnapshot(candidates: [live], profile: profile, scope: scope, mapVersion: 2, corrections: terms)
        _ = await router.route("改动测试四", snapshot: reduced)
        await bridge.shutdown()
        func requests(_ name: String) throws -> [[String]] {
            try String(contentsOf: bridge.workspace.appending(path: name), encoding: .utf8)
                .split(separator: "\n").map { try JSONDecoder().decode([String].self, from: Data($0.utf8)) }
        }
        let opened = try requests("prefixes")
        let routes = opened.filter { $0.first == "route" }
        equal(routes.count, 2)
        equal(routes.first?.last?.contains("历史检测"), true)
        equal(routes.last?.last?.contains("历史检测"), false)
        let polish = opened.first { $0.first == "polish" }?.last ?? ""
        for term in first.contextualStrings { equal(polish.contains(term), true) }
        equal(polish.contains("已停用名称"), false)
        let turns = try requests("turns")
        equal(turns.count, 4)
        equal(turns[0].last?.contains("库存总览"), true)
        equal(turns[0].last?.contains("库存助手"), true)
        equal(turns[1].last?.contains("浏览器"), true)
        equal(turns[1].last?.contains("库存总览"), false)
        equal(turns[1].last?.contains(#""page""#), false)
        equal(turns[2].last?.contains("前台弱线索"), false)
        equal(turns[0][0], turns[2][0])
        equal(turns[0][0] == turns[3][0], false)
        equal(turns.filter { $0.last?.contains("验证已完成") == true }.count, 1)
        equal(turns.contains { $0.last?.contains("历史检测") == true }, false)
        print("PASS Router prefixes · scoped vocabulary, compact updates, removal, confidence, margin and counters")
    }
}
