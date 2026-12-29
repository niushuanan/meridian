import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testBoard() throws {
        let dir = Self.scratch.appending(path: "board-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let ledger = BoardLedger(root: dir)
        try require(try ledger.pins().isEmpty, "Fresh board ledger should be empty without creating sqlite")
        try require(!FileManager.default.fileExists(atPath: ledger.file.path), "Read-only query must not create DB")

        let now = BoardClock.date(from: "2026-12-29")!
        var fe = BoardPinInput()
        fe.title = "对话长任务等待缺乏阶段提示"
        fe.environment = "客户集群"
        fe.kind = .frontend
        fe.day = "2026-12-29"
        fe.summary = "42 次卡顿 · 18.4s"
        fe.metrics = [.init("42 次", "昨日触发"), .init("18.4s", "平均等待")]
        fe.evidence = "等待超 8s 高频重发"
        fe.origin = "12月19日前端重构气泡时去掉了长条 loading，跨店查询慢时界面一片空白。"
        fe.proposal = "嵌入阶段胶囊"
        let savedFE = try ledger.add(fe, now: now)
        try require(savedFE.origin == fe.origin, "Origin explanation should persist")
        let legacyJSON = #"{"id":"old1","day":"2026-12-28","environment":"线上主站","kind":"backend","title":"旧记录"}"#
        let decodedLegacy = try JSONDecoder().decode(BoardPin.self, from: Data(legacyJSON.utf8))
        try require(decodedLegacy.origin.isEmpty && decodedLegacy.title == "旧记录", "Legacy pins decode without origin")

        var be = BoardPinInput()
        be.title = "并发导出连接池阻塞"
        be.environment = "线上主站"
        be.kind = .backend
        be.day = "2026-12-27"
        be.modules = "export-worker"
        let savedBE = try ledger.add(be, now: now)

        let run = try ledger.startRun(environments: ["客户集群"], windows: ["昨晚全天"], now: now)
        _ = try ledger.finishRun(id: run.id, status: "done", pinCount: 2, now: now)

        let snap = BoardSnapshot(pins: try ledger.pins(), runs: try ledger.runs(), workItems: [], now: now)
        try require(snap.shouldShowWelcome, "First day visit with unread pins shows welcome")
        try require(snap.unreadToday.count == 1 && snap.unreadToday[0].id == savedFE.id, "Unread today matches")
        let oldEntry = try requireValue(snap.entries.first { $0.id == savedBE.id })
        try require(oldEntry.faded && oldEntry.ageDays == 2, "2-day unread pin enters faded state")

        try ledger.setMeta("welcomeSeenDay", value: "2026-12-29")
        let snap2 = BoardSnapshot(pins: try ledger.pins(), runs: try ledger.runs(), workItems: [],
                                  seenWelcomeDay: try ledger.meta("welcomeSeenDay") ?? "", now: now)
        try require(!snap2.shouldShowWelcome, "Welcome card hides after first visit")

        _ = try ledger.update(savedBE.id) { pin in
            pin.status = .declined
            pin.declinedReason = "不叠多余弹窗"
        }
        let declined = try ledger.pins(status: .declined)
        try require(declined.count == 1 && declined[0].declinedReason == "不叠多余弹窗", "Declined memory saved")

        let dispatcher = BoardDispatcher(profile: dir, root: dir, workspace: dir.path)
        let dry = try dispatcher.dispatchExecute(pin: savedFE, userNote: "放右侧", dryRun: true)
        try require(dry.mode == "dry-run", "Dry-run dispatch works without launching external processes")
        let col = try dispatcher.dispatchCollect(environments: ["线上主站"], windows: ["近 6 小时"], dryRun: true)
        try require(col.mode == "dry-run" && col.runID == "dryrun", "Dry-run collect works")

        try require(Message.destination("board")?.page == .board, "Destination resolves board")
        try require(Message.destination(URL(string: "meridian://board?id=abc")!)?.id == "pin:abc", "URL routes pin")
        print("PASS Board · SQLite ledger, fading, welcome memory, declined rules, dry-run dispatch")
    }

    private func requireValue<T>(_ value: T?, line: UInt = #line) throws -> T {
        guard let value else { throw Problem("Missing value at line \(line)") }
        return value
    }
}
