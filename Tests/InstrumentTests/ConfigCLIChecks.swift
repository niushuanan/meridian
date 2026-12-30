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
        equal(try run(["config", "show", "--section", "home"]).text("home"), "pipeline")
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
        {"home":"agent","agents":[{"id":"draft","name":"草稿","skillDir":"~/.draft/skills"},
        {"id":"reader","name":"阅读","skillDir":"~/.reader/skills/meridian"},
        {"id":"idle","name":"备用","enabled":false,"skillDir":"~/.idle/skills"}],
        "workflow":{"stages":[{"id":"prepare","name":"整理材料","progress":30},
        {"id":"handoff","name":"交付","role":"terminal","progress":100}]}}
        """#.utf8)
        let revision = first.text("revision")
        try run(["config", "apply", "--stdin", "--dry-run", "--if-revision", revision], input: payload)
        equal(try run(["open", "--dry-run"]).text("tab"), "pipeline")
        try run(["config", "apply", "--stdin", "--if-revision", revision], input: payload)
        try run(["config", "apply", "--stdin", "--if-revision", revision], input: payload, exit: 1)
        equal(try run(["open", "--dry-run"]).text("tab"), "agent")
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
        equal(try store.load().home, "pipeline")
        try run(["config", "apply", "--stdin"], input: Data(#"{"agentDisplayName":"临时名称"}"#.utf8))
        try run(["config", "apply", "--file", file.path])
        equal(try store.load().agentDisplayName, nil)
        equal(try store.load().home, "agent")
        try run(["config", "reset", "--confirm"])
        equal(try store.load(), WorkbenchConfig())
        let reset = try run(["work", "list", "--stage", "delivered"])["tasks"] as? [Row]
        equal(reset?.map { $0.text("id") }, [card.text("id")])
        try Data("{".utf8).write(to: store.file)
        equal(try run(["config", "doctor"])["valid"] as? Bool, false)
        try run(["config", "reset", "--confirm"])
        equal(try store.load(), WorkbenchConfig())
        print("PASS Config CLI · detect, doctor, init, show, apply, export, reset, custom terminal, multi-agent skills")
    }
}
