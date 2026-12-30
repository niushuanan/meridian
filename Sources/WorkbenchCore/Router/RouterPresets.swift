import Foundation
import Instrument

package typealias RouterPreset = RoutingConfig.Preset

extension RouterPreset {
    package func matches(_ candidate: RouterCandidate?) -> Bool {
        if folderMatch.isEmpty { return true }
        guard let candidate else { return false }
        let path = (candidate.folderPath as NSString).standardizingPath.lowercased()
        return folderMatch.contains { raw in
            let token = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !token.isEmpty && (path.hasSuffix("/" + token) || path == token)
        }
    }
}

package struct RouterPresetStore: Sendable {
    package let file: URL?
    private static let relative = "Router/presets.json"

    package init(root: URL?) {
        file = root?.appending(path: Self.relative)
    }

    // The packaged v8 presets are for migration and previews only.
    package func load() throws -> [RouterPreset] {
        if let file {
            let root = file.deletingLastPathComponent().deletingLastPathComponent()
            if let config = try ConfigFile(root: root).read() { return config.routing.presets }
            return file.exists ? try file.decode([RouterPreset].self) : []
        }
        return try JSONDecoder().decode([RouterPreset].self, from: packagedData(Self.relative))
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
