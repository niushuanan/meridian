import Foundation
@testable import Instrument
@testable import WorkbenchCore

func boardReply(_ bridge: URL, conversation: String, ok: Bool = true, mode: String = "") async throws -> Data {
    let queue = bridge.appending(path: "queue")
    for _ in 0..<300 {
        let files = try FileManager.default.contentsOfDirectory(at: queue, includingPropertiesForKeys: nil)
        if let file = files.first(where: { $0.pathExtension == "json" }) {
            let payload = try Data(contentsOf: file)
            let row: [String: Any] = ["ok": ok, "mode": mode, "conversationId": conversation, "projectId": "alpha",
                                      "error": ok ? "" : mode.isEmpty ? "拒绝投递" : "投递结果未知"]
            try PrivateFile.replace(bridge.appending(path: "receipts/" + file.lastPathComponent),
                                    with: JSONSerialization.data(withJSONObject: row))
            try FileManager.default.removeItem(at: file)
            return payload
        }
        try await Task.sleep(for: .milliseconds(10))
    }
    throw Problem("Missing dispatch request")
}
