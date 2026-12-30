import Foundation

enum TranscriptSanitizer {
    static func clean(_ source: String) -> String {
        let simplified = source.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? source
        var output = ""
        var space = false
        for character in simplified {
            if character.isWhitespace {
                space = true
                continue
            }
            if space, let previous = output.last, !(isCJK(previous) && isCJK(character)),
               !"，。！？：；、）”’".contains(character), !"（“‘".contains(previous) {
                output.append(" ")
            }
            output.append(character)
            space = false
        }
        let phrase = output.filter { !$0.isWhitespace && !$0.isPunctuation }
        if phrase.isEmpty || ["啊", "嗯", "呃", "感谢观看", "谢谢观看", "字幕由Amaraorg社区提供"].contains(phrase) {
            return ""
        }
        return output
    }

    private static func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x3000...0x303F, 0x3400...0x9FFF, 0x20000...0x323AF: return true
        default: return "，！？：；（）“”‘’".contains(character)
        }
    }

    static func mixed(_ text: String) -> Bool {
        var alternations = 0
        var last: Bool?
        for ch in text where ch.isLetter {
            let cjk = isCJK(ch)
            if let last, last != cjk { alternations += 1 }
            if alternations >= 4 { return true }
            last = cjk
        }
        return false
    }
}

struct VoiceTranscript {
    private(set) var text = ""
    private var confidence = 0.0
    var failed = false
    var needsAudio: Bool {
        failed || text.isEmpty || confidence < 0.65 || TranscriptSanitizer.mixed(text)
    }

    @discardableResult
    mutating func accept(_ raw: String, confidence: Double, final: Bool) -> Bool {
        let next = TranscriptSanitizer.clean(raw)
        guard !next.isEmpty else {
            if final { failed = true }
            return false
        }
        guard final || next.count * 2 >= text.count else { return false }
        self.confidence = confidence
        guard text != next else { return false }
        text = next
        return true
    }
}
