import Foundation
import Synchronization
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    // Existing v8 tests start with the user's original scope. No process-wide default is needed for the ledger.
    @discardableResult
    func legacyConfig(_ profile: URL, root: URL? = nil) throws -> WorkbenchConfig {
        let store = ConfigStore(profile: profile, root: root)
        let directory = store.root.appending(path: "Router")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(RouterScope()).write(to: directory.appending(path: "scope.json"))
        return try store.initialize()
    }

    func testConfig() async throws {
        let profile = Self.scratch.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: profile) }
        let store = ConfigStore(profile: profile)
        let preview = try store.initialize(dryRun: true)
        equal(preview, WorkbenchConfig())
        equal(preview.workflow.stages.map(\.id), ["plan", "code", "review", "delivered"])
        equal(preview.workflow.stages.map(\.progress), [20, 55, 85, 100])
        equal(preview.home, "pipeline")
        equal(preview.onboardingDismissed, false)
        equal(profile.exists, false)
        let app = profile.appending(path: "Applications/DeepSeek Harness.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let harness = ConfigDetect(profile: profile).agents.first { $0.id == "dsh" }
        equal(harness?.name, "DeepSeek Harness")
        equal(harness?.logoKey, "dsh")
        try FileManager.default.removeItem(at: app)
        try checkEfficiencyConfig()
        let current = try store.initialize()
        let first = FileStamp(store.file)
        equal(try store.initialize(), current)
        equal(first, FileStamp(store.file))
        let attrs = try FileManager.default.attributesOfItem(atPath: store.file.path)
        equal((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let result = Mutex<Result<LedgerPulse, Error>?>(nil)
        let engine = Engine(root: store.root, sources: []) { value in result.withLock { $0 = value } }
        engine.start()
        equal(try engine.finish()?.today, 0)
        equal(try result.withLock { try $0?.get().isReady }, true)
        let patch = Data(#"{"home":"agent","projects":[{"id":"notes","name":"笔记","aliases":["field-notes"]}]}"#.utf8)
        let revision = store.revision
        equal(try store.apply(patch, dryRun: true).home, "agent")
        equal(try store.load(), current)
        let next = try store.apply(patch, ifRevision: revision)
        equal(try ConfigFile(profile: profile).read(), next)
        equal(WorkProject("field-notes", rules: next.projects).displayName, "笔记")
        expectFailure { try store.apply(patch, ifRevision: revision) }
        expectFailure { try store.apply(Data(#"{"runtime":{"apiKey":"private"}}"#.utf8)) }
        expectFailure { try store.apply(Data(#"{"monitor":{"targets":[{"id":"x","name":"X","hosts":[{}]}]}}"#.utf8)) }
        expectFailure { try store.apply(Data(#"{"workflow":{"stages":[]}}"#.utf8)) }
        equal(try store.load(), next)
        equal(try store.reset(section: "home").projects, next.projects)
        try store.update { $0.projects[0].name = "手记" }
        let renamed = try ConfigStore(profile: profile).load().projects
        equal(renamed[0].aliases, ["field-notes", "笔记"])
        equal(WorkProject("笔记", rules: renamed).displayName, "手记")
        try store.update { $0.projects[0].name = "笔记" }
        try store.update { $0.projects[0].name = "手记" }
        equal(try store.load().projects[0].aliases, ["field-notes", "笔记", "手记"])
        try store.save(next)
        try checkOpenWorkflow(store)
        try await checkDrivers(store)
        try checkMigration(profile.appending(path: "upgrade"))
        let old = ConfigStore(profile: profile.appending(path: "only-events"))
        let ledger = FactoryLedger(root: old.root)
        expectFailure { try ledger.append(WorkUpdate()) }
        equal(try old.load().onboardingDismissed, false)
        var opened = WorkUpdate()
        opened.client = .codex
        opened.project = "本地"
        opened.title = "升级前的任务"
        try ledger.append(opened)
        equal(try old.initialize().workflow, .v8)
        print("PASS Config · empty startup, migration, private targets, schedule, stages, windows, drivers and command receipts")
    }

    private func checkEfficiencyConfig() throws {
        let old = Data(#"{"id":"studio","path":"/demo","name":"","enabled":true,"projectID":"","agentAliases":{}}"#.utf8)
        let entry = try JSONDecoder().decode(WorkspaceEntry.self, from: old)
        equal(entry.trackEfficiency, true)
        equal(entry.ciAdapter, .auto)
        let patch = Data(#"""
        {"workspaces":[{"id":"studio","path":"/demo","ciAdapter":"codeup","trackEfficiency":false,
                        "keychainService":"Studio CI","repositoryPath":"apps/studio"}],"gitAuthorAliases":["tester"]}
        """#.utf8)
        let next = try ConfigPatch.apply(patch, to: WorkbenchConfig())
        let scope = RouterScope(folders: [.init(.codex, path: "/demo", alias: "移动端")])
        var expected = next.workspaces[0]
        expected.agentAliases = ["codex": "移动端"]
        equal(scope.entries(previous: next.workspaces, projects: []), [expected])
        equal(expected.ciAdapter, .codeup)
        equal(expected.trackEfficiency, false)
        equal(try JSONDecoder().decode(WorkbenchConfig.self, from: JSONEncoder().encode(next)), next)
        expectFailure { _ = try ConfigPatch.apply(Data(#"{"workspaces":[{"id":"a","path":"/a","token":"private"}]}"#.utf8), to: next) }
    }

    private func checkOpenWorkflow(_ store: ConfigStore) throws {
        let config = try store.apply(Data(#"""
        {"workflow":{"stages":[{"id":"research","name":"调研","aliases":["访谈"],"progress":10},
        {"id":"accept","name":"验收","role":"approval","progress":80},
        {"id":"closed","name":"归档","role":"terminal","progress":100}]}}
        """#.utf8))
        let agent = WorkClient(rawValue: "studio")
        for conflict in ["02", "验 收", " CLOS ED "] {
            expectFailure { try store.update { $0.workflow.stages[0].aliases.append(conflict) } }
        }
        let stage = WorkStage(rawValue: "research")
        try store.update {
            $0.workspaces = [.init(id: "notes", path: store.profile.path, projectID: "notes")]
        }
        equal(try JSONEncoder().encode(agent), Data(#""studio""#.utf8))
        equal(try JSONEncoder().encode(stage), Data(#""research""#.utf8))
        equal(config.workflow.resolve("访谈"), stage)
        let ledger = FactoryLedger(root: store.root)
        var update = WorkUpdate()
        update.client = agent
        update.workspace = store.profile.path
        update.title = "核对两份访谈记录"
        update.conversation = "first"
        let first = try ledger.append(update)
        equal(first.stage, stage)
        equal(first.project, "笔记")
        var other = update
        other.client = .codex
        other.project = "笔记"
        let independent = try ledger.append(other)
        equal(independent.taskID == first.taskID, false)
        equal(try ledger.append(update).taskID, first.taskID)
        update.id = first.taskID
        update.conversation = "second"
        update.ask = "需要附上原文吗？"
        equal(try ledger.append(update).stage.rawValue, "accept")
        update.conversation = "first"
        update.ask = nil
        update.state = .done
        try ledger.append(update, closing: true)
        let events = try ledger.histories().first { $0.first?.taskID == first.taskID }!
        equal(events.last?.stage.rawValue, "closed")
        let item = WorkItem(events)!
        equal(item.sources.map(\.conversation), ["first", "second"])
        let groups = StageSummary.group(stages: config.workflow.stages.map(\.stage), tasks: [item], visits: item.visits)
        equal(groups.map { $0.items.count }, [0, 0, 1])
        equal(groups.first?.average, StageVisit.average(stage, in: item.visits))
        var row = object(try JSONEncoder().encode(first))!
        row["stage"] = NSNull()
        row["step"] = "实测验收后部署"
        let historical = try JSONDecoder().decode(WorkEvent.self, from: JSONSerialization.data(withJSONObject: row))
        equal(historical.stage, .verify)
    }

    private func checkDrivers(_ store: ConfigStore) async throws {
        let api = RuntimeProvider(id: "api", name: "接口", driver: .api, endpoint: "https://example.invalid/v1", model: "local")
        let config = try store.update {
            $0.runtime.providers = [api, .init(id: "echo", name: "本地", driver: .cli, command: ["/bin/cat"])]
            $0.runtime.defaultProvider = api.id
            $0.runtime.bindings.polish = "echo"
            $0.agents = [.init(id: "writer", name: "校对", adapter: .cli,
                               dispatchCommand: ["/usr/bin/printf", #"{"ok":true,"conversationId":"draft"}"#])]
            $0.workspaces = [.init(id: "notes", path: store.profile.path, projectID: "notes", agentAliases: ["writer": "校稿"])]
            $0.routing.defaultAgentID = "writer"
        }
        equal(config.runtime.provider(for: .route), api)
        let request = try api.request(messages: [["role": "user", "content": "核对"]])
        equal(request.url?.path, "/v1/chat/completions")
        equal(object(request.httpBody!)?.text("model"), "local")
        equal(try RuntimeProvider.reply(Data(#"{"choices":[{"message":{"content":"完成"}}]}"#.utf8)), "完成")
        let harness = HarnessBridge(home: store.profile)
        let session = try await harness.open(purpose: .polish)
        equal(session.models.isEmpty && session.efforts.isEmpty, true)
        equal(config.runtime.provider(for: .polish)?.accessOptions, [])
        equal(try await harness.prompt(session.id, "核对两次"), "核对两次")
        await harness.shutdown()
        try await checkCLIArguments(store)
        let routes = try BoardRouting(profile: store.profile).options()
        equal(routes.first?.plan.agentID, "writer")
        let candidate = RouterCandidate(client: WorkClient(rawValue: "writer"), folderPath: store.profile.path)
        let routed = try await RouterDispatcher(profile: store.profile, root: store.root)
            .send(candidate, prompt: "汇总本周笔记", attachments: [], title: "汇总本周笔记", mode: "execute")
        equal(try FactoryLedger(root: store.root).latest(for: [routed.taskID]).first?.project, "笔记")
        let board = BoardLedger(root: store.root)
        var input = BoardPinInput()
        input.title = "核对两份笔记"
        input.route = routes[0].plan
        let pin = try board.add(input)
        let sent = try await BoardDispatcher(profile: store.profile).dispatchExecuteVerified(pin: pin)
        equal(sent.conversationID, "draft")
        equal(sent.title, "笔记 · 核对两份笔记")
        equal(try FactoryLedger(root: store.root).latest(for: [sent.taskID]).first?.project, "笔记")
        equal(try board.pin(id: pin.id)?.linkedTaskID, sent.taskID)
        equal(try FactoryLedger(root: store.root).latest(for: [sent.taskID]).first?.client.rawValue, "writer")

        try store.update {
            $0.agents.append(.init(id: "audit", name: "复核", adapter: .codex))
            $0.monitor.dispatchAgentID = "audit"
            $0.workspaces[0].agentAliases["audit"] = "复核"
        }
        let script = store.profile.appending(path: ".gemini/config/skills/codex-relay/scripts/codex_relay.py")
        try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        let thread = UUID().uuidString
        try Data("""
        import json, sys
        args = sys.argv[1:]
        assert args[0] == "new" and args[args.index("--mode")+1] == "execute"
        assert "复核笔记" in sys.stdin.read()
        print(json.dumps({"ok":True, "thread_id":"\(thread)", "verified_in_rollout":True, "via":"app-server"}))
        """.utf8).write(to: script)
        input.title = "复核笔记"
        input.route = try BoardRouting(profile: store.profile).options().first?.plan ?? BoardRoutePlan()
        let audit = try board.add(input)
        let receipt = try await BoardDispatcher(profile: store.profile).dispatchExecuteVerified(pin: audit)
        equal(receipt.route.agentID, "audit")
        equal(receipt.mode, "app-server")
        equal(receipt.conversationID, thread)
        equal(try FactoryLedger(root: store.root).latest(for: [receipt.taskID]).first?.client.rawValue, "audit")
    }

    private func checkCLIArguments(_ store: ConfigStore) async throws {
        let bin = store.profile.appending(path: ".local/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for name in ["claude", "codex"] {
            let executable = bin.appending(path: name)
            try Data("#!/bin/sh\nprintf '%s\\n' \"$@\"\ncat".utf8).write(to: executable)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
            let command = name == "claude" ? [name, "-p"] : [name, "exec", "-"]
            try store.update {
                $0.runtime.providers.append(.init(id: name, name: name, driver: .cli, command: command, model: "sample", effort: "high"))
            }
            let client = HarnessBridge(home: store.profile, provider: name)
            let session = try await client.open()
            let answer = try await client.prompt(session.id, "正文", access: .verify)
            let flags = name == "claude" ? "--permission-mode\nplan" : "--sandbox\nread-only"
            equal(answer.contains(flags) && answer.contains("--model\nsample\n--effort\nhigh") && answer.hasSuffix("正文"), true)
            let polish = try await client.open(purpose: .polish)
            let text = try await client.prompt(polish.id, "润色", access: .full)
            equal(text.contains(name == "claude" ? "--tools\n\n" : "--sandbox\nread-only"), true)
            await client.shutdown()
        }
    }

    private func checkMigration(_ profile: URL) throws {
        let store = ConfigStore(profile: profile)
        let router = store.root.appending(path: "Router")
        let targets = DesktopBridge(profile: profile).directory.appending(path: "targets.json")
        let schedule = BoardSchedule(profile: profile)
        for dir in [router, targets.deletingLastPathComponent(), schedule.file.deletingLastPathComponent()] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let scope = RouterScope(folders: [.init(.antigravity, path: profile.path, alias: "主工作区"),
                                          .init(.codex, path: profile.path, enabled: false)])
        try JSONEncoder().encode(scope).write(to: router.appending(path: "scope.json"))
        let preset = RouterPreset(id: "test", name: "校对", suffix: "保留原文")
        try JSONEncoder().encode([preset]).write(to: router.appending(path: "presets.json"))
        let privateRow = Data(#"""
        {"workspace":"~/Project","keep":12,"targets":[{"name":"旧环境","id":"live","enabled":true,
        "hosts":[{"user":"local-user","password":"isolated-value","ports":[20,21]}],"extra":"原值"}]}
        """#.utf8)
        try privateRow.write(to: targets)
        try Data(#"{"builtin":"schedule","args":["CRON_TZ=Asia/Shanghai 30 1 * * *","保持原文"],"extra":25}"#.utf8)
            .write(to: schedule.file)
        let presetsOnly = ConfigStore(profile: profile.appending(path: "presets-only"))
        let legacy = presetsOnly.root.appending(path: "Router")
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try JSONEncoder().encode([preset]).write(to: legacy.appending(path: "presets.json"))
        equal(try presetsOnly.initialize().routing.presets, [preset])
        let jobOnly = ConfigStore(profile: profile.appending(path: "job-only"))
        let job = BoardSchedule(profile: jobOnly.profile).file
        try FileManager.default.createDirectory(at: job.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: schedule.file, to: job)
        equal(try jobOnly.initialize().monitor.schedule?.minute, 30)
        let config = try store.initialize()
        equal(config.home, "token")
        equal(config.onboardingDismissed, true)
        equal(config.workflow, .v8)
        equal(config.collaboration.loops.map(\.id), ["ag-codex", "ag-solo"])
        equal(config.routing.presets, [preset])
        equal(try RouterScope.read(profile), scope)
        try store.update { value in
            if let index = value.agents.firstIndex(where: { $0.id == "codex" }) {
                value.agents[index].enabled = false
            }
        }
        let visible = try RouterScope.read(profile)!
        equal(visible.folders.count, 1)
        try visible.save(profile: profile)
        equal(try store.load().workspaces.last?.agentAliases["codex"], "")
        equal(config.monitor.defaultWorkspace, "~/Project")
        equal(config.monitor.schedule?.minute, 30)
        equal(try Data(contentsOf: targets), privateRow)
        for data in [try Data(contentsOf: store.file), try store.exportJSON()] {
            let text = String(decoding: data, as: UTF8.self)
            for field in ["hosts", "password", "local-user", "isolated-value"] { equal(text.contains(field), false) }
        }
        let change = Data(#"{"monitor":{"targets":[{"id":"live","name":"新环境","enabled":false}],"schedule":{"hour":4}}}"#.utf8)
        try store.apply(change, dryRun: true)
        equal(try Data(contentsOf: targets), privateRow)
        var external = object(privateRow)!
        var rows = external["targets"] as! [[String: Any]]
        rows.append(["id": "extra", "enabled": true, "name": "外部新增"])
        external["targets"] = rows
        try JSONSerialization.data(withJSONObject: external).write(to: targets)
        let changed = try store.apply(change)
        equal(changed.monitor.environments, [])
        let raw = object(try Data(contentsOf: targets))!
        let row = (raw["targets"] as! [[String: Any]])[0]
        equal(raw.number("keep"), 12)
        let added = (raw["targets"] as! [[String: Any]])[1]
        equal(added["enabled"] as? Bool, true)
        equal(added.text("name"), "外部新增")
        equal(row.text("name"), "新环境")
        equal(row["enabled"] as? Bool, false)
        equal(row.text("extra"), "原值")
        let host = (row["hosts"] as! [[String: Any]])[0]
        equal(host.text("password"), "isolated-value")
        equal(host.text("user"), "local-user")
        equal(host["ports"] as? [Int], [20, 21])
        equal(try schedule.read().time, "04:30")
        try schedule.updateTime(hour: 5, minute: 15)
        equal(try store.initialize().monitor.schedule?.minute, 15)
        let sidecar = object(try Data(contentsOf: schedule.file))!
        equal(sidecar.number("extra"), 25)
        equal((sidecar["args"] as? [String])?.last, "保持原文")
        try store.apply(Data(#"{"monitor":{"schedule":null}}"#.utf8))
        equal(schedule.file.exists, false)
        try store.update { $0.monitor.schedule = config.monitor.schedule }
        equal(try schedule.read().time, "01:30")
        equal(object(try Data(contentsOf: schedule.file))?.number("extra"), 25)
    }
}
