import Foundation
import Instrument

// A tool can reuse its name, call ID and even wire ID. The local ID belongs to one prompt only.
package struct ApprovalRequest: Sendable, Equatable, Codable, Identifiable {
    package let id: String
    let execution, session, turn, wire: String
    let host, process: pid_t
    package let call: HarnessCall

    static func key(_ value: Any) -> String {
        (value is String ? "s" : "n") + String(describing: value)
    }

    static var expired: Problem { Problem("原会话或请求已失效。") }
}

// Actor-confined. Keep the native JSON-RPC ID for the exact reply, including its type.
final class TurnApprovals {
    struct Pending {
        let request: ApprovalRequest
        let id: Any
        let item: String
        let options: [[String: Any]]
        let permissions: [String: Any]?
        var decision: Approval?
    }

    let message: String
    var waiting = [Pending]()

    init(_ message: String) { self.message = message }

    func add(_ call: HarnessCall, session: String, wire: Any, process: HarnessProcess,
             install: HarnessInstallation, fields: [String: Any]) -> ApprovalRequest {
        let request = ApprovalRequest(id: UUID().uuidString, execution: install.execution, session: session,
                                      turn: message, wire: ApprovalRequest.key(wire), host: getpid(),
                                      process: process.pid, call: call)
        let item = fields.text("itemId")
        waiting.append(Pending(request: request, id: wire, item: item.isEmpty ? call.id : item,
                               options: fields["options"] as? [[String: Any]] ?? [],
                               permissions: fields["permissions"] as? [String: Any]))
        return request
    }

    func send(_ request: ApprovalRequest, _ decision: Approval, to child: HarnessProcess?, write: (Pending) throws -> Void) throws {
        guard let child, child.pid == request.process, child.task.isRunning,
              let i = waiting.firstIndex(where: { $0.decision == nil && $0.request == request }) else {
            throw ApprovalRequest.expired
        }
        try write(waiting[i])
        waiting[i].decision = decision
    }

    // A successful write only enters the pipe. Wait for the provider's resolution, tool progress or normal turn end.
    func receipts(item: String? = nil, wire: String? = nil, terminal: Bool = true,
                  grant: (String) -> Void = { _ in }) -> [ProviderEvent] {
        var events = [ProviderEvent]()
        waiting.removeAll { entry in
            if let item, entry.item != item { return false }
            if !terminal && entry.decision == nil { return false }
            if let wire, entry.request.wire != wire { return false }
            if entry.decision == .session { grant(entry.request.call.name) }
            events.append(.receipt(entry.request.id, entry.decision != nil))
            return true
        }
        return events
    }
}
