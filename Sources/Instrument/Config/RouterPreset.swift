import Foundation

extension RoutingConfig {
    package struct Preset: Codable, Equatable, Sendable, Identifiable {
        package var id: String
        package var name: String
        package var icon: String
        package var summary: String
        package var routingHint: String
        package var folderMatch: [String]
        package var preferredClient: String?
        package var suffix: String
        package var codexSpeedTier: String?
        package var codexPersistent: Bool

        package var speedLabel: String? {
            let fast = codexSpeedTier == "fast" || codexSpeedTier == "priority"
            if fast && codexPersistent { return "Fast + Persistent" }
            if fast { return "Fast" }
            return codexPersistent ? "Persistent" : nil
        }

        package var scopeLabel: String {
            folderMatch.isEmpty ? "全部目录" : "仅 " + folderMatch.joined(separator: " / ")
        }

        package init(id: String, name: String, suffix: String) {
            self.id = id
            self.name = name
            self.suffix = suffix
            icon = "workflow"
            summary = ""
            routingHint = ""
            folderMatch = []
            codexPersistent = false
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
}
