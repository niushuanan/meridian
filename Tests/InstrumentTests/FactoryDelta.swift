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
        try legacyConfig(root, root: root)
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
        let done = try ledger.append(entry)
        // Old work done kept the previous stage and step, with progress already at 100.
        let oldDone = "UPDATE events SET body=json_set(body,'$.stage','code') WHERE seq=\(done.id)"
        equal(sqlite3_exec(db, oldDone, nil, nil, nil), SQLITE_OK)
        let current = try snapshot.refreshed(from: ledger)
        let all = try FactorySnapshot(ledger.histories())
        equal(current.tasks.map(\.events), all.tasks.map(\.events))
        equal(try ledger.latest(for: [first.taskID]), [done])
        let groups = StageSummary.group(stages: WorkflowConfig.v8.all.map(\.stage), tasks: current.tasks,
                                        visits: current.tasks.flatMap(\.visits))
        equal(groups.first { $0.stage == .delivered }?.items.map(\.id), [first.taskID])
        equal(groups.filter { $0.stage != .delivered }.flatMap(\.items).map(\.id), [other.taskID])
        equal(try FactorySnapshot(ledger.activeHistories()).tasks.map(\.events),
              all.tasks.filter { $0.state != .done }.map(\.events))
        equal(try current.refreshed(from: ledger).feed, all.feed)
        let store = ConfigStore(profile: root, root: root)
        let custom = try store.update { $0.workflow.stages[$0.workflow.stages.count - 1].id = "shipped" }
        let shipped = try current.refreshed(from: ledger)
        equal(shipped.feed.first?.stage, custom.workflow.terminal)
        equal(shipped.tasks.last?.steps.last?.stage, custom.workflow.terminal)
        let missing = "UPDATE events SET body=json_remove(body,'$.stage') WHERE seq=\(done.id)"
        equal(sqlite3_exec(db, missing, nil, nil, nil), SQLITE_OK)
        equal(try ledger.latest(for: [first.taskID]).first?.stage, custom.workflow.terminal)
        try testStageProgress()
        print("PASS Factory delta · interleaved tasks, legacy stages, stage progress, project aliases and completion")
    }

    private func testStageProgress() throws {
        let root = Self.scratch.appending(path: UUID().uuidString)
        let ledger = FactoryLedger(root: root)
        defer { try? FileManager.default.removeItem(at: root) }
        try legacyConfig(root, root: root)
        var entry = WorkUpdate()
        entry.id = "flow"
        entry.project = "Limix"
        entry.client = .antigravity
        entry.title = "深色模式全站开关与主按钮体系升级"
        let expected: [(WorkStage, Int)] = [(.code, 15), (.check, 35), (.deploy, 50), (.verify, 65),
                                            (.ok, 80), (.tokyo, 90), (.ci, 95)]
        for (stage, progress) in expected {
            entry.stage = stage
            entry.state = stage == .ok ? .needsYou : .working
            equal(try ledger.append(entry).progress, progress)
        }
        entry.stage = .code
        entry.state = .working
        entry.rework = true
        equal(try ledger.append(entry).progress, 95)
        entry.rework = false
        entry.state = .done
        let delivered = try ledger.append(entry, closing: true)
        equal(delivered.stage, .delivered)
        equal(delivered.progress, 100)

        var explicit = WorkUpdate()
        explicit.id = "manual"
        explicit.project = "Limix"
        explicit.client = .codex
        explicit.title = "重做科目二空白页"
        explicit.stage = .code
        explicit.progress = 20
        equal(try ledger.append(explicit).progress, 20)
        explicit.progress = nil
        equal(try ledger.append(explicit).progress, 20)
        explicit.stage = .verify
        equal(try ledger.append(explicit).progress, 65)
        explicit.stage = .ci
        explicit.progress = 94
        equal(try ledger.append(explicit).progress, 94)
        explicit.progress = nil
        equal(try ledger.append(explicit).progress, 94)

        var legacy = WorkUpdate()
        legacy.id = "legacy-zero"
        legacy.project = "Limix"
        legacy.client = .antigravity
        legacy.title = "旧账本零进度补齐"
        legacy.stage = .ci
        let saved = try ledger.append(legacy)
        var db: OpaquePointer?
        equal(sqlite3_open(ledger.file.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let zero = "UPDATE events SET body=json_set(body,'$.progress',0) WHERE seq=\(saved.id)"
        equal(sqlite3_exec(db, zero, nil, nil, nil), SQLITE_OK)
        equal(try ledger.active().first { $0.taskID == "legacy-zero" }?.progress, 95)
        equal(try ledger.histories().first { $0.first?.taskID == "legacy-zero" }?.last?.progress, 95)
        equal(try ledger.active().first { $0.taskID == "manual" }?.progress, 94)
    }
}
