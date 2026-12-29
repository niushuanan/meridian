import Foundation
import SQLite3
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testFactoryDelta() throws {
        let root = Self.scratch.appending(path: UUID().uuidString)
        let ledger = FactoryLedger(root: root)
        defer { try? FileManager.default.removeItem(at: root) }
        var snapshot = try FactorySnapshot().refreshed(from: ledger)
        precondition(!ledger.directory.exists)
        var entry = WorkUpdate()
        entry.project = "nova-chat"
        entry.client = .codex
        entry.title = "整理工单"
        entry.stage = .code
        let first = try ledger.append(entry)
        snapshot = try snapshot.refreshed(from: ledger)
        entry.project = "NovaChat"
        entry.title = "交接记录"
        let other = try ledger.append(entry)
        entry.id = first.taskID
        entry.step = "整理明细"
        let last = try ledger.append(entry)
        var db: OpaquePointer?
        equal(sqlite3_open(ledger.file.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let legacy = "UPDATE events SET body=json_remove(body,'$.stage') WHERE seq=\(last.id)"
        equal(sqlite3_exec(db, legacy, nil, nil, nil), SQLITE_OK)
        let delta = try ledger.histories(afterSeq: first.id).flatMap { $0 }
        equal(delta.map(\.id).sorted(), [other.id, last.id])
        equal(delta.first { $0.id == last.id }?.stage, .code)
        snapshot = try snapshot.refreshed(from: ledger)
        equal(snapshot.feed, try FactorySnapshot(ledger.histories()).feed)
        equal(snapshot.projects, ["NovaChat"])
        entry.state = .done
        try ledger.append(entry)
        let current = try snapshot.refreshed(from: ledger)
        let all = try FactorySnapshot(ledger.histories())
        equal(current.tasks.map(\.events), all.tasks.map(\.events))
        equal(try FactorySnapshot(ledger.activeHistories()).tasks.map(\.events),
              all.tasks.filter { $0.state != .done }.map(\.events))
        equal(try current.refreshed(from: ledger).feed, all.feed)
        print("PASS Factory delta · interleaved tasks, legacy stages, project aliases and completion")
    }
}
