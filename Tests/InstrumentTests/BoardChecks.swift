import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testBoard() throws {
        try checkBoardPlacement()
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
        try require(savedFE.posX == 0 && savedFE.posY == 0, "New pins must wait for the canvas size")
        try checkLegacyPins(ledger, fixture: fixture)

        var be = BoardPinInput()
        be.title = "并发导出连接池阻塞"
        be.kind = .perf
        be.day = "2026-12-27"
        let savedBE = try ledger.add(be, now: now)

        let snap = BoardSnapshot(pins: try ledger.pins(), runs: try ledger.runs(), now: now)
        try require(snap.shouldShowWelcome, "First day visit with unread pins shows welcome")
        let today = snap.canvasEntries(day: snap.today, environment: "")
        try require(today.map(\.id) == [savedFE.id], "Today's pins")
        try require(today.first?.labels(limit: 3) == ["客户集群", "42 次 昨日触发", "18.4s 平均等待"], "Metric chips")
        try require(snap.canvasEntries(day: nil, environment: "线上主站").map(\.id) == [savedBE.id], "Weekly environment")
        try require(try ledger.unreadCount(since: snap.weekStart) == snap.unreadCount, "Sidebar and canvas disagree")
        let moved = try ledger.update(savedFE.id) { $0.posX = 0.18; $0.posY = 1.75 }
        try require(try ledger.pin(id: moved.id)?.posY == 1.75, "A scrolled drop was clamped to the first screen")

        try ledger.setMeta("welcomeSeenDay", value: "2026-12-29")
        let snap2 = BoardSnapshot(pins: try ledger.pins(), runs: try ledger.runs(),
                                  seenWelcomeDay: try ledger.meta("welcomeSeenDay") ?? "", now: now)
        try require(!snap2.shouldShowWelcome, "Welcome card hides after first visit")

        try ledger.update(savedBE.id) { $0.status = .declined; $0.declinedReason = "不叠多余弹窗" }
        equal(try ledger.pins(status: .declined).map(\.declinedReason), ["不叠多余弹窗"])
        let displayed = try ledger.canvasPins(since: snap.weekStart, day: snap.today, memories: false)
        try require(displayed.map(\.id) == [savedFE.id], "Excluded declined and historical pins")
        equal(try ledger.canvasPins(since: snap.weekStart, day: "2026-11-29", memories: true).count, 4)

        try checkAggregation(in: dir, now: now)
        try fixture.prepare()
        try fixture.database(".gemini/antigravity/conversation_summaries.db", "UPDATE conversation_summaries SET last_modified_time=datetime('now')")
        try checkBoardCLI(fixture)
        try BoardDispatcher.wait { try await checkBoardDelivery(fixture, root: dir.appending(path: "delivery")) }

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
        equal(board.readDossier(for: first), "研究原文")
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
        equal(board.readDossier(for: first), "次日证据")
        try board.update(second.id) { $0.status = .declined }
        try require(try board.add(item).id != second.id, "Declined memory must survive aggregation")
    }

    private func checkInspectionScope(_ ledger: BoardLedger, now: Date) throws {
        let old = try ledger.startRun(environments: ["主站"], windows: [], now: now.addingTimeInterval(-10 * 86400))
        try ledger.finishRun(id: old.id, status: "failed")
        let yesterday = try ledger.startRun(environments: ["主站", "客户机"], windows: [], now: now.addingTimeInterval(-86400))
        try ledger.finishRun(id: yesterday.id, status: "failed")
        let retry = try ledger.startRun(environments: ["客户机"], windows: [], now: now.addingTimeInterval(-86300))
        try ledger.finishRun(id: retry.id)
        let active = try ledger.startRun(environments: ["客户机"], windows: [], now: now)
        let runs = try ledger.canvasRuns(since: "2026-12-23", day: old.day)
        let snap = BoardSnapshot(pins: [], runs: runs, now: now)
        try require(snap.inspection(day: old.day, environment: "")?.id == old.id, "Missing historical inspection")
        try require(snap.inspection(day: snap.today, environment: "主站") == nil, "Another environment leaked")
        try require(snap.inspection(day: yesterday.day, environment: "客户机")?.id == retry.id, "Retry did not clear failure")
        try require(snap.inspection(day: yesterday.day, environment: "")?.id == yesterday.id, "Partial retry hid failure")
        try require(snap.inspection(day: nil, environment: "")?.id == active.id &&
                    snap.inspection(day: nil, environment: "主站")?.id == yesterday.id, "Weekly scope or priority")
    }

    private func checkBoardPlacement() throws {
        func check(_ frames: [CGRect], width: CGFloat) throws {
            for (i, frame) in frames.enumerated() {
                try require(frame.minX >= 0 && frame.maxX <= width && frame.minY >= BoardPlacement.top,
                            "Off-canvas card at \(frame)")
                for other in frames.prefix(i) {
                    try require(!frame.insetBy(dx: -18, dy: -18).intersects(other), "Collision \(frame) vs \(other)")
                }
            }
        }
        for width: CGFloat in [748, 968, 1300] {
            for count in [6, 45] {
                let viewport = CGSize(width: width, height: 660)
                let layout = BoardPlacement(viewport: viewport, count: count)
                var pins = (0..<count).map { i in
                    BoardPin(id: String(i), day: "2026-12-29", environment: "示例", kind: .perf,
                             title: i.isMultiple(of: 2) ? "根盘告警" : "任务并发量快速上涨，多个会话占用了全部连接池",
                             posX: i > 5 ? 0.5 : 0, posY: i > 5 ? 0.35 : 0)
                }
                let sizes = pins.enumerated().map { i, pin in
                    CGSize(width: layout.width(for: pin), height: CGFloat(118 + i % 4 * 15))
                }
                let frames = layout.frames(pins: pins, sizes: sizes)
                try require(frames.count == count && frames[0].width < frames[1].width, "Lost cards or natural widths")
                if count == 6 {
                    try require(frames[0].minY != frames[1].minY, "No stagger on an empty canvas")
                } else {
                    try require(frames[0].maxY < viewport.height && frames[1].maxY < viewport.height,
                                "Repeated legacy positions displaced new cards below the first screen")
                }
                try check(frames, width: width)
                let from = frames[0], to = frames[1]
                let offset = CGSize(width: to.midX - from.midX, height: to.midY - from.midY)
                let point = layout.drop(from, translation: offset, among: Array(frames.dropFirst()))
                var dropped = frames
                dropped[0].origin = CGPoint(x: point.x * width - from.width / 2,
                                            y: point.y * viewport.height - from.height / 2)
                try check(dropped, width: width)
                pins[0].posX = point.x
                pins[0].posY = point.y
                let restored = layout.frames(pins: pins, sizes: sizes)
                try require(abs(restored[0].midX - dropped[0].midX) < 1 && abs(restored[0].midY - dropped[0].midY) < 1,
                            "Reopen lost saved position")
                try check(restored, width: width)
                if count > 6, let last = frames.max(by: { $0.maxY < $1.maxY }) {
                    let moved = layout.drop(last, translation: .zero, among: frames.filter { $0 != last })
                    try require(moved.y > 1 && abs(moved.y * viewport.height - last.midY) < 1,
                                "Bottom card jumped into a previous row")
                }
            }
        }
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
            try require(pin?.severity == .p1 && pin?.firstDay == pin?.day && pin?.seenCount == 1 &&
                        pin?.route == BoardRoutePlan() && pin?.steps == [] && pin?.dossierPath == "", "Missing legacy defaults")
            try ledger.update(wire) { $0.posY = 0.8 }
            try require(try ledger.pin(id: wire)?.kind == kind, "Legacy \(wire) did not survive a move")
        }
    }

    private func checkBoardCLI(_ sample: ContextFixture) throws {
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
        equal(try schedule.read().conflicts.map(\.id), ["sync"])
        equal(try run("schedule", "--time", "02:30").text("conflictHint"), "")
        equal(try run("schedule").text("time"), "02:30")
        let file = profile.appending(path: ".gemini/config/sidecars/daily-monitor-board/sidecar.json")
        let changed = object(try Data(contentsOf: file))
        equal(changed?["args"] as? [String], ["CRON_TZ=Asia/Shanghai 30 2 * * *", "unchanged"])
        equal(changed?.number("keep"), 42)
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
        equal(try run("act", "--id", id, "--code-only", "--dry-run").text("mode"), "dry-run")
        equal(try run("verify", "--id", id, "--result", "cleared").text("statusLabel"), "已验真解决")
        let reopened = try run("verify", "--id", id, "--result", "recurred", "--note", "再次出现")
        equal(reopened.text("status"), "unread")
        equal(reopened.text("verificationNote"), "再次出现")
    }

    private func reply(_ bridge: URL, conversation: String, ok: Bool = true) async throws -> Data {
        let queue = bridge.appending(path: "queue")
        for _ in 0..<300 {
            let files = try FileManager.default.contentsOfDirectory(at: queue, includingPropertiesForKeys: nil)
            if let file = files.first(where: { $0.pathExtension == "json" }) {
                let payload = try Data(contentsOf: file)
                let row: [String: Any] = ["ok": ok, "conversationId": conversation, "projectId": "alpha", "error": ok ? "" : "拒绝投递"]
                try PrivateFile.replace(bridge.appending(path: "receipts/" + file.lastPathComponent),
                                        with: JSONSerialization.data(withJSONObject: row))
                return payload
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw Problem("Missing dispatch request")
    }

    private func checkBoardDelivery(_ sample: ContextFixture, root: URL) async throws {
        let profile = sample.profile, path = sample.folder.path
        let routing = BoardRouting(profile: profile)
        let plan = BoardRoutePlan(workspace: path, conversationID: sample.ag)
        equal(routing.resolve(plan, defaultWorkspace: "").action, "send")
        let bridge = profile.appending(path: ".gemini/config/meridian-monitor")
        let dispatch = BoardDispatcher(profile: profile, root: root, workspace: path)
        let board = BoardLedger(root: root), factory = FactoryLedger(root: root)
        var input = BoardPinInput()
        input.title = "验真投递"
        input.issueKey = "receipt"
        input.prodAction = "重启线上服务"
        input.route = plan
        input.media = [WorkMedia(path: try MediaFixture(root).png.path)]
        input.dossierSourcePath = root.appending(path: "note.md").path
        try Data("深研原文".utf8).write(to: URL(fileURLWithPath: input.dossierSourcePath))
        let pin = try board.add(input)
        expectFailure { _ = try dispatch.dispatchExecute(pin: pin) }
        expectFailure { _ = try dispatch.dispatchCollect(environments: [], windows: []) }
        equal(try board.runs(), [])
        for name in ["receipts", "queue"] {
            try FileManager.default.createDirectory(at: bridge.appending(path: name), withIntermediateDirectories: true)
        }
        try Data().write(to: bridge.appending(path: "dispatch-bridge.alive"))
        for (ok, id) in [(false, ""), (true, ""), (true, "wrong")] {
            async let request = reply(bridge, conversation: id, ok: ok)
            do { _ = try await dispatch.dispatchExecuteVerified(pin: pin); preconditionFailure("Unverified delivery") }
            catch let error as Problem { if !ok { equal(error.localizedDescription, "拒绝投递") } }
            _ = try await request
        }
        do { _ = try await dispatch.dispatchCollectVerified(environments: ["示例"], windows: [], receiptTimeout: .milliseconds(50))
            preconditionFailure("Missing receipt") }
        catch let error as Problem { equal(error.localizedDescription.contains("超时"), true) }
        equal(try board.runs().first?.status, "failed")
        equal(try board.pin(id: pin.id), pin)
        equal(try factory.histories().isEmpty, true)

        async let request = reply(bridge, conversation: sample.ag)
        let sent = try await dispatch.dispatchExecuteVerified(pin: pin, userNote: " 保留原稿 ", codeOnly: true)
        let row = object(try await request)!
        equal(row.number("version"), 2)
        equal([row.text("kind"), row.text("action"), row.text("projectId"), row.text("conversationId")], ["board", "send", "alpha", sample.ag])
        equal([row.text("taskId"), row.text("pinId")], [sent.taskID, pin.id])
        let prompt = row.text("prompt")
        try require([sent.taskID, "保留原稿", pin.dossierPath, "read_file", "独立只读复审", "禁止任何生产写操作"].allSatisfy(prompt.contains)
                    && !prompt.contains(input.prodAction) && !prompt.contains("深研原文"), "Unsafe prompt or inline dossier")
        equal(row["attachments"] as? [[String: String]], [["path": pin.media[0].path, "kind": "image", "mimeType": "image/png"]])
        let linked = try board.pin(id: pin.id)!
        equal(linked.status, .active)
        equal([linked.route.conversationID, linked.conversationID, linked.linkedTaskID, linked.userNote], [sample.ag, sample.ag, sent.taskID, "保留原稿"])
        equal(try factory.histories().map { $0.map(\.source.conversation) }, [[sample.ag]])
        var update = WorkUpdate()
        update.id = sent.taskID
        update.progress = 65
        for (state, label) in [(WorkState.needsYou, "等你拍板"), (.blocked, "卡住了"), (.paused, "已暂停"),
                               (.working, "处理中 65%"), (.done, "已合入 · 待复检")] {
            update.state = state
            try factory.append(update)
            let events = try factory.latest(for: [sent.taskID])
            equal(BoardSnapshot(pins: [linked], runs: [], latest: events).entries.first?.deliveryLabel, label)
        }
        var newer = BoardPinInput()
        newer.title = "另一项正在开发"
        try board.update(board.add(newer).id) { $0.status = .active }
        equal(try board.pins(status: .verifying, limit: 1).first?.id, pin.id)
        let reopened = try board.add(input)
        try require(reopened.id == pin.id && reopened.status == .unread && reopened.linkedTaskID.isEmpty
                    && reopened.verificationNote.contains("复发"), "Completed task blocked recurrence")

        try sample.database(".gemini/antigravity/conversation_summaries.db", "UPDATE conversation_summaries SET killed=1")
        let fallback = routing.resolve(plan, defaultWorkspace: "")
        try require(fallback.fellBackToNew && fallback.action == "new" && fallback.plan.workspace == path, "Wrong fallback")
        let preview = try await dispatch.dispatchExecuteVerified(pin: reopened, dryRun: true)
        try require(preview.fellBackToNew && preview.conversationID.isEmpty, "Preview and actual route differ")
        async let retry = reply(bridge, conversation: "new-conversation")
        let solo = BoardRoutePlan(workspace: path, conversationID: sample.ag, collab: .agSolo)
        let next = try await dispatch.dispatchExecuteVerified(pin: reopened, routeOverride: solo, codeOnly: false)
        let approved = object(try await retry)!.text("prompt")
        try require(next.fellBackToNew && approved.contains(input.prodAction) && approved.contains("Antigravity 独立执行"), "Approval scope")
        equal(try board.pin(id: pin.id)?.route.conversationID, "new-conversation")
        async let collection = reply(bridge, conversation: "inspection")
        let run = try await dispatch.dispatchCollectVerified(environments: ["示例"], windows: [])
        equal(object(try await collection)?.text("runId"), run.runID)
        equal(try board.runs().first?.conversationID, "inspection")
        try RouterScope(folders: []).save(profile: profile)
        equal(try routing.options(), [])
        try require(routing.resolve(plan, defaultWorkspace: "").error != nil, "Disabled directory accepted")
    }
}
