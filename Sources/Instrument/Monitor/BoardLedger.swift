import Foundation
import Darwin

package struct BoardLedger: Sendable {
    package static let changed = Notification.Name("app.bigbrother.mac.board.changed")
    package let directory: URL
    package var file: URL { directory.appending(path: "board.sqlite") }
    package var channel: String {
        let path = directory.path
        return path.hasPrefix("/private/var/") ? String(path.dropFirst("/private".count)) : path
    }

    package init(root: URL) { directory = root.appending(path: "Monitor") }

    @MainActor package func observe(action: @escaping @MainActor @Sendable () -> Void) -> NSObjectProtocol {
        DistributedNotificationCenter.default().addObserver(forName: Self.changed, object: channel, queue: .main) { _ in
            Task { @MainActor in action() }
        }
    }

    private var monitor: MonitorConfig { ConfigFile(root: directory.deletingLastPathComponent()).value.monitor }
    private var exists: Bool { (FileStamp(file)?.size ?? 0) > 0 }

    // Lock before looking up an issue or changing a pin. Concurrent CLI updates must see the last commit.
    private func write<T>(_ change: (BoardDB) throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let db = try BoardDB(file, writing: true)
        try db.exec("BEGIN IMMEDIATE")
        let result: T
        do {
            result = try change(db)
            try db.exec("COMMIT")
        } catch {
            try? db.exec("ROLLBACK")
            throw error
        }
        DistributedNotificationCenter.default().postNotificationName(Self.changed, object: channel,
                                                                      userInfo: nil, deliverImmediately: true)
        return result
    }

    private func reviewed(_ pins: [BoardPin]) throws -> [BoardPin] {
        let ids = pins.compactMap { $0.status == .active && !$0.linkedTaskID.isEmpty ? $0.linkedTaskID : nil }
        guard !ids.isEmpty else { return pins }
        let tasks = try FactoryLedger(root: directory.deletingLastPathComponent()).latest(for: ids)
        var result = pins
        for i in result.indices where result[i].status == .active {
            let pin = result[i]
            result[i].status = pin.reviewStatus(tasks.first { $0.taskID == pin.linkedTaskID }?.state)
        }
        return result
    }

    package func pins(day: String? = nil, status: BoardPinStatus? = nil, limit: Int = 200) throws -> [BoardPin] {
        guard exists else { return [] }
        let db = try BoardDB(file, writing: false)
        var clauses = [String](), values = [String]()
        if let day, !day.isEmpty { clauses.append("day = ?"); values.append(day) }
        let needsReview = status == .active || status == .verifying
        if needsReview { clauses.append("status IN ('active','verifying')") }
        else if let status { clauses.append("status = ?"); values.append(status.rawValue) }
        let filter = clauses.isEmpty ? "" : " WHERE " + clauses.joined(separator: " AND ")
        let sql = "SELECT body FROM pins\(filter) ORDER BY day DESC, updated DESC, id"
        let count = max(1, limit)
        guard needsReview else { return try reviewed(db.decodeRows(sql + " LIMIT \(count)", values, as: BoardPin.self)) }

        // The two views share stored rows. Apply the limit after checking the linked tasks, one page at a time.
        var matches = [BoardPin](), offset = 0
        let size = min(200, max(20, count))
        while matches.count < count {
            let rows = try reviewed(db.decodeRows(sql + " LIMIT \(size) OFFSET \(offset)", values, as: BoardPin.self))
            matches.append(contentsOf: rows.lazy.filter { $0.status == status }.prefix(count - matches.count))
            if rows.count < size { break }
            offset += size
        }
        return matches
    }

    package func pin(id: String) throws -> BoardPin? {
        guard exists else { return nil }
        return try BoardDB(file, writing: false).pin(id)
    }

    // Always include the selected day. Its declined rows distinguish a finished review from no findings.
    package func canvasPins(since start: String, day: String, memories: Bool) throws -> [BoardPin] {
        guard exists else { return [] }
        let db = try BoardDB(file, writing: false)
        let filter = memories ? "OR status = 'declined'" : ""
        // An older discovery may have passed verification in the selected period.
        return try db.decodeRows("""
            SELECT body FROM pins WHERE day >= ? OR day = ? \(filter)
            OR (status = 'done' AND (json_extract(CAST(body AS TEXT), '$.verifiedDay') >= ?
                                 OR json_extract(CAST(body AS TEXT), '$.verifiedDay') = ?))
            """, [start, day, start, day], as: BoardPin.self)
    }

    package func unreadCount(since start: String) throws -> Int {
        guard exists else { return 0 }
        let db = try BoardDB(file, writing: false)
        var count = 0
        try db.query("SELECT count(*) FROM pins WHERE day >= ? AND status = 'unread'", [start]) { count = Int($0.number(0)) }
        return count
    }

    package func runs(limit: Int = 20) throws -> [BoardRun] {
        guard exists else { return [] }
        let db = try BoardDB(file, writing: false)
        return try db.decodeRows("SELECT body FROM runs ORDER BY started DESC LIMIT \(max(1, limit))", [], as: BoardRun.self)
    }

    package func canvasRuns(since start: String, day: String) throws -> [BoardRun] {
        guard exists else { return [] }
        let db = try BoardDB(file, writing: false)
        return try db.decodeRows("SELECT body FROM runs WHERE day >= ? OR day = ? ORDER BY started DESC",
                                 [start, day], as: BoardRun.self)
    }

    package func earliestDay() throws -> String? {
        guard exists else { return nil }
        let sql = "SELECT min(day) FROM (SELECT min(day) AS day FROM pins UNION ALL SELECT min(day) AS day FROM runs)"
        var day: String?
        try BoardDB(file, writing: false).query(sql + " WHERE day IS NOT NULL AND day != ''", []) { day = $0.text(0) }
        return day?.isEmpty == false ? day : nil
    }

    package func meta(_ key: String) throws -> String? {
        guard exists else { return nil }
        var value: String?
        try BoardDB(file, writing: false).query("SELECT value FROM meta WHERE key = ?", [key]) { value = $0.text(0) }
        return value
    }

    package func setMeta(_ key: String, value: String) throws {
        try write { try $0.query("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)", [key, value]) }
    }

    @discardableResult
    package func add(_ input: BoardPinInput, now: Date = Date()) throws -> BoardPin {
        let title = input.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw Problem("请填写看板节点的标题。") }
        let key = input.issueKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let environment = input.environment.flatMap { $0.isEmpty ? nil : $0 } ?? monitor.environments.first ?? "未指定环境"
        var archive = MediaArchive(directory: directory)
        do {
            return try write { db in
                var previous = try key.isEmpty ? nil : reviewed(db.decodeRows("""
                    SELECT body FROM pins WHERE status NOT IN ('declined','done')
                    AND json_extract(CAST(body AS TEXT), '$.environment') = ?
                    AND json_extract(CAST(body AS TEXT), '$.issueKey') = ? ORDER BY updated DESC LIMIT 1
                    """, [environment, key], as: BoardPin.self)).first
                if previous == nil, let id = input.id, !id.isEmpty, let saved = try db.pin(id) {
                    guard saved.environment == environment else {
                        throw Problem("该编号已用于其他环境，请换用新编号或省略 --id。")
                    }
                    if saved.status == .active || saved.status == .verifying || saved.awaitingReceipt { previous = try reviewed([saved]).first }
                }
                if var waiting = previous, waiting.status == .verifying || waiting.awaitingReceipt {
                    if !input.metrics.isEmpty { waiting.metrics = input.metrics }
                    if !input.evidence.isEmpty { waiting.evidence = input.evidence }
                    waiting.seenCount += 1
                    waiting.updatedAt = now
                    return try db.save(waiting)
                }
                let id = previous?.id ?? input.id.flatMap { $0.isEmpty ? nil : $0 } ?? Self.shortID()
                let day = input.day.flatMap { $0.isEmpty ? nil : $0 } ?? BoardClock.dayKey(now, zone: monitor.zone)
                var media = previous?.media ?? []
                if !input.media.isEmpty {
                    var update = WorkUpdate()
                    update.media = input.media
                    media = try archive.save(update, task: id, history: [])
                }
                var pin = BoardPin(
                    id: id, day: day, environment: environment, kind: input.kind, title: title,
                    summary: input.summary, metrics: input.metrics, evidence: input.evidence, origin: input.origin,
                    proposal: input.proposal, modules: input.modules, rawSample: input.rawSample, media: media,
                    status: previous?.status ?? .unread, userNote: previous?.userNote ?? "",
                    linkedTaskID: previous?.linkedTaskID ?? "", conversationID: previous?.conversationID ?? "",
                    posX: min(1, max(0, input.posX ?? previous?.posX ?? 0)), posY: max(0, input.posY ?? previous?.posY ?? 0),
                    createdAt: previous?.createdAt ?? now, updatedAt: now, severity: input.severity, issueKey: key,
                    firstDay: previous?.firstDay ?? input.firstDay, seenCount: previous.map { $0.seenCount + 1 } ?? input.seenCount,
                    steps: input.steps, dossierPath: previous?.dossierPath ?? "", prodAction: input.prodAction,
                    route: input.route, verificationNote: previous?.verificationNote ?? input.verificationNote
                )
                if !input.dossierSourcePath.isEmpty {
                    pin.dossierPath = try archiveDossier(input.dossierSourcePath, id: id)
                }
                return try db.save(pin)
            }
        } catch {
            for copy in archive.copies { try? FileManager.default.removeItem(at: copy) }
            throw error
        }
    }

    private func archiveDossier(_ path: String, id: String) throws -> String {
        let files = FileManager.default
        let source = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).resolvingSymlinksInPath()
        guard (try? source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            throw Problem("找不到研究包「\(source.lastPathComponent)」，请核对文件路径。")
        }
        guard !id.contains("/"), !id.contains("\0") else { throw Problem("看板编号不能用作研究包文件名。") }
        let folder = directory.appending(path: "dossiers")
        let target = folder.appending(path: id + ".md")
        let temp = folder.appending(path: "." + UUID().uuidString)
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? files.removeItem(at: temp) }
            try files.copyItem(at: source, to: temp)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
            guard rename(temp.path, target.path) == 0 else { throw Problem("无法替换原文件。") }
            return target.path
        } catch { throw Problem("研究包归档失败，请检查文件权限和可用空间。\(error.localizedDescription)") }
    }

    package func readDossier(for pin: BoardPin) throws -> String {
        guard !pin.dossierPath.isEmpty else { return "" }
        do { return try String(contentsOfFile: pin.dossierPath, encoding: .utf8) }
        catch { throw Problem("无法读取深研报告，请检查归档文件和读取权限。") }
    }

    @discardableResult
    package func verify(id: String, cleared: Bool, note: String = "", now: Date = Date()) throws -> BoardPin {
        try update(id, now: now) { pin in
            if cleared {
                guard pin.status == .active || pin.status == .verifying else {
                    throw Problem("当前节点为「\(pin.status.label)」，只有处理中或待复检的节点才能标记为已验真解决。")
                }
                pin.status = .done
                pin.verifiedDay = BoardClock.dayKey(now, zone: monitor.zone)
                pin.verificationNote = note
            } else {
                pin.reopen(day: BoardClock.dayKey(now, zone: monitor.zone), note: note)
            }
        }
    }

    @discardableResult
    package func update(_ id: String, now: Date = Date(), mutate: (inout BoardPin) throws -> Void) throws -> BoardPin {
        try write { db in
            guard var current = try db.pin(id) else { throw Problem("找不到编号为 \(id) 的看板节点。") }
            try mutate(&current)
            current.updatedAt = now
            return try db.save(current)
        }
    }

    @discardableResult
    package func startRun(environments: [String], windows: [String], conversationID: String = "",
                          note: String = "", now: Date = Date()) throws -> BoardRun {
        let run = BoardRun(id: Self.shortID(), day: BoardClock.dayKey(now, zone: monitor.zone),
                           environments: environments.isEmpty ? monitor.environments : environments,
                           windows: windows.isEmpty ? [BoardRun.yesterday] : windows,
                           status: "running", conversationID: conversationID, note: note, startedAt: now)
        return try write { try $0.save(run) }
    }

    @discardableResult
    package func finishRun(id: String, status: String? = "done", pinCount: Int? = nil,
                           conversationID: String? = nil, note: String? = nil, now: Date = Date()) throws -> BoardRun {
        try write { db in
            guard var run = try db.decodeRows("SELECT body FROM runs WHERE id = ?", [id], as: BoardRun.self).first else {
                throw Problem("找不到编号为 \(id) 的采集记录。")
            }
            if let status {
                run.status = status
                run.finishedAt = status == "running" ? nil : now
            }
            if let pinCount { run.pinCount = pinCount }
            if let conversationID, !conversationID.isEmpty { run.conversationID = conversationID }
            if let note, !note.isEmpty { run.note = note }
            return try db.save(run)
        }
    }

    package static func shortID() -> String { String(UUID().uuidString.prefix(8)).lowercased() }
}
