import Foundation
import Instrument

// Only a missing Sidecar receipt can be queried again. Never repeat a dispatched command.
package enum DeliveryPending: LocalizedError {
    case waiting(UUID)
    case unknown(WorkClient, request: UUID?, conversation: String, turn: String = "")

    package var canCheck: Bool {
        if case .waiting = self { return true }
        return false
    }

    package var errorDescription: String? {
        switch self {
        case .waiting: "还没收到回执，请再查一次。"
        case .unknown(let client, _, _, _): "结果未确认，请在 \(client.name) 核对。"
        }
    }

    package var reference: String {
        switch self {
        case .waiting(let id): id.uuidString.lowercased()
        case .unknown(_, let request, let thread, let turn):
            [request?.uuidString.lowercased() ?? "", thread, turn].filter { !$0.isEmpty }.joined(separator: "\n")
        }
    }
}

// Board and router use the same Sidecar v2 receipts. A check only reads the original request's reply.
struct DesktopReceipt {
    let conversation, project, method: String

    static func wait(in bridge: URL, request: UUID, expected: String, timeout: Duration) async throws -> Self {
        let file = bridge.appending(path: "receipts/\(request.uuidString.lowercased()).json")
        let end = ContinuousClock.now + timeout
        while true {
            if file.exists {
                guard let data = try? Data(contentsOf: file), let row = object(data) else {
                    throw DeliveryPending.unknown(.antigravity, request: request, conversation: expected)
                }
                let conversation = row.text("conversationId").trimmingCharacters(in: .whitespacesAndNewlines)
                let method = row.text("mode")
                if row["ok"] as? Bool == true, !conversation.isEmpty, expected.isEmpty || conversation == expected {
                    return Self(conversation: conversation, project: row.text("projectId"), method: method)
                }
                // The bridge sets mode before writing. Only an explicit preflight rejection permits a new send.
                let reason = row.text("error")
                if row["ok"] as? Bool == false, method.isEmpty, !reason.isEmpty,
                   !reason.contains("结果未知"), !reason.contains("超时") { throw Problem(Evidence.redact(reason)) }
                throw DeliveryPending.unknown(.antigravity, request: request,
                                              conversation: conversation.isEmpty ? expected : conversation)
            }
            let remaining = ContinuousClock.now.duration(to: end)
            guard remaining > .zero else { throw DeliveryPending.waiting(request) }
            try await Task.sleep(for: min(remaining, .milliseconds(100)))
        }
    }
}
