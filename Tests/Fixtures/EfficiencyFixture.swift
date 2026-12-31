import Foundation
@testable import Instrument
@testable import WorkbenchCore

// A third request can start only after the fast repository has finished in the two-slot queue.
struct EfficiencyFixture: Sendable {
    let profile: URL
    let store: ConfigStore
    let config: WorkbenchConfig

    init(_ root: URL) throws {
        profile = root.appending(path: "ci-interrupt")
        store = ConfigStore(profile: profile)
        let tool = profile.appending(path: ".local/bin/gh")
        try FileManager.default.createDirectory(at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
        let script = """
        #!/bin/zsh -f
        if [[ "$4" == user ]]; then echo tester; exit 0; fi
        name=${4#repos/example/}
        name=${name%%/*}
        echo call >> "$HOME/$name.calls"
        if [[ "$name" != quick && ! -e "$HOME/resume" ]]; then exec /bin/sleep 8; fi
        echo '[{"id":1,"number":7,"event":"push","actor":{"login":"tester"},"head_branch":"ui","conclusion":"success","created_at":"\(Date().ISO8601Format())"}]'
        """
        try Data(script.utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
        var entries = [WorkspaceEntry]()
        for name in ["quick", "slow", "next", "queued"] {
            let git = EfficiencyProcess("git", profile: profile, seconds: 8)
            let path = profile.appending(path: name).path
            _ = try git.output(["init", "-b", "trunk", path])
            _ = try git.output(["-C", path, "config", "user.name", "Tester"])
            _ = try git.output(["-C", path, "remote", "add", "origin", "https://github.com/example/\(name).git"])
            entries.append(.init(id: name, path: path))
        }
        config = try store.update {
            $0.home = "token"
            $0.onboardingDismissed = true
            $0.workspaces = entries
        }
    }

    func calls(_ name: String) throws -> Int {
        let url = profile.appending(path: name + ".calls")
        guard url.exists else { return 0 }
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").count
    }

    func waitForSlowRequests(_ count: Int) async throws {
        for _ in 0..<200 {
            if try calls("slow") == count && calls("next") == count { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw Problem("隔离仓库没有进入并行同步。")
    }

    func checkCache() throws {
        let rows = try EfficiencyCache(root: store.root).read()
        let quick = rows.first { $0.common.hasSuffix("/quick/.git") }?.ci
        try require(quick?.synced != nil && quick?.attempted == quick?.synced && quick?.runs.count == 1,
                    "取消时丢失已完成的运行或冷却时间。")
        try require(rows.count == 4 && rows.compactMap(\.ci.attempted).count == 1,
                    "未完成的仓库不应进入冷却。")
        try require(try calls("quick") == 1 && calls("queued") == 0, "取消后重复请求或启动了排队中的仓库。")
    }
}
