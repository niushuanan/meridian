import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testWorkspaceProbe() throws {
        let profile = Self.scratch.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: profile) }
        let large = profile.appending(path: "Atlas"), small = profile.appending(path: "Notes")
        func put(_ path: String, _ text: String, root: URL? = nil) throws {
            let file = (root ?? large).appending(path: path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        let config = try ConfigStore(profile: profile).update {
            $0.agents = WorkClient.builtins.filter(\.canDispatch)
            $0.projects = [.init(id: "metrics", name: "流量图谱", aliases: ["水表", "CurrentDesk"])]
            $0.workspaces = [
                .init(id: "first", path: "~/Atlas", name: "观测客户端", projectID: "metrics",
                      agentAliases: ["codex": "用量端"]),
                .init(id: "second", path: small.path),
                .init(id: "hidden", path: "~/Atlas/Closed", enabled: false)
            ]
        }
        try put("README.md", "# 流量观测台\nsecret=never-show\n可视化流量峰值")
        try put("Sources/Billing/QuotaTray.swift", "let banner = \"抄表失败\" // password=never-show")
        try put("Sources/Engine.swift", "func renderQuotaLedger() {}")
        for path in [".ssh/notes.md", ".env.local", "dist/Page.js", ".codex/User.swift", ".gemini/data.json",
                     "credentials.yml", "secrets.json", "secret.txt", "auth.json", "oauth_creds.json", "Closed/Hidden.py",
                     "api_token.json", "chat_TOKEN.txt", "cloud-token.yaml", "db_token.yml", "client_secret.toml",
                     "credentials/keys.md", "secrets/entry.md", "id_ed25519", "id_ecdsa/keys.md", "id_rsa.txt",
                     "id_dsa/key.md", "live.pem/index.md", "client.key/id.md", "cert.p12/id.md", "vault.pfx/meta.md",
                     "app.keystore/data.json", "host_token.env/login.md",
                     "node_modules/notes.ts", "target/Hidden.rs", "vendor/foo.swift", ".build/output.md", "docs-wt/Page.ts"] {
            try put(path, "隔离样本")
        }
        try put("Binary.swift", "隔离样本\n\u{0}data")
        try Data([0xFF, 0xFA, 0x91, 0x7F]).write(to: large.appending(path: "InvalidText.swift"))
        try put("Big.swift", "隔离样本" + String(repeating: "a", count: 256 * 1024))
        try put("List.tsx", "记录明细", root: small)
        try put("Outside.md", "隔离样本", root: profile)
        try fm.createSymbolicLink(at: large.appending(path: "linked.md"), withDestinationURL: profile.appending(path: "Outside.md"))
        try fm.createSymbolicLink(at: large.appending(path: "More"), withDestinationURL: profile)
        let probe = ContextProbe(profile: profile)
        let scope = try probe.scope()
        let roots = WorkspaceProbe.enabled(in: scope, profile: profile, config: config)
        equal(roots.count, 2)
        let root = roots[0]
        let start = ContinuousClock.now
        let cold = ProjectProfile(root, saved: nil, profile: profile)
        let elapsed = start.duration(to: .now)
        equal(cold.summary.product, "流量图谱")
        equal(cold.summary.summary, "流量观测台")
        equal(cold.summary.modules.contains("QuotaTray"), true)
        equal(root.labels, ["流量图谱", "观测客户端", "Atlas", "水表", "CurrentDesk", "用量端"])
        let evidence = ProjectProfile.evidence(root, stamp: ProjectStamp(root))
        equal(evidence.contains("never-show"), false)
        equal(evidence.contains("Closed"), false)
        equal(evidence.contains("credentials"), false)
        equal(evidence.utf8.count <= 10_240, true)
        equal(try probe.probeWorkspace(query: "隔离样本").isEmpty, true)
        equal(try probe.probeWorkspace(query: "InvalidText").isEmpty, true)
        equal(try probe.probeWorkspace(query: "明细", folder: small.path).first?["folderName"], "Notes")
        equal(try probe.probeWorkspace(query: "明细", folder: "Atlas").isEmpty, true)
        equal(try probe.probeWorkspace(query: "quotaledger").first?["relativePath"], "Sources/Engine.swift")
        equal(try probe.probeWorkspace(query: "QuotaTray", folder: "水表").first?["projectName"], "流量图谱")
        let output = try probe.probeWorkspace(query: "抄表失败")
        equal(output.count, 1)
        equal(output.first?["match"]?.contains("never-show"), false)
        equal(output.first?["match"]?.contains("〔已隐藏〕"), true)
        try testTokenSources(in: profile)
        let policy = HarnessPolicy(workspace: profile, access: .routerOnly)
        equal(policy.decide(HarnessCall("read", "meridian_probe_workspace")), .allow)
        equal(policy.decide(HarnessCall("file", "read_file")), .reject)
        equal(HarnessPolicy(workspace: profile, access: .noTools).decide(HarnessCall("read", "meridian_probe_workspace")), .reject)

        try put(".git/HEAD", "ref: refs/heads/test\n")
        try put(".git/refs/heads/test", "first")
        let branch = ProjectStamp(root)
        equal(branch.gitHead, "refs/heads/test")
        try put(".git/refs/heads/test", "second")
        equal(ProjectStamp(root) == branch, false)
        try put(".git/worktrees/notes/HEAD", "ref: refs/heads/test\n")
        try put(".git/worktrees/notes/commondir", "../..\n")
        try put(".git", "gitdir: ../Atlas/.git/worktrees/notes\n", root: small)
        let linked = ProjectStamp(roots[1])
        equal(linked.gitHead, branch.gitHead)
        equal(linked.revision, ProjectStamp(root).revision)
        try put(".git/refs/heads/test", "updated")
        equal(ProjectStamp(roots[1]) == linked, false)
        try put("Many/Entry.ts", "记录明细\n" + String(repeating: "export const version = 3\n", count: 12))
        let many = large.appending(path: "Many", directoryHint: .isDirectory)
        let entry = many.appending(path: "Entry.ts")
        for i in 1..<10_000 { try fm.linkItem(at: entry, to: many.appending(path: "\(i).ts")) }
        try put("Deep.tsx", "校验已完成", root: small)
        let began = ContinuousClock.now
        let rare = try probe.probeWorkspace(query: "校验已完成")
        let duration = began.duration(to: .now)
        equal(rare.map { $0["folderName"] }, ["Notes"])
        let results = try probe.probeWorkspace(query: "记录明细")
        equal(results.count, 8)
        equal(results.prefix(2).compactMap { $0["folderName"] }, ["Atlas", "Notes"])
        print("PASS Workspace · cold \(elapsed) · 10k + small probe \(duration) · scope, aliases, redaction, binary and linked checkout")
    }

    private func testTokenSources(in profile: URL) throws {
        let root = profile.appending(path: "token-studio")
        let sources = ["Sources/Token/TokenMonitor.swift", "tokenizer.py", "design-tokens.css", "apiTOKEN.swift"]
        for path in sources {
            let file = root.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("用量明细 DB_PASSWORD=hidden-example，继续统计".utf8).write(to: file)
        }
        try ConfigStore(profile: profile).update { $0.workspaces.append(.init(id: "usage", path: root.path)) }
        let probe = ContextProbe(profile: profile)
        let hits = try probe.probeWorkspace(query: "用量明细", folder: root.path)
        equal(hits.compactMap { $0["relativePath"] }.sorted(), sources.sorted())
        equal(hits.allSatisfy { $0["match"] == "用量明细 〔已隐藏〕，继续统计" }, true)
        let input = #"开始 DB_PASSWORD="fake example" REDIS_PASS=hide-me；连接 postgres://worker:hide-me@host:5432/db，redis://:hide-me@host 完成"#
        equal(Evidence.redact(input), "开始 〔已隐藏〕 〔已隐藏〕；连接 〔已隐藏〕，〔已隐藏〕 完成")
        equal(Evidence.redact("检查DB_PASSWORD=demo，重连redis://:demo@cache！"), "检查〔已隐藏〕，重连〔已隐藏〕！")
        try ConfigStore(profile: profile).update { $0.workspaces.removeAll { $0.id == "usage" } }
    }
}
