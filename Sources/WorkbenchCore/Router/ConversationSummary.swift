import Foundation
import Instrument

struct ConversationSummary: Codable, Equatable, Sendable {
    let originAnchor: String
    let milestones: [String]
    let currentFocus: String
    let keywords: [String]

    enum CodingKeys: String, CodingKey {
        case originAnchor = "origin_anchor", milestones, currentFocus = "current_focus", keywords
    }

    static func updating(_ previous: Self?, with reply: String) throws -> Self {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let data = object(Data(reply[start...end].utf8)) else { throw Problem("没有收到有效的对话摘要。") }
        if data.text("operation") == "NOOP", let previous { return previous }
        let origin = previous?.originAnchor ?? ContextTranscript.excerpt(data.text("origin_anchor"), limit: 40)
        let focus = ContextTranscript.excerpt(data.text("current_focus"), limit: 56)
        guard !origin.isEmpty, !focus.isEmpty, let steps = data["milestones"] as? [String],
              let terms = data["keywords"] as? [String] else { throw Problem("对话摘要不完整，已保留上次进度。") }
        func extending(_ prior: [String], _ additions: [String], width: Int) -> [String] {
            var result = prior
            for raw in additions {
                let item = ContextTranscript.excerpt(raw, limit: width)
                if !item.isEmpty && !item.contains("〔已隐藏〕") && !result.contains(item) { result.append(item) }
            }
            return result
        }
        let milestones = extending(previous?.milestones ?? [], steps, width: 60)
        let keywords = extending(previous?.keywords ?? [], terms, width: 40)
        return Self(originAnchor: origin, milestones: milestones, currentFocus: focus, keywords: keywords)
    }

    // Preserve the original objective and current task even after a long series of short updates.
    var headline: String {
        originAnchor == currentFocus ? originAnchor : originAnchor + " · " + currentFocus
    }

    // Keep the full entity union on disk for search. Only the compact four slots go back to the model.
    var compact: Self {
        var terms = [String]()
        for term in Array(keywords.prefix(1)) + keywords.dropFirst().reversed() {
            if (terms + [term]).joined(separator: " / ").count <= 40 { terms.append(term) }
        }
        let suffix = terms.isEmpty ? "" : " · " + terms.joined(separator: " / ")
        let available = 200 - headline.count - suffix.count - 3
        var chain = Array(milestones.prefix(1))
        for step in milestones.dropFirst().reversed() {
            if chain.count > 1 && (chain + [step]).joined(separator: " → ").count > available { break }
            chain.insert(step, at: 1)
        }
        let width = (available - max(0, chain.count - 1) * 3) / max(1, chain.count)
        return Self(originAnchor: originAnchor, milestones: chain.map { String($0.prefix(max(0, width))) },
                    currentFocus: currentFocus, keywords: terms)
    }

    var rendered: String {
        let slots = compact
        let sections = [headline, slots.milestones.joined(separator: " → "), slots.keywords.joined(separator: " / ")]
        return String(sections.filter { !$0.isEmpty }.joined(separator: " · ").prefix(200))
    }
}

struct SummaryCursor: Codable, Equatable, Sendable {
    var ordinal: Int64 = -1
    var offset: Int64 = 0
    var stamp: FileStamp?
    var pending = false
}

struct SummaryRecord: Codable, Equatable, Sendable {
    let client: WorkClient
    let conversationId: String
    let path, alias, title: String
    let summary: ConversationSummary?
    let updatedMS: Int64
    let cursor: SummaryCursor

    var key: String { client.rawValue + ":" + conversationId }

    init(_ target: RouterCandidate, alias: String, summary: ConversationSummary?, cursor: SummaryCursor) {
        client = target.client
        conversationId = target.conversationId
        path = target.folderPath
        self.alias = alias
        title = target.title
        self.summary = summary
        updatedMS = target.updatedMS
        self.cursor = cursor
    }
}
