import Foundation
import Instrument
import WorkbenchCore

extension Meridian {
    var boardLedger: BoardLedger { BoardLedger(root: root) }

    func board() async throws -> Record {
        switch args.action {
        case "add":
            guard let title = args["title"], !title.isEmpty else { throw Failure.usage }
            var input = BoardPinInput()
            input.id = args["id"]
            input.day = args["day"]
            input.environment = args["env"]
            input.kind = try boardOption("kind") ?? .ux
            input.severity = try boardOption("severity") ?? .p1
            input.issueKey = args["issue-key"] ?? ""
            input.steps = args.steps
            input.dossierSourcePath = args["dossier"] ?? ""
            input.prodAction = args["prod-action"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let loop: BoardCollabMode = try boardOption("collab") ?? .preferred(.current)
            guard loop.rawValue.isEmpty || BoardCollabMode.allCases.contains(loop) else { throw Problem("没有找到指定的协作流程。") }
            input.route = BoardRoutePlan(workspace: args["route-workspace"] ?? "", conversationID: args["route-conv"] ?? "",
                                         conversationTitle: args["route-conv-title"] ?? "",
                                         collab: loop, agentID: WorkbenchConfig.current.dispatchAgent?.id)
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
            out["text"] = "\(saved.id) · \(saved.severity.label) · \(saved.kind.label) · \(saved.environment) · \(saved.title)"
            return out

        case "list":
            let status: BoardPinStatus? = try boardOption("status")
            let kind: BoardPinKind? = try boardOption("kind")
            let env = args["env"] ?? ""
            let rows = try boardLedger.pins(day: args["day"], status: status).filter {
                (kind == nil || $0.kind == kind) && (env.isEmpty || $0.environment == env)
            }
            let text = rows.isEmpty ? "监控看板还没有匹配的节点。" : rows.map {
                "\($0.id)  \($0.day)  \($0.severity.label) · \($0.kind.label) · \($0.environment)  [\($0.status.label)]  \($0.title)"
            }.joined(separator: "\n")
            return ["pins": rows.map(\.record), "count": rows.count, "text": text]

        case "routes":
            let routes = try BoardRouting(profile: profile).options()
            let text = routes.isEmpty ? "暂无可派发的项目。" : routes.map {
                "\($0.label)  \($0.plan.workspace)  \($0.plan.conversationID)"
            }.joined(separator: "\n")
            return ["routes": routes.map(\.record), "count": routes.count, "text": text]

        case "schedule":
            let schedule = BoardSchedule(profile: profile)
            let paused = schedule.isPaused
            let state: BoardScheduleState
            if let raw = args["time"] {
                let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
                guard parts.count == 2, parts.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isNumber) }),
                      let hour = Int(parts[0]), let minute = Int(parts[1]) else { throw Failure.usage }
                state = try schedule.updateTime(hour: hour, minute: minute)
            } else {
                state = try schedule.read(paused: paused)
            }
            var out = state.record
            out["enabled"] = !paused
            let status = paused ? "已暂停" : "已启用"
            let other = state.unassessed.isEmpty ? "" : "未参与每日冲突检查　" + state.unassessed.joined(separator: "、")
            out["text"] = ["\(status) · 每日 \(state.time)（\(state.timeZone)）", state.conflictHint, other]
                .filter { !$0.isEmpty }.joined(separator: "\n")
            return out

        case "verify":
            guard let id = args["id"], let result = args["result"], ["cleared", "recurred"].contains(result) else {
                throw Failure.usage
            }
            let pin = try boardLedger.verify(id: id, cleared: result == "cleared", note: args["note"] ?? "")
            var out = pin.record
            out["text"] = "\(pin.id) · \(pin.status.label) · \(pin.title)"
            return out

        case "act":
            guard let id = args["id"], let pin = try boardLedger.pin(id: id) else {
                throw Problem("找不到指定的监控看板节点。")
            }
            let dispatcher = BoardDispatcher(profile: profile, root: root)
            var check: BoardRecovery.Check?
            if args.has("dispatch") || args.has("result") {
                guard let job = args["dispatch"], !job.isEmpty, let result = args["result"],
                      ["delivered", "missing"].contains(result), !args.has("confirm-prod") else { throw Failure.usage }
                check = .init(job, delivered: result == "delivered", note: args["note"] ?? "")
            }
            let production = args.has("confirm-prod") ? pin.prodAction : ""
            let receipt: BoardDispatchReceipt
            do {
                receipt = try await dispatcher.dispatchExecuteVerified(
                    pin: pin, userNote: args["note"] ?? "", codeOnly: production.isEmpty, dryRun: args.has("dry-run"), check: check
                )
            } catch let pending as BoardRecovery {
                throw Problem(pending.hint(pin))
            } catch let pending as BoardPendingDispatch {
                if pending.queued {
                    throw Problem("\(pending.localizedDescription) 任务 \(pending.taskID) 已排队，再次执行仅查询原对话的回执。")
                }
                let id = pending.requestID.uuidString.lowercased()
                throw Problem("\(pending.localizedDescription) 请核对回执 \(id) 和任务 \(pending.taskID)，不要重复派发。")
            }
            let scope = production.isEmpty ? "禁止生产写操作" : "仅授权生产动作「\(production)」"
            return ["id": pin.id, "mode": receipt.mode, "taskId": receipt.taskID, "title": receipt.title,
                    "conversationId": receipt.conversationID, "route": receipt.route.record,
                    "action": receipt.action, "fellBackToNew": receipt.fellBackToNew, "prodAction": production,
                    "text": "\(pin.id) · \(receipt.summary)\(receipt.taskID.isEmpty ? "" : "（任务 \(receipt.taskID)）") · \(scope)"]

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
            out["text"] = "\(saved.id) · 已放回今日待审项"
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
            let receipt = try await dispatcher.dispatchCollectVerified(
                environments: splitCSV(args["env"]), windows: splitCSV(args["window"]), dryRun: args.has("dry-run")
            )
            return ["runId": receipt.runID, "mode": receipt.mode, "title": receipt.title, "conversationId": receipt.conversationID,
                    "text": "\(receipt.runID) · \(receipt.summary)"]

        default: throw Failure.usage
        }
    }

    private func boardOption<T: RawRepresentable>(_ key: String) throws -> T? where T.RawValue == String {
        guard let raw = args[key] else { return nil }
        guard let value = T(rawValue: raw) else { throw Failure.usage }
        return value
    }

    private func splitCSV(_ raw: String?) -> [String] {
        guard let raw, !raw.isEmpty else { return [] }
        return raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
}
