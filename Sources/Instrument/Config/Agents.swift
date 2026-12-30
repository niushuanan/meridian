import Foundation

package struct RuntimeProvider: Codable, Equatable, Sendable, Identifiable {
    package enum Driver: String, Codable, Sendable { case acp, cli, api }
    package var id, name: String
    package var driver: Driver
    package var command: [String]
    package var endpoint, model, effort, apiKeyEnv, credentialRef: String

    package init(id: String, name: String, driver: Driver, command: [String] = [], endpoint: String = "",
                 model: String = "", effort: String = "", apiKeyEnv: String = "", credentialRef: String = "") {
        self.id = id
        self.name = name
        self.driver = driver
        self.command = command
        self.endpoint = endpoint
        self.model = model
        self.effort = effort
        self.apiKeyEnv = apiKeyEnv
        self.credentialRef = credentialRef
    }
}

package enum RuntimePurpose: String, Sendable { case interactive, route, polish, summarize }

package struct RuntimeBindings: Codable, Equatable, Sendable {
    package var interactive, route, polish, summarize: String?
    package init() {}
    package subscript(_ purpose: RuntimePurpose) -> String? {
        switch purpose {
        case .interactive: interactive
        case .route: route
        case .polish: polish
        case .summarize: summarize
        }
    }
}

package struct RuntimeConfig: Codable, Equatable, Sendable {
    package var defaultProvider = ""
    package var providers = [RuntimeProvider]()
    package var bindings = RuntimeBindings()
    package init() {}
    package func provider(for purpose: RuntimePurpose) -> RuntimeProvider? {
        let binding = bindings[purpose] ?? ""
        return providers.first { $0.id == (binding.isEmpty ? defaultProvider : binding) }
    }
}

package struct AgentProfile: Codable, Equatable, Sendable, Identifiable {
    package enum Adapter: String, Codable, Sendable { case antigravity, codex, claudeCode, openCode, dsh, cli, custom }
    package var id, name, logoKey, role: String
    package var enabled: Bool
    package var adapter: Adapter
    package var skillDir: String
    package var launchCommand, dispatchCommand: [String]
    package var client: WorkClient { WorkClient(rawValue: id) }
    package var usesDesktopBridge: Bool { adapter == .antigravity && dispatchCommand.isEmpty }
    package var canDispatch: Bool { adapter == .antigravity || adapter == .codex || !dispatchCommand.isEmpty }
    package init(id: String, name: String, logoKey: String = "", role: String = "", enabled: Bool = true,
                 adapter: Adapter = .custom, skillDir: String = "", launchCommand: [String] = [], dispatchCommand: [String] = []) {
        self.id = id
        self.name = name
        self.logoKey = logoKey
        self.role = role
        self.enabled = enabled
        self.adapter = adapter
        self.skillDir = skillDir
        self.launchCommand = launchCommand
        self.dispatchCommand = dispatchCommand
    }
}

package struct CollaborationConfig: Codable, Equatable, Sendable {
    package enum Mode: String, Codable, Sendable { case free, loop }
    package var mode = Mode.free
    package var defaultLoopID = ""
    package var loops = [CollabLoop]()
    package init() {}
}

package struct CollabLoop: Codable, Equatable, Sendable, Identifiable {
    package var id, name: String
    package var steps: [CollabStep]
    package init(id: String, name: String, steps: [CollabStep] = []) {
        self.id = id
        self.name = name
        self.steps = steps
    }
}

package struct CollabStep: Codable, Equatable, Sendable, Identifiable {
    package var id, agentID, stageID, action: String
    package var freshSession: Bool
    package var onRejectStepID: String?
    package var maxReworks: Int
    package init(id: String, agentID: String, stageID: String, action: String, freshSession: Bool = false,
                 onRejectStepID: String? = nil, maxReworks: Int = 0) {
        self.id = id
        self.agentID = agentID
        self.stageID = stageID
        self.action = action
        self.freshSession = freshSession
        self.onRejectStepID = onRejectStepID
        self.maxReworks = maxReworks
    }
}
