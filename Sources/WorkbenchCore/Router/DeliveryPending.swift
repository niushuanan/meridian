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
