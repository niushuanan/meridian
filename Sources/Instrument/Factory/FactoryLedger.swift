import Foundation

package struct FactoryLedger: Sendable {
    package static let changed = Notification.Name("app.bigbrother.mac.factory.changed")
    package static let approvalRequested = Notification.Name("app.bigbrother.mac.factory.approvalRequested")
    package static let skillsChanged = Notification.Name("app.bigbrother.mac.skills.changed")
    package let directory: URL
    package var file: URL { directory.appending(path: "events.sqlite") }
    // The command line and AppKit can spell the same temporary home /var or /private/var.
    package var channel: String {
        let path = directory.path
        return path.hasPrefix("/private/var/") ? String(path.dropFirst("/private".count)) : path
    }

    package init(root: URL) { directory = root.appending(path: "Factory") }

    @MainActor package func observe(_ name: Notification.Name = Self.changed,
                                    action: @escaping @MainActor @Sendable () -> Void) -> NSObjectProtocol {
        DistributedNotificationCenter.default().addObserver(forName: name, object: channel, queue: .main) { _ in
            Task { @MainActor in action() }
        }
    }

    // Older failed first writes can leave a zero-byte file without a schema.
    private var hasLedger: Bool { (FileStamp(file)?.size ?? 0) > 0 }

    // Use the seq primary key directly. Grouping by task otherwise scans the full history index.
    // Only a legacy row without a stage needs its earlier task context for inference.
    package func histories(afterSeq: Int64? = nil) throws -> [[WorkEvent]] {
        guard hasLedger else { return [] }
        let db = try FactoryConnection(file, writing: false)
        guard let afterSeq else { return try db.histories("SELECT seq, body FROM events ORDER BY task, seq") }
        return try db.histories("""
            WITH changed AS (
                SELECT task, min(seq) AS start FROM events NOT INDEXED WHERE seq > ? GROUP BY task
            )
            SELECT e.seq, e.body FROM changed
            JOIN events first ON first.seq = changed.start
            JOIN events e ON e.task = changed.task
              AND e.seq >= CASE WHEN json_extract(first.body, '$.stage') IS NULL THEN 0 ELSE changed.start END
            ORDER BY e.task, e.seq
            """, afterSeq: afterSeq)
    }

    package func history(for taskID: String) throws -> [WorkEvent] {
        guard hasLedger else { return [] }
        return try FactoryConnection(file, writing: false).history(for: taskID)
    }

    package func latest(for taskIDs: [String]) throws -> [WorkEvent] {
        guard !taskIDs.isEmpty, hasLedger else { return [] }
        let db = try FactoryConnection(file, writing: false)
        let keys = Array(repeating: "?", count: taskIDs.count).joined(separator: ",")
        var rows = [WorkEvent]()
        try db.events("""
            WITH ends AS (SELECT max(seq) AS last FROM events WHERE task IN (\(keys)) GROUP BY task)
            SELECT e.seq, e.body FROM ends JOIN events latest ON latest.seq = ends.last
            JOIN events e ON e.task = latest.task
              AND e.seq >= CASE WHEN json_extract(latest.body, '$.stage') IS NULL THEN 0 ELSE latest.seq END
            ORDER BY latest.seq, e.seq
            """, taskIDs) { row, _ in
            if rows.last?.taskID == row.taskID { rows.removeLast() }
            rows.append(row)
        }
        return rows
    }

    package func activeHistories() throws -> [[WorkEvent]] {
        guard hasLedger else { return [] }
        let db = try FactoryConnection(file, writing: false)
        let names = try db.projectNames()
        return try db.histories("""
            WITH ends AS (SELECT max(seq) AS last FROM events GROUP BY task)
            SELECT e.seq, e.body FROM ends JOIN events latest ON latest.seq = ends.last
            JOIN events e ON e.task = latest.task WHERE latest.state != 'done'
            ORDER BY e.task, e.seq
            """).map(names.resolved)
    }

    // Read one row per active task unless its latest check-in predates stages.
    // In that case replay just that task's history through the same decoder.
    package func active() throws -> [WorkEvent] {
        guard hasLedger else { return [] }
        let db = try FactoryConnection(file, writing: false)
        let names = try db.projectNames()
        var rows = [WorkEvent]()
        var entered = [String: Int64]()
        try db.events("""
            WITH bounds AS (SELECT min(seq) AS firstSeq, max(seq) AS lastSeq FROM events GROUP BY task)
            SELECT COALESCE(ask.seq,e.seq), COALESCE(ask.body,e.body), first.project,
                   (SELECT min(seq) FROM events WHERE task=latest.task AND seq > COALESCE(
                     (SELECT max(seq) FROM events WHERE task=latest.task AND state != latest.state), 0))
            FROM bounds
            JOIN events first ON first.seq = bounds.firstSeq
            JOIN events latest ON latest.seq = bounds.lastSeq
            JOIN events e ON e.task = latest.task
              AND e.seq >= CASE WHEN json_extract(latest.body, '$.stage') IS NULL THEN 0 ELSE latest.seq END
            LEFT JOIN events ask ON ask.seq = json_extract(e.body, '$.parallel.decisionID') AND ask.task = e.task
            WHERE latest.state != 'done'
            ORDER BY latest.task, e.seq
            """) { event, row in
            var event = event
            event.project = names.displayName(for: row.text(2))
            entered[event.taskID] = row.number(3)
            if rows.last?.taskID == event.taskID { rows.removeLast() }
            rows.append(event)
        }
        return rows.sorted {
            if $0.state != $1.state { return $0.state.priority < $1.state.priority }
            return entered[$0.taskID]! > entered[$1.taskID]!
        }
    }

    // SQLite may wait for a writer. Keep both windows responsive during the transaction.
    package func finish(_ id: String) async throws {
        var update = WorkUpdate()
        update.id = id
        update.state = .done
        try append(update, closing: true)
    }

    @discardableResult
    package func append(_ update: WorkUpdate, closing: Bool = false, skipIf: ((WorkEvent) -> Bool)? = nil,
                        beforeCommit: (String) throws -> Void = { _ in }) throws -> WorkEvent {
        try transaction { db in
            let event = try db.record(update, closing: closing, skipIf: skipIf)
            try beforeCommit(event.taskID)
            return event
        }
    }

    package func read<T>(_ query: (FactoryConnection) throws -> T) throws -> T? {
        guard hasLedger else { return nil }
        return try query(FactoryConnection(file, writing: false))
    }

    package func transaction<T>(_ edit: (FactoryConnection) throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let db = try FactoryConnection(file, writing: true)
        let result = try db.transaction(edit)
        if db.inserted {
            DistributedNotificationCenter.default().postNotificationName(Self.changed, object: channel,
                                                                          userInfo: nil, deliverImmediately: true)
        }
        return result
    }
}
