import AppKit
import Instrument
import WorkbenchCore

extension Meridian {
    func ask() async throws -> Record {
        guard !isolated else { throw Problem("隔离测试目录不能启动真实基座。") }
        let bridge = HarnessBridge(home: profile, cli: Self.executable, provider: args["provider"])
        do {
            let result: Record
            if args.has("sessions") {
                result = ["sessions": try await bridge.list()]
            } else {
                var session = try await bridge.open(resuming: args["session"])
                if let value = args["model"] {
                    let matches = session.models.filter { $0.model == value || $0.id == value }
                    guard matches.count == 1 else { throw Problem("没有唯一匹配的模型。请用 meridian ask --models 查看路由。") }
                    session = try await bridge.configure(session.id, "model", matches[0].id)
                }
                if let value = args["effort"] {
                    guard session.efforts.contains(value) else { throw Problem("该模型支持的思考强度为 " + session.efforts.joined(separator: "、")) }
                    session = try await bridge.configure(session.id, "thought_level", value)
                }
                if args.has("models") {
                    let models = session.models.map { ["name": $0.label, "route": $0.id] }
                    result = ["models": models, "current": session.model.id, "effort": session.effort, "efforts": session.efforts]
                } else {
                    result = try await execute(bridge, session: session)
                }
                await bridge.close(session.id)
            }
            await bridge.shutdown()
            return result
        } catch {
            await bridge.shutdown()
            throw error
        }
    }

    private func execute(_ bridge: HarnessBridge, session: HarnessSession) async throws -> Record {
        let access: AgentAccess = args.group == "ask" ? .verify : args.has("full") ? .full : .confirm
        let terminal = isatty(STDIN_FILENO) != 0 && isatty(STDERR_FILENO) != 0
        var response = "", trace = [Record]()
        let id = session.id
        try await bridge.prompt(id, args.target!, access: access) { event in
            switch event {
            case .text(let value): response += value
            case .tool(let tool):
                if tool.finished {
                    trace.append(["name": tool.name, "status": tool.status])
                }
            case .permission(let request):
                let call = request.call
                var approval = Approval.reject
                if terminal && !json {
                    let detail = ApprovalText(call.approvalText(in: bridge.workspace), multiline: true)
                    let question = "\n\(call.title)\n\(detail.full)\n[y] 允许一次  [s] 会话放行此工具  [c] 仅复制  [回车] 拒绝  "
                    FileHandle.standardError.write(Data(question.utf8))
                    switch readLine()?.lowercased() {
                    case "y": approval = .once
                    case "s": approval = .session
                    case "c":
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(call.copyText, forType: .string)
                        approval = .copy
                    default: break
                    }
                } else { trace.append(["name": call.name, "status": "approval_required"]) }
                let choice = approval
                Task { try await bridge.answer(id, request, choice) }
            default: break
            }
        }
        guard !response.isEmpty else { throw Problem("基座没有返回正文，请在原会话重试。") }
        return ["text": response, "session": id, "model": session.model.id, "effort": session.effort, "tools": trace]
    }
}
