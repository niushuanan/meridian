import Foundation
import Instrument

struct TomlPatcher {
    static let provider = "meridian_relay"
    static let section = "model_providers." + provider
    static let keys = ["model", "model_reasoning_effort", "model_provider", "openai_base_url"]

    struct Snapshot: Codable {
        struct Entry: Codable {
            let key: String, index: Int, line: String
        }
        let fields: [Entry]
        let hadNewline: Bool
        let existed: Bool
    }
    let document: TomlDocument
    let original: Data?

    init(_ data: Data?) throws {
        original = data
        guard let text = String(data: data ?? Data(), encoding: .utf8) else {
            throw Problem("配置不是可读取的 UTF-8 文本，已取消切换。")
        }
        document = try TomlDocument(text)
        for key in Self.keys {
            let matches = document.rows.filter { $0.section.isEmpty && $0.key == key }
            guard matches.count <= 1, matches.allSatisfy({ $0.span != nil }) else {
                throw Problem("路由字段有重复或不受支持的写法，已保留配置。")
            }
        }
    }

    var snapshot: Snapshot {
        let fields = document.rows.compactMap { row -> Snapshot.Entry? in
            guard row.section.isEmpty, Self.keys.contains(row.key) else { return nil }
            return .init(key: row.key, index: row.index, line: document.lines[row.index])
        }
        return Snapshot(fields: fields, hadNewline: original?.last == 10, existed: original != nil)
    }

    private func removingTable() -> [String?] {
        var lines = document.lines.map(Optional.some)
        for (index, header) in document.headers.enumerated() where header.name == Self.section {
            let end = document.headers.dropFirst(index + 1).first?.index ?? lines.count
            for i in header.index..<end {
                if document.lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("#") { continue }
                lines[i] = nil
            }
        }
        return lines
    }

    static func quote(_ text: String) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return String(decoding: try encoder.encode(text), as: UTF8.self)
    }

    func entering(_ route: RelayRoute, official: Bool) throws -> Data {
        let doc = document, newline = doc.eol
        var lines = removingTable(), additions = [String]()
        func write(_ key: String, _ value: String) throws {
            let literal = try Self.quote(value)
            if let row = doc.field(key), let span = row.span {
                var line = doc.lines[row.index]
                line.replaceSubrange(span, with: literal)
                lines[row.index] = line
            } else { additions.append(key + " = " + literal) }
        }
        try write("model_provider", Self.provider)
        if !route.card.model.isEmpty && !route.card.models.contains(doc.value("model")) {
            try write("model", route.card.model)
        }
        if let conflict = doc.field("openai_base_url"), let span = conflict.span {
            let suffix = String(doc.lines[conflict.index][span.upperBound...])
            lines[conflict.index] = suffix.contains("#") ? suffix : nil
        }
        let standalone = additions.map { $0 + newline }.joined()
        var text = standalone + lines.compactMap { $0 }.joined(separator: "\n")
        if !text.isEmpty && text.utf8.last != 10 { text += newline }
        let fields = [
            "[\(Self.section)]",
            "name = " + (try Self.quote(route.card.name)),
            "base_url = " + (try Self.quote(route.base)),
            "wire_api = \"responses\"",
            "experimental_bearer_token = " + (try Self.quote(route.token)),
            "requires_openai_auth = \(official && !route.token.isEmpty)"
        ]
        text += fields.joined(separator: newline) + newline
        let checked = try TomlDocument(text)
        guard checked.provider == Self.provider, checked.baseURL == route.base,
              checked.value("experimental_bearer_token", in: Self.section) == route.token else {
            throw Problem("中转配置校验未通过，已保留原配置。")
        }
        return Data(text.utf8)
    }

    func restoring(_ saved: Snapshot?) throws -> Data? {
        var lines = removingTable(), missing = [Snapshot.Entry]()
        for key in Self.keys {
            let entry = saved?.fields.first { $0.key == key }
            if let row = document.field(key) {
                if key == "model_provider" || saved != nil { lines[row.index] = entry?.line }
            } else if let entry { missing.append(entry) }
        }
        var result = lines.compactMap { $0 }
        for entry in missing.sorted(by: { $0.index < $1.index }) {
            let header = result.firstIndex { $0.trimmingCharacters(in: .whitespaces).hasPrefix("[") } ?? result.count
            let index = min(header, entry.index)
            if index < result.count, result[index].trimmingCharacters(in: .whitespaces).hasPrefix("#"),
               entry.line.hasSuffix(result[index]) {
                result[index] = entry.line
            } else { result.insert(entry.line, at: index) }
        }
        // The separator before our final table belongs to the preceding line, even if it was empty.
        if let last = lines.last, last == nil { result.append("") }
        var text = result.joined(separator: "\n")
        if saved?.hadNewline == false && text.utf8.last == 10 { text.removeLast() }
        let checked = try TomlDocument(text)
        guard checked.provider != Self.provider, !checked.headers.contains(where: { $0.name == Self.section }) else {
            throw Problem("无法安全移除中转配置，请检查备份。")
        }
        return saved?.existed == false && text.isEmpty ? nil : Data(text.utf8)
    }
}
