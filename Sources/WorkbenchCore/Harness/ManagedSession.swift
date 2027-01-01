import Foundation
import Instrument

enum ManagedSession: Sendable {
    case codex(CodexSession)
    case acp(ACPDriver)

    init(_ runtime: RuntimeProvider, install: HarnessInstallation) {
        if runtime.driver == .acp {
            self = .acp(ACPDriver(install, provider: runtime, profile: .interactive, idleDelay: .seconds(300)))
        } else {
            self = .codex(CodexSession(install, command: runtime.command[0], model: runtime.model, effort: runtime.effort))
        }
    }

    func open(_ run: Execution, receive: @escaping HarnessBridge.Listener) async throws -> String {
        switch self {
        case .codex(let client):
            return try await client.open(resuming: run.sessionID, access: run.privilegeCap, receive: receive)
        case .acp(let driver):
            let session = try await driver.open(resuming: run.sessionID.isEmpty ? nil : run.sessionID)
            return session.id
        }
    }

    func prompt(_ run: Execution, _ text: String, message: String, receive: @escaping HarnessBridge.Listener) async throws -> String {
        switch self {
        case .codex(let client): return try await client.prompt(run.sessionID, text, message: message)
        case .acp(let driver):
            if await !driver.isOpen(run.sessionID) { _ = try await driver.open(resuming: run.sessionID) }
            return try await driver.prompt(run.sessionID, text, access: run.privilegeCap, message: message, receive: receive)
        }
    }

    func interrupt(_ id: String) async throws {
        switch self {
        case .codex(let client): try await client.interrupt(id)
        case .acp(let driver): await driver.cancel(id)
        }
    }

    func answer(_ request: ApprovalRequest, allow: Bool) async throws {
        switch self {
        case .codex(let client): try await client.answer(request, allow: allow)
        case .acp(let driver): try await driver.answer(request, allow ? .once : .reject)
        }
    }

    func shutdown() async {
        switch self {
        case .codex(let client): await client.shutdown()
        case .acp(let driver): await driver.shutdown()
        }
    }
}
