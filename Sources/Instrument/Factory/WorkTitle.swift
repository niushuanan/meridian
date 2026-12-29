import Foundation

// A task name can be shortened. The exact conversation title must still open the right thread.
package enum WorkTitle {
    private static let preamble = #"^【(?:派单|云效\s*CI|代码[^】]*硬红线|并发重叠提醒|测试站|当前同?工作区|本机内存|共享资源|协作与交付|合并门禁|补充要求|紧急方向调整)[^】]*】\s*"#
    private static let section = #"^(?:(?:本次)?(?:任务(?:总?目标|说明|主题)?|需求)|需求与产品目标|需求目标|产品目标|背景与目标|问题描述|背景|复审对象|审查对象(?:与产品目标)?)(?:[（(][^）)]*[）)])?(?:\s*[：:]\s*|$)"#
    private static let review = #"(?i)^(?:请你?|帮我|请帮我)?做(?:一轮|一次)?\s*(?:轻量|快速)?\s*(?:(?:独立只读|Fresh-Eyes)\s*)+(?:代码)?复审(?:[（(][^）)]*[）)])?[。.：:，…\s]*"#
    private static let placeholders = ["", "未命名任务", "未命名对话", "新任务", "新对话", "未命名", "Untitled", "New Chat", "New Conversation"]

    package static func preferred(_ title: String, conversationTitle: String = "", previous: String? = nil) -> String {
        let topic = subject(title)
        let first = firstTask(in: topic)
        if topic == title, !topic.isEmpty, first == nil { return title }
        if let previous, !placeholders.contains(previous) { return previous }
        if !topic.isEmpty, first == nil { return topic }

        let name = conversationTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name.count <= 22, subject(name) == name,
           name.range(of: #"(?i)[【】]|(?:MR\s*[#!]?|!)\d+|(?:feat(?:ure)?|fix|hotfix|chore|refactor)/|^会话初始化确认|(?:…|\.\.\.)$"#,
                      options: .regularExpression) == nil {
            return Evidence.redact(name)
        }
        return first ?? "未命名任务"
    }

    private static func subject(_ title: String) -> String {
        if placeholders.contains(title) || (title.hasPrefix("Codex ") && title.range(of: #"^Codex [a-f0-9]{8}$"#, options: .regularExpression) != nil) { return "" }
        guard title.contains("【") || title.contains("\n") ||
                ["#", "**", "请", "帮我", "做", "任务", "本次", "需求", "产品目标", "背景", "问题描述", "复审对象", "审查对象"]
                    .contains(where: title.hasPrefix) else { return title }

        var reviewing = false
        for raw in title.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: #"^#{1,6}\s*"#, with: "", options: .regularExpression)
            while let prefix = line.range(of: preamble, options: .regularExpression) {
                line.removeSubrange(prefix)
                if line.hasPrefix("暂缓 push") || line.hasPrefix("先读源码") { line = "" }
            }
            if let prefix = line.range(of: review, options: .regularExpression) {
                reviewing = true
                line.removeSubrange(prefix)
            }
            if line.hasPrefix("【"), let end = line.firstIndex(of: "】") {
                let head = line[..<end].dropFirst().prefix { !"｜|".contains($0) }.trimmingCharacters(in: .whitespaces)
                let tail = line[line.index(after: end)...].trimmingCharacters(in: .whitespaces)
                let text = head.replacingOccurrences(of: section, with: "", options: .regularExpression)
                line = tail.isEmpty || (text != head && !text.isEmpty) ? text : tail
            }
            line = line.replacingOccurrences(of: section, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            if placeholders.contains(line) || line.range(of: #"^(?:[-=*]{3,}$|[-*]\s|\d+[.)]\s+|\d+、\s*)"#, options: .regularExpression) != nil {
                continue
            }
            let topic = line.replacingOccurrences(of: #"独立只读(?:代码)?复审"#, with: "独立复审", options: .regularExpression)
            return reviewing && !topic.contains("复审") ? topic + "独立复审" : topic
        }
        return ""
    }

    // Only split long chains outside qualifiers. Keep the original text, including (AI+手动) and C++.
    private static func firstTask(in title: String) -> String? {
        guard title.count > 22 else { return nil }
        var depth = 0
        for i in title.indices {
            let ch = title[i]
            if "（(".contains(ch) { depth += 1 }
            if "）)".contains(ch) { depth = max(0, depth - 1) }
            guard depth == 0, "+＋；;｜|".contains(ch) else { continue }
            let left = title[..<i], right = title[title.index(after: i)...]
            let first = left.trimmingCharacters(in: .whitespaces)
            if ch == "+" || ch == "＋" {
                if left.last == ch || right.first == ch || left.last?.isNumber == true || right.first?.isNumber == true { continue }
                if first.count < 4 || right.trimmingCharacters(in: .whitespaces).count < 4 { continue }
            }
            if !first.isEmpty && !right.isEmpty { return first }
        }
        return nil
    }
}
