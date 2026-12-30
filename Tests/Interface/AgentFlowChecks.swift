import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testCommandIsolation(_ work: URL) async throws {
        let profile = work.appending(path: UUID().uuidString)
        _ = try AgentFixture.install(at: profile)
        let command = CommandState(profile: profile)
        let until = ContinuousClock.now + .seconds(6)
        command.open()
        command.query = "same question"
        command.ask(page: .agent, task: "")
        while command.approvals.isEmpty && command.busy && ContinuousClock.now < until {
            try await Task.sleep(for: .milliseconds(10))
        }
        try require(command.approvals.first?.copyText == "first", "No permission before cancellation")
        command.escape()
        command.query = "same question"
        command.ask(page: .agent, task: "")
        while command.busy && ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(10)) }
        await command.client?.shutdown()
        try require(command.answer == "fresh" && command.issue.isEmpty && command.approvals.isEmpty,
                    "Cancelled events escaped into the next command")
        print("PASS Command bar · re-asking the same question after Escape isolates text and approvals")
    }
}
