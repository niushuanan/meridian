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
        resume(threads, pauseMicroseconds: 800_000, waitReady: CodexClient.waitForReady) {
            CodexClient.queueResume($0, message: $1, codexHome: codexHome, binary: CodexClient.executable, wake: nil)
        }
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
