import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testConfigCLI() throws {
        typealias Row = [String: Any]
        let profile = Self.scratch.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: profile) }
        let environment = ProcessInfo.processInfo.environment
        guard let binary = environment["MERIDIAN_RELEASE_BINARY"] ?? environment["MERIDIAN_TEST_BINARY"] else {
            throw Problem("未找到隔离测试的 CLI。")
        }
        @discardableResult
        func run(_ args: [String], input: Data = Data(), exit: Int32 = 0) throws -> Row {
            let command = Process(), output = Pipe(), stdin = Pipe()
            command.executableURL = URL(fileURLWithPath: binary)
            command.arguments = args + ["--json"]
            command.currentDirectoryURL = profile
            command.environment = ["HOME": profile.path, "MERIDIAN_TEST_HOME": profile.path,
                                   "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "TMPDIR": FileManager.default.temporaryDirectory.path + "/"]
            command.standardInput = stdin
            command.standardOutput = output
            try command.run()
            if !input.isEmpty { try stdin.fileHandleForWriting.write(contentsOf: input) }
            try stdin.fileHandleForWriting.close()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            command.waitUntilExit()
            guard command.terminationStatus == exit, let row = object(data),
                  row["ok"] as? Bool == (exit == 0), let body = row[exit == 0 ? "data" : "error"] as? Row else {
                throw Problem("配置命令 \(args.prefix(2).joined(separator: " ")) 返回异常，退出码 \(command.terminationStatus)。")
            }
            return body
        }

        let store = ConfigStore(profile: profile)
        equal(try run(["config", "doctor"])["valid"] as? Bool, true)
        equal(try run(["status"]).number("todayToken"), 0)
        equal(try run(["config", "detect"])["initialized"] as? Bool, false)
        equal(try run(["config", "init", "--dry-run"])["created"] as? Bool, false)
        equal(try run(["config", "show", "--section", "home"]).text("home"), "agent")
        equal(store.file.exists, false)
        let first = try run(["config", "init"])
        equal(first["created"] as? Bool, true)
        equal(first["migrated"] as? Bool, false)
        equal(try run(["config", "init"]).text("revision"), first.text("revision"))
        let clean = try run(["config", "export"])
        equal(clean["onboardingDismissed"] as? Bool, false)
        let text = String(decoding: try JSONSerialization.data(withJSONObject: clean), as: UTF8.self)
        for name in ["Limix", "tokyo", "ag-codex", "线上主站"] { equal(text.contains(name), false) }
        let payload = Data(#"""
        {"home":"token","agents":[{"id":"draft","name":"草稿","skillDir":"~/.draft/skills"},
        {"id":"reader","name":"阅读","skillDir":"~/.reader/skills/meridian"},
        {"id":"idle","name":"备用","enabled":false,"skillDir":"~/.idle/skills"}],
        "workflow":{"stages":[{"id":"prepare","name":"整理材料","progress":30},
        {"id":"handoff","name":"交付","role":"terminal","progress":100}]}}
        """#.utf8)
        let revision = first.text("revision")
        try run(["config", "apply", "--stdin", "--dry-run", "--if-revision", revision], input: payload)
        try run(["config", "apply", "--stdin", "--dry-run"], input: Data(#"{"home":"pipeline","sidebar":["pipeline","agent"]}"#.utf8))
        equal(try run(["open", "--dry-run"]).text("tab"), "agent")
        try run(["config", "apply", "--stdin", "--if-revision", revision], input: payload)
        try run(["config", "apply", "--stdin", "--if-revision", revision], input: payload, exit: 1)
        equal(try run(["open", "--dry-run"]).text("tab"), "token")
        let view = try run(["config", "show", "--for", "draft"])
        equal((view["agent"] as? Row)?.text("name"), "草稿")
        equal(view["runtime"] == nil, true)
        let card = try run(["work", "update", "--title", "核对导出材料", "--project", "笔记", "--client", "draft",
                            "--conversation", "first", "--stage", "01"])
        equal(card.text("stage"), "prepare")
        equal(card.number("progress"), 30)
        let done = try run(["work", "done", "--id", card.text("id")])
        equal(done.text("stage"), "handoff")
        equal(try run(["work", "list", "--stage", "handoff"]).number("count"), 1)
        let synced = try run(["skill", "install", "--target", "all"])
        equal(synced["reader"] as? Bool, true)
        equal(synced["draft"] as? Bool, true)
        equal(profile.appending(path: ".idle").exists, false)
        equal(profile.appending(path: ".draft/skills/meridian/references/configure.md").exists, true)
        equal(try run(["skill", "check", "--target", "reader"])["reader"] as? Bool, true)
        let export = try run(["config", "export"])
        let file = profile.appending(path: "export.json")
        try JSONSerialization.data(withJSONObject: ["ok": true, "command": "config.export", "data": export]).write(to: file)
        try run(["config", "reset"], exit: 4)
        try run(["config", "reset", "--section", "home", "--confirm"])
        equal(try store.load().home, "agent")
        try run(["config", "apply", "--stdin"], input: Data(#"{"agentDisplayName":"临时名称"}"#.utf8))
        try run(["config", "apply", "--file", file.path])
        equal(try store.load().agentDisplayName, nil)
        equal(try store.load().home, "token")
        try run(["config", "reset", "--confirm"])
        equal(try store.load(), WorkbenchConfig())
        let reset = try run(["work", "list", "--stage", "delivered"])["tasks"] as? [Row]
        equal(reset?.map { $0.text("id") }, [card.text("id")])
        try Data("{".utf8).write(to: store.file)
        equal(try run(["config", "doctor"])["valid"] as? Bool, false)
        try run(["config", "reset", "--confirm"])
        equal(try store.load(), WorkbenchConfig())
        try checkPrivateConnections(store)
        guard let shown = try run(["config", "show"])["config"] as? Row else { throw Problem("没有读到公开配置") }
        let exported = try run(["config", "export"])
        for data in [try Data(contentsOf: store.file), try store.exportJSON(),
                     try JSONSerialization.data(withJSONObject: shown), try JSONSerialization.data(withJSONObject: exported)] {
            let monitor = object(data)?["monitor"] as? Row
            let targets = monitor?["targets"] as? [Row] ?? []
            equal(targets.count, 2)
            for target in targets { equal(target.keys.sorted(), ["enabled", "id", "name", "source"]) }
            let text = String(decoding: data, as: UTF8.self)
            for fragment in ["node.invalid", "private-login", "\"port\":2222", "test-credential", ".ssh/", "bastion.invalid"] {
                equal(text.contains(fragment), false)
            }
        }
        let repo = profile.appending(path: "editor")
        let git = EfficiencyProcess("git", profile: profile, seconds: 8)
        _ = try git.output(["init", "-b", "trunk", repo.path])
        _ = try git.output(["-C", repo.path, "config", "user.name", "Tester"])
        _ = try git.output(["-C", repo.path, "config", "user.email", "test@example.invalid"])
        _ = try git.output(["-C", repo.path, "commit", "--allow-empty", "-m", "fix: 修正导出"])
        let site = profile.appending(path: "site")
        _ = try git.output(["init", "-b", "trunk", site.path])
        _ = try git.output(["-C", site.path, "config", "user.name", "Tester"])
        let workspace = Data(#"""
        {"workspaces":[{"id":"editor","path":"~/editor","ciAdapter":"none"},
                       {"id":"site","path":"~/site","ciAdapter":"none"}]}
        """#.utf8)
        try run(["config", "apply", "--stdin"], input: workspace)
        let summary = try run(["efficiency", "summary", "--range", "30d"])
        equal(summary.number("commits"), 1)
        equal(summary["ciFirstPassRate"] is NSNull, true)
        equal(summary.number("repositories"), 2)
        let project = try run(["efficiency", "summary", "--project", "editor", "--range", "today", "--include-merges"])
        equal(project.number("repositories"), 1)
        equal(project.number("commits"), 1)
        equal(project["includeMerges"] as? Bool, true)
        equal(project["freshTokensPerCommit"] is NSNull && project["costUSDPerCommit"] is NSNull, true)
        equal(try run(["efficiency", "sync"]).number("repositories"), 2)
        try run(["efficiency", "summary", "--range", "3d"], exit: 2)
        print("PASS Config CLI · detect, doctor, init, show, apply, export, reset, custom terminal, multi-agent skills")
    }

    private func checkPrivateConnections(_ store: ConfigStore) throws {
        typealias Row = [String: Any]
        let config = try store.update {
            $0.monitor.enabled = false
            $0.monitor.targets = [.init(id: "service", name: "服务", source: "old"), .init(id: "batch", name: "批处理")]
        }
        let fixture = Data(#"""
        {"keep":true,"targets":[
          {"id":"old","enabled":true,"extra":"保留","hosts":[{"host":"old.invalid","ports":[20,21]}],"identityFile":"~/.ssh/old"},
          {"id":"batch","keyPath":"~/.ssh/batch","hosts":["batch.invalid"]},
          {"id":"external","custom":{"size":12}}
        ]}
        """#.utf8)
        try fixture.write(to: store.monitorFile)
        func readRows() throws -> [Row] {
            let row = object(try Data(contentsOf: store.monitorFile))
            equal(row?["keep"] as? Bool, true)
            return row?["targets"] as! [Row]
        }
        let before = try Data(contentsOf: store.file)
        let initial = try store.monitorConnections(for: config.monitor.targets)
        equal(initial["service"]?.auth, .sshKey("~/.ssh/old"))
        equal(initial["batch"]?.auth, .sshKey("~/.ssh/batch"))
        try store.updateMonitorConnection(for: "service") { $0.user = "private-login" }
        let legacy = try readRows()[0]
        equal(legacy.text("id"), "service")
        equal(legacy.text("name"), "服务")
        equal(legacy["enabled"] as? Bool, false)
        equal((legacy["hosts"] as? [Row])?.first?["ports"] as? [Int], [20, 21])
        equal(legacy.text("identityFile"), "~/.ssh/old")
        let saved = try store.updateMonitorConnection(for: "service") {
            $0.addresses = "node.invalid，other.invalid, third.invalid  fourth.invalid"
            try $0.setPort("2222")
            $0.auth = .password("test-credential")
            $0.jumpHost = "guest@bastion.invalid"
        }
        expectFailure { try store.updateMonitorConnection(for: "service") { try $0.setPort("65536") } }
        let rows = try readRows()
        equal(rows.count, 3)
        equal(rows[0].text("extra"), "保留")
        equal(rows[0]["hosts"] as? [String], ["node.invalid", "other.invalid", "third.invalid", "fourth.invalid"])
        equal(rows[0].text("user"), "private-login")
        equal(rows[0].number("port"), 2222)
        equal(rows[0].text("password"), "test-credential")
        equal(rows[0].text("jumpHost"), "guest@bastion.invalid")
        equal(rows[0]["identityFile"] == nil, true)
        equal(rows[1].text("keyPath"), "~/.ssh/batch")
        equal((rows[2]["custom"] as? Row)?.number("size"), 12)
        let attrs = try FileManager.default.attributesOfItem(atPath: store.monitorFile.path)
        equal((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        equal(try store.monitorConnections(for: config.monitor.targets)["service"], saved)
        equal(try Data(contentsOf: store.file), before)
    }
}
