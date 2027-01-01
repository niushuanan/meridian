import Foundation

// The vocabularies on a snapshot are already restricted to the enabled routing scope.
package enum SpeechGuard {
    private static let literal = [
        #"```[\s\S]*?(?:```|$)|`[^`\n]*(?:`|$)"#,
        #""(?:\\.|[^"\\\n])*"|(?<![a-zA-Z])'(?:\\.|[^'\\\n])*'|“[^”\n]*”|‘[^’\n]*’"#,
        #"(?:https?://|[\w.+-]+@)[^\s，。！？、]+"#,
        #"(?:~|\.{1,2}|[\w.-]+)?(?:[/\\](?:[\w.@%+~-]|\\ )+)+(?<!\.)"#,
        #"[a-zA-Z_][a-zA-Z0-9_-]*(?:\.[a-zA-Z0-9_-]+)+"#,
        #"(?<![a-zA-Z0-9_-])--?[a-zA-Z][a-zA-Z0-9_-]*(?:=[^\s，。！？、,]+)?"#
    ].joined(separator: "|")
    private static let chineseNumber = #"[零〇一二两三四五六七八九十百千万亿]+"#
    private static let protected = try! NSRegularExpression(pattern: [
        literal,
        #"禁止|严禁|禁用|拒绝|不要|不能|不得|不许|不准|不再|没有|别|勿|不|没|无|莫|未"#,
        #"第\s*"# + chineseNumber,
        chineseNumber + #"(?=\s*(?:小时|[个台条次项批组步轮份件套张段行页章版名位人天年月周日时分秒点]))"#,
        #"(?i)(?<![a-z])(?:[a-z]+n['’]t|cannot|no|not|never|none|nothing|nobody|neither|nor|without|uh-uh)(?![a-z])"#,
        #"[+-]?\d+(?:[.,:]\d+)*%?"#
    ].joined(separator: "|"))

    private static func markers(_ source: String) -> [String] {
        protected.matches(in: source, range: NSRange(source.startIndex..., in: source)).compactMap {
            Range($0.range, in: source).map { String(source[$0]) }
        }
    }

    // Preserve order and multiplicity. A second "不要" can govern a different action.
    package static func preserves(_ source: String, _ result: String) -> Bool {
        source.isEmpty || source == result || markers(source) == markers(result)
    }

    package static func clean(_ source: String, snapshot: ContextSnapshot, polished: String? = nil) -> String {
        let text = polished ?? source
        guard !text.isEmpty, preserves(source, text) else { return source }
        let terms = snapshot.contextualStrings + snapshot.agents.map(\.name)
        let corrected = replace(in: text, terms: terms).trimmingCharacters(in: .whitespacesAndNewlines)
        return preserves(text, corrected) ? corrected : (source.isEmpty ? text : source)
    }

    private static func replace(in text: String, terms: [String]) -> String {
        // Chinese can sit directly next to Latin names. Don't match inside an identifier, path or flag.
        let edge = #"[a-z0-9_@/\\-]"#
        let filler = #"(?<![\p{L}\p{N}_@/\\.(\[{=:$-])(?:uh+|uhm|um+(?:-um+)*|hmm+|嗯+|呃+)(?![\p{L}\p{N}_@/\\.-]|\s*[:=(\[\]})+*/;])[，,、]?[ \t]*"#
        var spelling = [String: String]()
        for term in terms {
            guard term.first != "-", term.first != "_" else { continue }
            let key = term.lowercased().filter { !$0.isWhitespace && $0 != "-" && $0 != "_" }
            guard key.count > 1, spelling[key] == nil, key.allSatisfy({ $0.isLetter || $0.isNumber }) else { continue }
            spelling[key] = term
        }
        var patterns = ["(" + literal + ")", "(" + filler + ")"]
        if !spelling.isEmpty {
            let names = spelling.keys.sorted { $0.count > $1.count }.map {
                $0.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: #"[ \t]*"#)
            }
            patterns.append("(?<!" + edge + ")(?:" + names.joined(separator: "|") + ")(?!" + edge + ")")
        }
        let matcher = try! NSRegularExpression(pattern: patterns.joined(separator: "|"), options: .caseInsensitive)
        var result = ""
        var cursor = text.startIndex
        for hit in matcher.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(hit.range, in: text) else { continue }
            result += text[cursor..<range.lowerBound]
            let part = String(text[range])
            if hit.range(at: 1).location != NSNotFound {
                result += part
            } else if hit.range(at: 2).location == NSNotFound {
                result += spelling[part.lowercased().filter { !$0.isWhitespace }] ?? part
            }
            cursor = range.upperBound
        }
        return result + text[cursor...]
    }
}
