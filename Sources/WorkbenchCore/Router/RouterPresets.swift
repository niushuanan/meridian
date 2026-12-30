import Foundation
import Instrument

package struct RouterPreset: Decodable, Equatable, Sendable, Identifiable {
    package let id: String
    package let name: String
    package let icon: String
    package let summary: String
    package let routingHint: String
    package let folderMatch: [String]
    package let preferredClient: String?
    package let suffix: String
    package let codexSpeedTier: String?
    package let codexPersistent: Bool

    package var speedLabel: String? {
        let fast = codexSpeedTier == "fast" || codexSpeedTier == "priority"
        if fast && codexPersistent { return "Fast + Persistent" }
        if fast { return "Fast" }
        return codexPersistent ? "Persistent" : nil
    }

    package var scopeLabel: String {
        folderMatch.isEmpty ? "全部目录" : "仅 " + folderMatch.joined(separator: " / ")
    }

    package func matches(_ candidate: RouterCandidate?) -> Bool {
        if folderMatch.isEmpty { return true }
        guard let candidate else { return false }
        let path = (candidate.folderPath as NSString).standardizingPath.lowercased()
        return folderMatch.contains { raw in
            let token = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !token.isEmpty && (path.hasSuffix("/" + token) || path == token)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, icon, summary, routingHint, folderMatch, preferredClient, suffix, codexSpeedTier, codexPersistent
    }

    package init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? "workflow"
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        routingHint = try c.decodeIfPresent(String.self, forKey: .routingHint) ?? ""
        folderMatch = try c.decodeIfPresent([String].self, forKey: .folderMatch) ?? []
        preferredClient = try c.decodeIfPresent(String.self, forKey: .preferredClient)
        suffix = try c.decode(String.self, forKey: .suffix)
        codexSpeedTier = try c.decodeIfPresent(String.self, forKey: .codexSpeedTier)
        codexPersistent = try c.decodeIfPresent(Bool.self, forKey: .codexPersistent) ?? false
    }
}

package struct RouterPresetStore: Sendable {
    package let file: URL?
    private static let relative = "Router/presets.json"

    package init(root: URL?) {
        file = root?.appending(path: Self.relative)
    }

    // Previews read the seed directly. An empty or invalid user file never restores a workflow.
    package func load() throws -> [RouterPreset] {
        let data: Data
        if let file {
            if !file.exists {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                    withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try packagedData(Self.relative).write(to: file, options: .withoutOverwriting)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            }
            data = try Data(contentsOf: file)
        } else {
            data = try packagedData(Self.relative)
        }
        let presets = try JSONDecoder().decode([RouterPreset].self, from: data)
        for (index, item) in presets.enumerated() {
            guard !item.id.isEmpty, !item.name.isEmpty, !presets[..<index].contains(where: { $0.id == item.id })
            else { throw Problem("请检查预设名称和编号，每个编号只能用一次。") }
        }
        return presets
    }

    package static func compose(prompt: String, preset: RouterPreset?) -> String {
        let base = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let suffix = preset?.suffix.trimmingCharacters(in: .whitespacesAndNewlines), !suffix.isEmpty else {
            return base
        }
        if base.isEmpty { return suffix }
        if base.hasSuffix(suffix) { return base }
        return base + "\n\n" + suffix
    }

    package static func modelInput(_ presets: [RouterPreset]) -> String {
        let rows: [[String: Any]] = presets.map { item in
            var row: [String: Any] = ["id": item.id, "name": item.name, "hint": item.routingHint.isEmpty ? item.summary : item.routingHint]
            if !item.folderMatch.isEmpty { row["folders"] = item.folderMatch }
            if let client = item.preferredClient, !client.isEmpty { row["client"] = client }
            if item.speedLabel != nil { row["codexTurbo"] = true }
            return row
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys]) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }
}
