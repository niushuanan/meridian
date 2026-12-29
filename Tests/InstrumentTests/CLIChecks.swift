import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testCLI() throws {
        let f = try RelayFixture(), store = f.store
        defer { try? FileManager.default.removeItem(at: f.root) }
        try f.ledger()
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["MERIDIAN_RELEASE_BINARY"] ?? environment["MERIDIAN_TEST_BINARY"] else {
            throw Problem("缺少隔离的命令行测试路径。")
        }
        let binary = URL(fileURLWithPath: path)
        let original = FileStamp(store.auth), database = FileStamp(store.catalog.database)
        let forbidden = [f.key, f.legacy, "rotation-1", "fixture.", "access_token", "refresh_token",
                         "id_token", "OPENAI_API_KEY", "experimental_bearer_token"]
        @discardableResult
        func run(_ args: [String], _ expected: Int32 = 0) throws -> [String: Any] {
            let process = Process(), pipe = Pipe()
            process.executableURL = binary
            process.arguments = args + ["--json"]
            process.currentDirectoryURL = f.root
            process.environment = ["MERIDIAN_TEST_HOME": f.root.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                                   "TMPDIR": FileManager.default.temporaryDirectory.path + "/", "HOME": f.root.path]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = pipe; process.standardError = pipe
            try process.run()
            let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let output = String(decoding: bytes, as: UTF8.self)
            try require(!forbidden.contains(where: output.contains), "CLI 结果包含敏感字段。")
            guard process.terminationStatus == expected, let obj = object(bytes),
                  obj["ok"] as? Bool == (expected == 0), !obj.text("command").isEmpty,
                  let body = obj[expected == 0 ? "data" : "error"] as? [String: Any] else {
                throw Problem("CLI \(args.prefix(2).joined(separator: " ")) 信封或退出码错误，实测 \(process.terminationStatus)。")
            }
            if expected != 0 {
                try require(["code", "message", "hint"].allSatisfy { !body.text($0).isEmpty }, "CLI 错误缺少必要说明。")
            }
            return body
        }

        equal(try run(["--version"]).text("version"), "8.0")
        _ = try f.desktopLimit()
        let limit = try run(["accounts", "check-limit", "--thread", "desktop"])
        equal(limit.text("source"), "rollout")
        equal(limit.text("status"), "failed")
        equal(limit["limitExceeded"] as? Bool, true)
        let status = try run(["status"])
        equal(status.text("version"), "8.0")
        equal(status.number("todayToken"), 0)
        let summary = try run(["token", "summary", "--range", "all", "--client", "codex", "--model", "native", "--cny", "7"])
        equal(summary.number("totalTokens"), 770)
        equal(summary.number("cost"), 98)
        equal((try run(["token", "models", "--top", "1"])["models"] as? [Any])?.count, 1)
        equal((try run(["token", "forecast"])["forecast"] as? [Any])?.count, 30)
        try run(["token", "models", "--top", "zero"], 2)
        try run(["accounts", "switch", "missing"], 3)
        try run(["accounts", "add"], 4)
        try run(["accounts", "refresh", f.bobID], 1)
        equal(try run(["accounts", "list"]).text("activeMode"), "official")
        equal(try run(["accounts", "check-limit", "--thread", f.thread])["limitExceeded"] as? Bool, true)
        equal(try run(["accounts", "auto-switch", "--thread", f.thread], 4).text("code"), "policy_disabled")
        equal(try run(["accounts", "switch", "Limix"], 4).text("code"), "confirmation_required")
        equal(try run(["accounts", "switch", "chat", "--confirm-new-thread"], 4).text("code"), "needs_proxy")
        try run(["accounts", "policy", "--auto-switch", "on", "--switch-mode", "confirm",
                 "--relay-fallback", "on", "--preferred-relay", "limix"])
        equal(try store.settings().autoSwitchOnLimit, true)
        equal(try run(["accounts", "policy"]).text("preferredRelayID"), "limix")
        let policy = ["accounts", "policy"]
        equal(try run(policy).number("switchThresholdPercent"), 0)
        for option in [["--threshold", "100"], ["--threshold", "-1"], ["--account-floor", "x"],
                       ["--account-floor", ":5"], ["--account-floor", f.bobID + ":1.5"]] {
            try run(policy + option, 2)
        }
        try run(policy + ["--threshold", "9", "--account-floor", "missing:12"], 3)
        equal(try store.settings().switchThresholdPercent, 0)
        try run(policy + ["--threshold", "15", "--account-floor", f.bobID + ":68"])
        let saved = try run(policy)
        equal(saved.number("switchThresholdPercent"), 15)
        equal(saved["accountQuotaFloors"] as? [String: Int], [f.bobID: 68])
        let cards = try run(["accounts", "list"])["official"] as? [[String: Any]]
        equal(cards?.first?.number("quotaFloor"), 0)
        equal(cards?.first?.number("effectiveThreshold"), 15)
        equal(cards?.last?.number("quotaFloor"), 68)
        equal(cards?.last?.number("effectiveThreshold"), 68)
        equal(try run(["accounts", "auto-switch", "--thread", f.thread, "--dry-run"]).text("kind"), "relay")
        let cleared = try run(policy + ["--threshold", "0", "--account-floor", f.bobID + ":0"])
        equal(cleared["accountQuotaFloors"] as? [String: Int], [:])
        let preview = try run(["accounts", "auto-switch", "--thread", f.thread, "--dry-run", "--allow-relay"])
        equal(preview["switched"] as? Bool, false)
        equal(preview.text("target"), f.bobID)
        equal(FileStamp(store.auth), original)
        try run(["accounts", "switch", "Limix", "--confirm-new-thread", "--no-restart"])
        equal(try run(["accounts", "current"]).text("mode"), "relay")
        equal(FileStamp(store.auth), original)
        try run(["accounts", "switch", "--restore-official", "--no-restart"])
        try require(try PrivateFile.read(store.config) == f.original, "CLI 还原配置有偏差。")
        let switched = try run(["accounts", "auto-switch", "--thread", f.thread, "--no-restart"])
        equal(switched.text("nextAction"), "resume_same_thread")
        equal(try run(["accounts", "current"]).text("id"), f.bobID)
        // The account fixture already contains real-format rollouts. They must never become tasks.
        try run(["work", "done", "--id", "missing", "--note", "收工啦。"], 1)
        equal(try run(["work", "list"]).number("count"), 0)
        let missing = try run(["work", "update", "--title", "仓库外开单", "--client", "codex"], 1)
        precondition(missing.text("message").contains("--project"))
        let media = try MediaFixture(f.root)
        let start = try run(["work", "update", "--title", "店长访谈", "--project", "体验研究", "--client", "antigravity",
                             "--conversation", "访谈-1", "--conversation-title", "交班清单", "--step", "梳理原话",
                             "--note", "开始读访谈啦。"])
        let id = start.text("id")
        equal(id.count, 8)
        equal(start.text("stage"), "other")
        let next = try run(["work", "--project", "体验研究", "--conversation", "访谈-1", "--progress", "35", "--note", "读完啦！"])
        equal(next.text("id"), id)
        equal(next.text("conversationTitle"), "交班清单")
        try run(["work", "update", "--id", id, "--client", "codex", "--conversation", f.thread, "--step", "列清单",
                 "--state", "needs_you", "--progress", "80", "--ask", "先试一家店好吗？", "--rework"])
        let waiting = try run(["work", "list", "--state", "needs_you", "--project", "体验研究"])
        let task = (waiting["tasks"] as? [[String: Any]])?.first
        equal(task?.text("ask"), "先试一家店好吗？")
        equal(task?.text("stageLabel"), "外轨")
        equal((task?["sources"] as? [Any])?.count, 2)
        equal((task?["steps"] as? [Any])?.count, 2)
        equal(try run(["work", "stats", "--days", "7"]).number("needsYou"), 1)
        try run(["work", "update", "--id", id, "--note", "先把试点清单排好啦。"])
        try run(["work", "update", "--id", id, "--ask", "示例里的 Authorization 字段要隐藏吗？"])
        let done = try run(["work", "done", "--id", id, "--note", "清单验过啦。", "--media", media.png.path, "--stage", "外轨", "--deliverable", "访谈附录",
                            "--workspace", "/tmp/交班 清单", "--branch", "docs/visits", "--mr", "17", "--rework"])
        equal((done["media"] as? [[String: String]])?.first?["caption"], "关键 截图")
        equal(done.number("progress"), 100)
        try run(["work", "done", "--id", id, "--media", media.png.path, "--deliverable", "访谈附录"])
        try run(["work", "done", "--id", id, "--media", media.gif.path], 1)
        try run(["work", "done", "--id", id, "--deliverable", "另一个成果"], 1)
        equal(done.text("stage"), "other")
        equal(try run(["work", "list"]).number("count"), 0)
        let archived = try run(["work", "list", "--state", "done"])["tasks"] as? [[String: Any]]
        equal(archived?.count, 1)
        equal(archived?.first?.text("workspace"), "/tmp/交班 清单")
        equal(archived?.first?.text("branch"), "docs/visits")
        equal(archived?.first?.text("mr"), "17")
        equal(archived?.first?["rework"] as? Bool, true)
        let stats = try run(["work", "stats"])
        equal(stats.number("completed"), 1)
        equal(stats.number("reworked"), 1)
        equal(stats.number("needsYou"), 0)
        for h in ["1", "3", "6", "24"] {
            equal(try run(["work", "feed", "--hours", h, "--project", "体验研究"]).number("count"), 6)
        }
        equal(try run(["digest", "--hours", "3"]).number("completed"), 1)
        for period in ["day", "week", "month"] {
            equal(try run(["digest", period, "--offset", "-1"]).number("completed"), 0)
        }
        let receipt = try run(["work", "update", "--id", "work", "--title", "校验企业", "--project", "Limix", "--client", "codex",
                 "--step", "核实归属", "--stage", "02", "--note", "先试跨企业连接。",
                 "--media", "walkthrough.gif|跨企业拦截", "--media", media.png.path, "--gif", media.gif.path])
        let attached = receipt["media"] as? [[String: String]]
        equal(attached?.compactMap { $0["kind"] }, ["gif", "image"])
        equal(attached?.compactMap { $0["caption"] }, ["跨企业拦截", "关键 截图"])
        try media.discardOriginals()
        try run(["work", "update", "--id", "work", "--media", media.gif.path], 1)
        let checks = try run(["work", "list", "--stage", "本机轻检"])["tasks"] as? [[String: Any]]
        equal(checks?.first?["media"] as? [[String: String]], attached)
        equal(checks?.first?.text("stage"), "check")
        equal(checks?.first?.text("stageLabel"), "自检复审")
        equal(try run(["work", "list", "--stage", "deploy"]).number("count"), 0)
        let feed = try run(["work", "feed", "--project", "Limix"])["events"] as? [[String: Any]]
        equal(feed?.first?["media"] as? [[String: String]], attached)
        equal(feed?.first?.text("stageLabel"), "自检复审")
        try run(["work", "update", "--id", "work", "--stage", "bad"], 2)
        try run(["work", "done", "--id", "work", "--note", "验过了", "--stage", "08"], 2)
        try run(["work", "list", "--stage", "missing"], 2)
        try run(["work", "update", "--id", "work", "--progress", "101"], 2)
        try run(["digest", "--hours", "2"], 2)
        try run(["digest", "week", "--hours", "3"], 2)
        try run(["memory", "--top", "3"])
        for tab in ["token", "accounts", "pipeline", "memory", "digest", "commands"] {
            equal(try run(["open", tab, "--dry-run"]).text("tab"), tab)
        }
        try run(["open", "agent", "--dry-run"], 2)
        try run(["ask", "只读"], 1)
        try run(["pipeline", "brief"], 2)
        try testMCP(binary: binary, root: f.root, forbidden: forbidden, archivedID: id)
        try run(["work", "done"], 2)
        let manual = try run(["work", "done", "--id", "work"])
        equal(manual.text("note"), "已标记收工")
        equal(manual.text("state"), "done")
        equal(manual.number("progress"), 100)
        try run(["work", "done", "--id", "work"])
        try run(["work", "done", "--id", "work", "--deliverable", "收工后的成果"], 1)
        equal(try run(["work", "list"]).number("count"), 0)
        let git = f.root.appending(path: ".git")
        let tree = f.root.appending(path: "limix-wt-exam-apps-overhaul")
        let nested = tree.appending(path: "Sources/UI")
        let metadata = f.root.appending(path: "limix-mono/.git/worktrees/linked")
        for folder in [git, nested, metadata] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("ref: refs/heads/main\n".utf8).write(to: git.appending(path: "HEAD"))
        for name in ["/", ".git"] {
            try run(["work", "update", "--project", name, "--workspace", f.root.path, "--title", "核对项目名", "--client", "codex"], 1)
        }
        try Data("gitdir: ../limix-mono/.git/worktrees/linked\n".utf8).write(to: tree.appending(path: ".git"))
        try Data("../..\n".utf8).write(to: metadata.appending(path: "commondir"))
        try Data("ref: refs/heads/feature/ui\n".utf8).write(to: metadata.appending(path: "HEAD"))
        let opened = try run(["work", "update", "--client", "antigravity",
                              "--conversation", "A", "--title", "核对导出", "--workspace", nested.path, "--stage", "实测验收"])
        equal(opened.text("project"), "Limix")
        equal(opened.text("branch"), "feature/ui")
        let same = try run(["work", "update", "--project", tree.lastPathComponent, "--workspace", nested.path,
                            "--conversation", "A", "--client", "codex"])
        equal(same.text("id"), opened.text("id"))
        let linked = f.root.appending(path: "linked")
        try FileManager.default.moveItem(at: tree, to: linked)
        for args in [[], ["--project", "LINKED"], ["--project", linked.path]] {
            let inferred = try run(["work", "update", "--workspace", linked.path, "--conversation", "A",
                                    "--title", "核对导出", "--client", "codex"] + args)
            equal(inferred.text("project"), "Limix")
            equal(inferred.text("id"), opened.text("id"))
        }
        let domain = try run(["work", "update", "--workspace", linked.path, "--project", "门店体验",
                              "--conversation", "store", "--title", "询问店长", "--client", "codex"])
        equal(domain.text("project"), "门店体验")
        equal(domain.text("branch"), "feature/ui")
        equal(try run(["work", "update", "--conversation", "store"]).text("id"), domain.text("id"))
        try run(["work", "done", "--id", domain.text("id")])
        let bare = f.root.appending(path: "repos/NovaChat.git")
        try FileManager.default.createDirectory(at: bare, withIntermediateDirectories: true)
        try Data(bare.path.utf8).write(to: metadata.appending(path: "commondir"))
        let inferred = try run(["work", "update", "--project", "  ", "--workspace", linked.path,
                                "--title", "预览改动", "--client", "codex"])
        equal(inferred.text("project"), "NovaChat")
        equal(inferred.text("branch"), "feature/ui")
        try run(["work", "done", "--id", inferred.text("id")])
        try Data("../..\n".utf8).write(to: metadata.appending(path: "commondir"))
        let handoff = try run(["work", "update", "--id", opened.text("id"), "--project", "Meridian", "--client", "codex",
                               "--conversation", "C", "--stage", "verify", "--ask", "可以发布吗？"])
        equal(handoff.text("project"), "Limix")
        equal(handoff.text("branch"), "feature/ui")
        equal(handoff.text("stage"), "ok")
        for alias in ["Limix", " LiMiX-MONO ", "LIMIX", "limix-wt-foo", "~/AGI/limix-mono.git"] {
            let filter = ["--project", alias]
            let list = try run(["work", "list", "--stage", "05"] + filter)
            equal(list.number("count"), 1)
            equal((list["tasks"] as? [[String: Any]])?.first?.text("id"), opened.text("id"))
            let feed = try run(["work", "feed"] + filter)["events"] as? [[String: Any]]
            equal(feed?.map { $0.text("project") }, Array(repeating: "Limix", count: 8))
            equal(try run(["work", "stats"] + filter).number("needsYou"), 1)
            let digest = try run(["digest", "--hours", "1"] + filter)["tasks"] as? [[String: Any]]
            equal(digest?.map { $0.text("id") }, [opened.text("id"), "work"])
        }
        let move = ["work", "update", "--id", opened.text("id"), "--workspace"]
        let moved = try run(move + [f.root.path])
        equal(moved.text("branch"), "main")
        equal(moved.text("project"), "Limix")
        // The main limix-mono checkout lacks a HEAD, so keep the last known branch.
        equal(try run(move + [f.root.appending(path: "limix-mono").path]).text("branch"), "main")
        let returned = try run(["work", "update", "--project", "limix", "--conversation", "A", "--state", "working",
                                "--workspace", linked.path, "--branch", "release/next", "--stage", "送审预检"])
        equal(returned.text("id"), opened.text("id"))
        equal(returned.text("branch"), "release/next")
        equal(try run(["work", "done", "--id", opened.text("id")]).text("branch"), "release/next")
        let local = try run(["work", "update", "--project", "MERIDIAN", "--title", "本地验收", "--client", "codex"])
        equal(local.text("project"), "Meridian")
        equal(local.text("branch"), "main")
        equal(try run(["work", "feed", "--project", "meridian"]).number("count"), 1)
        let digest = try run(["digest", "--hours", "1", "--project", "  MERIDIAN "])
        equal((digest["tasks"] as? [[String: Any]])?.first?.text("id"), local.text("id"))
        try run(["work", "done", "--id", local.text("id")])
        let originalTask = try run(["work", "update", "--project", "Limix", "--title", "核对旧账", "--client", "antigravity"])
        try run(["work", "update", "--id", originalTask.text("id"), "--client", "codex", "--conversation", "handoff"])
        let ledger = FactoryLedger(root: f.root.appending(path: "Library/Application Support/BigBrother"))
        try f.sql(ledger.file, """
            UPDATE events SET project='Meridian', body=json_set(body,'$.project','Meridian')
            WHERE seq=(SELECT max(seq) FROM events)
            """)
        equal(try ledger.active().map(\.project), ["Limix"])
        for (query, key, count) in [(["work", "list"], "tasks", 1), (["work", "feed"], "events", 2),
                                    (["digest", "--hours", "1"], "tasks", 1)] {
            let rows = try run(query + ["--project", "limix-mono"])[key] as? [[String: Any]]
            let task = rows?.filter { $0.text("id") == originalTask.text("id") }
            equal(task?.map { $0.text("project") }, Array(repeating: "Limix", count: count))
        }
        let other = try run(["work", "update", "--project", "Meridian", "--conversation", "handoff",
                             "--title", "核对新账", "--client", "codex"])
        precondition(other.text("id") != originalTask.text("id"))
        let restored = try run(["work", "update", "--project", "limix-mono", "--conversation", "handoff"])
        equal(restored.text("id"), originalTask.text("id"))
        equal(restored.text("project"), "Limix")
        print("PASS Work handoff · workspace changes, branch priority, original project after drift, ask and queries")
        try run(["skill", "install", "--target", "all"])
        let installed = try run(["skill", "check", "--target", "all"])
        equal(installed["duplicate"] as? Bool, false)
        equal(installed["codex"] as? Bool, true)
        equal(installed["antigravity"] as? Bool, true)
        let codex = f.root.appending(path: ".codex/skills/meridian")
        let skill = codex.appending(path: "SKILL.md")
        let shared = try Data(contentsOf: f.root.appending(path: ".gemini/config/skills/meridian/SKILL.md"))
        equal(try Data(contentsOf: skill), shared)
        precondition(!codex.appending(path: "meridian_quota_recover.py").exists)
        try Data("旧版".utf8).write(to: skill)
        equal(try run(["skill", "check", "--target", "all"], 3).text("code"), "skill_missing")
        try run(["skill", "check", "--target", "antigravity"])
        try run(["skill", "install", "--target", "codex"])
        equal(try Data(contentsOf: skill), shared)
        try run(["skill", "check"])
        let duplicate = f.root.appending(path: ".agents/skills/meridian")
        precondition(!duplicate.exists)
        try FileManager.default.createDirectory(at: duplicate, withIntermediateDirectories: true)
        equal(try run(["skill", "check"], 4).text("code"), "duplicate_skill")
        equal(FileStamp(store.catalog.database), database)
        if environment["MERIDIAN_RELEASE_BINARY"] != nil {
            let controller = f.root.appending(path: ".gemini/config/skills/meridian/meridian_quota_recover.py")
            try require(try Data(contentsOf: controller) == Data(contentsOf: Self.scratch.appending(path: controller.lastPathComponent)),
                        "安装的切号脚本和源码不一致。")
            try testSignedRecovery(binary, controller: controller)
        }
        print("PASS CLI · work update, handoff, feed, stats, summary, desktop task_complete, isolated binary, interactive DSH commands, statuses 0–4, no credentials, actual switch/restore, shared skill, repair and duplicate guard")
    }

    private func testSignedRecovery(_ binary: URL, controller: URL) throws {
        let f = try RelayFixture(), store = f.store
        defer { try? FileManager.default.removeItem(at: f.root) }
        let active = try store.storeCurrent()
        try store.cache(Quota([.init(18000, remaining: 0), .init(604800, remaining: 70)]), for: active)
        try store.updateSettings { $0.autoSwitchOnLimit = true; $0.fallbackToRelay = true; $0.switchThresholdPercent = 15 }
        try f.sql(f.history, """
            INSERT INTO thread_turns VALUES ('busy', 'last', 1, 'failed', '{"message":"servers overloaded"}');
            INSERT INTO thread_turns VALUES ('done', 'last', 1, 'completed', NULL);
            """)
        let child = Process(), pipe = Pipe()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        child.arguments = ["QuotaRecoveryChecks.py", controller.path]
        child.currentDirectoryURL = Self.scratch
        child.environment = ["MERIDIAN_RELEASE_BINARY": binary.path, "MERIDIAN_TEST_HOME": f.root.path,
                             "RECOVERY_THREAD": f.thread, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                             "HOME": f.root.path, "TMPDIR": FileManager.default.temporaryDirectory.path + "/",
                             "PYTHONDONTWRITEBYTECODE": "1"]
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = pipe; child.standardError = pipe
        try child.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        child.waitUntilExit()
        try require(child.terminationStatus == 0 && output.hasPrefix("PASS Quota recovery"), "外部限额恢复联测失败。")
        try require(try PrivateFile.read(store.auth) == f.bob, "外部续跑没有保留目标官方登录。")
        equal(store.discover().activeRelayID, "limix")
        print("PASS Quota recovery · signed CLI, switch-only on completion, resume on limit, dry run, overload, simulated desktop and delivery")
    }
}
