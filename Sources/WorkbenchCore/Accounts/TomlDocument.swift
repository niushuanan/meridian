import Foundation
import Instrument

// Locate the few fields Meridian owns. Every other byte stays in the source line.
struct TomlDocument {
    struct Row {
        let index: Int, section: String, key: String, value: String
        let span: Range<String.Index>?
    }
    let lines: [String]
    private(set) var rows = [Row]()
    private(set) var headers = [(name: String, index: Int)]()
    var eol: String { lines.first?.hasSuffix("\r") == true ? "\r\n" : "\n" }

    init(_ text: String) throws {
        lines = text.components(separatedBy: "\n")
        var section = "", multiline = "", depth = 0
        for (i, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if multiline.isEmpty && depth == 0 {
                if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
                if trimmed.hasPrefix("[") {
                    let end = trimmed.lastIndex(of: "]")
                    guard let end else { throw Problem("配置分区不完整，已取消切换。") }
                    let header = trimmed[trimmed.index(after: trimmed.startIndex)..<end]
                    section = header.split(separator: ".").map {
                        $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))
                    }.joined(separator: ".")
                    headers.append((section, i))
                    continue
                }
                guard let equal = line.firstIndex(of: "=") else { throw Problem("配置格式不完整，已取消切换。") }
                let key = line[..<equal].trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))
                let rhs = line[line.index(after: equal)...].drop(while: \.isWhitespace)
                var value = "", span: Range<String.Index>?
                if let quote = rhs.first, quote == "\"" || quote == "'", !rhs.hasPrefix(String(repeating: quote, count: 3)) {
                    var escape = false
                    for j in rhs.dropFirst().indices {
                        if escape { escape = false; continue }
                        if quote == "\"" && line[j] == "\\" { escape = true; continue }
                        if line[j] == quote {
                            span = rhs.startIndex..<line.index(after: j)
                            let raw = String(line[span!])
                            value = quote == "'" ? String(raw.dropFirst().dropLast()) :
                                (try? JSONDecoder().decode(String.self, from: Data(raw.utf8))) ?? ""
                            break
                        }
                    }
                }
                rows.append(Row(index: i, section: section, key: key, value: value, span: span))
            }
            var rest = line[...], quote: Character?, escaped = false
            while let c = rest.first {
                if !multiline.isEmpty {
                    guard let end = rest.range(of: multiline) else { break }
                    rest = rest[end.upperBound...]; multiline = ""
                } else if let q = quote {
                    if escaped { escaped = false }
                    else if c == "\\" && q == "\"" { escaped = true }
                    else if c == q { quote = nil }
                    rest = rest.dropFirst()
                } else if c == "#" { break }
                else if rest.hasPrefix("\"\"\"") || rest.hasPrefix("'''") {
                    multiline = String(rest.prefix(3)); rest = rest.dropFirst(3)
                } else {
                    if c == "\"" || c == "'" { quote = c }
                    if c == "[" || c == "{" { depth += 1 }
                    if c == "]" || c == "}" { depth -= 1 }
                    rest = rest.dropFirst()
                }
            }
            guard quote == nil, depth >= 0 else { throw Problem("配置中有未闭合的值，已取消切换。") }
        }
        guard depth == 0, multiline.isEmpty else { throw Problem("配置尚未写完，请稍后再试。") }
    }

    func field(_ key: String, in section: String = "") -> Row? {
        rows.first { $0.section == section && $0.key == key }
    }
    func value(_ key: String, in section: String = "") -> String { field(key, in: section)?.value ?? "" }
    var provider: String { value("model_provider") }
    var route: String { "model_providers." + provider }
    var baseURL: String { value("base_url", in: route) }
}
