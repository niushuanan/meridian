import Foundation
import Instrument
import WorkbenchCore

extension Meridian {
    var configStore: ConfigStore { ConfigStore(profile: profile, root: root) }

    func configCommand() throws -> Record {
        let store = configStore
        let dryRun = args.has("dry-run")
        let section = args["section"]
        let config: WorkbenchConfig
        let before = store.revision
        let existed = before != "0"
        switch args.action {
        case "detect", "doctor":
            return ConfigDetect(profile: profile).report(store: store, executable: Self.executable)
        case "init": config = try store.initialize(dryRun: dryRun)
        case "apply":
            guard args.has("stdin") != args.has("file") else { throw Failure.usage }
            let data: Data
            if let file = args["file"] { data = try Data(contentsOf: URL(fileURLWithPath: file)) }
            else { data = try FileHandle.standardInput.readToEnd() ?? Data() }
            config = try store.apply(data, dryRun: dryRun, ifRevision: args["if-revision"])
        case "reset":
            guard args.has("confirm") else {
                throw Failure(4, "confirmation_required", "重置会覆盖当前配置。", "确认后加 --confirm，任务和用量记录会保留。")
            }
            config = try store.reset(section: section)
        case "export": return try ConfigPatch.fields(store.load())
        case "show":
            if section != nil && args.has("for") { throw Failure.usage }
            config = try store.load()
        default: throw Failure.usage
        }
        let row = try ConfigPatch.fields(config)
        var result: Record = ["revision": args.action == "show" || dryRun ? before : store.revision]
        if args.action == "show", let section {
            guard row[section] != nil || section == "agentDisplayName" else { throw Failure.missing }
            result[section] = row[section] ?? NSNull()
        } else if let id = args["for"] {
            guard let agent = config.agent(id), agent.enabled else { throw Failure.missing }
            result["agent"] = ["id": agent.id, "name": agent.name, "role": agent.role]
            result["workflow"] = row["workflow"]
            result["collaboration"] = row["collaboration"]
            result["projects"] = row["projects"]
            result["workspaces"] = (row["workspaces"] as? [Record])?.filter {
                let aliases = $0["agentAliases"] as? [String: String] ?? [:]
                return $0["enabled"] as? Bool == true && (aliases.isEmpty || aliases[id] != nil)
            }
        } else { result["config"] = row }
        if args.action == "init" {
            result["created"] = !existed && !dryRun
            result["migrated"] = !existed && config.onboardingDismissed
        }
        if dryRun { result["dryRun"] = true }
        return result
    }
}
