import Foundation

package enum CIAdapter: String, Codable, Sendable, CaseIterable {
    case auto, github, codeup, gitlab, none

    package var label: String {
        switch self {
        case .auto: "自动识别"
        case .github: "GitHub Actions"
        case .codeup: "云效 Codeup"
        case .gitlab: "GitLab CI"
        case .none: "关闭"
        }
    }
}

package struct WorkspaceEntry: Codable, Equatable, Sendable, Identifiable {
    package var id, path, name, projectID: String
    package var enabled: Bool
    package var agentAliases: [String: String]
    package var trackEfficiency = true
    package var ciAdapter = CIAdapter.auto
    package var organizationId = ""
    package var repositoryPath = ""
    package var keychainService = ""

    package func applies(to agentID: String) -> Bool { agentAliases.isEmpty || agentAliases[agentID] != nil }

    package init(id: String, path: String, name: String = "", projectID: String = "",
                 enabled: Bool = true, agentAliases: [String: String] = [:]) {
        self.id = id
        self.path = path
        self.name = name
        self.projectID = projectID
        self.enabled = enabled
        self.agentAliases = agentAliases
    }

    package init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        path = try values.decode(String.self, forKey: .path)
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? ""
        projectID = try values.decodeIfPresent(String.self, forKey: .projectID) ?? ""
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        agentAliases = try values.decodeIfPresent([String: String].self, forKey: .agentAliases) ?? [:]
        trackEfficiency = try values.decodeIfPresent(Bool.self, forKey: .trackEfficiency) ?? true
        ciAdapter = try values.decodeIfPresent(CIAdapter.self, forKey: .ciAdapter) ?? .auto
        organizationId = try values.decodeIfPresent(String.self, forKey: .organizationId) ?? ""
        repositoryPath = try values.decodeIfPresent(String.self, forKey: .repositoryPath) ?? ""
        keychainService = try values.decodeIfPresent(String.self, forKey: .keychainService) ?? ""
    }
}
