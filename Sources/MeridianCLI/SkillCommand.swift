import Foundation
import Instrument
import WorkbenchCore

extension Meridian {
    func skill() throws -> Record {
        let target = args["target"] ?? "all"
        let skills = SkillInstallation(profile: profile, executable: Self.executable, agents: WorkbenchConfig.current.agents)
        let clients = skills.clients.filter { target == "all" || target == $0.rawValue }
        guard !clients.isEmpty || target == "all" else { throw Failure.missing }
        if clients.isEmpty { return ["duplicate": false, "targets": [String]()] }
        if skills.duplicate {
            throw Failure(4, "duplicate_skill", "共享目录已有同名 Skill。", "请先确认共享目录中的版本，避免重复加载。")
        }
        if args.action == "install" { try skills.install(clients) }
        var result: Record = ["duplicate": false]
        for client in clients {
            guard skills.ready(client) else {
                throw Failure(3, "skill_missing", "客户端 Skill 缺失或版本不同。",
                              "请运行 meridian skill install --target \(client.rawValue)。")
            }
            result[client.rawValue] = true
        }
        if args.action == "install" {
            DistributedNotificationCenter.default().postNotificationName(FactoryLedger.skillsChanged, object: ledger.channel,
                                                                           userInfo: nil, deliverImmediately: true)
        }
        return result
    }
}
