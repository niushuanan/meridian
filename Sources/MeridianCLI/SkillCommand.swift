import Foundation
import Instrument
import WorkbenchCore

extension Meridian {
    func skill() throws -> Record {
        let target = args["target"] ?? "all"
        let clients = [WorkClient.antigravity, .codex].filter { target == "all" || target == $0.rawValue }
        guard !clients.isEmpty else { throw Failure.usage }
        let skills = SkillInstallation(profile: profile, executable: Self.executable)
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
