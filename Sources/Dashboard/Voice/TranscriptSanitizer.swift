import Foundation
import WorkbenchCore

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
        return SpeechGuard.preserves(source, output) ? output : source
    }

    private static func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x3000...0x303F, 0x3400...0x9FFF, 0x20000...0x323AF: return true
        default: return "，！？：；（）“”‘’".contains(character)
        }
    }
}
