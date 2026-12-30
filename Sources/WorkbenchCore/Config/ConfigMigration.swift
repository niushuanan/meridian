import Foundation
import Instrument

struct ConfigMigration {
    let profile, root: URL

    private func populated(_ file: URL, _ tables: [String]) throws -> Bool {
        guard (FileStamp(file)?.size ?? 0) > 0 else { return false }
        return try Database.readSQLite(.file(file)) { db in
            var found = false
            for table in tables {
                try db.query("SELECT 1 FROM \(table) LIMIT 1") { _ in found = true }
                if found { break }
            }
            return found
        }
    }

    func seed() throws -> WorkbenchConfig {
        let scopeFile = root.appending(path: "Router/scope.json")
        let scope: RouterScope? = (FileStamp(scopeFile)?.size ?? 0) > 0 ? try scopeFile.decode(RouterScope.self) : nil
        let presetFile = root.appending(path: "Router/presets.json")
        let presets = (FileStamp(presetFile)?.size ?? 0) > 0 ? try presetFile.decode([RouterPreset].self) : nil
        let schedule = BoardSchedule(profile: profile)
        let daily = (FileStamp(schedule.file)?.size ?? 0) > 0 ? try schedule.read() : nil
        let monitor = try MonitorFiles(profile: profile).read()
        let existing = try scope != nil || presets != nil || daily != nil || monitor != nil ||
            populated(root.appending(path: "Factory/events.sqlite"), ["events"]) ||
            populated(root.appending(path: "Monitor/board.sqlite"), ["pins", "runs"])
        var config = WorkbenchConfig()
        let detect = ConfigDetect(profile: profile)
        let installed = detect.agents
        config.agents = WorkClient.builtins.filter { (existing && $0.canDispatch) || installed.contains($0) }
        config.usage.sources = detect.sources
        if existing || detect.executable(ConfigDetect.agy.command[0]) != nil {
            config.runtime.providers = [ConfigDetect.agy]
            config.runtime.defaultProvider = ConfigDetect.agy.id
        }
        config.routing.defaultAgentID = config.routeAgents.first?.id ?? ""
        config.routing.contextSources = config.routeAgents.map(\.id)
        guard existing else { return config }
        config.workflow = .v8
        config.projects = [
            .init(id: "limix", name: "Limix", aliases: ["limix", "limix-mono"]),
            .init(id: "meridian", name: "Meridian", aliases: ["xiaozhuang's big brother", "big-brother", "bigbrother"])
        ]
        config.home = "token"
        config.onboardingDismissed = true
        config.routing.contextSources.append("coord")
        if let scope {
            config.workspaces = scope.entries(previous: [], projects: config.projects)
        } else {
            let probe = ContextProbe(profile: profile)
            let rows = config.routeAgents.flatMap { probe.rows($0.client, .index).map(\.candidate) }
            config.workspaces = RouterScope.discover(rows, profile: profile, saved: nil)
                .entries(previous: [], projects: config.projects)
        }
        config.routing.presets = try presets ?? RouterPresetStore(root: nil).load()
        config.collaboration.mode = .loop
        config.collaboration.defaultLoopID = "ag-codex"
        config.collaboration.loops = [
            .init(id: "ag-codex", name: "AG + Codex 规范研发流", steps: [
                .init(id: "plan", agentID: "antigravity", stageID: "code", action: "统筹方案"),
                .init(id: "develop", agentID: "codex", stageID: "code", action: "在隔离工作区开发"),
                .init(id: "review", agentID: "codex", stageID: "check", action: "独立只读复审",
                      freshSession: true, onRejectStepID: "develop", maxReworks: 2),
                .init(id: "verify", agentID: "antigravity", stageID: "verify", action: "按真实路径实测验收"),
                .init(id: "merge", agentID: "antigravity", stageID: "ci", action: "获准后串行合入 main")
            ]),
            .init(id: "ag-solo", name: "Antigravity 独立执行", steps: [
                .init(id: "execute", agentID: "antigravity", stageID: "code", action: "独立执行，完成开发和实测验收")
            ])
        ]
        config.monitor = monitor ?? MonitorConfig()
        config.monitor.dispatchAgentID = "antigravity"
        config.monitor.defaultLoopID = config.collaboration.defaultLoopID
        config.monitor.timeZone = "Asia/Shanghai"
        if let daily {
            config.monitor.schedule = .init(hour: daily.hour, minute: daily.minute, timeZone: daily.timeZone)
        }
        return config
    }
}
