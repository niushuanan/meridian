import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    @MainActor func testRemoteApprovals() async throws {
        let profile = Self.scratch.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: profile) }
        _ = try AgentFixture.install(at: profile)
        let root = CollaborationRunner(profile: profile).ledger.directory.deletingLastPathComponent()
        let center = ApprovalCenter(profile: profile, root: root)
        center.start()
        defer { center.stop() }
        let server = RemoteApprovalServer(center, profile: nil)
        server.port = UInt16(ProcessInfo.processInfo.environment["MERIDIAN_TEST_PORT"]!)!
        let session = URLSession(configuration: .ephemeral)
        defer { server.stop(); session.invalidateAndCancel() }
        let base = "http://127.0.0.1:\(server.port)"
        @MainActor func send(_ path: String, _ fields: [String: String]? = nil, token: String = "",
                             expect status: Int = 200) async throws -> [String: Any] {
            var request = URLRequest(url: URL(string: base + path)!, timeoutInterval: 5)
            if !token.isEmpty { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
            if let fields {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpMethod = "POST"
                request.httpBody = try JSONSerialization.data(withJSONObject: fields)
            }
            let (data, response) = try await session.data(for: request)
            let http = response as! HTTPURLResponse
            try require(http.statusCode == status, "远程审批 \(path) 返回 \(http.statusCode)，预期 \(status)")
            equal(http.value(forHTTPHeaderField: "Cache-Control"), "no-store")
            if path == "/" {
                equal(String(decoding: data, as: UTF8.self), RemoteApprovalServer.page)
                return [:]
            }
            guard let response = object(data) else { throw Problem("响应格式不正确") }
            return response
        }

        equal(server.enabled, false)
        equal(server.code.isEmpty, true)
        server.start()
        try await waitForApproval { !server.code.isEmpty || !server.issue.isEmpty }
        try require(server.issue.isEmpty, server.issue)
        _ = try await send("/")
        _ = try await send("/state", expect: 401)
        _ = try await send("/decision", ["id": "none", "decision": "allow"], expect: 401)
        server.renew(at: .now - .seconds(301))
        let expired = server.code
        _ = try await send("/pair", ["code": expired], expect: 401)
        server.renew()
        let code = server.code
        equal(code.count, 8)
        _ = try await send("/pair", ["code": "invalid!"], expect: 401)
        let pair = try await send("/pair", ["code": code], expect: 202)
        let token = pair.text("token")
        equal(token.isEmpty, false)
        _ = try await send("/pair", ["code": code], expect: 401)
        let waiting = try await send("/state", token: token, expect: 202)
        equal(waiting.text("name"), server.devices.first?.name)
        equal(waiting["tasks"] == nil && waiting["approvals"] == nil, true)
        _ = try await send("/decision", ["id": "none", "decision": "deny"], token: token, expect: 401)
        let phone = server.devices[0].id
        server.allow(phone)
        var invalid = Data(base64Encoded: token)!
        invalid[31] ^= 1
        _ = try await send("/state", token: invalid.base64EncodedString(), expect: 401)
        var task = WorkUpdate()
        task.client = .codex
        task.project = "Meridian"
        task.title = "检查时间线"
        task.ask = "还需要保留历史截图吗？"
        try center.ledger!.append(task)
        let start = try await send("/state", token: token)
        let seq = start["seq"] as! Int
        equal((start["tasks"] as? [[String: String]])?.first?["title"], task.title)
        equal((start["approvals"] as? [Any])?.isEmpty, true)
        let poll = Task { @MainActor in try await send("/state?after=\(seq)", token: token)["seq"] as! Int }
        let client = center.client!
        let active = try await client.open()
        let run = Task { try await center.prompt(active.id, "连续审批", source: "Antigravity", access: .confirm) { _ in } }
        try await waitForApproval { center.items.count == 2 }
        equal(try await poll.value > seq, true)
        let list = try await send("/state", token: token)
        let approvals = list["approvals"] as! [[String: String]]
        equal(approvals.count, 2)
        let item = approvals[0]
        equal(item["warning"], "U+200B 隐藏字符")
        equal(item["preview"]?.hasSuffix("--force-with-lease --delete"), true)
        equal(item["full"]?.contains("⟦U+200B⟧"), true)
        equal(item["wire"] == nil && item["session"] == nil, true)
        let first = ["decision": "allow", "id": item["id"]!]
        let tap = Task { @MainActor in try await send("/decision", first, token: token).text("result") }
        try await waitForApproval { center.items[0].status == .sending }
        equal(center.decide(item["id"]!, .reject), false)
        let mid = try await send("/state", token: token)
        equal((mid["approvals"] as? [[String: String]])?.first?["status"], "等待进程确认")
        try Data().write(to: client.workspace.appending(path: "continue"))
        equal(try await tap.value, "已批准")
        try await waitForApproval { center.items[0].status == .approved }
        let again = try await send("/decision", first, token: token)
        equal(again.text("result"), "已批准")
        equal(center.items[1].status, .pending)
        let remaining = try await send("/state", token: token)
        equal((remaining["approvals"] as? [Any])?.count, 1)
        equal(center.decide(approvals[1]["id"]!, .reject), true)
        try await run.value
        equal(center.items.map(\.status), [.approved, .rejected])
        await client.shutdown()
        center.clear(center.items)
        let runner = try managedFixture(profile)
        let (job, worker) = try approvalWorker(runner, task: "phone", agent: "codex")
        defer { worker.cancel() }
        try await waitForApproval { center.items.first?.status == .pending }
        let host = try await send("/state", token: token)
        let prompt = (host["approvals"] as! [[String: String]])[0]
        equal(prompt["source"], "Codex 长连接")
        equal(prompt["preview"]?.hasSuffix("echo codex"), true)
        let result = try await send("/decision", ["id": prompt["id"]!, "decision": "deny"], token: token)
        equal(result.text("result"), "已拒绝")
        _ = try await worker.value
        equal(try runner.execution(job.id).status, .completed)
        equal(try runner.ledger.history(for: job.taskID).last?.note, "已停止写入")
        equal(try runner.ledger.active().first?.state, .needsYou)
        server.revoke(phone)
        _ = try await send("/state", token: token, expect: 401)
        _ = try await send("/decision", first, token: token, expect: 401)
        server.stop()
        equal(server.enabled || !server.devices.isEmpty || !server.code.isEmpty, false)
        print("PASS Remote approval · loopback, 401, expiry, Mac consent, live sequence, atomic ACP decision, isolated Codex worker and revoke")
    }
}
