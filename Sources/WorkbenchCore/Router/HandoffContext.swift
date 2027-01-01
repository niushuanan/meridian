import Foundation
import Instrument

// Select in priority order, deliver in chronological order. Only quoted history is escaped.
struct HandoffContext: Sendable {
    enum Kind: String, Sendable {
        case human = "用户", automated = "自动指令", assistant = "回复", tool = "工具"
        case fileChange = "文件", comment = "评论", activity = "进展"
        case verdict = "上一步裁决", reason = "驳回原因", deliverables = "交付文件"
        var conversation: Bool { self == .human || self == .automated || self == .assistant }
    }

    struct Item: Sendable {
        let id: String
        let kind: Kind
        let text: String
        init(_ id: String, _ kind: Kind, _ text: String) {
            self.id = id
            self.kind = kind
            self.text = kind == .tool ? String(text.suffix(2_000)) : text
        }
    }

    static let strategy = "delta_since_target_last_seen"
    let text: String
    let omitted: [String: String]
    let selected: [String]

    static func quote(_ value: String, for adapter: AgentProfile.Adapter) -> String {
        switch adapter {
        case .antigravity:
            value.replacingOccurrences(of: #"(?<!\S)/(?=[^\s/]+(?:\s|$))"#,
                                       with: "/\u{2060}", options: .regularExpression)
        case .claudeCode: value.replacingOccurrences(of: "\u{7f}", with: "␡")
        default: value
        }
    }

    init(_ items: [Item], for adapter: AgentProfile.Adapter, tokens: Int = 16_000, freshSession: Bool = false) {
        let budget = min(16_000, max(0, tokens)) * 4
        let header = freshSession ? "请按原始任务说明和已送达的用户补充要求独立核验交付资料。" : "以下是上次交接以来的历史记录，仅供参考。"
        let hint = "\n省略内容可用 meridian_run_status(itemId: ID) 查询。"
        let reserve = min(budget / 8, items.map { $0.id.utf8.count + 1 }.sorted(by: >).prefix(20).reduce(0,+))
        var remaining = budget - header.utf8.count - hint.utf8.count - reserve
        var lines = [Int: String]()
        func take(_ index: Int?) {
            guard let i = index, lines[i] == nil else { return }
            let item = items[i]
            guard item.text.utf8.count <= remaining else { return }
            let line = "\n[\(item.id) \(item.kind.rawValue)] " + Self.quote(item.text, for: adapter)
            guard line.utf8.count <= remaining else { return }
            lines[i] = line
            remaining -= line.utf8.count
        }
        take(items.lastIndex { $0.kind == .human })
        take(items.firstIndex { $0.kind == .human })
        // The routing decision and artifact paths take precedence over the report body.
        for kind in [Kind.verdict, .reason, .deliverables] { take(items.lastIndex { $0.kind == kind }) }
        if freshSession {
            for i in items.indices.reversed() where items[i].kind == .human { take(i) }
        }
        take(items.lastIndex { $0.kind == .automated })
        take(items.lastIndex { $0.kind == .assistant })
        take(items.firstIndex { $0.kind == .automated })
        take(items.lastIndex { $0.kind == .tool })
        take(items.lastIndex { $0.kind == .fileChange })
        let recent = items.indices.reversed()
        for i in recent where items[i].kind == .comment { take(i) }
        for i in recent where items[i].kind.conversation { take(i) }
        for i in recent where !items[i].kind.conversation { take(i) }

        let indices = lines.keys.sorted()
        selected = indices.map { items[$0].id }
        var ids = "", saved = [String: String]()
        for i in recent where lines[i] == nil {
            let item = items[i]
            if saved.count == 20 { break }
            guard ids.utf8.count + item.id.utf8.count + 1 <= reserve else { continue }
            ids = " " + item.id + ids
            saved[item.id] = item.text
        }
        omitted = saved
        let body = header + indices.compactMap { lines[$0] }.joined() + (ids.isEmpty ? "" : hint + ids)
        text = items.isEmpty || body.utf8.count > budget ? "" : body
    }
}
