import Foundation
import Instrument

package struct HarnessModel: Equatable, Identifiable, Sendable {
    package let id, provider, model: String
    package var label: String { model }
    package static let neon = HarnessModel(id: "gemini-4-neon", provider: "Gemini", model: "Gemini Neon")

    package init(id: String, provider: String, model: String) {
        self.id = id
        self.provider = provider
        self.model = model
    }
}

package struct HarnessSession: Sendable {
    package internal(set) var id: String
    package var models = [HarnessModel]()
    package var model: HarnessModel = .neon
    package var efforts = [String]()
    package var effort = ""
    var mode = ""

    var modelID = "model"
    var effortID = "thought_level"
    var revision = 0
}

final class HarnessTurn {
    let receive: HarnessBridge.Listener
    var calls = [String: HarnessCall]()
    let approvals: TurnApprovals
    var cancellation: Error?
    var cancelled: Bool { cancellation != nil }
    var cancelDeadline: Task<Void, Never>?
    var followers = [CheckedContinuation<Void, Never>]()
    var steering = 0
    var steersFinished: CheckedContinuation<Void, Never>?
    var checking = false
    var text = ""
    var declined = ""
    init(message: String, receive: @escaping HarnessBridge.Listener) {
        self.receive = receive
        approvals = TurnApprovals(message)
    }

    func event(_ update: [String: Any]) -> ProviderEvent? {
        let key = update.text("toolCallId")
        switch update.text("sessionUpdate") {
        case "agent_message_chunk", "agent_thought_chunk":
            guard let content = update["content"] as? [String: Any], content.text("type") == "text" else { return nil }
            let chunk = content.text("text")
            if update.text("sessionUpdate") == "agent_thought_chunk" { return .thought(chunk) }
            text += chunk
            return .text(chunk)
        case "tool_call", "tool_call_update":
            guard var call = HarnessCall.parse(update) ?? calls[key] else { return nil }
            let status = update.text("status")
            if !status.isEmpty { call.status = status }
            if let parts = update["content"] as? [[String: Any]] {
                call.output = parts.compactMap { ($0["content"] as? [String: Any])?["text"] as? String }.joined(separator: "\n")
            }
            calls[key] = call.finished ? nil : call
            return .tool(call)
        default: return nil
        }
    }
}

package struct HarnessCall: Identifiable, Sendable, Equatable, Codable {
    package let id, name, input: String
    package var status: String
    package var output: String
    package var finished: Bool { status == "completed" || status == "failed" || status == "cancelled" }

    package init(_ id: String, _ name: String, input: String = "{}", status: String = "in_progress", output: String = "") {
        self.id = id
        self.name = name
        self.input = input
        self.status = status
        self.output = output
    }

    static func parse(_ tool: [String: Any]) -> Self? {
        var name = tool.text("name")
        guard !name.isEmpty, var raw = tool["rawInput"] as? [String: Any] else { return nil }
        if name == "call_mcp_tool", raw.text("ServerName") == "meridian" {
            name = raw.text("ToolName")
            raw = raw["Arguments"] as? [String: Any] ?? [:]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: raw, options: [.withoutEscapingSlashes]) else { return nil }
        return Self(tool.text("toolCallId"), name, input: String(decoding: data, as: UTF8.self))
    }

    package var arguments: [String: Any] { object(Data(input.utf8)) ?? [:] }
    package var copyText: String {
        let fields = arguments
        for key in ["message", "CommandLine", "CodeContent", "ReplacementContent"] where !fields.text(key).isEmpty {
            return fields.text(key)
        }
        return input
    }
    package func approvalText(in workspace: URL) -> String {
        let fields = arguments
        switch name {
        case "run_command":
            let directory = fields.text("Cwd")
            let cwd = directory.isEmpty ? workspace : URL(fileURLWithPath: directory, isDirectory: true, relativeTo: workspace)
            return "工作目录　" + cwd.path + "\n" + fields.text("CommandLine")
        case "meridian_codex_relay": return CodexRelay(fields).approvalText
        case "write_file", "write_to_file": return fields.text("TargetFile") + "\n" + copyText
        case "meridian_account_switch":
            let when = fields["later"] as? Bool == true ? "，退出 Codex 后切换" : "，不重启 Codex"
            let thread = fields["confirmNewThread"] as? Bool == true ? "。切入中转站后需要新开线程。" : ""
            return "账号 " + fields.text("id") + when + thread
        default: return input
        }
    }

    package var title: String {
        let names = ["meridian_work_list": "打卡任务", "meridian_work_inspect": "接力记录",
            "meridian_digest": "工作总结", "meridian_token_stats": "Token 账本", "meridian_accounts_status": "Codex 账号额度",
            "meridian_memory_snapshot": "内存快照", "meridian_codex_threads": "Codex 线程",
            "meridian_account_switch": "切换账号", "meridian_codex_relay": "Codex 协作",
            "meridian_open_surface": "打开 Meridian", "meridian_probe_workspace": "检索工作区",
            "meridian_router_candidates": "可用对话", "meridian_agent_read": "读取外部对话",
            "meridian_chat_search": "检索历史对话", "meridian_chat_read": "读取历史原文",
            "meridian_deliverables": "交付物目录", "meridian_state_upsert": "更新约束偏好",
            "meridian_dispatch": "派发子任务", "read_file": "读取文件", "view_file": "读取文件",
            "edit_file": "修改文件",
            "write_file": "写入文件", "write_to_file": "写入文件", "run_command": "执行命令",
            "replace_file_content": "修改文件", "find_by_name": "查找文件", "grep_search": "搜索内容"]
        return names[name] ?? name
    }
}

package enum ProviderEvent: Sendable {
    case thought(String), text(String), tool(HarnessCall), configuration(HarnessSession)
    case permission(ApprovalRequest), receipt(String, Bool)
}

package enum AgentAccess: String, Sendable {
    case verify = "仅查证", confirm = "确认后执行", full = "全权代理", coordinator, routerOnly, noTools
    package static let interactive: [Self] = [.verify, .confirm, .full]
}

package enum Approval: Sendable { case once, session, copy, reject }

struct HarnessPolicy: Sendable {
    let workspace: URL
    var access = AgentAccess.confirm
    var grants = [String]()
    var collaboration = false
    enum Decision { case allow, reject, ask }

    static let coordinatorTools = [
        "meridian_work_list", "meridian_work_inspect", "meridian_digest", "meridian_token_stats",
        "meridian_accounts_status", "meridian_memory_snapshot", "meridian_probe_workspace",
        "meridian_router_candidates", "meridian_agent_read", "meridian_chat_search",
        "meridian_chat_read", "meridian_deliverables", "meridian_state_upsert", "meridian_dispatch"
    ]

    func decide(_ call: HarnessCall) -> Decision {
        let name = call.name
        if access == .noTools { return .reject }
        if access == .routerOnly {
            return ["meridian_probe_workspace", "meridian_search_rooms", "meridian_search_context", "meridian_read_transcript",
                    "meridian_work_list", "meridian_work_inspect"].contains(name) ? .allow : .reject
        }
        if access == .coordinator && Self.coordinatorTools.contains(name) {
            return .allow
        }
        if collaboration && ["meridian_agents", "meridian_delegate", "meridian_run_status", "meridian_submit_result"].contains(name) {
            return .allow
        }
        let reads = ["meridian_work_list", "meridian_work_inspect", "meridian_digest", "meridian_token_stats",
                     "meridian_accounts_status", "meridian_memory_snapshot", "meridian_codex_threads"]
        if reads.contains(name) || (name == "meridian_codex_relay" && call.arguments.text("action") == "read") {
            return .allow
        }
        let reading = name == "read_file" || name == "view_file"
        if reading || ["list_dir", "find_by_name", "grep_search"].contains(name) {
            let fields = call.arguments
            let path = ["Path", "AbsolutePath", "DirectoryPath", "SearchPath"].map(fields.text).first { !$0.isEmpty }
            if let path, !sensitive(path, search: !reading) { return .allow }
            if access == .verify { return .reject }
            return grants.contains(name) ? .allow : .ask
        }
        switch access {
        case .verify, .routerOnly, .noTools: return .reject
        case .full: return .allow
        case .confirm, .coordinator: return grants.contains(name) ? .allow : .ask
        }
    }

    private func sensitive(_ path: String, search: Bool) -> Bool {
        let value = (path as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: value.isEmpty ? "." : value, relativeTo: workspace)
        return [url.standardizedFileURL, url.resolvingSymlinksInPath()].contains { item in
            let file = item.path.lowercased(), parts = file.split(separator: "/")
            if parts.contains(".ssh") || parts.contains(".cc-switch") { return true }
            if file.hasSuffix("/.codex/auth.json") || file.hasSuffix("/.credentials.yaml")
                || file.hasSuffix("/.gemini/oauth_creds.json") { return true }
            if ["id_rsa", "id_ecdsa", "id_ed25519"].contains(parts.last ?? "") { return true }
            return search && (file == home.path.lowercased() || file.hasSuffix("/.codex") || file.hasSuffix("/.gemini"))
        }
    }
}
