import Foundation
import Instrument

package enum ConfigPatch {
    typealias Row = [String: Any]

    package static func fields(_ config: WorkbenchConfig) throws -> [String: Any] {
        guard let row = object(try JSONEncoder().encode(config)) else { throw Problem("无法导出配置。") }
        return row
    }

    private static func merge(_ base: Row, _ patch: Row) -> Row {
        var result = base
        for (key, value) in patch {
            if let child = value as? Row { result[key] = merge(base[key] as? Row ?? [:], child) }
            else if value is NSNull { result[key] = nil }
            else { result[key] = value }
        }
        return result
    }

    // JSON arrays replace the entire list. Supply defaults for fields omitted on new entries.
    private static func complete(_ row: Row) -> Row {
        var row = row
        func fill(_ parent: inout Row, _ key: String, _ defaults: Row) {
            if let list = parent[key] as? [Row] { parent[key] = list.map { merge(defaults, $0) } }
        }
        fill(&row, "agents", ["logoKey": "", "role": "", "enabled": true, "adapter": "custom",
                              "skillDir": "", "launchCommand": [], "dispatchCommand": []])
        fill(&row, "projects", ["aliases": []])
        if var runtime = row["runtime"] as? Row {
            fill(&runtime, "providers", ["command": [], "endpoint": "", "model": "", "effort": "",
                                         "apiKeyEnv": "", "credentialRef": ""])
            row["runtime"] = runtime
        }
        if var monitor = row["monitor"] as? Row {
            fill(&monitor, "targets", ["enabled": true, "source": ""])
            row["monitor"] = monitor
        }
        if var workflow = row["workflow"] as? Row {
            let defaults: Row = ["hint": "", "aliases": [], "role": "normal", "sticky": false]
            fill(&workflow, "stages", defaults)
            if let outside = workflow["outside"] as? Row { workflow["outside"] = merge(defaults, outside) }
            fill(&workflow, "rules", ["equals": [], "contains": [], "words": []])
            row["workflow"] = workflow
        }
        if var collab = row["collaboration"] as? Row, var loops = collab["loops"] as? [Row] {
            for i in loops.indices { fill(&loops[i], "steps", ["maxReworks": 0, "freshSession": false]) }
            collab["loops"] = loops
            row["collaboration"] = collab
        }
        return row
    }

    private static func checkKeys(_ input: Any, _ encoded: Any?) throws {
        if let row = input as? Row {
            let fields = encoded as? Row
            for (name, value) in row where !(value is NSNull) {
                guard let stored = fields?[name] else { throw Problem("包含未知配置项或私密字段，请只提交公开设置。") }
                try checkKeys(value, stored)
            }
        } else if let rows = input as? [Row], let values = encoded as? [Row] {
            for (row, value) in zip(rows, values) { try checkKeys(row, value) }
        }
    }

    package static func apply(_ data: Data, to base: WorkbenchConfig) throws -> WorkbenchConfig {
        guard let patch = object(data) else { throw Problem("请提供 JSON 对象。") }
        // An exported document is a complete snapshot. Missing optional values must not survive an import.
        if patch.text("command") == "config.export", let body = patch["data"] as? Row {
            return try decode(complete(body))
        }
        let row = complete(merge(try fields(base), patch))
        return try decode(row)
    }

    static func reset(section: String?, in base: WorkbenchConfig) throws -> WorkbenchConfig {
        let clean = WorkbenchConfig()
        guard let section else { return clean }
        var row = try fields(base)
        let defaults = try fields(clean)
        guard defaults[section] != nil || ["agentDisplayName", "gitAuthorAliases"].contains(section) else { throw Problem("找不到该配置分区。") }
        row[section] = defaults[section]
        return try decode(row)
    }

    private static func decode(_ row: Row) throws -> WorkbenchConfig {
        let config: WorkbenchConfig
        do { config = try JSONDecoder().decode(WorkbenchConfig.self, from: JSONSerialization.data(withJSONObject: row)) }
        catch let DecodingError.keyNotFound(key, _) { throw Problem("缺少配置字段 \(key.stringValue)。") }
        catch { throw Problem("配置字段的类型或选项有误，请先用 config show 查看格式。") }
        try checkKeys(row, fields(config))
        return config
    }

    package static func validate(_ config: WorkbenchConfig) throws {
        func check(_ ok: Bool, _ message: String) throws { if !ok { throw Problem(message) } }
        func unique(_ values: [String], _ group: String) throws {
            var used = [String: Bool]()
            for value in values {
                try check(!value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && used[value] == nil,
                          group + "的编号不能为空或重复。")
                used[value] = true
            }
        }
        try check(config.version == 1, "配置版本不受支持。")
        try unique(config.sidebar, "侧栏")
        let allowed = Page.primaryCases.map(\.configID)
        try check(config.sidebar.allSatisfy(allowed.contains) &&
                  (config.sidebar.contains(config.home) || config.home == "settings"),
                  "首页必须在可见的侧栏页面中。")
        let workflow = config.workflow
        let stages = workflow.all
        try unique(stages.map(\.id), "交付环节")
        try check(workflow.stages.first?.role == .normal && workflow.stages.last?.role == .terminal &&
                  stages.count { $0.role == .terminal } == 1 && stages.count { $0.role == .approval } <= 1 &&
                  workflow.stages.last?.progress == 100, "流程应以普通环节开始，以唯一的 100% 交付环节结束。")
        var owners = [String: String]()
        var roles = [String: StageDefinition.Role]()
        for (index, stage) in stages.enumerated() {
            roles[stage.id] = stage.role
            try check((0...100).contains(stage.progress), "环节进度应在 0 到 100 之间。")
            var names = [stage.id, stage.name] + stage.aliases
            if index < workflow.stages.count { names.append(String(format: "%02d", index + 1)) }
            for name in names {
                let key = name.stageKey
                try check(!key.isEmpty && (owners[key] == nil || owners[key] == stage.id), "请核对环节名称、编号和别名。")
                owners[key] = stage.id
            }
        }
        for rule in workflow.rules {
            try check(roles[rule.to] != nil && roles[rule.to] != .terminal, "匹配规则指向了无效环节。")
            let values = rule.equals + rule.contains + rule.words
            try check((rule.state != nil || !values.isEmpty) && values.allSatisfy { !$0.allSatisfy(\.isWhitespace) },
                      "匹配规则需要有效的状态或关键词。")
        }
        let runtime = config.runtime
        try unique(runtime.providers.map(\.id), "基座")
        for provider in runtime.providers { try provider.validate() }
        let bindings = runtime.bindings
        for id in [runtime.defaultProvider, bindings.interactive, bindings.route, bindings.polish, bindings.summarize].compactMap({ $0 }) {
            try check(id.isEmpty || runtime.providers.contains { $0.id == id }, "请先注册所选基座。")
        }
        try unique(config.agents.map(\.id), "Agent")
        for agent in config.agents {
            try check(!agent.name.isEmpty && agent.id != "all", "请填写 Agent 名称并使用独立编号。")
            try check(agent.skillDir.isEmpty || agent.skillDir.hasPrefix("~/") || agent.skillDir.hasPrefix("/"),
                      "Skill 目录请填写绝对路径或以 ~/ 开头的路径。")
            try checkCommands(agent.launchCommand + agent.dispatchCommand)
        }
        try unique(config.projects.map(\.id), "项目")
        try unique(config.workspaces.map(\.id), "工作区")
        for entry in config.workspaces {
            let fields = [entry.organizationId, entry.repositoryPath, entry.keychainService]
            try check(!fields.contains { $0.matchesPattern(#"(?i)(://|@|[\r\n]|(?:^|[\s=:])(?:bearer\s|(?:sk-|pt-|gh[pousr]_|github_pat_|glpat-)[a-z0-9_-]{12,}))"#) },
                      "只填组织 ID、仓库路径或钥匙串服务名，访问令牌请保存在钥匙串里。")
            try check((entry.path.hasPrefix("/") || entry.path.hasPrefix("~/")) &&
                      (entry.projectID.isEmpty || config.projects.contains { $0.id == entry.projectID }), "请核对工作区路径和所属项目。")
        }
        try unique(config.routing.presets.map(\.id), "路由预设")
        for id in [config.routing.defaultAgentID, config.monitor.dispatchAgentID] where !id.isEmpty {
            try check(config.routeAgents.contains { $0.id == id }, "请选择已启用且支持派发的 Agent。")
        }
        let collab = config.collaboration
        try unique(collab.loops.map(\.id), "协作流程")
        for loop in collab.loops {
            try unique(loop.steps.map(\.id), "协作步骤")
            try check(!loop.steps.isEmpty, "请至少添加一个协作步骤。")
            for step in loop.steps {
                try check(config.agent(step.agentID) != nil && roles[step.stageID] != nil &&
                          step.maxReworks >= 0 && (step.onRejectStepID == nil || loop.steps.contains { $0.id == step.onRejectStepID }),
                          "请核对协作步骤的 Agent、环节和返工目标。")
            }
        }
        for id in [collab.defaultLoopID, config.monitor.defaultLoopID] where !id.isEmpty {
            try check(collab.loops.contains { $0.id == id }, "找不到所选协作流程。")
        }
        try check(collab.mode == .free || !collab.defaultLoopID.isEmpty, "请选择默认协作流程。")
        let monitor = config.monitor
        try unique(monitor.targets.map(\.id), "监控目标")
        try check(monitor.targets.allSatisfy { !$0.name.isEmpty } && TimeZone(identifier: monitor.timeZone) != nil,
                  "请检查监控目标名称和时区。")
        if let schedule = monitor.schedule {
            try check((0...23).contains(schedule.hour) && (0...59).contains(schedule.minute) &&
                      TimeZone(identifier: schedule.timeZone) != nil, "请检查巡检时间和时区。")
        }
    }

    static func checkCommands(_ arguments: [String]) throws {
        if arguments.contains(where: { $0.matchesPattern(#"(?i)(authorization|bearer\s|api[-_]?key|password|secret|--token|(?:sk|pt)-[a-z0-9_-]{12,})"#) }) {
            throw Problem("请从命令参数中移除凭据，改用环境变量或凭据引用。")
        }
    }
}
