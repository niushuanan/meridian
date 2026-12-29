import Foundation
import Instrument

package struct SkillInstallation: Sendable {
    package let profile, executable: URL
    package init(profile: URL, executable: URL) {
        self.profile = profile
        self.executable = executable.resolvingSymlinksInPath()
    }

    package var duplicate: Bool {
        let path = profile.appending(path: ".agents/skills/meridian")
        return path.exists || (try? FileManager.default.destinationOfSymbolicLink(atPath: path.path)) != nil
    }

    private func directory(_ client: WorkClient) -> URL {
        profile.appending(path: client == .codex ? ".codex/skills/meridian" : ".gemini/config/skills/meridian")
    }

    private func files(_ client: WorkClient) -> [String] {
        client == .codex ? ["SKILL.md"] : ["meridian_quota_recover.py", "SKILL.md"]
    }

    private func template(_ name: String) throws -> Data {
        let relative = (name == "SKILL.md" ? "Skills/meridian/" : "Skills/antigravity/") + name
        let contents = executable.deletingLastPathComponent().deletingLastPathComponent()
        let installed = contents.appending(path: "Resources/" + relative)
        if contents.lastPathComponent == "Contents" { return try Data(contentsOf: installed) }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let path = name == "SKILL.md" ? relative : "Antigravity/" + name
        return try Data(contentsOf: root.appending(path: "Packaging/" + path))
    }

    package func ready(_ client: WorkClient) -> Bool {
        guard !duplicate else { return false }
        return files(client).allSatisfy { name in
            guard let expected = try? template(name) else { return false }
            return (try? Data(contentsOf: directory(client).appending(path: name))) == expected
        }
    }

    package func install(_ clients: [WorkClient]) throws {
        // 确认两端目录和模板都可用，再更新任一客户端。
        let manager = FileManager.default
        var changes = [(URL, Data)]()
        for client in clients {
            let dir = directory(client)
            try manager.createDirectory(at: dir, withIntermediateDirectories: true)
            guard dir.resolvingSymlinksInPath().path == dir.path else {
                throw Problem("安装目录指向其他位置，请检查客户端的 Skill 目录。")
            }
            for name in files(client) {
                let file = dir.appending(path: name)
                let expected = try template(name)
                if file.exists, try Data(contentsOf: file) == expected { continue }
                guard manager.isWritableFile(atPath: dir.path) else {
                    throw Problem("无法写入 \(client.rawValue) 的 Skill 目录，请检查权限。")
                }
                changes.append((file, expected))
            }
        }
        for (file, data) in changes { try PrivateFile.replace(file, with: data) }
    }
}
