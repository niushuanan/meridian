import Foundation
import Instrument

package struct LimitCheck: Sendable {
    package let status: String
    package let limitExceeded: Bool
    package let source: String
    package var eventAt: Date?
    package var completedAt: Date? { status == "completed" ? eventAt : nil }
    package var effectiveThreshold = 0
    package var remaining: Double?
    package var quotaUpdatedAt: Date?
    var canCheckThreshold: Bool { status == "completed" && effectiveThreshold > 0 }
    package var needsQuotaCheck: Bool { canCheckThreshold && remaining == nil }
    package var thresholdReached: Bool {
        guard let remaining else { return false }
        return canCheckThreshold && remaining <= Double(effectiveThreshold)
    }
    package var triggerReason: String {
        limitExceeded ? "limit_exceeded" : thresholdReached ? "threshold_reached" : "none"
    }
}

struct LimitDetector {
    let home: URL
    struct Turn {
        var id: String, status: String, error: [String: Any]
        var source = "history"
        var eventAt: Date?
        // A closing task_complete must not turn a rejected or interrupted turn into success.
        var blocksSwitch: Bool {
            status == "interrupted" || (status == "failed" && !error.isEmpty && !LimitDetector.exhausted(error))
        }
    }

    static func merge(saved: Turn?, live: Turn?) -> Turn? {
        guard var live else { return saved }
        guard let saved, live.id.isEmpty || live.id == saved.id else { return live }
        if saved.blocksSwitch { return saved }
        if live.status == "interrupted" { return live }
        if live.status == "inProgress" {
            return saved.status == "inProgress" && !live.error.isEmpty ? live : saved
        }
        // A bare close confirms the end of the turn, not that its error was resolved.
        if live.error.isEmpty && !saved.error.isEmpty {
            if saved.status == "failed" { return saved }
            if saved.status == "inProgress" {
                live.status = "failed"
                live.error = saved.error
            }
        }
        return live
    }

    static func exhausted(_ error: [String: Any]) -> Bool {
        let code = error.text("codexErrorInfo")
        let info = code.isEmpty ? error.text("codex_error_info") : code
        let message = error.text("message").lowercased()
        let reason = info.lowercased() + " " + message
        if ["overload", "policy", "safety", "misalignment", "安全拦截"].contains(where: reason.contains) { return false }
        return info == "usageLimitExceeded" || info == "usage_limit_exceeded" ||
            ["hit your usage limit", "usage_limit_exceeded", "usage limit reached", "insufficient_quota"]
                .contains(where: message.contains)
    }

    func check(_ id: String) throws -> LimitCheck {
        var latest: Turn?, earlierIDs = [String]()
        let history = home.appending(path: "thread_history_1.sqlite")
        if history.exists {
            try Database.readSQLite(.file(history)) { db in
                try db.query("""
                    SELECT turn_id, status, error_json FROM thread_turns
                    WHERE thread_id = ? ORDER BY rollout_ordinal DESC LIMIT 8
                    """, binding: id) { row in
                    let turnID = row.text(0)
                    if latest == nil {
                        latest = Turn(id: turnID, status: row.text(1), error: object(Data(row.text(2).utf8)) ?? [:])
                    } else if !turnID.isEmpty {
                        earlierIDs.append(turnID)
                    }
                }
            }
        }
        let live = try tail(id)
        let staleLive = live.map { !$0.id.isEmpty && $0.id != latest?.id && earlierIDs.contains($0.id) } ?? false
        latest = staleLive ? latest : Self.merge(saved: latest, live: live)
        guard let turn = latest else { return LimitCheck(status: "unknown", limitExceeded: false, source: "none") }
        return LimitCheck(status: turn.status, limitExceeded: turn.status == "failed" && Self.exhausted(turn.error),
                          source: turn.source, eventAt: turn.eventAt)
    }

    private func tail(_ id: String) throws -> Turn? {
        let state = home.appending(path: "state_5.sqlite")
        guard state.exists else { return nil }
        let path = try Database.readSQLite(.file(state)) { db in
            var path = ""
            try db.query("SELECT rollout_path FROM threads WHERE id = ? LIMIT 1", binding: id) { path = $0.text(0) }
            return path
        }
        guard !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard url.pathExtension == "jsonl", url.path.hasPrefix(home.resolvingSymlinksInPath().path + "/"),
              let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        let length = try file.seekToEnd(), limit: UInt64 = 131072
        try file.seek(toOffset: length > limit ? length - limit : 0)
        let bytes = try file.read(upToCount: Int(limit)) ?? Data()
        var turn: Turn?, eventTime = ""
        for line in bytes.split(separator: 10) {
            guard let event = object(Data(line)), event.text("type") == "event_msg",
                  let payload = event["payload"] as? [String: Any] else { continue }
            let type = payload.text("type")
            let turnID = payload.text("turn_id").isEmpty ? turn?.id ?? "" : payload.text("turn_id")
            let nested = payload["error"] as? [String: Any]
            var status = payload.text("status")
            switch type {
            case "task_started", "turn_started": status = "inProgress"
            case "task_complete", "turn_completed":
                // Desktop closes the task even when the last turn failed.
                if nested?.isEmpty == false && status != "interrupted" { status = "failed" }
                else if status.isEmpty { status = "completed" }
            case "turn_aborted": status = "interrupted"
            case "turn_failed", "task_failed": status = "failed"
            case "error": if status.isEmpty { status = "inProgress" }
            default: continue
            }
            let direct = type == "error" || status == "failed"
            let error = nested ?? (direct && (payload["message"] != nil || payload["codexErrorInfo"] != nil ||
                                              payload["codex_error_info"] != nil) ? payload : [:])
            let next = Turn(id: turnID, status: status, error: error, source: "rollout")
            turn = Self.merge(saved: turn, live: next)
            if ["completed", "failed", "interrupted"].contains(status) || type == "error" {
                let ts = event.text("timestamp")
                if !ts.isEmpty { eventTime = ts }
            }
        }
        if let status = turn?.status, ["completed", "failed", "interrupted"].contains(status) {
            let style = Date.ISO8601FormatStyle(includingFractionalSeconds: eventTime.contains("."))
            turn?.eventAt = (try? Date(eventTime, strategy: style)) ?? FileStamp(url).map {
                Date(timeIntervalSince1970: Double($0.seconds) + Double($0.nanos) / 1e9)
            }
        }
        return turn
    }
}
