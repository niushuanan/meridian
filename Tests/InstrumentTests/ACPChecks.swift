import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    @MainActor func testACPOptionsAndSteering(_ bridge: HarnessBridge) async throws {
        try ACPHandshake.validate(["protocolVersion": 1], provider: "demo")
        do {
            try ACPHandshake.validate(["protocolVersion": 2, "info": ["name": "v2"]], provider: "demo")
            preconditionFailure("A different protocol generation was mistaken for v1")
        } catch is Problem {}
        let session = try await bridge.open()
        let next = try await bridge.configure(session.id, "model", "gemini-4-hydrogen")
        equal(next.efforts, ["low", "medium"])
        equal(next.effort, "medium")
        equal(try await bridge.configure(session.id, "thought_level", "low").effort, "low")
        var chunks = [String]()
        let running = Task {
            try await bridge.prompt(session.id, "start steer", timeout: .seconds(3)) { event in
                if case .text(let value) = event { chunks.append(value) }
            }
        }
        let deadline = ContinuousClock.now + .seconds(3)
        while chunks.isEmpty && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        try await bridge.steer(session.id, "append detail")
        equal(try await running.value, "started appended")
        equal(chunks, ["started ", "appended"])
        do {
            _ = try await bridge.prompt(session.id, "fail with stderr", timeout: .seconds(3))
            preconditionFailure("Exited child returned success")
        } catch let error as Problem {
            try require(error.localizedDescription.contains("missing agent binary") &&
                        !error.localizedDescription.contains("fake-private") &&
                        error.localizedDescription.count < 500, "Missing or unsafe stderr tail")
        }
        await bridge.close(session.id)
        print("PASS ACP · v1 shape, noise, grouped choices, model binding, steering and redacted stderr")
    }
}
