import Foundation
import Instrument

package struct RouterCandidate: Equatable, Sendable {
    package let client: WorkClient
    package let folderPath, projectId, conversationId: String
    package internal(set) var lastUserQuestion, meridianTaskId: String
    package let updatedAt: Date
    package let title: String
    package var topic: String
    package internal(set) var alias: String
    var summary: ConversationSummary?

    package var key: String { client.rawValue + ":" + (isNew ? folderPath : conversationId) }
    var updatedMS: Int64 { Int64((updatedAt.timeIntervalSince1970 * 1000).rounded()) }
    package var summaryText: String {
        if let summary { return summary.headline }
        return title.isEmpty || isNew ? lastUserQuestion : title
    }
    package var fullSummary: String { summary?.rendered ?? summaryText }

    package init(client: WorkClient, folderPath: String, projectId: String = "", conversationId: String = "",
                 lastUserQuestion: String = "", meridianTaskId: String = "", updatedAt: Date = .distantPast,
                 title: String = "", alias: String = "", topic: String = "") {
        self.client = client
        self.folderPath = folderPath.hasPrefix("/") ? (folderPath as NSString).standardizingPath : folderPath
        self.projectId = projectId
        self.conversationId = conversationId
        self.lastUserQuestion = lastUserQuestion
        self.meridianTaskId = meridianTaskId
        self.updatedAt = updatedAt
        self.title = title
        self.alias = alias
        self.topic = topic
    }

    package var folderName: String { (folderPath as NSString).lastPathComponent }
    package var isNew: Bool { conversationId.isEmpty }
    package var action: String { isNew ? "new" : "send" }
    package var displayTopic: String {
        if !topic.isEmpty { return topic }
        if isNew { return "" }
        if let summary { return String(summary.headline.prefix(14)) }
        return title.isEmpty || title == folderName ? "继续当前对话" : String(title.prefix(14))
    }

    package var destination: String {
        guard isNew else { return displayTopic }
        return displayTopic.isEmpty ? "新对话" : "新对话 · " + displayTopic
    }

    package var displayLabel: String { client.name + " / " + folderName + " / " + destination }
    package var preview: String {
        let detail = isNew || fullSummary.isEmpty ? displayLabel : fullSummary
        return lastUserQuestion.isEmpty || lastUserQuestion == detail ? detail : detail + "\n" + lastUserQuestion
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
