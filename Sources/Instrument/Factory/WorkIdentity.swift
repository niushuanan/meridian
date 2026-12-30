import Foundation

package struct WorkClient: RawRepresentable, Codable, Equatable, Sendable {
    package let rawValue: String
    package init(rawValue: String) { self.rawValue = rawValue }
    package static let antigravity = Self(rawValue: "antigravity")
    package static let codex = Self(rawValue: "codex")
    package static let claudeCode = Self(rawValue: "claude-code")
    package static let openCode = Self(rawValue: "opencode")
    package static let dsh = Self(rawValue: "dsh")

    package static var allCases: [Self] { WorkbenchConfig.current.agents.filter(\.enabled).map(\.client) }
    package var profile: AgentProfile? { WorkbenchConfig.current.agent(rawValue) }
    package var name: String {
        if let profile { return profile.name }
        return Self.builtins.first { $0.id == rawValue }?.name ?? rawValue
    }

    package static let builtins: [AgentProfile] = [
        .init(id: "antigravity", name: "Antigravity", logoKey: "antigravity", adapter: .antigravity, skillDir: "~/.gemini/config/skills"),
        .init(id: "codex", name: "Codex", logoKey: "codex", adapter: .codex, skillDir: "~/.codex/skills"),
        .init(id: "claude-code", name: "Claude Code", logoKey: "claude-code", adapter: .claudeCode, skillDir: "~/.claude/skills"),
        .init(id: "dsh", name: "DeepSeek Harness", logoKey: "dsh", adapter: .dsh, skillDir: "~/.dsh/skills"),
        .init(id: "opencode", name: "OpenCode", logoKey: "opencode", adapter: .openCode, skillDir: "~/.config/opencode/skills")
    ]
}

package struct WorkStage: RawRepresentable, Codable, Equatable, Sendable {
    package let rawValue: String
    package init(rawValue: String) { self.rawValue = rawValue }
    package static let plan = Self(rawValue: "plan")
    package static let code = Self(rawValue: "code")
    package static let review = Self(rawValue: "review")
    package static let delivered = Self(rawValue: "delivered")
    package static let other = Self(rawValue: "other")
    package static let check = Self(rawValue: "check")
    package static let deploy = Self(rawValue: "deploy")
    package static let verify = Self(rawValue: "verify")
    package static let ok = Self(rawValue: "ok")
    package static let tokyo = Self(rawValue: "tokyo")
    package static let ci = Self(rawValue: "ci")

    package static var allCases: [Self] { WorkbenchConfig.current.workflow.all.map(\.stage) }
    package var number: String { WorkbenchConfig.current.workflow.number(self) }
    package var label: String { WorkbenchConfig.current.workflow.definition(self)?.name ?? rawValue }
    package var hint: String { WorkbenchConfig.current.workflow.definition(self)?.hint ?? "" }
    package var defaultProgress: Int { WorkbenchConfig.current.workflow.definition(self)?.progress ?? 0 }
}
