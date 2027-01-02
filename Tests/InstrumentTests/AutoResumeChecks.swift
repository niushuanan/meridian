import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testAutoResumeReliability() async throws {
        // 1. waitForReady ignores short-lived codex helper processes and waits for stable app-server.
        let timeline = [false, true, false, false, true, true, true, true]
        var cursor = 0
        let ready = CodexClient.waitForReady(maxAttempts: 12, stableChecks: 4, pollMicroseconds: 0, isRunning: {
            defer { cursor += 1 }
            return cursor < timeline.count ? timeline[cursor] : true
        }, sleep: { _ in })
        equal(ready, true)
        equal(cursor, 8)
        var flicker = 0
        let unstable = CodexClient.waitForReady(maxAttempts: 8, stableChecks: 3, pollMicroseconds: 0, isRunning: {
            defer { flicker += 1 }
            return flicker % 2 == 0
        }, sleep: { _ in })
        equal(unstable, false)

        // 2. LimitDetector does not let stale rollout tail from an earlier turn overwrite a newer inProgress turn.
        let f = try RelayFixture(), store = f.store
        defer { try? FileManager.default.removeItem(at: f.root) }
        let now = Date(), nowEpoch = Int(now.timeIntervalSince1970)
        let stateDB = store.codexHome.appending(path: "state_5.sqlite")
        let queueDB = store.codexHome.appending(path: "queue_1.sqlite")
        try f.sql(stateDB, """
            CREATE TABLE threads (
                id TEXT PRIMARY KEY, rollout_path TEXT, cwd TEXT, updated_at INTEGER,
                archived INTEGER, attached_thread_parent_id TEXT, source TEXT,
                thread_source TEXT, model_provider TEXT, name TEXT, title TEXT
            );
            """)
        try f.sql(queueDB, """
            CREATE TABLE queued_items (
                id TEXT PRIMARY KEY, thread_id TEXT, queue_order INTEGER,
                created_at_ms INTEGER, payload_json TEXT
            );
            """)
        let rFresh = store.codexHome.appending(path: "rollout-fresh.jsonl")
        try Data(#"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"old-1"}}"#.utf8).write(to: rFresh)
        try f.sql(stateDB, """
            INSERT INTO threads VALUES ('t-fresh','\(rFresh.path)','\(f.root.path)',\(nowEpoch),0,NULL,'vscode','','openai','新轮次','新轮次');
            """)
        try f.sql(f.history, """
            INSERT INTO thread_turns VALUES ('t-fresh','old-1',1,'completed',NULL);
            INSERT INTO thread_turns VALUES ('t-fresh','new-2',2,'inProgress',NULL);
            """)
        let detector = LimitDetector(home: store.codexHome)
        equal(try detector.check("t-fresh").status, "inProgress")
        equal(ThreadResumer.detectActive(codexHome: store.codexHome, since: now.addingTimeInterval(-300), now: now).map(\.id), ["t-fresh"])
        // A genuinely newer turn_id in rollout still takes precedence over thread_turns.
        try Data(#"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"newer-3"}}"#.utf8).write(to: rFresh)
        equal(try detector.check("t-fresh").status, "completed")

        // 3. Interrupted thread: paused queue needs AX trigger (with cold-start retry) + rollout verification.
        let rInt = store.codexHome.appending(path: "rollout-interrupted.jsonl")
        let abortedLine = #"{"type":"event_msg","payload":{"type":"turn_aborted","turn_id":"t-prev","reason":"interrupted"}}"# + "\n"
        try Data(abortedLine.utf8).write(to: rInt)
        try f.sql(stateDB, """
            INSERT INTO threads VALUES ('t-int','\(rInt.path)','\(f.root.path)',\(nowEpoch),0,NULL,'vscode','','openai','中断任务','中断任务');
            """)
        try f.sql(f.history, "INSERT INTO thread_turns VALUES ('t-int','t-prev',1,'interrupted',NULL);")
        func insertQueued(_ id: String, _ text: String) throws {
            let payload = #"{"UserInput":{"content":[{"type":"text","text":"\#(text)"}]}}"#.replacingOccurrences(of: "'", with: "''")
            try f.sql(queueDB, "INSERT INTO queued_items VALUES ('\(id)','t-int',0,\(nowEpoch * 1000),'\(payload)');")
        }
        func appendRollout(_ url: URL, _ line: String) throws {
            let h = try FileHandle(forWritingTo: url)
            defer { try? h.close() }
            try h.seekToEnd()
            try h.write(contentsOf: Data((line + "\n").utf8))
        }

        // 3a. Untrusted AX leaves paused item unstarted -> must honestly report false (not false success).
        let untrusted = StubCodexDesktop(trusted: false)
        var enqueueCount = 0
        let blocked = ThreadResumer.deliverThread(
            (id: "t-int", cwd: f.root.path), message: ThreadResumer.prompt, codexHome: store.codexHome,
            binary: URL(fileURLWithPath: "/usr/bin/true"), desktop: untrusted, firstInBatch: true,
            enqueue: { _, msg in enqueueCount += 1; try? insertQueued("q1", msg); return true },
            wake: { _ in }, autoWaitSeconds: 0.05, retryDelaySeconds: 0, confirmWaitSeconds: 0.05
        )
        equal(blocked, false)
        equal(enqueueCount, 1)
        equal(untrusted.steerCalls, 0)

        // 3b. Dedup reuses already-queued q1, retries after cold-start mismatch, clicks Resume/Steer, and verifies rollout.
        let desktop = StubCodexDesktop(trusted: true)
        desktop.steerOutcome = CodexAXOutcome(ok: false, code: "THREAD_WINDOW_MISMATCH", error: "loading")
        desktop.onSteer = { _, _ in
            if desktop.steerCalls == 2 {
                desktop.steerOutcome = CodexAXOutcome(ok: true, clickedLabel: "继续", clickedCount: 1, remainingQueued: 0)
                try? f.sql(queueDB, "DELETE FROM queued_items WHERE thread_id='t-int';")
                try? appendRollout(rInt, #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"t-resumed"}}"#)
            }
        }
        let resumed = ThreadResumer.deliverThread(
            (id: "t-int", cwd: f.root.path), message: ThreadResumer.prompt, codexHome: store.codexHome,
            binary: URL(fileURLWithPath: "/usr/bin/true"), desktop: desktop, firstInBatch: true,
            enqueue: { _, _ in enqueueCount += 1; return true },
            wake: { _ in }, autoWaitSeconds: 0.05, retryDelaySeconds: 0, confirmWaitSeconds: 0.2
        )
        equal(resumed, true)
        equal(enqueueCount, 1)
        equal(desktop.steerCalls, 2)

        // 3c. Native auto-start on wake completes without touching AX.
        let rAuto = store.codexHome.appending(path: "rollout-auto.jsonl")
        try Data(#"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"t0"}}"# .utf8).write(to: rAuto)
        try f.sql(stateDB, """
            INSERT INTO threads VALUES ('t-auto','\(rAuto.path)','\(f.root.path)',\(nowEpoch),0,NULL,'vscode','','openai','自动出队','自动出队');
            """)
        try f.sql(f.history, "INSERT INTO thread_turns VALUES ('t-auto','t0',1,'completed',NULL);")
        let noAX = StubCodexDesktop(trusted: true)
        let autoOK = ThreadResumer.deliverThread(
            (id: "t-auto", cwd: f.root.path), message: ThreadResumer.prompt, codexHome: store.codexHome,
            binary: URL(fileURLWithPath: "/usr/bin/true"), desktop: noAX, firstInBatch: false,
            enqueue: { _, _ in true },
            wake: { _ in try? appendRollout(rAuto, #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"t1"}}"#) },
            autoWaitSeconds: 0.2, retryDelaySeconds: 0, confirmWaitSeconds: 0.1
        )
        equal(autoOK, true)
        equal(noAX.steerCalls, 0)

        // 4. Deferred reservation preserves active threads across schedule -> resumeIfReady -> deliverDeferredResume.
        final class SwitchBox: @unchecked Sendable { var running = true, resumed = [String]() }
        let box = SwitchBox()
        let coord = SwitchCoordinator(store, running: { box.running }, resumeActive: { threads in
            box.resumed = threads.map(\.id)
            return (threads.map(\.id), [])
        })
        try await coord.schedule(f.bobID, reopen: true, relay: false, active: [(id: "t-int", cwd: f.root.path)])
        equal(try await coord.resumeIfReady(), .queued)
        box.running = false
        equal(try await coord.resumeIfReady(), .replaced(reopen: true))
        let deferred = await coord.deliverDeferredResume()
        equal(deferred.resumed, ["t-int"])
        equal(box.resumed, ["t-int"])
        equal((await coord.deliverDeferredResume()).resumed, [])
        print("PASS Auto-resume reliability · stable wait, stale tail guard, interrupted AX resume, cold-start retry, deferred reservation")
    }
}
