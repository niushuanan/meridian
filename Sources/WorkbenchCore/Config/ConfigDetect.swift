import Foundation
import Instrument

package struct ConfigDetect: Sendable {
    package let profile: URL
    package init(profile: URL = home) { self.profile = profile }

    static func expand(_ path: String, profile: URL) -> String {
        path.hasPrefix("~/") ? profile.path + path.dropFirst() : path
    }

    func executable(_ name: String) -> URL? {
        let path = Self.expand(name, profile: profile)
        var directories = [profile.appending(path: ".local/bin").path,
                           profile.appending(path: ".local/npm-global/bin").path,
                           "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        if profile == home, name == "codex" {
            directories += [
                "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin",
                "/Applications/Codex.app/Contents/Resources/codex-cli/bin",
                "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS"
            ]
        }
        let paths = path.hasPrefix("/") ? [path] : directories.map { $0 + "/" + path }
        return paths.first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    package var agents: [AgentProfile] {
        WorkClient.builtins.filter { agent in
            let dir = URL(fileURLWithPath: Self.expand(agent.skillDir, profile: profile)).deletingLastPathComponent()
            let command = agent.adapter == .antigravity ? "agy" : agent.adapter == .claudeCode ? "claude" : agent.id
            let local = profile.appending(path: ".local/bin/" + command)
            let present = agent.adapter == .antigravity ? dir.appending(path: "skills").exists ||
                profile.appending(path: ".gemini/antigravity").exists : dir.exists
            return present || FileManager.default.isExecutableFile(atPath: local.path) ||
                profile.appending(path: "Applications/\(agent.name).app").exists ||
                (profile == home && (executable(command) != nil || URL(fileURLWithPath: "/Applications/\(agent.name).app").exists))
        }
    }

    package var sources: [String] { UsageConfig.available(in: profile) }

    package static let agy = RuntimeProvider(id: "antigravity", name: "Antigravity", driver: .acp,
        command: ["~/.local/bin/agy", "acp", "--stdio", "--disable-telemetry", "--include-default-customizations=false"])

    package func report(store: ConfigStore, executable: URL) -> [String: Any] {
        var result: [String: Any] = ["agents": agents.map(\.id), "usage": sources,
                                    "bridge": DesktopBridge(profile: profile).active, "initialized": store.file.exists]
        let config: WorkbenchConfig
        do {
            config = try store.load()
            result["valid"] = true
        } catch {
            result["valid"] = false
            result["issue"] = error is Problem ? error.localizedDescription : "无法读取本机配置。"
            return result
        }
        let skills = SkillInstallation(profile: profile, executable: executable, agents: config.agents)
        result["skills"] = skills.clients.map { ["id": $0.rawValue, "ready": skills.ready($0)] as [String: Any] }
        var providers = config.runtime.providers
        if !providers.contains(where: { $0.id == Self.agy.id }), self.executable(Self.agy.command[0]) != nil {
            providers.append(Self.agy)
        }
        result["runtimes"] = providers.map { provider -> [String: Any] in
            if provider.driver == .api && !provider.credentialRef.isEmpty {
                return ["id": provider.id, "driver": provider.driver.rawValue, "ready": NSNull(), "credential": "keychain"]
            }
            let ready = provider.driver == .api ? provider.hasCredential :
                provider.command.first.flatMap(self.executable) != nil
            return ["id": provider.id, "driver": provider.driver.rawValue, "ready": ready]
        }
        return result
    }
}
