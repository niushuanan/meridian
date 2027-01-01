import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testBoardCollaboration() async throws {
        let sample = ContextFixture(), path = sample.folder.path
        defer { try? FileManager.default.removeItem(at: sample.profile) }
        try sample.prepare()
        let runner = try managedFixture(sample.profile)
        let scope = RouterScope(folders: [.init(.antigravity, path: path), .init(.codex, path: path)])
        try scope.save(profile: sample.profile)
        let store = ConfigStore(profile: sample.profile)
        try store.update { config in
            config.routing.contextSources = ["antigravity", "codex"]
            config.monitor.dispatchAgentID = "antigravity"
        }
        let board = BoardLedger(root: store.root)
        var input = BoardPinInput()
        input.title = "修复金额"
        input.summary = "原始需求"
        input.route = .init(workspace: path, collab: .init(rawValue: Self.collab.id))
        let pin = try board.add(input)
        let routing = BoardRouting(profile: sample.profile)
        let managed = routing.resolve(pin.route, defaultWorkspace: path)
        if let error = managed.error { throw Problem(error) }
        equal(managed.managed, Self.collab)
        var desktop = pin.route
        desktop.conversationID = sample.ag
        equal(routing.resolve(desktop, defaultWorkspace: path).managed, nil)

        let binary = ProcessInfo.processInfo.environment["MERIDIAN_TEST_BINARY"]!
        let env = ["MERIDIAN_TEST_HOME": sample.profile.path, "HOME": sample.profile.path,
                   "TMPDIR": FileManager.default.temporaryDirectory.path, "PATH": "/usr/bin:/bin"]
        let cmd = [binary, "board", "act", "--id", pin.id, "--json"]
        let dry = try await LocalCommand.run(cmd + ["--dry-run"], input: Data(), profile: sample.profile,
                                             directory: sample.folder, environment: env)
        equal((object(dry)?["data"] as? [String: Any])?.text("mode"), "dry-run")
        equal(try runner.ledger.inspect { _ in true }, nil)
        let bytes = try await LocalCommand.run(cmd, input: Data(), profile: sample.profile,
                                               directory: sample.folder, environment: env, timeout: .seconds(10))
        guard let receipt = object(bytes)?["data"] as? [String: Any] else { throw Problem("看板命令没有回执。") }
        equal(receipt.text("mode"), "collaboration")
        let task = receipt.text("taskId")
        let saved = try board.pin(id: pin.id)
        equal(saved?.linkedTaskID, task)
        equal(saved?.conversationID, receipt.text("conversationId"))
        equal(saved?.status, .active)
        let deadline = ContinuousClock.now + .seconds(12)
        var history = try runner.ledger.history(for: task)
        while history.last?.state == .working && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
            history = try runner.ledger.history(for: task)
        }
        guard history.last?.state == .done else { throw Problem("看板托管未完成。" + (history.last?.note ?? "")) }
        equal(history.last?.note, "复审通过")
        equal(history.filter(\.rework).count, 1)
        print("PASS Managed board · dry run, native worker survives CLI, retained desktop route, linked provider thread, final result")
    }
}
