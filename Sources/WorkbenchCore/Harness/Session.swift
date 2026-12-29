import Foundation
import Instrument

package struct HarnessModel: Codable, Equatable, Identifiable, Sendable {
    package let id, provider, model: String
    package var label: String { provider + " · " + model }
    package var route: String {
        (try? JSONDecoder().decode([String].self, from: Data(id.utf8)))?.joined(separator: "/") ?? id
    }
    package static let kimi = HarnessModel(id: #"["kimi-coding","k3.2-flash"]"#, provider: "Kimi", model: "k3.2-flash")

    package init(id: String, provider: String, model: String) {
        self.id = id
        self.provider = provider
        self.model = model
    }
}

package struct HarnessSession: Sendable {
    package let id: String
    package var models = [HarnessModel]()
    package var model: HarnessModel = .kimi
    package var efforts = [String]()
    package var effort = ""

    init(_ id: String, _ options: [[String: Any]]) {
        self.id = id
        for item in options {
            let choices = item["options"] as? [[String: Any]] ?? []
            switch item.text("id") {
            case "model":
                for group in choices {
                    for value in group["options"] as? [[String: Any]] ?? [group] {
                        let key = value.text("value")
                        let route = try? JSONDecoder().decode([String].self, from: Data(key.utf8))
                        let provider = group.text("group") == "kimi-coding" ? "Kimi" : group.text("name")
                        let entry = HarnessModel(id: key, provider: provider, model: route?.last ?? value.text("name"))
                        models.append(entry)
                        if key == item.text("currentValue") { model = entry }
                    }
                }
            case "reasoning_effort":
                efforts = choices.map { $0.text("value") }
                effort = item.text("currentValue")
            default: break
            }
        }
    }
}

final class HarnessTurn {
    let receive: HarnessBridge.Listener
    var calls = [String: HarnessCall]()
    var approvals = [String: Any]()
    var cancelled = false
    init(receive: @escaping HarnessBridge.Listener) { self.receive = receive }
}

package struct HarnessCall: Identifiable, Sendable, Codable, Equatable {
    package let id, name, input: String
    package var status: String
    package var output: String
    package init(_ id: String, _ name: String, input: String = "{}", status: String = "in_progress", output: String = "") {
        self.id = id
        self.name = name
        self.input = input
        self.status = status
        self.output = output
    }

    package var arguments: [String: Any] { object(Data(input.utf8)) ?? [:] }
    package var copyText: String {
        let fields = arguments
        for key in ["message", "command", "content", "new_string"] where !fields.text(key).isEmpty {
            return fields.text(key)
        }
        return input
    }
    package func approvalText(in workspace: URL) -> String {
        let fields = arguments
        let target: String
        switch name {
        case "bash":
            let directory = fields["workdir"] as? String ?? fields.text("cwd")
            let cwd = directory.isEmpty ? workspace : URL(fileURLWithPath: directory, isDirectory: true, relativeTo: workspace)
            return "工作目录　" + cwd.path + "\n" + fields.text("command")
        case "meridian_codex_relay": return CodexRelay(fields).approvalText
        case "write": target = fields.text("file_path")
        case "edit": target = fields.text("file_path") + "\n原文　" + fields.text("old_string") + "\n替换为"
        case "meridian_account_switch":
            let when = fields["later"] as? Bool == true ? "，退出 Codex 后切换" : "，不重启 Codex"
            let thread = fields["confirmNewThread"] as? Bool == true ? "。切入中转站后需要新开线程。" : ""
            return "账号 " + fields.text("id") + when + thread
        default: return input
        }
        return target.isEmpty ? input : target + "\n" + copyText
    }

    package var title: String {
        let names = ["meridian_work_list": "打卡任务", "meridian_work_inspect": "接力记录",
            "meridian_digest": "工作总结", "meridian_token_stats": "Token 账本", "meridian_accounts_status": "Codex 账号额度",
            "meridian_memory_snapshot": "内存快照", "meridian_codex_threads": "Codex 线程",
            "meridian_account_switch": "切换账号", "meridian_codex_relay": "Codex 协作",
            "meridian_open_surface": "打开 Meridian", "read": "读取文件", "edit": "修改文件",
            "write": "写入文件", "bash": "执行命令", "skill": "使用技能", "glob": "查找文件", "grep": "搜索内容"]
        return names[name] ?? name
    }
}

package enum HarnessEvent: Sendable {
    case thought(String), text(String), tool(HarnessCall), permission(HarnessCall), configuration(HarnessSession)
}

package enum AgentAccess: String, Codable, Sendable, CaseIterable {
    case verify = "仅查证", confirm = "确认后执行", full = "全权代理"
}

package enum Approval: Sendable { case once, session, copy, reject }

struct HarnessPolicy: Sendable {
    let workspace: URL
    var access = AgentAccess.confirm
    var grants = [String]()
    enum Decision { case allow, reject, ask }

    func decide(_ call: HarnessCall) -> Decision {
        let name = call.name
        let reads = ["meridian_work_list", "meridian_work_inspect", "meridian_digest", "meridian_token_stats",
                     "meridian_accounts_status", "meridian_memory_snapshot", "meridian_codex_threads"]
        if reads.contains(name) || (name == "meridian_codex_relay" && call.arguments.text("action") == "read") {
            return .allow
        }
        if ["read", "read_image", "glob", "grep"].contains(name) {
            let search = name == "glob" || name == "grep"
            let path = call.arguments.text(search ? "path" : "file_path")
            if !sensitive(path, search: search) { return .allow }
            if access == .verify { return .reject }
            return grants.contains(name) ? .allow : .ask
        }
        if ["skill", "list_agents", "todo_write"].contains(name) { return .allow }
        switch access {
        case .verify: return .reject
        case .full: return .allow
        case .confirm: return grants.contains(name) ? .allow : .ask
        }
    }

    private func sensitive(_ path: String, search: Bool) -> Bool {
        let value = (path as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: value.isEmpty ? "." : value, relativeTo: workspace)
        // Check both the named login file and the destination of an alias into a private directory.
        return [url.standardizedFileURL, url.resolvingSymlinksInPath()].contains { item in
            let file = item.path.lowercased(), parts = file.split(separator: "/")
            if parts.contains(".ssh") || parts.contains(".cc-switch") { return true }
            if file.hasSuffix("/.codex/auth.json") || file.hasSuffix("/.dsh/.credentials.yaml") { return true }
            if ["id_rsa", "id_ecdsa", "id_ed25519"].contains(parts.last ?? "") { return true }
            return search && (file == home.path.lowercased() || file.hasSuffix("/.codex") || file.hasSuffix("/.dsh"))
        }
    }
}
