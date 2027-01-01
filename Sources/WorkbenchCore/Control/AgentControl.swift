import Foundation
import Instrument

// Unified built-in multi-agent client control facade (Codex, Antigravity, Claude Code, DSH, OpenCode, custom).
package struct AgentControl: Sendable {
    let profile: URL
    let codex: CodexControl
    let antigravity: AntigravityControl
    let cli: CLIAgentControl

    package init(profile: URL) { self.init(profile: profile, codexDesktop: nil) }

    init(profile: URL, codexDesktop: (any CodexDesktopBridge)? = nil) {
        self.profile = profile
        self.codex = CodexControl(profile: profile, desktop: codexDesktop)
        self.antigravity = AntigravityControl(profile: profile)
        self.cli = CLIAgentControl(profile: profile)
    }

    package func list() -> [String: Any] {
        let configured = (try? ConfigFile(profile: profile).read()?.agents) ?? WorkClient.builtins
        var profiles = configured
        for builtin in WorkClient.builtins where !profiles.contains(where: { $0.id == builtin.id }) {
            var copy = builtin
            copy.enabled = false
            profiles.append(copy)
        }
        let trusted = codex.desktop.accessibilityTrusted
        let rows: [[String: Any]] = profiles.map { agent in
            let binPath = binaryPath(for: agent)
            let desktop = agent.adapter == .codex
                ? (binPath != nil)
                : (agent.adapter == .antigravity ? antigravity.desktopAvailable : false)
            let ready = binPath != nil || desktop
            let actions = capabilities(for: agent)
            return [
                "id": agent.id, "name": agent.name, "adapter": agent.adapter.rawValue,
                "enabled": agent.enabled, "ready": ready, "binary": binPath ?? "",
                "desktopAvailable": desktop, "capabilities": actions
            ]
        }
        return ["accessibilityTrusted": trusted, "agents": rows]
    }

    package func sessions(client: String, project: String, limit: Int) throws -> [String: Any] {
        let agent = try resolveAgent(client)
        let rows: [[String: Any]]
        switch agent.adapter {
        case .codex: rows = try codex.sessions(project: project, limit: limit)
        case .antigravity: rows = antigravity.sessions(project: project, limit: limit)
        default: rows = cli.sessions(for: agent, project: project, limit: limit)
        }
        return ["client": agent.id, "count": rows.count, "sessions": rows]
    }

    package func status(client: String, session: String) throws -> [String: Any] {
        let agent = try resolveAgent(client)
        switch agent.adapter {
        case .codex: return try codex.status(session: session)
        case .antigravity: return try antigravity.status(session: session)
        default: return try cli.status(for: agent, session: session)
        }
    }

    package func read(client: String, session: String, limit: Int, all: Bool) throws -> [String: Any] {
        let agent = try resolveAgent(client)
        switch agent.adapter {
        case .codex: return try codex.read(session: session, limit: limit, all: all)
        case .antigravity: return try antigravity.read(session: session, limit: limit, all: all)
        default: return try cli.read(for: agent, session: session, limit: limit, all: all)
        }
    }

    package func new(_ req: ControlRequest) async throws -> sending [String: Any] {
        let agent = try resolveAgent(req.client)
        if !agent.dispatchCommand.isEmpty { return try await cli.dispatch(for: agent, req: req, isNew: true) }
        switch agent.adapter {
        case .codex: return try codex.new(req)
        case .antigravity: return try await antigravity.new(req)
        default: return try await cli.dispatch(for: agent, req: req, isNew: true)
        }
    }

    package func send(_ req: ControlRequest) async throws -> sending [String: Any] {
        let agent = try resolveAgent(req.client)
        if !agent.dispatchCommand.isEmpty { return try await cli.dispatch(for: agent, req: req, isNew: false) }
        switch agent.adapter {
        case .codex: return try codex.send(req)
        case .antigravity: return try await antigravity.send(req)
        default: return try await cli.dispatch(for: agent, req: req, isNew: false)
        }
    }

    package func steer(_ req: ControlRequest) async throws -> sending [String: Any] {
        let agent = try resolveAgent(req.client.isEmpty ? "codex" : req.client)
        guard agent.adapter == .codex else {
            return try await send(req)
        }
        return try codex.steer(req)
    }

    package func questions(client: String, session: String, project: String) throws -> [String: Any] {
        let agent = try resolveAgent(client.isEmpty ? "codex" : client)
        guard agent.adapter == .codex else {
            return ["client": agent.id, "totalPendingQuestions": 0, "threads": [] as [[String: Any]]]
        }
        return try codex.questions(session: session, project: project)
    }

    package func answer(_ req: ControlRequest) throws -> [String: Any] {
        let agent = try resolveAgent(req.client.isEmpty ? "codex" : req.client)
        guard agent.adapter == .codex else {
            throw Problem("\(agent.name) 暂不支持提问卡片回复，请直接使用 meridian agent send。")
        }
        return try codex.answer(req)
    }

    func resolveAgent(_ raw: String) throws -> AgentProfile {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { throw Problem("请通过 --client 指定目标 Agent（如 codex、antigravity、claude-code、dsh、opencode）。") }
        let normalized: String
        switch key {
        case "ag", "agy": normalized = "antigravity"
        case "claude", "cc": normalized = "claude-code"
        default: normalized = key
        }
        let configured = (try? ConfigFile(profile: profile).read()?.agents) ?? WorkClient.builtins
        if let hit = configured.first(where: { $0.id.lowercased() == normalized || $0.adapter.rawValue.lowercased() == normalized }) {
            return hit
        }
        if let builtin = WorkClient.builtins.first(where: { $0.id.lowercased() == normalized }) {
            return builtin
        }
        throw Problem("未找到名为 \(raw) 的 Agent，请先运行 meridian agent list 查看可用客户端。")
    }

    private func binaryPath(for agent: AgentProfile) -> String? {
        switch agent.adapter {
        case .codex: return codex.state.binary()?.path
        case .antigravity: return antigravity.binary()?.path ?? antigravity.agentapiPath()?.path
        default: return cli.executable(for: agent)?.path
        }
    }

    private func capabilities(for agent: AgentProfile) -> [String] {
        switch agent.adapter {
        case .codex: return ["sessions", "status", "read", "new", "send", "steer", "questions", "answer"]
        case .antigravity: return ["sessions", "status", "read", "new", "send"]
        case .claudeCode, .dsh: return ["sessions", "status", "read", "new", "send"]
        case .openCode: return ["new", "send"]
        default: return agent.dispatchCommand.isEmpty ? [] : ["new", "send"]
        }
    }
}
