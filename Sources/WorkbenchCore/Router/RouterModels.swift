import Foundation
import Instrument

package struct RouterCandidate: Equatable, Sendable {
    package let client: WorkClient
    package let folderPath, projectId, conversationId, lastUserQuestion: String
    package internal(set) var meridianTaskId: String
    package let updatedAt: Date
    package let title: String

    package init(client: WorkClient, folderPath: String, projectId: String = "", conversationId: String = "",
                 lastUserQuestion: String = "", meridianTaskId: String = "", updatedAt: Date = .distantPast,
                 title: String = "") {
        self.client = client
        self.folderPath = folderPath
        self.projectId = projectId
        self.conversationId = conversationId
        self.lastUserQuestion = lastUserQuestion
        self.meridianTaskId = meridianTaskId
        self.updatedAt = updatedAt
        self.title = title
    }

    package var folderName: String { (folderPath as NSString).lastPathComponent }
    package var isNew: Bool { conversationId.isEmpty }
    package var action: String { isNew ? "new" : "send" }
    package var displayLabel: String {
        let prefix = client.name + " / " + folderName
        return isNew ? prefix + " / 新对话" : prefix + " - " + lastUserQuestion.prefix(42)
    }

    // Only a local record supplies the actual path and binding used for delivery.
    func record(profile: URL) -> [String: String] {
        let path = folderPath.hasPrefix(profile.path + "/") ? "~" + folderPath.dropFirst(profile.path.count) : folderPath
        var row = ["client": client.rawValue, "action": action, "projectId": projectId,
                   "folderPath": Evidence.redact(String(path)), "folderName": Evidence.redact(folderName)]
        if !title.isEmpty { row["title"] = title }
        if !isNew {
            row["conversationId"] = conversationId
            row["lastUserQuestion"] = lastUserQuestion
            row["updatedAt"] = updatedAt.formatted(.iso8601)
            if !meridianTaskId.isEmpty { row["meridianTaskId"] = meridianTaskId }
        }
        return row
    }
}
