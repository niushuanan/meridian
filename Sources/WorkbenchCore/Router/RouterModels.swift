import Foundation
import Instrument

package struct RouterCandidate: Equatable, Sendable {
    package let client: WorkClient
    package let folderPath, projectId, conversationId, lastUserQuestion: String
    package internal(set) var meridianTaskId: String
    package let updatedAt: Date
    package let title: String
    package var topic: String

    package init(client: WorkClient, folderPath: String, projectId: String = "", conversationId: String = "",
                 lastUserQuestion: String = "", meridianTaskId: String = "", updatedAt: Date = .distantPast,
                 title: String = "", topic: String = "") {
        self.client = client
        self.folderPath = folderPath
        self.projectId = projectId
        self.conversationId = conversationId
        self.lastUserQuestion = lastUserQuestion
        self.meridianTaskId = meridianTaskId
        self.updatedAt = updatedAt
        self.title = title
        self.topic = topic
    }

    package var folderName: String { (folderPath as NSString).lastPathComponent }
    package var isNew: Bool { conversationId.isEmpty }
    package var action: String { isNew ? "new" : "send" }
    package var displayTopic: String {
        if !topic.isEmpty { return topic }
        if isNew { return "" }
        return title.isEmpty || title == folderName ? "继续当前对话" : String(title.prefix(14))
    }

    package var destination: String {
        guard isNew else { return displayTopic }
        return displayTopic.isEmpty ? "新对话" : "新对话 · " + displayTopic
    }

    package var displayLabel: String { client.name + " / " + folderName + " / " + destination }
    package var preview: String { lastUserQuestion.isEmpty ? displayLabel : lastUserQuestion }

    func sameTarget(as other: Self) -> Bool {
        client == other.client && conversationId == other.conversationId && folderPath == other.folderPath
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
