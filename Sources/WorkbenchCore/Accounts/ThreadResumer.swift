import AppKit
import Foundation
import Instrument

package typealias ActiveThread = (id: String, cwd: String)
package typealias ResumeReport = (resumed: [String], failed: [String])

package enum ThreadResumer {
    package static var prompt: String { "继续，因为刚刚电脑异常中断了，请从中断处继续，依然以同样的强度正常跑完全部流程。" }
    package static var empty: ResumeReport { ([], []) }

    static func validID(_ id: String) -> Bool { id.matchesPattern(#"\A[A-Za-z0-9_][A-Za-z0-9_-]{0,79}\z"#) }

    package static func detectActive(codexHome: URL, since: Date?, now: Date = Date()) -> [ActiveThread] {
        let state = codexHome.appending(path: "state_5.sqlite")
        guard state.exists else { return [] }
        let minActivity = max(Int(now.timeIntervalSince1970) - 7200, since.map { Int($0.timeIntervalSince1970) - 5 } ?? 0)
        let root = codexHome.resolvingSymlinksInPath().path + "/"
        var ids = [String](), cwds = [String]()
        _ = try? Database.readSQLite(.file(state)) { db in
            try? db.query("""
                SELECT DISTINCT id, coalesce(rollout_path,''), coalesce(cwd,''), coalesce(updated_at,0) FROM threads
                WHERE coalesce(archived,0) = 0 AND attached_thread_parent_id IS NULL
                  AND coalesce(source,'') NOT LIKE '%subagent%' AND coalesce(source,'') <> 'exec'
                  AND coalesce(thread_source,'') NOT IN ('subagent','guardian_review')
                  AND coalesce(model_provider,'') IN ('','openai')
                ORDER BY updated_at DESC LIMIT 64
                """) {
                let id = $0.text(0), path = $0.text(1), raw = $0.number(3)
                guard validID(id) else { return }
                let updated = raw > 10_000_000_000 ? Int(raw / 1000) : Int(raw)
                var mtime = 0
                if !path.isEmpty {
                    let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
                    if url.pathExtension == "jsonl", url.path.hasPrefix(root) { mtime = FileStamp(url)?.seconds ?? 0 }
                }
                if max(mtime, updated) >= minActivity { ids.append(id); cwds.append($0.text(2)) }
            }
        }
        let detector = LimitDetector(home: codexHome)
        var active = [ActiveThread]()
        for i in ids.indices where (try? detector.check(ids[i]).status) == "inProgress" {
            active.append((ids[i], cwds[i]))
        }
        return active
    }

    static func deliverAll(_ threads: [ActiveThread], codexHome: URL) -> ResumeReport {
        guard !threads.isEmpty else { return empty }
        guard CodexClient.waitForReady() else { return ([], threads.map(\.id)) }
        let desktop = MacCodexDesktop(profile: codexHome.deletingLastPathComponent())
        let previousApp = NSWorkspace.shared.frontmostApplication
        defer {
            if let app = previousApp, !app.isTerminated {
                let name = app.localizedName ?? ""
                if name != "Codex" && name != "ChatGPT" { app.activate(options: .activateAllWindows) }
            }
        }
        var resumed = [String](), failed = [String]()
        for i in threads.indices {
            if i > 0 { usleep(800_000) }
            let ok = deliverThread(
                threads[i], message: prompt, codexHome: codexHome, binary: CodexClient.executable,
                desktop: desktop, firstInBatch: i == 0
            )
            if ok { resumed.append(threads[i].id) } else { failed.append(threads[i].id) }
        }
        return (resumed, failed)
    }

    static func deliverThread(
        _ thread: ActiveThread, message: String, codexHome: URL, binary: URL,
        desktop: any CodexDesktopBridge, firstInBatch: Bool = false,
        enqueue: ((ActiveThread, String) -> Bool)? = nil, wake: ((String) -> Void)? = nil,
        autoWaitSeconds: Double = 1.8, retryDelaySeconds: Double = 2.5, confirmWaitSeconds: Double = 4.0
    ) -> Bool {
        guard validID(thread.id) else { return false }
        let state = CodexState(profile: codexHome.deletingLastPathComponent(), codexHome: codexHome)
        let meta = try? state.resolveThread(thread.id)
        let rolloutPath = meta?.logPath ?? "", title = meta?.title ?? ""
        let beforeSize = state.fileSize(rolloutPath)
        let existing = state.queuedItems(thread: thread.id)
        let reused = state.findQueued(existing, matching: message)
        let initialStatus = (try? LimitDetector(home: codexHome).check(thread.id).status) ?? ""
        let snippet = state.matchSnippet(for: message)
        let verifySnippet = String(snippet.prefix(24))

        func started() -> Bool {
            if rolloutAdvanced(state: state, path: rolloutPath, afterByte: beforeSize, snippet: verifySnippet) { return true }
            guard initialStatus != "inProgress" else { return false }
            let stillQueued = state.findQueued(state.queuedItems(thread: thread.id), matching: message) != nil
            return !stillQueued && (try? LimitDetector(home: codexHome).check(thread.id).status) == "inProgress"
        }
        func waitStarted(_ seconds: Double) -> Bool {
            let deadline = Date().addingTimeInterval(max(0, seconds))
            while true {
                if started() { return true }
                if Date() >= deadline { return false }
                Thread.sleep(forTimeInterval: 0.15)
            }
        }

        if reused == nil {
            let ok = enqueue?(thread, message) ?? CodexClient.queueMessage(thread, message: message, codexHome: codexHome, binary: binary)
            guard ok else { return false }
        }
        if started() { return true }
        if let wake { wake(thread.id) } else { CodexClient.wakeThread(thread.id) }
        if waitStarted(autoWaitSeconds) { return true }

        // Codex Desktop pauses queued items on `interrupted` threads until started via UI/AX.
        guard desktop.accessibilityTrusted else { return false }
        let attempts = firstInBatch ? 3 : 2
        let steerWait = firstInBatch ? 8.0 : 5.0
        for attempt in 0..<attempts {
            if attempt > 0 {
                if retryDelaySeconds > 0 { Thread.sleep(forTimeInterval: retryDelaySeconds) }
                if started() { return true }
            }
            let current = state.queuedItems(thread: thread.id)
            let match = state.findQueued(current, matching: message)
            if match == nil && state.queueDB.exists {
                if waitStarted(min(confirmWaitSeconds, 2.0)) { return true }
            }
            let ax = desktop.clickSteer(
                thread: thread.id, expectedTitle: title, matchSnippet: snippet,
                exactIndex: match?.index, beforeCount: nil, steerAll: false,
                dedup: true, waitSeconds: steerWait, focus: true
            )
            if waitStarted(ax.ok ? confirmWaitSeconds : min(confirmWaitSeconds, 0.8)) { return true }
            if ax.ok && state.queueDB.exists && state.findQueued(state.queuedItems(thread: thread.id), matching: message) == nil {
                return true
            }
            if !ax.ok && ax.code == "ACCESSIBILITY_DENIED" { return false }
        }
        return started()
    }

    private static func rolloutAdvanced(state: CodexState, path: String, afterByte offset: UInt64, snippet: String) -> Bool {
        guard let url = state.logURL(for: path), let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: offset)) != nil,
              let data = try? handle.readToEnd(), !data.isEmpty else { return false }
        let chunk = String(decoding: data, as: UTF8.self)
        if chunk.contains("\"task_started\"") || chunk.contains("\"turn_started\"") { return true }
        guard !snippet.isEmpty else { return false }
        if chunk.contains(snippet) { return true }
        let escaped = snippet.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return chunk.contains(escaped)
    }

    package static func resume(
        _ threads: [ActiveThread], pauseMicroseconds: UInt32,
        waitReady: () -> Bool, deliver: (ActiveThread, String) -> Bool
    ) -> ResumeReport {
        guard !threads.isEmpty else { return empty }
        guard waitReady() else { return ([], threads.map(\.id)) }
        var resumed = [String](), failed = [String]()
        for i in threads.indices {
            if i > 0 && pauseMicroseconds > 0 { usleep(pauseMicroseconds) }
            if deliver(threads[i], prompt) { resumed.append(threads[i].id) } else { failed.append(threads[i].id) }
        }
        return (resumed, failed)
    }
}
