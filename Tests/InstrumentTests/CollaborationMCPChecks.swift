import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    @MainActor func testCollaborationMCP() async throws {
        typealias Row = [String: Any]
        let root = Self.scratch.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["agy", "codex"] { _ = try Self.fixtureProgram(name, "#!/bin/sh\nexit 1", at: root) }
        let runner = try setupRunner(root), ledger = runner.ledger
        var input = WorkUpdate()
        input.id = "scope"
        input.project = "门店"
        input.title = "核对订单"
        input.workspace = root.path
        let parent = try runner.launch(input, loop: Self.collab, brief: "核对订单", key: "demo", access: .verify)
        let job = try runner.outbox.claim(.turns, taskID: "scope")!
        let owner = try runner.bind(job.executionID, session: "reviewer")
        let binary = ProcessInfo.processInfo.environment["MERIDIAN_TEST_BINARY"]!
        var longest = 0
        @MainActor func send(_ tool: String, _ arguments: Row = [:], as scope: String? = nil, failure: Bool = false) async throws -> Row {
            let env = ["MERIDIAN_TEST_HOME": root.path, "MERIDIAN_CONTEXT": "collaboration",
                       "MERIDIAN_EXECUTION": scope ?? owner.scope, "HOME": root.path, "TMPDIR": root.path + "/",
                       "PATH": "/usr/bin:/bin"]
            let frame: Row = ["jsonrpc": "2.0", "id": 1, "method": tool.isEmpty ? "tools/list" : "tools/call",
                              "params": ["name": "meridian_" + tool, "arguments": arguments] as Row]
            let data = try await LocalCommand.run([binary, "mcp"], input: JSONSerialization.data(withJSONObject: frame) + Data([10]),
                                                  profile: root, directory: root, environment: env, timeout: .seconds(5))
            longest = max(longest, data.count)
            equal(data.count < 8_000 && !String(decoding: data, as: UTF8.self).contains(owner.scope), true)
            guard let result = object(data)?["result"] as? Row else { throw Problem("协作工具没有返回有效响应。") }
            if tool.isEmpty { return result }
            equal(result["isError"] as? Bool ?? false, failure)
            return result["structuredContent"] as? Row ?? [:]
        }
        let tools = try await send("")["tools"] as? [Row]
        equal(tools?.map { $0.text("name") }, ["meridian_agents", "meridian_delegate", "meridian_run_status", "meridian_submit_result"])
        equal(try await (send("agents")["agents"] as? [Row])?.count, 2)
        _ = try await send("run_status", ["id": parent.id], failure: true)
        _ = try await send("agents", as: owner.taskID, failure: true)
        _ = try await send("submit_result", ["verdict": "reject", "summary": "需要修改"], failure: true)
        let details: Row = ["agentId": "codex", "instruction": "只核对金额", "key": "budget", "mode": "wait", "timeoutMs": 5]
        var invalid = details
        invalid["access"] = "full"
        _ = try await send("delegate", invalid, failure: true)
        let start = try await send("delegate", details)
        equal(start["timedOut"] as? Bool, true)
        let id = start.text("id")
        equal(try await send("delegate", details).text("id"), id)
        let childJob = try runner.outbox.claim(.turns, taskID: "scope")!
        let child = try runner.bind(id, session: "check")
        var query = child.update("询问父执行")
        query.executionID = nil
        query.state = nil
        query.ask = "请再给一个样本"
        let event = try runner.checkIn(query, closing: false)
        equal(event.executionID, child.id)
        equal(event.state, .working)
        query.state = .done
        do {
            _ = try runner.checkIn(query, closing: true)
            preconditionFailure("子任务关闭了整单")
        } catch is Problem {}
        let command = [binary, "work", "done", "--id", owner.taskID, "--json"]
        let environment = ["MERIDIAN_TEST_HOME": root.path, "HOME": root.path, "PATH": "/usr/bin:/bin",
                           "TMPDIR": root.path + "/", "MERIDIAN_EXECUTION": child.scope, "MERIDIAN_CONTEXT": "collaboration"]
        do {
            _ = try await LocalCommand.run(command, input: Data(), profile: root, directory: root, environment: environment)
            throw Problem("省略身份参数后子执行关闭了整单")
        } catch let error as Problem where error.localizedDescription.contains("退出码 1") {}
        for (id, client, session) in [(owner.taskID, nil, nil), (owner.taskID, child.client, nil),
                                      (nil, nil, child.sessionID)] as [(String?, WorkClient?, String?)] {
            var closing = WorkUpdate()
            closing.id = id
            closing.client = client
            closing.conversation = session
            closing.state = .done
            do {
                _ = try runner.checkIn(closing, closing: true)
                preconditionFailure("缺少部分参数仍不允许托管子执行收工")
            } catch is Problem {}
        }
        query.id = nil
        query.client = nil
        query.state = nil
        equal(try runner.checkIn(query, closing: false).executionID, child.id)
        equal(try ledger.history(for: owner.taskID).last?.state, .working)
        let long = String(repeating: "需要复核\"订单\"\n", count: 350)
        let response = try await send("submit_result", ["verdict": "pass", "summary": long, "deliverables": ["汇总表"]], as: child.scope)
        equal(response["accepted"] as? Bool, true)
        try runner.turnEnded(childJob)
        try runner.advance(runner.outbox.claim(.turns, taskID: "scope")!)
        @MainActor func pages(_ key: String, _ id: String, as scope: String) async throws -> Row {
            var chunks = "", offset = 0
            repeat {
                let page = try await send("run_status", [key: id, "offset": offset], as: scope)
                chunks += page.text("chunk")
                offset = page.number("nextOffset") ?? 0
            } while offset > 0
            return object(Data(chunks.utf8)) ?? [:]
        }
        equal(try await (pages("id", child.id, as: owner.scope)["result"] as? Row)?.text("summary"), long)
        equal(try ledger.inspect { try $0.execution(child.id).completionDelivery }, .acknowledged)
        _ = try await send("agents", as: child.scope, failure: true)
        let report = String(repeating: "检查明细。\n", count: 5_000) + "报告的最后一行"
        _ = try await send("submit_result", ["verdict": "pass", "summary": report, "deliverables": ["核验清单.csv"]])
        try runner.turnEnded(job)
        try runner.advance(runner.outbox.claim(.turns, taskID: "scope")!)
        let review = try runner.outbox.claim(.turns, taskID: "scope")!
        let receiver = try runner.bind(review.executionID, session: "fresh-review")
        let handoff = try runner.handoff(receiver).prepare(for: .codex, suppliedResult: receiver.requestKey, freshSession: true)
        equal(handoff.text.utf8.count < 64_000 && handoff.text.contains("核验清单.csv"), true)
        equal(handoff.text.contains("meridian_run_status") && handoff.text.contains("result-summary"), true)
        equal(handoff.omitted["result-summary"], report)
        _ = try await send("run_status", ["id": owner.id], as: receiver.scope, failure: true)
        let fetched = try await pages("itemId", "result-summary", as: receiver.scope)
        equal(fetched.text("text"), report)
        print("PASS Handoff result · full verdict, reason and paths, oversized report retrievable by receiving scope only")
        try await ledger.finish(owner.taskID)
        equal(try ledger.history(for: owner.taskID).last?.state, .done)
        print("PASS Managed check-ins · partial identities, isolated CLI close refused, manual completion preserved")
        print("PASS Collaboration MCP · 4 scoped tools, permission cap, retries, wait, closed scopes, paged receipt · max \(longest) bytes")
    }
}
