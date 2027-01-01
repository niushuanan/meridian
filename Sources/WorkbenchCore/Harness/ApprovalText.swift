import Foundation

package struct ApprovalText: Sendable {
    package let preview, full, warning: String
    package var clipped: Bool { preview != full }

    package init(_ raw: String, multiline: Bool = false) {
        var codes = [String]()
        func visible(_ text: Substring) -> String {
            var result = ""
            for scalar in text.unicodeScalars {
                switch scalar.value {
                case 10 where multiline: result += "\n"
                case 0...31, 0x7f...0x9f, 0xad, 0x61c, 0x180e, 0x200b...0x200f, 0x2028...0x202e,
                     0x2060...0x206f, 0xfeff:
                    let code = String(format: "U+%04X", scalar.value)
                    if !codes.contains(code) { codes.append(code) }
                    result += "⟦\(code)⟧"
                    if scalar.value == 10 { result += "\n" }
                default: result.unicodeScalars.append(scalar)
                }
            }
            return result
        }
        full = visible(raw[...])
        warning = codes.isEmpty ? "" : codes.joined(separator: "、") + " 隐藏字符"
        guard raw.count > 92 else { preview = full; return }
        let head = raw.prefix(36)
        let end = raw.suffix(54)
        // Keep the first switch/path in the tail intact when the cut crosses a word.
        let middle = raw[head.endIndex..<end.startIndex].suffix(20)
        let start = middle.lastIndex(where: \.isWhitespace).map { raw.index(after: $0) } ?? end.startIndex
        preview = visible(head) + " … " + visible(raw[start...])
    }
}
