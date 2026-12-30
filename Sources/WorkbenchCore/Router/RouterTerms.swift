import Foundation
import Instrument
import NaturalLanguage

enum RouterTerms {
    static func words(_ text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var result = [String]()
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let token = String(text[range])
            if token.contains(where: { $0.isLetter || $0.isNumber }) { result.append(token) }
            return true
        }
        return result
    }

    // A Han phrase may consist entirely of one- or two-character words. Keep the contiguous phrase for trigrams.
    static func substrings(_ text: String, words: [String]) -> [String] {
        var parts = words.filter { $0.count >= 3 }
        for run in text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" && $0 != "_" })
            where run.count >= 3 && run.count <= 64 {
            let part = run.lowercased()
            if !parts.contains(part) { parts.append(part) }
            if parts.count >= 96 { break }
        }
        return parts
    }

    static func split(_ text: String) -> [String] {
        var result = [String]()
        func include(_ part: String) {
            let token = part.lowercased()
            if !token.isEmpty && !result.contains(token) { result.append(token) }
        }
        for token in words(text) {
            include(token)
            if token.contains(where: { $0.isASCII && $0.isLetter }) {
                let separated = token.replacingOccurrences(of: #"([a-z0-9])([A-Z])|([A-Z])([A-Z][a-z])"#,
                    with: "$1$3 $2$4", options: .regularExpression)
                for fragment in separated.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
                    include(String(fragment))
                }
            }
            if result.count >= 96 { break }
        }
        return result
    }
}
