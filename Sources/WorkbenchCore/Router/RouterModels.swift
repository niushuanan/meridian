import Foundation
import Instrument

package struct RouterCandidate: Equatable, Sendable {
    package let client: WorkClient
    package let folderPath, projectId, conversationId, lastUserQuestion: String
    package internal(set) var meridianTaskId: String
    package let updatedAt: Date
    package let title: String
    package internal(set) var alias = ""
    var summary: ConversationSummary?

    var key: String { client.rawValue + ":" + (isNew ? folderPath : conversationId) }
    var updatedMS: Int64 { Int64((updatedAt.timeIntervalSince1970 * 1000).rounded()) }
    package var summaryText: String {
        if let summary { return summary.headline }
        return title.isEmpty || isNew ? lastUserQuestion : title
    }
    package var fullSummary: String { summary?.rendered ?? summaryText }

    package init(client: WorkClient, folderPath: String, projectId: String = "", conversationId: String = "",
                 lastUserQuestion: String = "", meridianTaskId: String = "", updatedAt: Date = .distantPast,
                 title: String = "", alias: String = "") {
        self.client = client
        self.folderPath = folderPath
        self.projectId = projectId
        self.conversationId = conversationId
        self.lastUserQuestion = lastUserQuestion
        self.meridianTaskId = meridianTaskId
        self.updatedAt = updatedAt
        self.title = title
        self.alias = alias
    }

    package var folderName: String { (folderPath as NSString).lastPathComponent }
    package var isNew: Bool { conversationId.isEmpty }
    package var action: String { isNew ? "new" : "send" }
    package var displayLabel: String {
        let prefix = client.name + " / " + folderName
        return isNew ? prefix + " / 新对话" : prefix + " - " + summaryText.prefix(64)
    }

    // Only a local record supplies the actual path and binding used for delivery.
    func record(profile: URL) -> [String: String] {
        let path = folderPath.hasPrefix(profile.path + "/") ? "~" + folderPath.dropFirst(profile.path.count) : folderPath
        var row = ["client": client.rawValue, "action": action, "projectId": projectId,
                   "folderPath": Evidence.redact(String(path)), "folderName": Evidence.redact(folderName)]
        if !alias.isEmpty { row["alias"] = Evidence.redact(alias) }
        if !title.isEmpty { row["title"] = title }
        if !isNew {
            row["conversationId"] = conversationId
            row["summary"] = fullSummary
            row["updatedAt"] = updatedAt.formatted(.iso8601)
            if !meridianTaskId.isEmpty { row["meridianTaskId"] = meridianTaskId }
        }
        return row
    }
}
