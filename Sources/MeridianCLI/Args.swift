import Foundation

struct Args {
    static let commands = [
        "status": [""], "memory": [""], "mcp": [""], "ask": [""], "run": [""],
        "token": ["summary", "models", "forecast"],
        "accounts": ["list", "current", "refresh", "add", "switch", "policy", "check-limit", "auto-switch"],
        "work": ["update", "done", "list", "feed", "stats"],
        "board": ["list", "add", "act", "decline", "restore", "run-start", "run-finish", "memories", "collect"],
        "digest": ["day", "week", "month"],
        "open": ["token", "accounts", "board", "pipeline", "digest", "memory", "commands"],
        "skill": ["check", "install"]
    ]
    static let usage = """
    Meridian \(Meridian.version) · 在任意命令末尾加 --json 供脚本读取
    meridian status
    meridian ask "问题" [--session ID] [--model provider/model] [--effort low|high|max]
    meridian run "任务" [--session ID] [--model provider/model] [--effort X] [--full]
    meridian ask --models | --sessions
    meridian mcp  （仅用于标准输入输出协议）
    meridian token [summary|models|forecast] [--range today|7d|30d|all] [--client X] [--model X] [--top N] [--cny R]
    meridian accounts [list|current|refresh [ID]|add]
    meridian accounts switch [ID|邮箱|中转名] [--restore-official] [--restart|--later|--no-restart] [--confirm-new-thread]
    meridian accounts policy [--switch-mode confirm|restart|later] [--auto-switch on|off] [--threshold 0-99]
                             [--account-floor ID:0-99] [--relay-fallback on|off] [--preferred-relay ID]
    meridian accounts check-limit --thread ID
    meridian accounts auto-switch [--thread ID] [--dry-run] [--force] [--allow-relay] [--no-restart]
    meridian work update [--id ID] [--project 产品或项目名] --title 任务 --client antigravity|codex|claude-code|dsh
        [--conversation ID] [--conversation-title 标题] [--state working|needs_you|blocked|done|paused]
        [--stage code|check|deploy|verify|ok|tokyo|ci|other] [--step 步骤] [--step-outcome active|done|rejected|waiting] [--progress 0-100] [--note 进展]
        [--ask 问题] [--deliverable 成果] [--rework] [--workspace 目录] [--branch 分支] [--mr MR]
    在 Git 仓库或 worktree 里可省略 --project，默认用主仓名。显式填写的业务名优先。
    已开工后只需传 --id 和有变化的字段。省略 update 也能打卡。--stage 也可填 01 到 07 或中文环节名。
    仅确实需要用户本人拍板时用 --state needs_you / --ask / --stage ok；等其他 AI 复审、审片或接力保持 --state working。
    meridian work done --id ID [--note 收工播报] [--stage 环节] [--deliverable 成果] [--rework]
        [--workspace 目录] [--branch 分支] [--mr MR] [--client 客户端] [--conversation ID] [--conversation-title 标题]
    update 和 done 都可重复传 --media "路径|说明"（别名 --gif），省略说明时用文件名。
    meridian work list [--state 状态] [--stage 环节] [--project 名称]
    meridian work feed [--hours 1|3|6|24] [--project 名称]
    meridian work stats [--days 7] [--project 名称]
    meridian digest [day|week|month] [--offset 0|-1] [--project 名称]
    meridian digest --hours 1|3|6|12|24 [--project 名称]
    meridian memory [--top N]
    meridian board [list|add|act|decline|restore|run-start|run-finish|memories|collect]
    meridian open [token|accounts|board|pipeline|digest|memory|commands]
    meridian skill [install|check] [--target antigravity|codex|all]
    """
    let group, action, command: String
    let target: String?
    private var options = [String: String]()
    private(set) var media = [String]()
    private(set) var metrics = [String]()
    var hasOptions: Bool { !options.isEmpty || !media.isEmpty || !metrics.isEmpty }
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
        case "accounts.policy": keys = ["auto-switch", "relay-fallback", "preferred-relay", "switch-mode",
                                        "threshold", "account-floor"]
        case "accounts.switch": flags = ["restart", "later", "no-restart", "confirm-new-thread", "restore-official", "dry-run"]
        case "accounts.auto-switch": keys = ["thread"]; flags = ["force", "allow-relay", "dry-run", "no-restart"]
        case "accounts.check-limit": keys = ["thread"]
        case "ask", "run":
            keys = ["model", "effort", "session"]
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
            keys = ["id", "day", "env", "kind", "title", "summary", "metric", "evidence", "proposal", "modules", "raw-sample", "media", "gif", "x", "y"]
        case "board.act": keys = ["id", "note"]; flags = ["dry-run"]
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
                else if key == "metric" { metrics.append(value) }
                else { options[key] = value }
            } else { throw Failure.usage }
        }
        target = positional
        if (command == "work.done" || ["board.act", "board.decline", "board.restore", "board.run-finish"].contains(command)) && !has("id") { throw Failure.usage }
        if (name == "ask" || name == "run") && [positional != nil, has("models"), has("sessions")].count(where: { $0 }) != 1 {
            throw Failure.usage
        }
        guard ["restart", "later", "no-restart"].filter(has).count <= 1 else { throw Failure.usage }
    }
}
