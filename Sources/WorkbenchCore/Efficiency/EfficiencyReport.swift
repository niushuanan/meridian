import Foundation
import Instrument

package struct EfficiencyLedger: Sendable {
    struct Delivery: Sendable {
        let project: String
        let day: Int
        let seconds: TimeInterval
        let reworked: Bool
        let visits: [StageVisit]
    }

    let deliveries: [Delivery]
    let stages: [StageDefinition]
    var usage = [Int: Amount]()
    package let today: Int
    package var warnings = [String]()

    package init(now: Date, config: WorkbenchConfig, tasks: [WorkItem], book: LedgerAnalytics?) {
        today = ActivityClock.day(now)
        stages = config.workflow.all.filter { $0.role != .terminal }
        deliveries = tasks.compactMap { task in
            guard task.state == .done && task.latest.date <= now else { return nil }
            return Delivery(project: WorkProject(task.project, rules: config.projects).key,
                            day: ActivityClock.day(task.latest.date), seconds: task.elapsed,
                            reworked: task.reworked, visits: task.visits)
        }
        // No project is recorded in the token ledger. Keep just the machine-wide daily amounts.
        for row in book?.rows ?? [] { usage[row.day, default: Amount()] += row.sum }
    }

    package static func read(root: URL, config: WorkbenchConfig, feed: LedgerFeed,
                             previous: FactorySnapshot, now: Date) async -> Self {
        var issues = [String]()
        var items = [WorkItem]()
        do { items = try previous.refreshed(from: FactoryLedger(root: root)).tasks }
        catch { issues.append("未能读取交付流水线，任务耗时暂不可用。") }
        var book: LedgerAnalytics?
        do { book = try await feed.load(root: root, now: now) }
        catch { issues.append("未能读取 Token 账本，单次提交算力暂不可用。") }
        var data = Self(now: now, config: config, tasks: items, book: book)
        data.warnings = issues
        return data
    }
}

package struct ProjectEfficiency: Sendable {
    package let name: String
    package let platforms: [CIAdapter]
    package let ci: CIResults
    package let average: TimeInterval?
    package let delivered: Int
    package private(set) var daily = [Int: Int]()
    package private(set) var subjects = [Int: String]()
    package private(set) var commits = 0

    init(name: String, repositories: [RepositoryActivity], days: [CommitDay],
         tasks: [EfficiencyLedger.Delivery], range: ClosedRange<Int>) {
        self.name = name
        platforms = repositories.reduce(into: [CIAdapter]()) { items, repo in
            let adapter = repo.status.adapter
            if adapter != .none, !items.contains(adapter) { items.append(adapter) }
        }
        ci = CIResults(repositories.flatMap(\.changes), range: range)
        delivered = tasks.count
        average = tasks.isEmpty ? nil : tasks.reduce(0) { $0 + $1.seconds } / Double(tasks.count)
        for item in days where range.contains(item.day) {
            let count = item.count
            daily[item.day, default: 0] += count
            commits += count
            if subjects[item.day] == nil { subjects[item.day] = item.subject }
        }
    }
}

package struct EfficiencyReport: Sendable {
    package let range: ClosedRange<Int>
    package let single: Bool
    package let repositoryCount, connected: Int
    package let projects: [ProjectEfficiency]
    package let commits, active, streak: Int
    package let completed, reworked: Int
    package let average: TimeInterval?
    package let stages: [(name: String, seconds: TimeInterval)]
    package let ci: CIResults
    package let warnings: [String]
    package let daily: [Int: Int]
    package let hours, types: [Int]
    package let tokens: [Int: UInt64]
    package let total: Amount
    package var reworkRate: Double? { completed > 0 ? Double(reworked) / Double(completed) : nil }
    package var tokensPerCommit: Double? {
        guard !single, commits > 0, total.tokens > 0 else { return nil }
        return Double(total.fresh) / Double(commits)
    }
    package var costPerCommit: Double? {
        guard tokensPerCommit != nil, total.missing < total.tokens else { return nil }
        return total.cost / Double(commits)
    }

    package init(snapshot: RepositorySnapshot, ledger: EfficiencyLedger, rules: [ProjectRule],
                 days: Int? = 30, project: String = "", includeMerges: Bool = false) {
        let today = ledger.today
        let chosen = WorkProject.filter(project, rules: rules)
        single = chosen != nil
        let repos = snapshot.repositories.filter { project.isEmpty || $0.project == project }
        repositoryCount = repos.count
        connected = repos.count { $0.status.ready }
        warnings = snapshot.warnings + ledger.warnings + repos.compactMap {
            $0.status.issue.isEmpty ? nil : "\($0.name) · \($0.status.issue)"
        }
        let records = repos.flatMap(\.days).filter { (includeMerges || !$0.merge) && $0.day <= today }
        let tasks = ledger.deliveries.filter { chosen == nil || chosen?.key == $0.project }
        let changes = repos.flatMap(\.changes)
        let starts = [records.map(\.day).min(), tasks.map(\.day).min(), changes.map(\.first.day).min(),
                      chosen == nil ? ledger.usage.keys.min() : nil].compactMap { $0 }
        let start = days.map { today - max(1, $0) + 1 } ?? min(today, starts.min() ?? today)
        let window = start...today
        range = window
        ci = CIResults(changes, range: window)
        let finished = tasks.filter { window.contains($0.day) }
        completed = finished.count
        reworked = finished.count(where: \.reworked)
        average = finished.isEmpty ? nil : finished.reduce(0) { $0 + $1.seconds } / Double(finished.count)
        let visits = finished.flatMap(\.visits)
        stages = ledger.stages.compactMap { definition in
            StageVisit.average(definition.stage, in: visits).map { (definition.name, $0) }
        }
        var counts = [Int: Int](), hours = [Int](repeating: 0, count: 24)
        var kinds = [Int](repeating: 0, count: CommitDay.kinds.count)
        var activity = [Int: Bool]()
        for row in records {
            activity[row.day] = true
            guard window.contains(row.day) else { continue }
            counts[row.day, default: 0] += row.count
            for i in hours.indices { hours[i] += row.hours[i] }
            for i in kinds.indices { kinds[i] += row.types[i] }
        }
        self.hours = hours
        types = kinds
        daily = counts
        active = counts.count
        commits = hours.reduce(0, +)
        var run = 0
        let end = activity[today] == nil ? today - 1 : today
        while activity[end - run] != nil { run += 1 }
        streak = run

        let groups = Dictionary(grouping: repos, by: \.project)
        projects = groups.map { name, group in
            let key = WorkProject(name, rules: rules).key
            return ProjectEfficiency(name: name, repositories: group,
                                     days: group.flatMap(\.days).filter { includeMerges || !$0.merge },
                                     tasks: finished.filter { $0.project == key }, range: window)
        }.sorted { $0.commits == $1.commits ? $0.name < $1.name : $0.commits > $1.commits }
        var sum = Amount(), fresh = [Int: UInt64]()
        if chosen == nil {
            for (day, amount) in ledger.usage where window.contains(day) {
                sum += amount
                fresh[day] = amount.fresh
            }
        }
        total = sum
        tokens = fresh
    }
}
