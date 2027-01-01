import Foundation
import Instrument
import WorkbenchCore

extension Meridian {
    var ledger: FactoryLedger { FactoryLedger(root: root) }
    func work() throws -> Record {
        let project = args["project"] ?? ""
        switch args.action {
        case "update", "done":
            let closing = args.action == "done"
            var input = WorkUpdate(currentDirectory: .currentDirectory())
            input.id = args["id"]
            input.title = args["title"]
            input.project = args["project"]
            input.client = try option("client")
            input.conversation = args["conversation"]
            input.conversationTitle = args["conversation-title"]
            input.state = closing ? .done : try option("state")
            input.stage = try stageOption(args["stage"])
            input.step = args["step"]
            input.outcome = try option("step-outcome")
            if let value = args["progress"] {
                guard let number = Int(value), (0...100).contains(number) else { throw Failure.usage }
                input.progress = number
            }
            input.note = args["note"]
            input.ask = args["ask"]
            input.deliverable = args["deliverable"]
            input.media = args.media.map(WorkMedia.init(argument:))
            input.rework = args.has("rework")
            input.workspace = args["workspace"]
            input.branch = args["branch"]
            input.mr = args["mr"]
            let saved = try CollaborationRunner(profile: profile).checkIn(input, closing: closing)
            var result = entry(saved)
            result["text"] = "\(saved.taskID) · \(saved.state.label) · \(saved.headline)"
            return result
        case "list":
            let items = try workList(project: project, state: args["state"], stage: args["stage"])
            return ["tasks": items.map { task($0) }, "count": items.count,
                    "text": items.isEmpty ? "还没有匹配的任务。" : items.map {
                        "\($0.id)  \($0.project) · \($0.title)  \($0.latest.stage.label) · \($0.state.label) \($0.latest.progress)%  \($0.latest.headline)"
                    }.joined(separator: "\n")]
        case "feed":
            let hours = try args.positive("hours", fallback: 3)
            guard [1, 3, 6, 24].contains(hours) else { throw Failure.usage }
            let rows = try FactorySnapshot(ledger.histories()).recent(.rolling(hours: hours), project: project)
            return ["hours": hours, "events": rows.map(entry), "count": rows.count,
                    "text": rows.isEmpty ? "这段时间还没有新播报。" : rows.map {
                        "\($0.date.formatted(.iso8601))  \($0.project) · \($0.client.name)  \($0.headline)"
                    }.joined(separator: "\n")]
        case "stats":
            let days = try args.positive("days", fallback: 7)
            let stats = try FactoryStats(FactorySnapshot(ledger.histories()).items(project: project), days: days)
            let average = stats.averageSeconds.map { "\(Int($0.rounded())) 秒" } ?? "暂无"
            let rate = stats.reworkRate.map { String(format: "%.1f%%", $0 * 100) } ?? "暂无"
            let delta = stats.change.map { String(format: "%+.1f%%", $0 * 100) } ?? "上期无交付"
            let text = stats.completed == 0 ? "近 \(days) 天还没有交付，当前有 \(stats.needsYou) 项等你拍板。" :
                "近 \(days) 天搞定 \(stats.completed) 项（\(delta)），平均 \(average)，返工占 \(rate)，还有 \(stats.needsYou) 项等你拍板。"
            return ["days": days, "completed": stats.completed, "previous": stats.previous,
                    "change": stats.change as Any? ?? NSNull(), "averageSeconds": stats.averageSeconds as Any? ?? NSNull(),
                    "reworked": stats.reworked, "reworkRate": stats.reworkRate as Any? ?? NSNull(), "needsYou": stats.needsYou,
                    "text": text]
        default: throw Failure.usage
        }
    }

    private func stageOption(_ input: String?) throws -> WorkStage? {
        guard let input else { return nil }
        guard let stage = WorkbenchConfig.current.workflow.resolve(input) else { throw Failure.usage }
        return stage
    }

    func workList(project: String, state: String?, stage: String?) throws -> [WorkItem] {
        let filter = try stageOption(stage)
        if let state, WorkState(rawValue: state) == nil { throw Failure.usage }
        let groups = try state == WorkState.done.rawValue || filter == WorkbenchConfig.current.workflow.terminal ? ledger.histories() : ledger.activeHistories()
        return FactorySnapshot(groups).items(project: project).filter { item in
            (state == nil ? filter == WorkbenchConfig.current.workflow.terminal || item.state != .done : item.state.rawValue == state) &&
            (filter == nil || item.latest.stage == filter)
        }
    }

    private func option<T: RawRepresentable>(_ key: String) throws -> T? where T.RawValue == String {
        guard let raw = args[key] else { return nil }
        guard let value = T(rawValue: raw) else { throw Failure.usage }
        return value
    }

    private func origin(_ source: WorkSource) -> Record {
        ["client": source.client.rawValue, "conversation": source.conversation, "conversationTitle": source.title]
    }

    private func entry(_ e: WorkEvent) -> Record {
        var result: Record = ["id": e.taskID, "event": e.id, "at": e.date.formatted(.iso8601), "title": e.title,
                              "project": e.project, "state": e.state.rawValue, "step": e.step,
                              "stage": e.stage.rawValue, "stageLabel": e.stage.label,
                              "stepOutcome": e.outcome.rawValue, "progress": e.progress, "note": e.note, "ask": e.ask,
                              "deliverable": e.deliverable, "rework": e.rework, "workspace": e.workspace,
                              "branch": e.branch, "mr": e.mr, "media": e.media.map(\.record)]
        result.merge(origin(e.source)) { _, value in value }
        return result
    }

    func task(_ item: WorkItem, at date: Date = Date()) -> Record {
        var row = entry(item.latest)
        row["sources"] = item.sources.map(origin)
        row["started"] = item.started.formatted(.iso8601)
        row["reworked"] = item.reworked
        row["media"] = item.media.map(\.record)
        row["deliverable"] = item.deliverable
        row["steps"] = item.steps.map { step -> Record in
            ["step": step.name, "stage": step.stage.rawValue, "stageLabel": step.stage.label,
             "client": step.source.client.rawValue, "outcome": step.outcome.rawValue,
             "seconds": Int(step.seconds(at: date)), "note": step.note, "rework": step.rework, "media": step.media.map(\.record)]
        }
        return row
    }
}
