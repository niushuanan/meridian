import Foundation
import Instrument
import WorkbenchCore

@MainActor enum CoordinatorMCP {
    static func tools() -> [Record] {
        var list = MCPTools.sharedReadTools(includeProbe: true)
        func add(_ name: String, _ desc: String, _ spec: String, _ req: [String] = [], read: Bool = true) {
            list.append(MCPTools.tool(name, desc, MCPTools.props(spec), req, read: read))
        }
        add("router_candidates", "列出可派发项目与已有对话。", "client,query,limit:n")
        add("agent_read", "只读查看外部客户端会话与提问。", "action:e:list|sessions|status|read|questions,client,session,project,limit:n,all:b", ["action"])
        add("chat_search", "全文检索主对话历史。", "query,since,until,project,task_id,role:e:user|assistant|event,cursor:n,exclude_message_id", ["query"])
        add("chat_read", "按消息 ID 读取原文及前后邻居。", "message_id,around:n,offset:n", ["message_id"])
        add("deliverables", "分页列出交付物与附件。", "kind:e:document|webpage|image|spreadsheet|other,project,cursor,limit:n")
        add("state_upsert", "新增、替换或关闭工作状态。", "action:e:add|supersede|close,kind:e:correction|constraint|open_question,scope,text,replaces,target_id,expires_at,close_reason:e:done|answered|withdrawn|expired,close_note,source_message_id", ["action"], read: false)
        let leg = MCPTools.props("client,action:e:send|new,conversationId,projectId,folderPath,projectName,title,instruction,user_words,mode:e:execute|plan,presetId,taskId,attachments:a")
        var dispatchProps = leg
        dispatchProps["legs"] = ["type": "array", "items": MCPTools.fields(leg, ["client", "instruction"])]
        list.append(MCPTools.tool("dispatch", "向单条或多条并行子任务派发执行。", dispatchProps, [], read: false))
        return list
    }

    static func call(_ name: String, _ args: Record, app: Meridian) async throws -> Record? {
        let coord = CoordinatorLedger(root: app.root)
        switch name {
        case "meridian_router_candidates": return await candidates(args, profile: app.profile)
        case "meridian_agent_read": return try agentRead(args, profile: app.profile)
        case "meridian_chat_search": return try chatSearch(args, ledger: coord)
        case "meridian_chat_read": return try chatRead(args, ledger: coord)
        case "meridian_deliverables": return try deliverables(args, ledger: coord, factory: app.ledger)
        case "meridian_state_upsert": return try upsertState(args, ledger: coord)
        case "meridian_dispatch": return try await dispatch(args, app: app, ledger: coord)
        default: return nil
        }
    }

    private static func candidates(_ args: Record, profile: URL) async -> Record {
        let snapshot = await ContextSnapshot.capture(profile: profile)
        let client = args.text("client").lowercased(), query = args.text("query")
        let limit = min(50, max(1, args.number("limit") ?? 20))
        var rows = [Record]()
        for item in snapshot.candidates {
            guard rows.count < limit else { break }
            if !client.isEmpty && item.client.rawValue.lowercased() != client { continue }
            if !query.isEmpty && ![item.folderName, item.alias, item.title, item.fullSummary, item.conversationId]
                .contains(where: { $0.localizedCaseInsensitiveContains(query) }) { continue }
            let path = item.folderPath.hasPrefix(profile.path + "/") ? "~" + item.folderPath.dropFirst(profile.path.count) : item.folderPath
            var row: Record = ["client": item.client.rawValue, "action": item.action,
                               "folderName": Output.safe(item.folderName), "folderPath": Output.safe(String(path)),
                               "projectId": item.projectId, "title": Output.safe(item.title)]
            if !item.alias.isEmpty { row["alias"] = Output.safe(item.alias) }
            if !item.conversationId.isEmpty { row["conversationId"] = item.conversationId; row["summary"] = Output.safe(item.fullSummary) }
            if !item.meridianTaskId.isEmpty { row["meridianTaskId"] = item.meridianTaskId }
            rows.append(row)
        }
        return ["candidates": rows, "count": rows.count]
    }

    private static func agentRead(_ args: Record, profile: URL) throws -> Record {
        let control = AgentControl(profile: profile)
        let client = args.text("client"), session = args.text("session"), project = args.text("project")
        let limit = min(50, max(1, args.number("limit") ?? 16))
        switch args.text("action") {
        case "list": return control.list()
        case "sessions": return try control.sessions(client: client, project: project, limit: limit)
        case "status":
            guard !session.isEmpty else { throw Failure.usage }
            return try control.status(client: client, session: session)
        case "read":
            guard !session.isEmpty else { throw Failure.usage }
            return try control.read(client: client, session: session, limit: limit, all: args["all"] as? Bool == true)
        case "questions":
            return try control.questions(client: client.isEmpty ? "codex" : client, session: session, project: project)
        default: throw Failure.usage
        }
    }

    private static func chatSearch(_ args: Record, ledger: CoordinatorLedger) throws -> Record {
        let query = args.text("query").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { throw Failure.usage }
        let explicit = args.text("exclude_message_id")
        let exclude = explicit.isEmpty ? (try? ledger.meta("current_turn_message_id")) : explicit
        let page = try ledger.searchMessages(
            query: query, sinceMs: parseMs(args["since"]), untilMs: parseMs(args["until"]),
            project: opt(args.text("project")), taskID: opt(args.text("task_id")), role: opt(args.text("role")),
            excludeMessageID: opt(exclude ?? ""), cursor: max(0, args.number("cursor") ?? 0), limit: 8
        )
        var res: Record = [
            "totalHits": page.totalHits,
            "monthly": page.monthly.map { ["month": $0.month, "count": $0.count] as Record },
            "hits": page.hits.map { ["message_id": $0.messageID, "segment_id": $0.segmentID, "role": $0.role,
                                     "project": Output.safe($0.project), "task_id": $0.taskID,
                                     "created_at": $0.createdAtMs, "snippet": Output.safe($0.snippet)] as Record }
        ]
        if let next = page.nextCursor { res["next_cursor"] = next }
        return res
    }

    private static func chatRead(_ args: Record, ledger: CoordinatorLedger) throws -> Record {
        let id = args.text("message_id")
        guard !id.isEmpty, let res = try ledger.readMessage(id: id, around: args.number("around") ?? 0,
                                                            offset: args.number("offset") ?? 0) else { throw Failure.missing }
        func row(_ m: CoordinatorMessage, text: Bool) -> Record {
            var r: Record = ["id": m.id, "seq": m.seq, "role": m.role.rawValue, "created_at": m.createdAtMs]
            if text { r["text"] = Output.safe(m.text) }
            return r
        }
        return ["message": row(res.message, text: false), "excerpt": Output.safe(res.excerpt), "offset": res.offset,
                "totalChars": res.totalChars, "hasMore": res.hasMore,
                "before": res.before.map { row($0, text: true) }, "after": res.after.map { row($0, text: true) },
                "attachmentPaths": res.attachmentPaths.map(Output.safe)]
    }

    private static func deliverables(_ args: Record, ledger: CoordinatorLedger, factory: FactoryLedger) throws -> Record {
        let rawKind = args.text("kind"), kind = rawKind.isEmpty ? nil : DeliverableKind(rawValue: rawKind)
        if !rawKind.isEmpty && kind == nil { throw Failure.usage }
        let page = try ledger.deliverables(from: factory, kind: kind, project: opt(args.text("project")),
                                           cursor: opt(args.text("cursor")), limit: args.number("limit") ?? 20)
        var res: Record = ["items": page.items.map { ["task_id": $0.taskID, "project": Output.safe($0.project),
            "title": Output.safe($0.title), "path": Output.safe($0.path), "caption": Output.safe($0.caption),
            "kind": $0.kind.rawValue, "delivered_at": $0.deliveredAtMs] as Record }]
        if let next = page.nextCursor { res["next_cursor"] = next }
        return res
    }

    private static func upsertState(_ args: Record, ledger: CoordinatorLedger) throws -> Record {
        let action = args.text("action"), saved: WorkingStateEntry
        if action == "close" {
            let id = args.text("target_id")
            guard !id.isEmpty, let reason = WorkingStateCloseReason(rawValue: args.text("close_reason")) else { throw Failure.usage }
            saved = try ledger.closeWorkingState(id: id, reason: reason, note: opt(args.text("close_note")), actor: .front)
        } else if action == "add" || action == "supersede" {
            guard let kind = WorkingStateKind(rawValue: args.text("kind")) else { throw Failure.usage }
            let target = opt(args.text("target_id"))
            if action == "supersede" && target == nil { throw Failure.usage }
            let scope = args.text("scope").isEmpty ? "global" : args.text("scope")
            saved = try ledger.addWorkingState(WorkingStateInput(
                kind: kind, scope: scope, text: args.text("text"), replaces: opt(args.text("replaces")),
                expiresAtMs: parseMs(args["expires_at"]), supersedes: action == "supersede" ? target : nil,
                sourceMessageID: opt(args.text("source_message_id")), author: .front, inferred: false
            ))
        } else { throw Failure.usage }
        return ["entry": ["id": saved.id, "kind": saved.kind.rawValue, "scope": saved.scope,
                          "status": saved.status.rawValue, "text": Output.safe(saved.text),
                          "updated_by": saved.updatedBy.rawValue] as Record,
                "revision": try ledger.workingStateRevision()]
    }

    private static func dispatch(_ args: Record, app: Meridian, ledger: CoordinatorLedger) async throws -> Record {
        let specs = CoordinatorDispatcher.parseSpecs(args)
        guard !specs.isEmpty else { throw Failure.usage }
        let outcomes = try await CoordinatorDispatcher(profile: app.profile, root: app.root).dispatch(specs, ledger: ledger)
        return ["outcomes": outcomes.map(\.record), "dispatched": outcomes.count(where: \.ok),
                "failed": outcomes.count { !$0.ok }]
    }

    private static func opt(_ value: String) -> String? { value.isEmpty ? nil : value }
    private static func parseMs(_ raw: Any?) -> Int64? {
        if let n = raw as? NSNumber { return n.int64Value }
        guard let s = raw as? String, !s.isEmpty else { return nil }
        if let n = Int64(s) { return n }
        return ISO8601DateFormatter().date(from: s.count == 10 ? s + "T00:00:00Z" : s).map(CoordinatorLedger.nowMs)
    }
}
