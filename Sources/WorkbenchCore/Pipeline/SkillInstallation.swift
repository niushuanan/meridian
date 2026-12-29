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
        ["SKILL.md", "references/account-switching.md", "references/monitor-board.md"]
    }

    private func retiredFiles(_ client: WorkClient) -> [String] {
        ["meridian_quota_recover.py"]
    }

    private func template(_ name: String) throws -> Data {
        let relative = "Skills/meridian/" + name
        let contents = executable.deletingLastPathComponent().deletingLastPathComponent()
        let installed = contents.appending(path: "Resources/" + relative)
        if contents.lastPathComponent == "Contents" { return try Data(contentsOf: installed) }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try Data(contentsOf: root.appending(path: "Packaging/" + relative))
    }

    package func ready(_ client: WorkClient) -> Bool {
        guard !duplicate else { return false }
        let base = directory(client)
        guard retiredFiles(client).allSatisfy({ !base.appending(path: $0).exists }) else { return false }
        return files(client).allSatisfy { name in
            guard let expected = try? template(name) else { return false }
            return (try? Data(contentsOf: base.appending(path: name))) == expected
        }
    }

    package func install(_ clients: [WorkClient]) throws {
        // 确认两端目录和模板都可用，再更新任一客户端。
        let manager = FileManager.default
        var changes = [(URL, Data)]()
        var removals = [URL]()
        for client in clients {
            let dir = directory(client)
            try manager.createDirectory(at: dir, withIntermediateDirectories: true)
            guard dir.resolvingSymlinksInPath().path == dir.path else {
                throw Problem("安装目录指向其他位置，请检查客户端的 Skill 目录。")
            }
            for name in files(client) {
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
            for name in retiredFiles(client) {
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
        for old in removals { try? manager.removeItem(at: old) }
    }
}
