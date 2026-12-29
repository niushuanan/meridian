import Foundation
import Instrument
import WorkbenchCore

extension Meridian {
    var boardLedger: BoardLedger { BoardLedger(root: root) }

    func board() throws -> Record {
        switch args.action {
        case "add":
            guard let title = args["title"], !title.isEmpty else { throw Failure.usage }
            var input = BoardPinInput()
            input.id = args["id"]
            input.day = args["day"]
            input.environment = args["env"]
            if let raw = args["kind"] {
                guard let kind = BoardPinKind(rawValue: raw) else { throw Failure.usage }
                input.kind = kind
            }
            input.title = title
            input.summary = args["summary"] ?? ""
            input.metrics = try args.metrics.map { raw in
                guard let m = BoardMetric(argument: raw) else { throw Failure.usage }
                return m
            }
            input.evidence = args["evidence"] ?? ""
            input.origin = args["origin"] ?? ""
            input.proposal = args["proposal"] ?? ""
            input.modules = args["modules"] ?? ""
            input.rawSample = args["raw-sample"] ?? ""
            input.media = args.media.map(WorkMedia.init(argument:))
            if let raw = args["x"] { guard let v = Double(raw) else { throw Failure.usage }; input.posX = v }
            if let raw = args["y"] { guard let v = Double(raw) else { throw Failure.usage }; input.posY = v }
            let saved = try boardLedger.add(input)
            var out = saved.record
            out["text"] = "\(saved.id) · \(saved.kind.label) · \(saved.environment) · \(saved.title)"
            return out

        case "list":
            let status: BoardPinStatus?
            if let raw = args["status"] {
                guard let parsed = BoardPinStatus(rawValue: raw) else { throw Failure.usage }
                status = parsed
            } else { status = nil }
            let kind: BoardPinKind?
            if let raw = args["kind"] {
                guard let parsed = BoardPinKind(rawValue: raw) else { throw Failure.usage }
                kind = parsed
            } else { kind = nil }
            let env = args["env"] ?? ""
            let rows = try boardLedger.pins(day: args["day"], status: status).filter {
                (kind == nil || $0.kind == kind) && (env.isEmpty || $0.environment == env)
            }
            let text = rows.isEmpty ? "监控画板还没有匹配的节点。" : rows.map {
                "\($0.id)  \($0.day)  \($0.kind.label) · \($0.environment)  [\($0.status.label)]  \($0.title)"
            }.joined(separator: "\n")
            return ["pins": rows.map(\.record), "count": rows.count, "text": text]

        case "act":
            guard let id = args["id"], let pin = try boardLedger.pin(id: id) else {
                throw Problem("找不到指定的监控画板节点。")
            }
            let dispatcher = BoardDispatcher(profile: profile, root: root)
            let receipt = try dispatcher.dispatchExecute(pin: pin, userNote: args["note"] ?? "", dryRun: args.has("dry-run"))
            return ["id": pin.id, "mode": receipt.mode, "taskId": receipt.taskID, "title": receipt.title,
                    "text": "\(pin.id) · \(receipt.summary)\(receipt.taskID.isEmpty ? "" : "（任务 \(receipt.taskID)）")"]

        case "decline":
            guard let id = args["id"] else { throw Failure.usage }
            let reason = args["reason"] ?? ""
            let saved = try boardLedger.update(id) { pin in
                pin.status = .declined
                pin.declinedReason = reason
            }
            var out = saved.record
            out["text"] = "\(saved.id) · 已标记不同意\(reason.isEmpty ? "" : " · \(reason)")"
            return out

        case "restore":
            guard let id = args["id"] else { throw Failure.usage }
            let saved = try boardLedger.update(id) { pin in
                pin.status = .unread
                pin.declinedReason = ""
                pin.day = BoardClock.dayKey()
            }
            var out = saved.record
            out["text"] = "\(saved.id) · 已重新放回今日画布"
            return out

        case "run-start":
            let envs = splitCSV(args["env"])
            let wins = splitCSV(args["window"])
            let run = try boardLedger.startRun(environments: envs, windows: wins,
                                               conversationID: args["conversation"] ?? "",
                                               note: args["note"] ?? "")
            var out = run.record
            out["text"] = "\(run.id) · 开始采集 · \(run.environments.joined(separator: "、"))"
            return out

        case "run-finish":
            guard let id = args["id"] else { throw Failure.usage }
            let count = args["count"].flatMap(Int.init)
            let run = try boardLedger.finishRun(id: id, status: args["status"] ?? "done", pinCount: count,
                                                conversationID: args["conversation"], note: args["note"])
            var out = run.record
            out["text"] = "\(run.id) · 采集结束（\(run.status) · \(run.pinCount) 条）"
            return out

        case "memories":
            let rows = try boardLedger.pins(status: .declined, limit: 50)
            let list: [Record] = rows.map {
                ["id": $0.id, "day": $0.day, "environment": $0.environment, "kind": $0.kind.rawValue,
                 "title": $0.title, "reason": $0.declinedReason]
            }
            let text = rows.isEmpty ? "暂无不同意避坑记录。" : rows.map {
                "\($0.day)  \($0.title)  ·  \($0.declinedReason.isEmpty ? "未填理由" : $0.declinedReason)"
            }.joined(separator: "\n")
            return ["memories": list, "count": list.count, "text": text]

        case "collect":
            let dispatcher = BoardDispatcher(profile: profile, root: root)
            let receipt = try dispatcher.dispatchCollect(environments: splitCSV(args["env"]),
                                                         windows: splitCSV(args["window"]),
                                                         dryRun: args.has("dry-run"))
            return ["runId": receipt.runID, "mode": receipt.mode, "title": receipt.title,
                    "text": "\(receipt.runID) · \(receipt.summary)"]

        default: throw Failure.usage
        }
    }

    private func splitCSV(_ raw: String?) -> [String] {
        guard let raw, !raw.isEmpty else { return [] }
        return raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
