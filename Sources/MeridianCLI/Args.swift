import Foundation

struct Args {
    static let commands = [
        "status": [""], "memory": [""], "mcp": [""], "ask": [""], "run": [""],
        "router": ["sync"],
        "config": ["show", "detect", "doctor", "init", "apply", "export", "reset"],
        "token": ["summary", "models", "forecast"],
        "efficiency": ["summary", "sync"],
        "accounts": ["list", "current", "refresh", "add", "switch", "policy", "check-limit"],
        "work": ["update", "done", "list", "feed", "stats"],
        "board": ["list", "add", "act", "decline", "restore", "run-start", "run-finish", "memories", "collect",
                  "routes", "schedule", "verify"],
        "digest": ["day", "week", "month"],
        "open": ["home", "agent", "token", "accounts", "board", "pipeline", "digest", "memory", "settings", "commands"],
        "skill": ["check", "install"],
        "agent": ["list", "sessions", "status", "read", "new", "send", "steer", "questions", "answer"]
    ]
    static let usage = """
    Meridian \(Meridian.version) · 在任意命令末尾加 --json 供脚本读取
    meridian status
    meridian config show [--section 分区 | --for Agent编号] --json
    meridian config detect|doctor|export --json
    meridian config init [--dry-run] --json
    meridian config apply (--stdin | --file 文件) [--dry-run] [--if-revision 版本] --json
    meridian config reset [--section 分区] --confirm --json
    meridian ask "问题" [--session ID] [--provider 基座ID] [--model 模型ID] [--effort low|medium|high|xhigh]
    meridian run "任务" [--session ID] [--provider 基座ID] [--model 模型ID] [--effort X] [--full]
    meridian ask --models | --sessions
    meridian router sync [--backfill] [--profiles-only] [--limit N] [--json]
    先更新项目画像，再更新对话摘要。--backfill 补齐历史，--profiles-only 只更新画像，--limit 限制本轮摘要请求总数。
    meridian mcp [--router]  （仅用于标准输入输出协议）
    meridian efficiency summary [--range today|7d|30d|all] [--project 项目] [--include-merges] [--json]
    meridian efficiency sync [--json]
    meridian token [summary|models|forecast] [--range today|7d|30d|all] [--client X] [--model X] [--top N] [--cny R]
    meridian accounts [list|current|refresh [ID]|add]
    meridian accounts switch [ID|邮箱|中转名] [--restore-official] [--restart|--later|--no-restart] [--confirm-new-thread]
    meridian accounts policy [--switch-mode confirm|restart|later] [--auto-switch on|off] [--threshold 0-99]
                             [--account-floor ID:0-99] [--relay-fallback on|off] [--preferred-relay ID]
    meridian accounts check-limit --thread ID
    meridian work update [--id ID] [--project 产品或项目名] --title 任务 --client Agent编号
        [--conversation ID] [--conversation-title 标题] [--state working|needs_you|blocked|done|paused]
        [--stage 环节] [--step 步骤] [--step-outcome active|done|rejected|waiting] [--progress 0-100] [--note 进展]
        [--ask 问题] [--deliverable 成果] [--rework] [--workspace 目录] [--branch 分支] [--mr MR]
    在 Git 仓库或 worktree 里可省略 --project，默认用主仓名。显式填写的业务名优先。
    开工后只需传 --id 和变更字段。--stage 支持当前流程的 ID、编号、名称和别名，work done 自动归入交付环节。
    仅确实需要用户本人拍板时用 --state needs_you / --ask；等其他 AI 复审、审片或接力保持 --state working。
    meridian work done --id ID [--note 收工播报] [--stage 环节] [--deliverable 成果] [--rework]
        [--workspace 目录] [--branch 分支] [--mr MR] [--client 客户端] [--conversation ID] [--conversation-title 标题]
    update 和 done 都可重复传 --media "路径|说明"（别名 --gif），省略说明时用文件名。
    meridian work list [--state 状态] [--stage 环节] [--project 名称]
    meridian work feed [--hours 1|3|6|24] [--project 名称]
    meridian work stats [--days 7] [--project 名称]
    meridian digest [day|week|month] [--offset 0|-1] [--project 名称]
    meridian digest --hours 1|3|6|12|24 [--project 名称]
    meridian memory [--top N]
    meridian board [list|decline|restore|run-start|run-finish|memories|collect|routes]
    meridian board add --title 标题 [--severity p0|p1|p2] [--issue-key 根因] [--step 步骤，可重复]
        [--dossier 研究包路径] [--prod-action 生产动作] [--route-workspace 目录]
        [--route-conv 对话ID] [--route-conv-title 对话标题] [--collab 协作流程编号]
    meridian board act --id ID [--note 补充意见] [--code-only|--confirm-prod] [--dry-run]
    meridian board act --id ID --dispatch 派发编号 --result delivered|missing [--note 核实依据]
    act 默认仅改代码。只有 --confirm-prod 授权卡片列明的生产动作，预览请加 --dry-run。
    meridian board schedule [--time HH:MM]
    meridian board verify --id ID --result cleared|recurred [--note 复检结果]
    meridian open [home|agent|token|accounts|board|pipeline|digest|memory|settings|commands]
    meridian skill [install|check] [--target Agent编号|all]
    meridian agent [list|sessions|status|read|new|send|steer|questions|answer] [--client Agent]
        [--workspace 目录] [--session ID] [--message 文案|--stdin] [--mode plan|execute]
        [--delivery steer|queue] [--model 模型] [--effort 强度] [--image 路径] [--focus]
    """
    let group, action, command: String
    let target: String?
    private var options = [String: String]()
    private(set) var media = [String]()
    private(set) var metrics = [String]()
    private(set) var steps = [String]()
    private(set) var images = [String]()
    var hasOptions: Bool { !options.isEmpty || !media.isEmpty || !metrics.isEmpty || !steps.isEmpty || !images.isEmpty }
    subscript(_ key: String) -> String? { options[key] }
    func has(_ key: String) -> Bool { options[key] != nil }
    func positive(_ key: String, fallback: Int) throws -> Int {
        guard let raw = self[key] else { return fallback }
        guard let n = Int(raw), n > 0 else { throw Failure.usage }
        return n
    }

    init(_ input: [String]) throws {
        var rest = input.filter { $0 != "--json" }[...]
        guard let name = rest.popFirst(), let actions = Self.commands[name] else { throw Failure.usage }
        group = name
        let rolling = name == "digest" && rest.contains("--hours")
        if let word = rest.first, !word.hasPrefix("--"), actions.contains(word) {
            if rolling { throw Failure.usage }
            action = word; rest = rest.dropFirst()
        } else { action = actions[0] }
        command = action.isEmpty || rolling ? name : name + "." + action
        var flags = [String](), keys = [String](), positional: String?
        switch command {
        case "efficiency.summary": keys = ["range", "project"]; flags = ["include-merges"]
        case "router.sync": flags = ["backfill", "profiles-only"]; keys = ["limit"]
        case "config.show": keys = ["section", "for"]
        case "config.init": flags = ["dry-run"]
        case "config.apply": flags = ["stdin", "dry-run"]; keys = ["file", "if-revision"]
        case "config.reset": flags = ["confirm"]; keys = ["section"]
        case "accounts.policy": keys = ["auto-switch", "relay-fallback", "preferred-relay", "switch-mode",
                                        "threshold", "account-floor"]
        case "accounts.switch": flags = ["restart", "later", "no-restart", "confirm-new-thread", "restore-official", "dry-run"]
        case "accounts.check-limit": keys = ["thread"]
        case "ask", "run":
            keys = ["model", "effort", "session", "provider"]
            flags = command == "ask" ? ["models", "sessions"] : ["full"]
        case "work.update", "work.done":
            keys = ["id", "client", "stage", "conversation", "conversation-title", "note", "deliverable", "media", "gif", "workspace", "branch", "mr"]
            flags = ["rework"]
            if command == "work.update" {
                keys += ["project", "title", "state", "step", "step-outcome", "progress", "ask"]
            }
        case "work.list": keys = ["state", "stage", "project"]
        case "work.feed": keys = ["hours", "project"]
        case "work.stats": keys = ["days", "project"]
        case "board.list": keys = ["day", "status", "kind", "env"]
        case "board.add":
            keys = ["id", "day", "env", "kind", "title", "summary", "metric", "evidence", "origin", "proposal",
                    "modules", "raw-sample", "media", "gif", "x", "y", "severity", "issue-key", "step", "dossier",
                    "prod-action", "route-workspace", "route-conv", "route-conv-title", "collab"]
        case "board.act": keys = ["id", "note", "dispatch", "result"]; flags = ["dry-run", "code-only", "confirm-prod"]
        case "board.schedule": keys = ["time"]
        case "board.verify": keys = ["id", "result", "note"]
        case "board.decline": keys = ["id", "reason"]
        case "board.restore": keys = ["id"]
        case "board.run-start": keys = ["env", "window", "conversation", "note"]
        case "board.run-finish": keys = ["id", "status", "count", "conversation", "note"]
        case "board.collect": keys = ["env", "window"]; flags = ["dry-run"]
        default:
            switch group {
            case "token": keys = ["range", "client", "model", "cny", "top"]
            case "digest": keys = ["project", rolling ? "hours" : "offset"]
            case "skill": keys = ["target"]
            case "memory": keys = ["top"]
            case "open": flags = ["dry-run"]
            case "agent":
                keys = ["client", "workspace", "project", "session", "thread", "message", "mode", "delivery",
                        "model", "effort", "speed-tier", "title", "question-id", "limit", "image"]
                flags = ["stdin", "focus", "all", "dedup", "no-dedup", "no-wait"]
            default: break
            }
        }
        while let word = rest.popFirst() {
            if !word.hasPrefix("-"), ["accounts.refresh", "accounts.switch", "ask", "run"].contains(command), positional == nil {
                positional = word; continue
            }
            let key = String(word.dropFirst(2))
            guard word.hasPrefix("--"), options[key] == nil else { throw Failure.usage }
            if flags.contains(key) { options[key] = "true" }
            else if keys.contains(key), let value = rest.popFirst(), !value.hasPrefix("--"), !value.isEmpty {
                if key == "media" || key == "gif" { media.append(value) }
                else if key == "image" { images.append(value) }
                else if key == "metric" { metrics.append(value) }
                else if key == "step" && command == "board.add" { steps.append(value) }
                else { options[key] = value }
            } else { throw Failure.usage }
        }
        target = positional
        if has("confirm-prod") && has("code-only") { throw Failure.usage }
        if (command == "work.done" || ["board.act", "board.decline", "board.restore", "board.run-finish"].contains(command)) && !has("id") { throw Failure.usage }
        if (name == "ask" || name == "run") && [positional != nil, has("models"), has("sessions")].count(where: { $0 }) != 1 {
            throw Failure.usage
        }
        guard ["restart", "later", "no-restart"].filter(has).count <= 1 else { throw Failure.usage }
    }
}
