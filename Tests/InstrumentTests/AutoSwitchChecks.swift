import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    private func testTurnCompletion() async throws {
        let f = try RelayFixture(), store = f.store
        defer { try? FileManager.default.removeItem(at: f.root) }
        let active = try store.storeCurrent(), file = try f.desktopLimit()
        try store.updateSettings { $0.autoSwitchOnLimit = true; $0.switchThresholdPercent = 10 }
        let reader = QuotaReader(store, transport: { _ in
            let body = #"{"rate_limit":{"primary_window":{"limit_window_seconds":18000,"used_percent":92}}}"#
            return QuotaResponse(Data(body.utf8), 200)
        })
        let engine = AutoSwitcher(store, coordinator: SwitchCoordinator(store, running: { false }), reader: reader)
        func check() throws -> LimitCheck { try engine.checkLimit(threadID: "desktop") }
        let start = #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"latest"}}"#
        let close = #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"latest"}}"#
        let failed = #"{"type":"event_msg","payload":{"type":"turn_failed","turn_id":"latest","error":{"codex_error_info":"usage_limit_exceeded"}}}"#
        try store.cache(Quota([.init(18000, remaining: 8)]), for: active)
        try Data((failed + "\n" + close).utf8).write(to: file)
        try require(try check().triggerReason == "limit_exceeded", "Closing event erased the quota failure")
        for code in ["serverOverloaded", "misalignmentPolicyViolation"] {
            let error = #"{"type":"event_msg","payload":{"type":"error","codexErrorInfo":"\#(code)"}}"#
            try Data([start, error, close].joined(separator: "\n").utf8).write(to: file)
            let blocked = try check()
            try require(blocked.status == "failed" && blocked.triggerReason == "none" && !blocked.needsQuotaCheck,
                        "Closing event allowed a blocked turn to switch")
        }
        try Data(close.utf8).write(to: file)
        try f.sql(f.history, """
            UPDATE thread_turns SET status='failed', error_json='{"codexErrorInfo":"usageLimitExceeded"}'
            WHERE thread_id='desktop'
            """)
        try require(try check().limitExceeded, "Closing event erased the failure in history")
        let finish = #"{"type":"event_msg","payload":{"type":"turn_completed","turn_id":"next"}}"#
        try Data((failed + "\n" + finish).utf8).write(to: file)
        equal(try check().triggerReason, "threshold_reached")
        try store.cache(Quota([.init(18000, remaining: 12)], updated: Date().addingTimeInterval(-60)), for: active)
        try require(try check().needsQuotaCheck, "A reading from before completion hid this turn's usage")
        let earlier = Date().addingTimeInterval(-120).formatted(.iso8601)
        try Data(("{\"timestamp\":\"\(earlier)\"," + finish.dropFirst()).utf8).write(to: file)
        equal(try check().needsQuotaCheck, false)
        try Data(finish.utf8).write(to: file)
        do {
            _ = try await engine.autoSwitch(threadID: "desktop", dryRun: true)
            throw Problem("Preview fetched the quota")
        } catch let error as SwitchFailure { equal(error.code, "not_limited") }
        equal(store.quotaAllowed(active, now: Date()), true)
        let result = try await engine.autoSwitch(threadID: "desktop", noRestart: true)
        equal(result.target, f.bobID)
        equal(result.check.remaining, 8)
        equal(result.nextAction, "ready_for_next_task")
        equal(store.quotaAllowed(active, now: Date()), false)
        print("PASS Turn completion · quota failure, overload, safety, history, new turn, 12% to 8% and offline preview")
    }

    func testAutoSwitchThresholds() async throws {
        try await testTurnCompletion()
        let f = try RelayFixture(), store = f.store
        defer { try? FileManager.default.removeItem(at: f.root) }
        let active = try store.storeCurrent()
        let old = #"{"switchMode":"later","autoSwitchOnLimit":true,"fallbackToRelay":false,"preferredRelayID":"other"}"#
        try PrivateFile.replace(store.policyFile, with: Data(old.utf8))
        let original = try store.settings()
        equal(original.switchMode, .later)
        equal(original.preferredRelayID, "other")
        equal(original.effectiveThreshold(for: nil), 0)
        equal(original.accountQuotaFloors, [:])
        let raw = #"{"switchThresholdPercent":123,"accountQuotaFloors":{"a":-1,"b":0,"c":110}}"#
        var bounded = try JSONDecoder().decode(SwitchSettings.self, from: Data(raw.utf8))
        equal(bounded.switchThresholdPercent, 99)
        equal(bounded.accountQuotaFloors, ["c": 99])
        bounded.switchThresholdPercent = -1
        bounded.accountQuotaFloors["c"] = 0
        equal(bounded, SwitchSettings())

        try f.sql(f.history, """
            INSERT INTO thread_turns VALUES ('done','t',1,'completed',NULL);
            INSERT INTO thread_turns VALUES ('busy','t',1,'failed','{"codexErrorInfo":"serverOverloaded"}');
            INSERT INTO thread_turns VALUES ('safe','t',1,'failed','{"message":"safety policy"}');
            INSERT INTO thread_turns VALUES ('stop','t',1,'interrupted','{"message":"usage limit reached"}');
            INSERT INTO thread_turns VALUES ('running','t',1,'inProgress',NULL);
            """)
        let reader = QuotaReader(store, transport: { _ in
            let body = #"{"rate_limit":{"primary_window":{"limit_window_seconds":18000,"used_percent":80}}}"#
            return QuotaResponse(Data(body.utf8), 200)
        })
        let engine = AutoSwitcher(store, coordinator: SwitchCoordinator(store, running: { false }), reader: reader)
        func refuse(_ id: String, _ code: String = "not_limited") async throws {
            do {
                _ = try await engine.autoSwitch(threadID: id, dryRun: true)
                throw Problem("Unexpected automatic switch for \(id)")
            } catch let error as SwitchFailure { equal(error.code, code) }
        }

        try store.cache(Quota([.init(18000, remaining: 0)]), for: active)
        try await refuse("done")
        try store.updateSettings { $0.switchThresholdPercent = 10 }
        equal(try engine.checkLimit(threadID: "done").thresholdReached, true)
        try store.cache(Quota([.init(18000, remaining: 95), .init(604800, remaining: 20)]), for: active)
        try await refuse("done")
        try store.updateSettings { $0.accountQuotaFloors = [active: 20, f.bobID: 68] }
        let check = try engine.checkLimit(threadID: "done")
        equal(check.effectiveThreshold, 20)
        equal(check.limitExceeded, false)
        equal(check.triggerReason, "threshold_reached")
        for id in ["busy", "safe", "stop", "running", "unknown"] { try await refuse(id) }
        let rollout = try f.desktopLimit()
        let closing = #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"latest"}}"#
        let aborted = #"{"type":"event_msg","payload":{"type":"turn_aborted","turn_id":"latest"}}"#
        try Data((aborted + "\n" + closing).utf8).write(to: rollout)
        try await refuse("desktop")
        try Data(closing.utf8).write(to: rollout)
        try f.sql(f.history, "UPDATE thread_turns SET status='failed',error_json='{\"message\":\"servers overloaded\"}' WHERE thread_id='desktop'")
        try await refuse("desktop")
        try await refuse("done", "no_available_quota")
        let relay = try await engine.autoSwitch(threadID: "done", dryRun: true, allowRelayOverride: true)
        equal(relay.target, "other")
        equal(relay.nextAction, "ready_for_next_task")
        equal(try engine.checkLimit(threadID: f.thread).triggerReason, "limit_exceeded")
        try store.updateSettings { $0.switchThresholdPercent = 68; $0.accountQuotaFloors[f.bobID] = 0 }
        try await refuse(f.thread, "no_available_quota")
        try store.updateSettings { $0.switchThresholdPercent = 10 }
        let preview = try await engine.autoSwitch(threadID: "done", dryRun: true)
        equal(preview.target, f.bobID)
        equal(preview.switched, false)
        equal(try PrivateFile.read(store.auth), f.alice)

        try store.cache(Quota([.init(18000, remaining: 0, reset: .distantPast),
                               .init(3600, remaining: 0), .init(604800, remaining: 21)]), for: active)
        try await refuse("done")
        try store.cache(Quota([.init(18000, remaining: 0, reset: .distantPast)]), for: active)
        equal(try engine.checkLimit(threadID: "done").needsQuotaCheck, true)
        try await refuse("done")
        equal(store.quotaAllowed(active, now: Date()), true)
        let switched = try await engine.autoSwitch(threadID: "done", noRestart: true)
        equal(switched.check.thresholdReached, true)
        equal(try PrivateFile.read(store.auth), f.bob)
        equal(store.quotaAllowed(active, now: Date()), false)
        try await refuse(f.thread, "no_available_quota")
        try store.updateSettings { $0.accountQuotaFloors[f.bobID] = 12 }
        try store.backupSaved(active, remove: false)
        equal(try store.settings().floor(for: active), 20)
        try store.backupSaved(active, remove: true)
        equal(try store.settings().accountQuotaFloors, [f.bobID: 12])
        print("PASS Thresholds · legacy policy, bounds, equality, both windows, exclusions, offline preview, current probe, cleanup")
        try await testActiveThreadAutoResume()
    }

    func testActiveThreadAutoResume() async throws {
        let f = try RelayFixture(), store = f.store
        defer { try? FileManager.default.removeItem(at: f.root) }
        let now = Date(), nowEpoch = Int(now.timeIntervalSince1970)
        let launch = now.addingTimeInterval(-600)
        let workDir = f.root.appending(path: "project space's")
        try PrivateFile.directory(workDir)
        let stateDB = store.codexHome.appending(path: "state_5.sqlite")
        try f.sql(stateDB, """
            CREATE TABLE threads (
                id TEXT PRIMARY KEY, rollout_path TEXT, cwd TEXT, updated_at INTEGER,
                archived INTEGER, attached_thread_parent_id TEXT, source TEXT,
                thread_source TEXT, model_provider TEXT
            );
            """)
        try f.sql(f.history, "ALTER TABLE thread_turns ADD COLUMN started_at INTEGER;")
        func rollout(_ name: String, _ body: String, age: TimeInterval = 0) throws -> URL {
            let url = store.codexHome.appending(path: "rollout-\(name).jsonl")
            try Data(body.utf8).write(to: url)
            if age != 0 {
                try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: url.path)
            }
            return url
        }
        let rLong = try rollout("long", #"{"type":"response_item","payload":{"type":"reasoning"}}"#)
        let rLive = try rollout("live", #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"t2"}}"#)
        let rDoneTail = try rollout("done-tail", #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"t1"}}"#)
        let rStale = try rollout("stale", #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"old"}}"#, age: 900)
        let rSub = try rollout("sub", #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"s1"}}"#)
        let rRelay = try rollout("relay", #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"r1"}}"#)
        let safeDir = workDir.path.replacingOccurrences(of: "'", with: "''")
        try f.sql(stateDB, """
            INSERT INTO threads VALUES ('t-long','\(rLong.path)','\(safeDir)',\(nowEpoch - 5),0,NULL,'vscode','','openai');
            INSERT INTO threads VALUES ('t-live','\(rLive.path)','\(safeDir)',\(nowEpoch - 10),0,NULL,'vscode','','openai');
            INSERT INTO threads VALUES ('t-done-tail','\(rDoneTail.path)','\(safeDir)',\(nowEpoch - 2),0,NULL,'vscode','','openai');
            INSERT INTO threads VALUES ('t-completed','\(rLong.path)','\(safeDir)',\(nowEpoch - 3),0,NULL,'vscode','','openai');
            INSERT INTO threads VALUES ('t-failed','\(rLong.path)','\(safeDir)',\(nowEpoch - 4),0,NULL,'vscode','','openai');
            INSERT INTO threads VALUES ('t-stale','\(rStale.path)','\(safeDir)',\(nowEpoch - 900),0,NULL,'vscode','','openai');
            INSERT INTO threads VALUES ('t-sub','\(rSub.path)','\(safeDir)',\(nowEpoch - 1),0,NULL,'{"subagent":{"thread_spawn":{}}}','','openai');
            INSERT INTO threads VALUES ('t-child','\(rSub.path)','\(safeDir)',\(nowEpoch - 1),0,'parent','vscode','','openai');
            INSERT INTO threads VALUES ('t-arch','\(rSub.path)','\(safeDir)',\(nowEpoch - 1),1,NULL,'vscode','','openai');
            INSERT INTO threads VALUES ('t-exec','\(rSub.path)','\(safeDir)',\(nowEpoch - 1),0,NULL,'exec','','openai');
            INSERT INTO threads VALUES ('t-guard','\(rSub.path)','\(safeDir)',\(nowEpoch - 1),0,NULL,'vscode','guardian_review','openai');
            INSERT INTO threads VALUES ('t-relay','\(rRelay.path)','\(safeDir)',\(nowEpoch - 1),0,NULL,'vscode','','meridian_relay');
            """)
        try f.sql(f.history, """
            INSERT INTO thread_turns VALUES ('t-long','t1',1,'inProgress',NULL,\(nowEpoch - 120));
            INSERT INTO thread_turns VALUES ('t-live','t1',1,'completed',NULL,\(nowEpoch - 300));
            INSERT INTO thread_turns VALUES ('t-done-tail','t1',1,'inProgress',NULL,\(nowEpoch - 30));
            INSERT INTO thread_turns VALUES ('t-completed','t1',1,'completed',NULL,\(nowEpoch - 20));
            INSERT INTO thread_turns VALUES ('t-failed','t1',1,'failed','{"codexErrorInfo":"usageLimitExceeded"}',\(nowEpoch - 20));
            INSERT INTO thread_turns VALUES ('t-stale','old',1,'inProgress',NULL,\(nowEpoch - 900));
            INSERT INTO thread_turns VALUES ('t-sub','s1',1,'inProgress',NULL,\(nowEpoch - 10));
            INSERT INTO thread_turns VALUES ('t-child','s1',1,'inProgress',NULL,\(nowEpoch - 10));
            INSERT INTO thread_turns VALUES ('t-arch','s1',1,'inProgress',NULL,\(nowEpoch - 10));
            INSERT INTO thread_turns VALUES ('t-exec','s1',1,'inProgress',NULL,\(nowEpoch - 10));
            INSERT INTO thread_turns VALUES ('t-guard','s1',1,'inProgress',NULL,\(nowEpoch - 10));
            INSERT INTO thread_turns VALUES ('t-relay','r1',1,'inProgress',NULL,\(nowEpoch - 10));
            """)
        let detected = ThreadResumer.detectActive(codexHome: store.codexHome, since: launch, now: now)
        equal(detected.map(\.id), ["t-long", "t-live"])
        equal(detected.map(\.cwd), [workDir.path, workDir.path])

        let fakeBin = f.root.appending(path: "fake-codex"), logFile = f.root.appending(path: "queue.log")
        let script = """
        #!/bin/sh
        printf 'CODEX_HOME=%s\\n' "$CODEX_HOME" > '\(logFile.path)'
        for a in "$@"; do printf 'ARG=%s\\n' "$a" >> '\(logFile.path)'; done
        case " $* " in *" bad-thread "*) exit 1 ;; esac
        """
        try Data(script.utf8).write(to: fakeBin)
        chmod(fakeBin.path, 0o700)
        final class Box: @unchecked Sendable {
            var running = true, events = [String](), woke = [String](), delivered = [(String, String)]()
        }
        let box = Box()
        let ok = CodexClient.queueResume((id: "t-long", cwd: workDir.path),
                                         message: ThreadResumer.prompt, codexHome: store.codexHome,
                                         binary: fakeBin, wake: { box.woke.append($0) })
        equal(ok, true)
        equal(box.woke, ["t-long"])
        let logged = try String(contentsOf: logFile, encoding: .utf8)
        precondition(logged.contains("CODEX_HOME=\(store.codexHome.path)"))
        precondition(logged.contains("ARG=queue\nARG=-C\nARG=\(workDir.path)\nARG=--thread\nARG=t-long\nARG=--message\nARG=\(ThreadResumer.prompt)\nARG=--resume"))
        let failed = CodexClient.queueResume((id: "bad-thread", cwd: ""), message: ThreadResumer.prompt,
                                             codexHome: store.codexHome, binary: fakeBin,
                                             wake: { box.woke.append($0) })
        equal(failed, false)
        equal(box.woke, ["t-long"])

        let coordinator = SwitchCoordinator(store, running: { box.running }, quit: {
            box.events.append("quit"); box.running = false
        }, reopen: {
            box.events.append("reopen"); box.running = true
        }, detectActive: {
            box.events.append("detect")
            return ThreadResumer.detectActive(codexHome: store.codexHome, since: launch, now: now)
        }, resumeActive: { threads in
            box.events.append("resume")
            return ThreadResumer.resume(threads, pauseMicroseconds: 0, waitReady: { true }, deliver: { thread, message in
                box.delivered.append((thread.id, message))
                return thread.id == "t-long"
            })
        })
        equal(try await coordinator.change(f.bobID, relay: false, mode: .restart), .replaced(reopen: true))
        equal(box.events, ["detect", "quit", "reopen", "resume"])
        let report = await coordinator.lastResume
        equal(report.resumed.count + report.failed.count, 2)
        equal(report.resumed, ["t-long"])
        equal(report.failed, ["t-live"])
        equal(box.delivered.map(\.0), ["t-long", "t-live"])
        precondition(box.delivered.allSatisfy { $0.1 == ThreadResumer.prompt })

        box.events = []; box.delivered = []
        equal(try await coordinator.change("limix", relay: true, mode: .restart), .replaced(reopen: true))
        equal(box.events, ["quit", "reopen"])
        equal(await coordinator.lastResume.resumed + coordinator.lastResume.failed, [])
        equal(box.delivered.isEmpty, true)

        box.events = []
        let alice = store.discover().saved.first { $0.id != f.bobID }!.id
        try store.updateSettings { $0.autoSwitchOnLimit = true; $0.switchThresholdPercent = 10 }
        try store.cache(Quota([.init(18000, remaining: 5)]), for: f.bobID)
        try store.cache(Quota([.init(18000, remaining: 90)]), for: alice)
        equal(try await coordinator.change(f.bobID, relay: false, mode: .later), .queued)
        equal(await coordinator.lastResume.resumed + coordinator.lastResume.failed, [])
        _ = try await coordinator.cancel()
        equal(try await coordinator.change(f.bobID, relay: false, mode: .restart), .replaced(reopen: true))
        let engine = AutoSwitcher(store, coordinator: coordinator)
        let auto = try await engine.autoSwitch(threadID: "t-completed")
        equal(auto.target, alice)
        equal(auto.check.thresholdReached, true)
        equal(auto.resume.resumed + auto.resume.failed, ["t-long", "t-live"])
        precondition(!(auto.resume.resumed + auto.resume.failed).contains("t-completed"))
        print("PASS Auto-resume · active detection, exclusions, queue CLI args, official switch order, relay skip, auto-switch coexistence")
    }
}
