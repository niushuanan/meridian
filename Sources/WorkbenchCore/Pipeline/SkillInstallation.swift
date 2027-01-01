import Foundation
import Instrument

package struct SkillInstallation: Sendable {
    package let profile, executable: URL
    private let configured: [AgentProfile]?
    private var agents: [AgentProfile] { configured ?? ConfigFile(profile: profile).value.agents }
    package var clients: [WorkClient] { agents.filter { $0.enabled && !$0.skillDir.isEmpty }.map(\.client) }

    package init(profile: URL, executable: URL, agents: [AgentProfile]? = nil) {
        configured = agents
        self.profile = profile.resolvingSymlinksInPath()
        self.executable = executable.resolvingSymlinksInPath()
    }

    package var duplicate: Bool {
        let path = profile.appending(path: ".agents/skills/meridian")
        if clients.contains(where: { directory($0)?.path == path.path }) { return false }
        return path.exists || (try? FileManager.default.destinationOfSymbolicLink(atPath: path.path)) != nil
    }

    private func directory(_ client: WorkClient) -> URL? {
        guard let agent = agents.first(where: { $0.client == client && $0.enabled }), !agent.skillDir.isEmpty else { return nil }
        let path = ConfigDetect.expand(agent.skillDir, profile: profile)
        let base = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        return base.lastPathComponent == "meridian" ? base : base.appending(path: "meridian")
    }

    private let files = ["SKILL.md", "references/account-switching.md", "references/monitor-board.md", "references/configure.md", "references/client-control.md"]
    private let retired = ["meridian_quota_recover.py"]

    private func template(_ name: String) throws -> Data {
        try packagedData("Skills/meridian/" + name, executable: executable)
    }

    package func ready(_ client: WorkClient) -> Bool {
        guard !duplicate, let base = directory(client) else { return false }
        guard retired.allSatisfy({ !base.appending(path: $0).exists }) else { return false }
        return files.allSatisfy { name in
            guard let expected = try? template(name) else { return false }
            return (try? Data(contentsOf: base.appending(path: name))) == expected
        }
    }

    package func install(_ clients: [WorkClient]) throws {
        // 先核对所有目标目录和模板。
        let manager = FileManager.default
        var changes = [(URL, Data)]()
        var removals = [URL]()
        var directories = [URL]()
        for client in clients {
            guard let dir = directory(client), profile == home.resolvingSymlinksInPath() || dir.path.hasPrefix(profile.path + "/") else {
                throw Problem("请检查 Agent 的 Skill 目录。")
            }
            if directories.contains(dir) { continue }
            directories.append(dir)
            try manager.createDirectory(at: dir, withIntermediateDirectories: true)
            guard dir.resolvingSymlinksInPath().path == dir.path else {
                throw Problem("安装目录指向其他位置，请检查客户端的 Skill 目录。")
            }
            for name in files {
                let file = dir.appending(path: name)
                let parent = file.deletingLastPathComponent()
                try manager.createDirectory(at: parent, withIntermediateDirectories: true)
                guard parent.resolvingSymlinksInPath().path == parent.path else {
                    throw Problem("安装目录指向其他位置，请检查客户端的 Skill 目录。")
                }
                let expected = try template(name)
                if file.exists, try Data(contentsOf: file) == expected { continue }
                guard manager.isWritableFile(atPath: parent.path) else {
                    throw Problem("无法写入 \(client.rawValue) 的 Skill 目录，请检查权限。")
                }
                changes.append((file, expected))
            }
            for name in retired {
                let old = dir.appending(path: name)
                if old.exists || (try? manager.destinationOfSymbolicLink(atPath: old.path)) != nil {
                    guard manager.isWritableFile(atPath: dir.path) else {
                        throw Problem("无法清理 \(client.rawValue) 的旧 Skill 文件，请检查权限。")
                    }
                    removals.append(old)
                }
            }
        }
        for (file, data) in changes { try PrivateFile.replace(file, with: data) }
        for old in removals { try manager.removeItem(at: old) }
    }
}
