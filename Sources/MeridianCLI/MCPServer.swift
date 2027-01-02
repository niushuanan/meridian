import Foundation
import Instrument
import WorkbenchCore

@MainActor final class MCPServer {
    let app: Meridian
    let router: Bool
    let coordinator: Bool
    let scope: String?

    init(_ app: Meridian, router: Bool, coordinator: Bool = false) {
        self.app = app
        self.router = router
        self.coordinator = coordinator
        let env = ProcessInfo.processInfo.environment
        scope = !router && !coordinator && env["MERIDIAN_CONTEXT"] == "collaboration" ? env["MERIDIAN_EXECUTION"] ?? "" : nil
    }

    func run() async throws {
        while let line = readLine() {
            let response = await handle(line)
            guard let response else { continue }
            var data = try JSONSerialization.data(withJSONObject: response, options: [.withoutEscapingSlashes])
            if scope != nil && data.count >= 7_999 {
                let issue: Record = ["jsonrpc": "2.0", "id": response["id"] ?? NSNull(),
                                     "error": ["code": -32603, "message": "协作响应过长，请分段读取。"] as Record]
                data = try JSONSerialization.data(withJSONObject: issue)
                if data.count >= 7_999 { throw Failure.usage }
            }
            data.append(10)
            try FileHandle.standardOutput.write(contentsOf: data)
        }
    }

    func handle(_ line: String) async -> Record? {
        let input = object(Data(line.utf8))
        let id = input?["id"] ?? NSNull()
        func error(_ code: Int, _ message: String) -> Record {
            ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
        }
        guard let input else { return error(-32700, "Parse error") }
        let method = input.text("method")
        guard input.text("jsonrpc") == "2.0", !method.isEmpty else { return error(-32600, "Invalid Request") }
        guard input["id"] != nil else { return nil }
        let params = input["params"] as? Record ?? [:]
        let result: Record
        switch method {
        case "initialize":
            let version = params.text("protocolVersion")
            let supported = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"]
            result = ["protocolVersion": supported.contains(version) ? version : supported.last!,
                      "capabilities": ["tools": ["listChanged": false]],
                      "serverInfo": ["name": "meridian", "version": Meridian.version]]
        case "ping": result = [:]
        case "tools/list", "tools/call":
            do { WorkbenchConfig.present(try app.configStore.load()) }
            catch _ { return error(-32603, "请先检查工作台配置。") }
            let tools = MCPTools.catalog(router: router, collaboration: scope != nil, coordinator: coordinator)
            if method == "tools/list" { result = ["tools": tools]; break }
            let name = params.text("name")
            guard tools.contains(where: { $0.text("name") == name }) else { return error(-32602, "Unknown tool") }
            do {
                let data = try await call(name, params["arguments"] as? Record ?? [:])
                let body = try JSONSerialization.data(withJSONObject: data, options: [.withoutEscapingSlashes])
                result = ["structuredContent": data, "content": [["type": "text", "text": String(decoding: body, as: UTF8.self)]]]
            } catch {
                let message: String
                if let problem = error as? Failure { message = problem.message + problem.hint }
                else if let problem = error as? SwitchFailure { message = problem.message + problem.hint }
                else { message = error.localizedDescription }
                result = ["isError": true, "content": [["type": "text", "text": Evidence.redact(message)]]]
            }
        default: return error(-32601, "Method not found")
        }
        return ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private func call(_ name: String, _ args: Record) async throws -> Record {
        if let scope {
            let data = try await CollaborationRunner(profile: app.profile).tool(name, arguments: args, scope: scope)
            // MCP carries both structured and escaped text. Page the same stable JSON in both copies.
            let bytes = try JSONSerialization.data(withJSONObject: data, options: [.sortedKeys, .withoutEscapingSlashes])
            if bytes.count <= 2_500 { return data }
            let offset = max(0, args.number("offset") ?? 0)
            let text = String(decoding: bytes, as: UTF8.self).dropFirst(offset)
            let page = text.prefix(600)
            var part: Record = ["chunk": String(page), "offset": offset, "encoding": "json"]
            if let id = data["id"] { part["id"] = id }
            if let item = data["itemId"] { part["itemId"] = item }
            if let state = data["status"] { part["status"] = state }
            if page.endIndex != text.endIndex { part["nextOffset"] = offset + page.count }
            return part
        }
        let id = args.text("id")
        switch name {
        case "meridian_work_list", "meridian_work_inspect", "meridian_digest":
            return try workRecords(name, args)
        case "meridian_probe_workspace":
            return ["hits": try ContextProbe(profile: app.profile).probeWorkspace(
                query: args.text("query"), folder: args.text("folder"))]
        case "meridian_search_rooms":
            return try await ContextProbe(profile: app.profile).searchRooms(
                query: args.text("query"), client: args.text("client"), limit: args.number("limit") ?? 6)
        case "meridian_search_context":
            return ["candidates": try ContextProbe(profile: app.profile).search(
                query: args.text("query"), client: args.text("client"), limit: args.number("limit") ?? 6)]
        case "meridian_read_transcript":
            return ["messages": try ContextProbe(profile: app.profile).messages(
                client: args.text("client"), conversationId: args.text("conversationId"), lastN: args.number("lastN") ?? 6)]
        case "meridian_token_stats": return try await app.stats(args)
        case "meridian_accounts_status": return try await app.accountStatus(args)
        case "meridian_memory_snapshot": return try await app.memory(top: max(1, args.number("top") ?? 15))
        case "meridian_codex_threads":
            let threads = try EvidenceArchive(profile: app.profile).threads(project: args.text("project"),
                                                                            limit: max(1, args.number("limit") ?? 20))
            return ["threads": threads]
        case "meridian_codex_relay" where args.text("action") == "read":
            return try EvidenceArchive(profile: app.profile).conversation(args.text("thread"), allMessages: args["allMessages"] as? Bool == true)
        default:
            if coordinator, let handled = try await CoordinatorMCP.call(name, args, app: app) { return handled }
            guard ProcessInfo.processInfo.environment["MERIDIAN_CONTEXT"] == "interactive", !app.isolated else { throw Problem("此操作需要在命令栏或终端确认。") }
            switch name {
            case "meridian_codex_relay": return try CodexRelay(args).deliver(profile: app.profile)
            case "meridian_open_surface": return try await app.open(args.text("surface"), options: args)
            case "meridian_account_switch":
                guard !id.isEmpty, !id.hasPrefix("-") else { throw Failure.missing }
                var input = ["accounts", "switch", id, args["later"] as? Bool == true ? "--later" : "--no-restart"]
                if args["confirmNewThread"] as? Bool == true { input.append("--confirm-new-thread") }
                return try await Meridian(Args(input)).accounts()
            default: throw Failure.usage
            }
        }
    }

    private func workRecords(_ name: String, _ args: Record) throws -> Record {
        let project = args.text("project")
        let items: [WorkItem]
        if name == "meridian_digest" {
            let window: DigestWindow
            if let hours = args.number("hours") {
                guard DigestWindow.supportedHours.contains(hours) else { throw Failure.usage }
                window = .rolling(hours: hours)
            } else {
                let offset = args.number("offset") ?? 0
                guard let period = DigestGranularity(rawValue: args["period"] as? String ?? "day"),
                      (-999...0).contains(offset) else { throw Failure.usage }
                window = DigestWindow(period, offset: offset)
            }
            items = try FactorySnapshot(app.ledger.histories()).summary(window, project: project)
        } else if name == "meridian_work_inspect" {
            let id = args.text("id")
            var histories = try app.ledger.histories()
            if router { histories = histories.filter { $0.first?.taskID == id } }
            items = FactorySnapshot(histories).tasks.filter { $0.id == id }
        } else {
            items = try app.workList(project: project, state: args["state"] as? String,
                                     stage: args["stage"] as? String)
        }
        // Filter by the full task state before hiding events from out-of-scope conversations.
        let visible: (WorkItem) -> WorkItem? = router ? try ContextProbe(profile: app.profile).scopedWork() : { $0 }
        let rows = items.compactMap { task -> Record? in
            guard let item = visible(task) else { return nil }
            var row: Record = ["id": item.id, "project": Output.safe(item.project), "title": Output.safe(item.title),
                               "state": task.state.rawValue, "progress": task.latest.progress,
                               "stage": task.latest.stage.rawValue, "stageLabel": task.latest.stage.label,
                               "note": Output.safe(item.latest.note), "ask": Output.safe(item.latest.ask),
                               "deliverable": Output.safe(item.deliverable)]
            if router {
                row["sources"] = item.sources.map { ["client": $0.client.rawValue, "conversationId": Output.safe($0.conversation)] }
            } else {
                row["media"] = item.media.map(\.safeRecord)
            }
            if name == "meridian_work_inspect" {
                var previous = ""
                row["questions"] = item.events.compactMap { event -> Record? in
                    defer { previous = event.ask }
                    guard !event.ask.isEmpty, event.ask != previous else { return nil }
                    return ["ask": Output.safe(event.ask), "at": event.date.formatted(.iso8601)]
                }
                row["steps"] = item.steps.map { ["step": Output.safe($0.name), "client": $0.source.client.rawValue,
                                                  "stage": $0.stage.rawValue, "stageLabel": $0.stage.label,
                                                  "outcome": $0.outcome.rawValue, "note": Output.safe($0.note),
                                                  "media": router ? [] : $0.media.map(\.safeRecord)] }
            }
            return row
        }
        if name == "meridian_work_inspect" && rows.isEmpty { throw Failure.missing }
        return ["tasks": rows]
    }
}
