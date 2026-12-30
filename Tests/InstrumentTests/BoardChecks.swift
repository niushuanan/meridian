import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testBoard() async throws {
        let fixture = ContextFixture()
        let dir = fixture.profile
        defer { try? FileManager.default.removeItem(at: dir) }

        let ledger = BoardLedger(root: dir)
        try require(try ledger.pins().isEmpty && !ledger.file.exists, "Read-only query must not create DB")

        let now = BoardClock.date(from: "2026-12-29")!
        try checkInspectionScope(BoardLedger(root: dir.appending(path: "dates")), now: now)
        var fe = BoardPinInput()
        fe.title = "对话长任务等待缺乏阶段提示"
        fe.environment = "客户集群"
        fe.summary = "42 次卡顿 · 18.4s"
        fe.metrics = [.init("42 次", "昨日触发"), .init("18.4s", "平均等待")]
        fe.origin = "12月19日前端重构气泡时去掉了长条 loading，跨店查询慢时界面一片空白。"
        let savedFE = try ledger.add(fe, now: now)
        try require(savedFE.origin == fe.origin, "Origin explanation should persist")
        try checkLegacyPins(ledger, fixture: fixture)

        var be = BoardPinInput()
        be.title = "并发导出连接池阻塞"
        be.environment = "线上主站"
        be.kind = .perf
        be.day = "2026-12-27"
        let savedBE = try ledger.add(be, now: now)

        let run = try ledger.startRun(environments: ["客户集群"], windows: ["昨晚全天"], now: now)
        _ = try ledger.finishRun(id: run.id, status: "done", pinCount: 2, now: now)

        let snap = BoardSnapshot(pins: try ledger.pins(), runs: try ledger.runs(), earliestDay: try ledger.earliestDay(), now: now)
        try require(try ledger.earliestDay() == "2026-11-29" && snap.earliestDay == "2026-11-29" && snap.hasHistory,
                    "Earliest board day")
        let singleDay = BoardSnapshot(pins: [savedFE], runs: [run], now: now)
        try require(singleDay.earliestDay == singleDay.today && !singleDay.hasHistory && singleDay.historyDays == [singleDay.today],
                    "Single-day board must not invent earlier history")
        try require(snap.shouldShowWelcome, "First day visit with unread pins shows welcome")
        let today = snap.canvasEntries(day: snap.today, environment: "")
        try require(today.map(\.id) == [savedFE.id], "Today's pins")
        try require(today.first?.signal(limit: 2) == "42 次 昨日触发 · 18.4s 平均等待", "Metric values and units")
        try require(snap.canvasEntries(day: nil, environment: "线上主站").map(\.id) == [savedBE.id], "Weekly environment")
        try require(try ledger.unreadCount(since: snap.weekStart) == snap.unreadCount, "Sidebar and canvas disagree")
        try ledger.setMeta("welcomeSeenDay", value: "2026-12-29")
        let snap2 = BoardSnapshot(pins: try ledger.pins(), runs: try ledger.runs(),
                                  seenWelcomeDay: try ledger.meta("welcomeSeenDay") ?? "", now: now)
        try require(!snap2.shouldShowWelcome, "Welcome card hides after first visit")

        try ledger.update(savedBE.id) { $0.status = .declined; $0.declinedReason = "不叠多余弹窗" }
        equal(try ledger.pins(status: .declined).map(\.declinedReason), ["不叠多余弹窗"])
        let scoped = try ledger.canvasPins(since: snap.weekStart, day: snap.today)
        let displayed = BoardSnapshot(pins: scoped, runs: [], now: now).canvasEntries(day: nil, environment: "")
        try require(scoped.count == 2 && displayed.map(\.id) == [savedFE.id], "Excluded declined and historical pins")
        equal(try ledger.canvasPins(since: snap.weekStart, day: "2026-11-29").count, 4)

        try checkAggregation(in: dir, now: now)
        try checkVerifiedDays(BoardLedger(root: dir.appending(path: "verified")), now: now)
        try fixture.prepare()
        try fixture.database(".gemini/antigravity/conversation_summaries.db", "UPDATE conversation_summaries SET last_modified_time=datetime('now')")
        let monitor = DesktopBridge(profile: dir).directory
        try FileManager.default.createDirectory(at: monitor, withIntermediateDirectories: true)
        try Data(#"{"targets":[{"name":"示例"}]}"#.utf8).write(to: monitor.appending(path: "targets.json"))
        try await checkBoardCLI(fixture)
        try await checkBoardDelivery(fixture, root: dir.appending(path: "delivery"))

        try require(Message.destination("board")?.page == .board, "Destination resolves board")
        try require(Message.destination(URL(string: "meridian://board?id=abc")!)?.id == "pin:abc", "URL routes pin")
        print("PASS Board · legacy SQLite, aggregation, dossiers, rechecks, schedule, routing, v2 receipts and CLI")
    }

    private func checkAggregation(in dir: URL, now: Date) throws {
        let board = BoardLedger(root: dir)
        let source = dir.appending(path: "source.md")
        try Data("研究原文".utf8).write(to: source)
        var item = BoardPinInput()
        item.issueKey = "export"
        item.title = "导出卡住"
        item.proposal = " 定位 → 修复 → 验证 "
        item.dossierSourcePath = source.path
        let first = try board.add(item, now: now)
        equal(first.resolvedSteps, ["定位", "修复", "验证"])
        equal(first.dossierPath, board.directory.appending(path: "dossiers/\(first.id).md").path)
        equal(try FileManager.default.attributesOfItem(atPath: first.dossierPath)[.posixPermissions] as? Int, 0o600)
        try FileManager.default.removeItem(at: source)
        equal(try board.readDossier(for: first), "研究原文")
        expectFailure { try board.add(item) }
        equal(try board.pin(id: first.id), first)
        try Data("次日证据".utf8).write(to: source)
        item.steps = ["限制并发"]
        item.metrics = [.init("12", "请求")]
        item.evidence = "队列积压"
        item.route = BoardRoutePlan(workspace: dir.path, collab: .agSolo)
        let second = try board.add(item, now: now.addingTimeInterval(86400))
        equal([second.id, second.firstDay, second.day], [first.id, first.day, "2026-12-30"])
        equal(second.seenCount, 2)
        equal(second.resolvedSteps, item.steps)
        equal(second.route, item.route)
        equal(second.metrics, item.metrics)
        equal(second.evidence, item.evidence)
        equal(try board.readDossier(for: first), "次日证据")
        var other = item
        other.environment = "客户集群"
        other.prodAction = "调整客户机并发"
        let separate = try board.add(other, now: now)
        try require(separate.id != second.id && separate.seenCount == 1, "Same key merged different environments")
        equal(try board.pin(id: second.id), second)
        equal(try board.add(other, now: now.addingTimeInterval(86400)).id, separate.id)
        other.id = second.id
        other.environment = "第三站"
        expectFailure { try board.add(other) }
        try board.update(second.id) { $0.status = .declined }
        try require(try board.add(item).id != second.id, "Declined memory must survive aggregation")
    }

    private func checkVerifiedDays(_ board: BoardLedger, now: Date) throws {
        var item = BoardPinInput()
        item.title = "跨日复检"
        item.day = "2026-11-20"
        item.environment = "主站"
        let pin = try board.add(item)
        do {
            try board.verify(id: pin.id, cleared: true)
            preconditionFailure("Unreviewed discovery marked resolved")
        } catch let error as Problem { equal(error.localizedDescription.contains("待审阅"), true) }
        equal(try board.pin(id: pin.id), pin)
        try board.update(pin.id) { $0.status = .verifying }
        let resolved = try board.verify(id: pin.id, cleared: true, now: now)
        equal([resolved.firstDay, resolved.day, resolved.verifiedDay], [pin.day, pin.day, "2026-12-29"])
        let pins = try board.canvasPins(since: "2026-12-23", day: "2026-12-28")
        let snap = BoardSnapshot(pins: pins, runs: [], now: now)
        equal(snap.verifiedCount(day: snap.today, environment: "主站"), 1)
        equal(snap.verifiedCount(day: snap.today, environment: "客户机"), 0)
        equal(snap.verifiedCount(day: pin.day, environment: ""), 0)
        equal(snap.verifiedCount(day: nil, environment: ""), 1)
        equal(try board.canvasPins(since: "2027-01-01", day: snap.today), [resolved])
        var legacy = resolved
        legacy.verifiedDay = ""
        equal(BoardSnapshot(pins: [legacy], runs: []).verifiedCount(day: pin.day, environment: ""), 1)
    }

    private func checkInspectionScope(_ ledger: BoardLedger, now: Date) throws {
        let old = try ledger.startRun(environments: ["主站"], windows: [], now: now.addingTimeInterval(-10 * 86400))
        try ledger.finishRun(id: old.id, status: "failed")
        let yesterday = try ledger.startRun(environments: ["主站", "客户机"], windows: [], now: now.addingTimeInterval(-86400))
        try ledger.finishRun(id: yesterday.id, status: "failed")
        let retry = try ledger.startRun(environments: ["客户机"], windows: [], now: now.addingTimeInterval(-86300))
        try ledger.finishRun(id: retry.id)
        let active = try ledger.startRun(environments: ["客户机"], windows: [], now: now)
        equal(try ledger.earliestDay(), old.day)
        let runs = try ledger.canvasRuns(since: "2026-12-23", day: old.day)
        let snap = BoardSnapshot(pins: [], runs: runs, now: now)
        try require(snap.inspection(day: old.day, environment: "")?.id == old.id, "Missing historical inspection")
        try require(snap.inspection(day: snap.today, environment: "主站") == nil, "Another environment leaked")
        try require(snap.inspection(day: yesterday.day, environment: "客户机")?.id == retry.id, "Retry did not clear failure")
        let missed = snap.inspection(day: yesterday.day, environment: "")
        try require(missed?.id == yesterday.id && missed?.environments == ["主站"], "Partial retry hid failure or retained a recovered target")
        try require(snap.inspection(day: nil, environment: "", now: now)?.id == active.id &&
                    snap.inspection(day: nil, environment: "主站")?.id == yesterday.id, "Weekly scope or priority")
        let completed = BoardRun(id: "latest", day: snap.today, environments: ["客户机"], windows: [],
                                 status: "done", startedAt: now.addingTimeInterval(120))
        let newer = BoardSnapshot(pins: [], runs: [active, completed], now: now)
        equal(newer.inspection(day: snap.today, environment: "", now: now.addingTimeInterval(180))?.id, "latest")
        equal(snap.inspection(day: snap.today, environment: "", now: now.addingTimeInterval(14401)), nil)
        var partial = active
        partial.environments.append("主站")
        let mixed = BoardSnapshot(pins: [], runs: [completed, partial], now: now)
        equal(mixed.inspection(day: snap.today, environment: "客户机", now: now)?.id, "latest")
        equal(mixed.inspection(day: snap.today, environment: "主站", now: now)?.id, partial.id)
        var morning = active, afternoon = completed
        morning.windows = ["08:00–10:00"]
        afternoon.windows = ["14:00–16:00"]
        var split = BoardSnapshot(pins: [], runs: [morning, afternoon], now: now)
        equal(split.inspection(day: snap.today, environment: "客户机", now: now)?.id, morning.id)
        equal(split.inspection(day: snap.today, environment: "", now: now.addingTimeInterval(14401))?.id, afternoon.id)
        split.runs[1].windows.append(contentsOf: afternoon.windows)
        equal(split.inspection(day: snap.today, environment: "", now: now)?.id, morning.id)
        split.runs[0].windows.append(contentsOf: morning.windows)
        equal(split.inspection(day: snap.today, environment: "", now: now)?.id, afternoon.id)
    }

    private func checkLegacyPins(_ ledger: BoardLedger, fixture: ContextFixture) throws {
        for (old, wire) in [("agCodex", "ag-codex"), ("agSolo", "ag-solo")] {
            for raw in [old, wire] {
                let mode = try JSONDecoder().decode(BoardCollabMode.self, from: Data("\"\(raw)\"".utf8))
                equal(try JSONEncoder().encode(mode), Data("\"\(wire)\"".utf8))
            }
        }
        for (wire, kind) in [("backend", BoardPinKind.error), ("frontend", .ux)] {
            let legacy = """
                {"id":"\(wire)","day":"2026-11-29","environment":"示例","kind":"\(wire)","title":"旧记录","posX":0.4,"posY":0.2}
                """
            let sql = "INSERT INTO pins VALUES ('\(wire)', '2026-11-29', 'unread', 0, CAST('\(legacy)' AS BLOB))"
            try fixture.database("Monitor/board.sqlite", sql)
            let pin = try ledger.pin(id: wire)
            try require(pin?.kind == kind && pin?.origin == "" && pin?.posX == 0.4, "Legacy \(wire) did not decode")
            try require(pin?.severity == .p1 && pin?.firstDay == pin?.day && pin?.verifiedDay == "" && pin?.seenCount == 1 &&
                        pin?.route == BoardRoutePlan() && pin?.steps == [] && pin?.dossierPath == "", "Missing legacy defaults")
            try ledger.update(wire) { $0.posY = 0.8 }
            try require(try ledger.pin(id: wire)?.kind == kind, "Legacy \(wire) did not survive a move")
        }
    }

    private func checkBoardCLI(_ sample: ContextFixture) async throws {
        let profile = sample.profile
        func run(_ args: String...) throws -> [String: Any] {
            let process = Process(), pipe = Pipe()
            let env = ProcessInfo.processInfo.environment
            guard let binary = env["MERIDIAN_TEST_BINARY"] ?? env["MERIDIAN_RELEASE_BINARY"] else { throw Problem("Missing CLI") }
            process.executableURL = URL(fileURLWithPath: binary)
            process.arguments = ["board"] + args + ["--json"]
            process.environment = ["MERIDIAN_TEST_HOME": profile.path, "HOME": profile.path, "TMPDIR": FileManager.default.temporaryDirectory.path]
            process.standardOutput = pipe
            try process.run()
            let result = object(pipe.fileHandleForReading.readDataToEndOfFile())
            process.waitUntilExit()
            guard process.terminationStatus == 0, let row = result?["data"] as? [String: Any] else {
                throw Problem("Board CLI failed: \(args[0])")
            }
            return row
        }

        let schedule = BoardSchedule(profile: profile)
        expectFailure { try schedule.updateTime(hour: 3, minute: 0) }
        for (name, cron) in [("daily-monitor-board", "0 3 * * *"), ("sync", "0 5 * * *"), ("monthly", "0 4 1 * *")] {
            let folder = profile.appending(path: ".gemini/config/sidecars/" + name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let json = #"{"builtin":"schedule","args":["CRON_TZ=Asia/Shanghai \#(cron)","unchanged"],"keep":42}"#
            try Data(json.utf8).write(to: folder.appending(path: "sidecar.json"))
        }
        let initial = try schedule.read()
        try require(initial.unassessed.count == 1 && initial.unassessed.first?.contains("monthly") == true, "月度任务没有出现在排班清单")
        equal(initial.preview(hour: 4, minute: 0).unassessed, initial.unassessed)
        equal(initial.conflicts.map(\.id), ["sync"])
        equal(initial.preview(hour: 2, minute: 30).conflictHint, "")
        let behind = initial.preview(hour: 5, minute: 5)
        equal(behind.conflicts.map(\.id), ["sync"])
        equal(behind.suggestion?.time, "05:35")
        equal((behind.record["slots"] as? [[String: Any]])?.first?["conflicts"] as? Bool, true)
        let midnight = BoardScheduleState(hour: 0, minute: 5, timeZone: initial.timeZone,
            slots: [.init(id: "night", name: "夜间同步", hour: 23, minute: 35, timeZone: initial.timeZone)])
        equal(midnight.conflicts.count, 1)
        equal(midnight.suggestion?.time, "00:10")
        equal(initial.preview(hour: 3, minute: 0).conflictHint, initial.conflictHint)
        equal(try schedule.read().time, "03:00")
        equal(try run("schedule", "--time", "02:30").text("conflictHint"), "")
        let enabled = try run("schedule")
        equal(enabled.text("time"), "02:30")
        equal(enabled["enabled"] as? Bool, true)
        equal(enabled["unassessed"] as? [String], initial.unassessed)
        let file = schedule.file
        let changed = object(try Data(contentsOf: file))
        equal(changed?["args"] as? [String], ["CRON_TZ=Asia/Shanghai 30 2 * * *", "unchanged"])
        equal(changed?.number("keep"), 42)
        try FileManager.default.moveItem(at: file, to: schedule.pausedFile)
        let paused = try run("schedule")
        equal(paused["enabled"] as? Bool, false)
        equal(paused.text("time"), "02:30")
        equal(paused["unassessed"] as? [String], initial.unassessed)
        let rescheduled = try run("schedule", "--time", "06:45")
        equal(rescheduled["enabled"] as? Bool, false)
        equal(try run("schedule").text("time"), "06:45")
        equal(file.exists, false)
        let kept = object(try Data(contentsOf: schedule.pausedFile))
        equal(kept?["args"] as? [String], ["CRON_TZ=Asia/Shanghai 45 6 * * *", "unchanged"])
        equal(kept?.number("keep"), 42)
        try FileManager.default.moveItem(at: schedule.pausedFile, to: file)
        var template = changed!
        template["display_name"] = "每日 02:00 监控画板深度巡检"
        template["description"] = "每天 02:00（Asia/Shanghai）启动 2–3 小时的只读巡检。复检昨日修复。"
        let legacy = "执行 02:00 监控画板深度巡检。允许用 2–3 小时查透高价值问题，05:00 前收尾，避开 05:30 磁盘清理。只读取证。"
        template["args"] = ["30 2 * * *", "agentapi", "--", legacy]
        try JSONSerialization.data(withJSONObject: template).write(to: file)
        try schedule.updateTime(hour: 9, minute: 10)
        let migrated = object(try Data(contentsOf: file))!
        let args = migrated["args"] as! [String]
        equal(Array(args.prefix(3)), ["10 9 * * *", "agentapi", "--"])
        try require(migrated.text("display_name") == "每日监控看板深度巡检" &&
                    args[3].hasPrefix("按当前排班启动监控看板深度巡检。") && !migrated.text("description").contains("02:00") &&
                    args[3].contains("meridian board schedule --json") && args[3].hasSuffix("只读取证。") &&
                    !args[3].contains("05:00") && !args[3].contains("02:00"), "Schedule copy kept a fixed window")
        equal(try run("routes").number("count"), 2)
        let pin = try run("add", "--title", "导出", "--issue-key", "export", "--severity", "p0", "--step", "看日志",
                          "--step", "改代码", "--collab", "agSolo", "--route-workspace", sample.folder.path,
                          "--route-conv", sample.ag, "--route-conv-title", "扫码方式", "--prod-action", "更新配置")
        equal(pin["steps"] as? [String], ["看日志", "改代码"])
        equal(pin.text("severity"), "p0")
        equal((pin["route"] as? [String: Any])?.text("collab"), "ag-solo")
        let standard = try run("add", "--title", "排查", "--collab", "ag-codex")
        equal((standard["route"] as? [String: Any])?.text("collab"), "ag-codex")
        let id = pin.text("id")
        equal(try run("act", "--id", id, "--code-only", "--dry-run").text("prodAction"), "")
        expectFailure { _ = try run("act", "--id", id, "--code-only", "--confirm-prod", "--dry-run") }
        expectFailure { _ = try run("verify", "--id", id, "--result", "cleared") }
        let bridge = profile.appending(path: ".gemini/config/meridian-monitor")
        for name in ["receipts", "queue"] {
            try FileManager.default.createDirectory(at: bridge.appending(path: name), withIntermediateDirectories: true)
        }
        let heartbeat = bridge.appending(path: "dispatch-bridge.alive")
        try Data().write(to: heartbeat)
        defer { try? FileManager.default.removeItem(at: heartbeat) }
        for confirm in [false, true] {
            async let reply = boardReply(bridge, conversation: sample.ag)
            let result = try confirm ? run("act", "--id", id, "--confirm-prod") : run("act", "--id", id)
            let prompt = object(try await reply)!.text("prompt")
            equal(result.text("prodAction"), confirm ? "更新配置" : "")
            equal(prompt.contains("更新配置"), confirm)
            equal(prompt.contains("禁止任何生产写操作"), !confirm)
            let cleared = try run("verify", "--id", id, "--result", "cleared")
            equal(cleared.text("statusLabel"), "已验真解决")
            equal(cleared.text("verifiedDay"), BoardClock.dayKey())
            let reopened = try run("verify", "--id", id, "--result", "recurred", "--note", "再次出现")
            equal([reopened.text("status"), reopened.text("verificationNote"), reopened.text("verifiedDay")],
                  ["unread", "再次出现", ""])
        }
    }
}
