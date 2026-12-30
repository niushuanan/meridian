import Foundation

package struct WorkbenchConfig: Codable, Equatable, Sendable {
    package var version = 1
    package var runtime = RuntimeConfig()
    package var agents = [AgentProfile]()
    package var collaboration = CollaborationConfig()
    package var workflow = WorkflowConfig()
    package var projects = [ProjectRule]()
    package var workspaces = [WorkspaceEntry]()
    package var monitor = MonitorConfig()
    package var routing = RoutingConfig()
    package var usage = UsageConfig()
    package var sidebar = ["agent", "token", "accounts", "board", "pipeline", "memory"]
    package var home = "pipeline"
    package var agentDisplayName: String?
    package var onboardingDismissed = false

    package init() {}

    package func agent(_ id: String) -> AgentProfile? { agents.first { $0.id == id } }
    package var routeAgents: [AgentProfile] { agents.filter { $0.enabled && $0.canDispatch } }
    package var hasRouterContent: Bool {
        routeAgents.contains { agent in
            routing.contextSources.contains(agent.id) || workspaces.contains { $0.enabled && $0.applies(to: agent.id) }
        }
    }
    package var dispatchAgent: AgentProfile? {
        let id = monitor.dispatchAgentID.isEmpty ? routing.defaultAgentID : monitor.dispatchAgentID
        return id.isEmpty ? routeAgents.first : routeAgents.first { $0.id == id }
    }
}

package struct ProjectRule: Codable, Equatable, Sendable, Identifiable {
    package var id, name: String
    package var aliases: [String]
    package init(id: String, name: String, aliases: [String] = []) {
        self.id = id
        self.name = name
        self.aliases = aliases
    }
}

package struct WorkspaceEntry: Codable, Equatable, Sendable, Identifiable {
    package var id, path, name, projectID: String
    package var enabled: Bool
    package var agentAliases: [String: String]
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
}

package struct RoutingConfig: Codable, Equatable, Sendable {
    package var defaultAgentID = ""
    package var presets = [Preset]()
    package var contextSources = [String]()
    package init() {}
}

package struct UsageConfig: Codable, Equatable, Sendable {
    package var sources = [String]()
    package static func available(in profile: URL) -> [String] {
        var found = [String]()
        if codexFolders.contains(where: { profile.appending(path: $0).exists }) { found.append("codex") }
        if profile.appending(path: conversations).exists { found.append("antigravity-extension") }
        if profile.appending(path: ".dsh/token-overview").exists ||
            profile.appending(path: ".codex/tokscale-token-report/locked-history.json").exists { found.append("dsh") }
        return found
    }
    static let codexFolders = [".codex/sessions", ".codex/archived_sessions"]
    static let conversations = ".gemini/antigravity/conversations"
    package init() {}
}

package struct MonitorConfig: Codable, Equatable, Sendable {
    package var enabled = false
    package var defaultWorkspace = ""
    package var dispatchAgentID = ""
    package var defaultLoopID = ""
    package var timeZone = TimeZone.current.identifier
    package var targets = [MonitorTarget]()
    package var schedule: MonitorScheduleConfig?
    package var zone: TimeZone { TimeZone(identifier: timeZone) ?? .current }
    package var environments: [String] { enabled ? targets.filter(\.enabled).map(\.name) : [] }
    package init() {}
}

package struct MonitorTarget: Codable, Equatable, Sendable, Identifiable {
    package var id, name, source: String
    package var enabled: Bool
    package init(id: String, name: String, source: String = "", enabled: Bool = true) {
        self.id = id
        self.name = name
        self.source = source
        self.enabled = enabled
    }
}

package struct MonitorScheduleConfig: Codable, Equatable, Sendable {
    package var hour, minute: Int
    package var timeZone: String
    package init(hour: Int, minute: Int, timeZone: String) {
        self.hour = hour
        self.minute = minute
        self.timeZone = timeZone
    }
}
