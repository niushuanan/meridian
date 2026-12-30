import Foundation
import SQLite3
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testBoard() throws {
        try checkBoardPlacement()
        let dir = Self.scratch.appending(path: "board-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let ledger = BoardLedger(root: dir)
        try require(try ledger.pins().isEmpty, "Fresh board ledger should be empty without creating sqlite")
        try require(!FileManager.default.fileExists(atPath: ledger.file.path), "Read-only query must not create DB")

        let now = BoardClock.date(from: "2026-12-29")!
        try checkInspectionScope(BoardLedger(root: dir.appending(path: "dates")), now: now)
        var fe = BoardPinInput()
        fe.title = "对话长任务等待缺乏阶段提示"
        fe.environment = "客户集群"
        fe.kind = .ux
        fe.day = "2026-12-29"
        fe.summary = "42 次卡顿 · 18.4s"
        fe.metrics = [.init("42 次", "昨日触发"), .init("18.4s", "平均等待")]
        fe.evidence = "等待超 8s 高频重发"
        fe.origin = "12月19日前端重构气泡时去掉了长条 loading，跨店查询慢时界面一片空白。"
        fe.proposal = "嵌入阶段胶囊"
        let savedFE = try ledger.add(fe, now: now)
        try require(savedFE.origin == fe.origin, "Origin explanation should persist")
        try require(savedFE.posX == 0 && savedFE.posY == 0, "New pins must wait for the canvas size")
        try checkUnavailableDispatch(in: dir, pin: savedFE)
        try checkLegacyPins(ledger)

        var be = BoardPinInput()
        be.title = "并发导出连接池阻塞"
        be.environment = "线上主站"
        be.kind = .perf
        be.day = "2026-12-27"
        be.modules = "export-worker"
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
        try require(today.first?.labels(limit: 3) == ["客户集群", "42 次 昨日触发", "18.4s 平均等待"], "Metric chips")
        try require(snap.canvasEntries(day: nil, environment: "线上主站").map(\.id) == [savedBE.id], "Weekly environment")
        try require(try ledger.unreadCount(since: snap.weekStart) == snap.unreadCount, "Sidebar and canvas disagree")
        let moved = try ledger.update(savedFE.id) { $0.posX = 0.18; $0.posY = 1.75 }
        try require(try ledger.pin(id: moved.id)?.posY == 1.75, "A scrolled drop was clamped to the first screen")

        try ledger.setMeta("welcomeSeenDay", value: "2026-12-29")
        let snap2 = BoardSnapshot(pins: try ledger.pins(), runs: try ledger.runs(),
                                  seenWelcomeDay: try ledger.meta("welcomeSeenDay") ?? "", now: now)
        try require(!snap2.shouldShowWelcome, "Welcome card hides after first visit")

        _ = try ledger.update(savedBE.id) { pin in
            pin.status = .declined
            pin.declinedReason = "不叠多余弹窗"
        }
        let declined = try ledger.pins(status: .declined)
        try require(declined.count == 1 && declined[0].declinedReason == "不叠多余弹窗", "Declined memory saved")
        let displayed = try ledger.canvasPins(since: snap.weekStart, day: snap.today, memories: false)
        try require(displayed.map(\.id) == [savedFE.id], "Excluded declined and historical pins")
        let remembered = try ledger.canvasPins(since: snap.weekStart, day: "2026-11-29", memories: true)
        try require(remembered.count == 4, "Selected older day or avoided issues missing")
        try checkLinkedProgress(FactoryLedger(root: dir), pin: savedFE, now: now)

        let dispatcher = BoardDispatcher(profile: dir, root: dir, workspace: dir.path)
        let dry = try dispatcher.dispatchExecute(pin: savedFE, userNote: "放右侧", dryRun: true)
        try require(dry.mode == "dry-run", "Dry-run dispatch works without launching external processes")
        let col = try dispatcher.dispatchCollect(environments: ["线上主站"], windows: ["近 6 小时"], dryRun: true)
        try require(col.mode == "dry-run" && col.runID == "dryrun", "Dry-run collect works")
        let bridge = dir.appending(path: ".gemini/config/meridian-monitor")
        try FileManager.default.createDirectory(at: bridge, withIntermediateDirectories: true)
        try Data().write(to: bridge.appending(path: "dispatch-bridge.alive"))
        let queued = try dispatcher.dispatchCollect(environments: ["示例"], windows: [])
        let files = try FileManager.default.contentsOfDirectory(at: bridge.appending(path: "queue"),
                                                               includingPropertiesForKeys: nil)
        let runID = try ledger.runs().first { $0.status == "running" }?.id
        try require(queued.mode == "desktop-bridge" && runID == queued.runID && files.count == 1,
                    "An available bridge must queue one inspection")
        let payload = try object(Data(contentsOf: files[0]))
        try require(payload?.text("runId") == runID && payload?.text("prompt").contains(BoardRun.yesterday) == true,
                    "Queued prompt and ledger run disagree")
        let execution = try dispatcher.dispatchExecute(pin: savedFE, userNote: "保留原稿")
        let accepted = try ledger.pin(id: savedFE.id)
        try require(accepted?.linkedTaskID == execution.taskID && accepted?.status == .active &&
                    accepted?.userNote == "保留原稿" && !execution.taskID.isEmpty, "Successful retry lost the link or note")

        try require(Message.destination("board")?.page == .board, "Destination resolves board")
        try require(Message.destination(URL(string: "meridian://board?id=abc")!)?.id == "pin:abc", "URL routes pin")
        print("PASS Board · legacy SQLite, positions, chips, brief, inspection scope, delivery states and dispatch rollback")
    }

    private func checkUnavailableDispatch(in root: URL, pin: BoardPin) throws {
        // The private profile has neither a bridge heartbeat nor an agy binary.
        let dispatcher = BoardDispatcher(profile: root, root: root, workspace: root.path)
        let board = BoardLedger(root: root)
        func attemptBoth() -> [String] {
            var errors = [String]()
            do { _ = try dispatcher.dispatchCollect(environments: [pin.environment], windows: []) }
            catch { errors.append(error.localizedDescription) }
            do { _ = try dispatcher.dispatchExecute(pin: pin, userNote: "保留原稿") }
            catch { errors.append(error.localizedDescription) }
            return errors
        }
        let failures = attemptBoth()
        try require(failures.count == 2 && failures.allSatisfy { $0.contains("派发桥") && $0.contains("agy") },
                    "Missing dispatch channel must give an actionable error on both paths")
        try require(try board.runs().isEmpty, "Unavailable collection left a running inspection")
        try require(try board.pin(id: pin.id) == pin, "Unavailable execution changed the pin or note")
        try require(!FileManager.default.fileExists(atPath: FactoryLedger(root: root).file.path),
                    "Unavailable execution created a delivery ledger")

        // Pass the executable check, then fail at process launch without starting an external client.
        let agy = root.appending(path: ".local/bin/agy")
        try FileManager.default.createDirectory(at: agy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/missing-meridian-test-interpreter\n".utf8).write(to: agy)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: agy.path)
        let launch = attemptBoth()
        try require(launch.count == 2 && launch.allSatisfy { $0.contains("无法启动 agy") },
                    "Expected a launch failure after dispatch preflight")

        // A writable directory without search permission still rejects creation of a queue file.
        let bridge = root.appending(path: ".gemini/config/meridian-monitor")
        let queue = bridge.appending(path: "queue")
        try FileManager.default.createDirectory(at: queue, withIntermediateDirectories: true)
        try Data().write(to: bridge.appending(path: "dispatch-bridge.alive"))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: queue.path)
        let write = attemptBoth()
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: queue.path)
        try require(write.count == 2 && write.allSatisfy { $0.contains("无法写入派发队列") },
                    "Expected a queue write failure after dispatch preflight")
        let runs = try board.runs()
        try require(runs.count == 2 && runs.allSatisfy { $0.status == "failed" && $0.finishedAt != nil },
                    "A failed dispatch left a running inspection")
        try require(try board.pin(id: pin.id) == pin && FactoryLedger(root: root).histories().isEmpty,
                    "A failed dispatch changed the review or created a delivery")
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

    private func checkLegacyPins(_ ledger: BoardLedger) throws {
        var db: OpaquePointer?
        try require(sqlite3_open(ledger.file.path, &db) == SQLITE_OK, "Missing test ledger")
        defer { sqlite3_close(db) }
        for (wire, kind) in [("backend", BoardPinKind.error), ("frontend", .ux)] {
            let legacy = """
                {"id":"\(wire)","day":"2026-11-29","environment":"示例","kind":"\(wire)","title":"旧记录","posX":0.4,"posY":0.2}
                """
            let sql = "INSERT INTO pins VALUES ('\(wire)', '2026-11-29', 'unread', 0, CAST('\(legacy)' AS BLOB))"
            try require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, "Failed to seed \(wire)")
            let pin = try ledger.pin(id: wire)
            try require(pin?.kind == kind && pin?.origin == "" && pin?.posX == 0.4, "Legacy \(wire) did not decode")
            try ledger.update(wire) { $0.posY = 0.8 }
            try require(try ledger.pin(id: wire)?.kind == kind, "Legacy \(wire) did not survive a move")
        }
    }

    private func checkLinkedProgress(_ factory: FactoryLedger, pin: BoardPin, now: Date) throws {
        var update = WorkUpdate()
        update.project = "示例"
        update.title = pin.title
        update.client = .codex
        let first = try factory.append(update)
        update.id = first.taskID
        update.progress = 65
        var linked = pin
        linked.linkedTaskID = first.taskID
        linked.status = .active
        for (state, label) in [(WorkState.needsYou, "等你拍板"), (.blocked, "卡住了"), (.paused, "已暂停"),
                               (.working, "处理中 65%"), (.done, "已完成")] {
            update.state = state
            try factory.append(update)
            let events = try factory.latest(for: [first.taskID])
            let snap = BoardSnapshot(pins: [linked], runs: [], latest: events, now: now)
            try require(events.count == 1 && snap.entries.first?.deliveryLabel == label, "Wrong linked label for \(state)")
        }
    }
}
