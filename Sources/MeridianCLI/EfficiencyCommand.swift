import Foundation
import Instrument
import WorkbenchCore

extension Meridian {
    func efficiency() async throws -> Record {
        let range = args["range"] ?? "30d"
        guard let length = ["today": 1, "7d": 7, "30d": 30, "all": 0][range] else { throw Failure.usage }
        let config = try configStore.load()
        WorkbenchConfig.present(config)
        let now = Date()
        let reader = EfficiencyReader(profile: profile, root: root)
        let sync = args.action == "sync"
        let result = try await reader.refresh(config, force: sync, now: now)
        func optional(_ number: Double?) -> Any { number.map { $0 as Any } ?? NSNull() }
        let project = args["project"] ?? ""
        let selected = result.repositories.filter { project.isEmpty || $0.project == project }
        if !project.isEmpty && selected.isEmpty { throw Failure.missing }
        let statuses = selected.map { item -> Record in
            let status = item.status
            return ["name": Output.safe(item.name), "project": Output.safe(item.project),
                    "adapter": status.adapter.rawValue, "connected": status.ready,
                    "lastSync": status.synced?.ISO8601Format() ?? "", "issue": Output.safe(status.issue)]
        }
        let warnings = result.warnings + selected.map(\.status.issue).filter { !$0.isEmpty }
        var data: Record = ["repositories": statuses.count, "sources": statuses, "warnings": warnings.map(Output.safe),
                            "connected": selected.count { $0.status.ready }]
        if sync { return data }

        let source = isolated ? TokenSource(base: profile, fetch: { nil }) : TokenSource(base: profile)
        let ledger = await EfficiencyLedger.read(root: root, config: config, feed: LedgerFeed(base: profile, source: source),
                                                 previous: FactorySnapshot(rules: config.projects), now: now)
        let report = EfficiencyReport(snapshot: result, ledger: ledger, rules: config.projects,
                                      days: length == 0 ? nil : length, project: project, includeMerges: args.has("include-merges"))
        data["range"] = range
        data["includeMerges"] = args.has("include-merges")
        if !project.isEmpty { data["project"] = Output.safe(project) }
        data["warnings"] = report.warnings.map(Output.safe)
        data["commits"] = report.commits
        data["activeDays"] = report.active
        data["streak"] = report.streak
        data["delivered"] = report.completed
        data["averageTaskSeconds"] = optional(report.average)
        data["reworkRate"] = optional(report.reworkRate)
        data["ciFirstPassed"] = report.ci.firstPassed
        data["ciChanges"] = report.ci.firstCount
        data["ciFirstPassRate"] = optional(report.ci.firstRate)
        data["ciPassed"] = report.ci.passed
        data["ciRuns"] = report.ci.total
        data["ciPassRate"] = optional(report.ci.totalRate)
        data["freshTokensPerCommit"] = optional(report.tokensPerCommit)
        data["costUSDPerCommit"] = optional(report.costPerCommit)
        data["stages"] = report.stages.map { ["name": Output.safe($0.name), "averageSeconds": $0.seconds] as Record }
        data["failures"] = report.ci.failures.map { ["name": Output.safe($0.name), "count": $0.count] as Record }
        data["projects"] = report.projects.map { row -> Record in
            ["name": Output.safe(row.name), "commits": row.commits, "activeDays": row.daily.count,
             "delivered": row.delivered, "averageTaskSeconds": optional(row.average), "ciFirstPassRate": optional(row.ci.firstRate)]
        }
        return data
    }
}
